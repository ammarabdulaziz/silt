package com.ammarabdulaziz.silt

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.AppOpsManager
import android.app.admin.DevicePolicyManager
import android.app.usage.StorageStatsManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Environment
import android.os.Process
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.Settings
import android.provider.Telephony
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.view.accessibility.AccessibilityManager
import android.view.inputmethod.InputMethodManager
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import com.ammarabdulaziz.silt.core.*
import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.Executors

/** The phone's own storage. Links are never followed. */
object PhoneDisk : Disk {
    override fun stat(path: String): Stat? = try {
        val s = Os.lstat(path); val dir = OsConstants.S_ISDIR(s.st_mode)
        Stat(s.st_ino, if (dir) 0 else s.st_blocks * 512, s.st_size, s.st_mtime, dir, OsConstants.S_ISREG(s.st_mode))
    } catch (_: ErrnoException) { null }
    override fun list(path: String): List<String>? = File(path).list()?.asList()
    override fun rename(from: String, to: String) = try { Os.rename(from, to); true } catch (_: ErrnoException) { false }
    override fun delete(path: String) = File(path).delete()
    override fun makeFolders(path: String) = File(path).let { it.isDirectory || it.mkdirs() || it.isDirectory }
}

/** What Silt asks Android about: permission, room, and the apps. */
class Phone(private val c: Context) {
    private val pm = c.packageManager
    val name: String get() = Settings.Global.getString(c.contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() } ?: android.os.Build.MODEL

    fun seesFiles() = Environment.isExternalStorageManager()
    fun seesUse() = c.getSystemService(AppOpsManager::class.java).unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName) == AppOpsManager.MODE_ALLOWED
    fun room(): Pair<Long, Long> = StatFs(HOME).let { it.availableBytes to it.totalBytes }
    fun has(id: String) = runCatching { pm.getApplicationInfo(id, 0) }.isSuccess

    fun apps(): List<AppInfo> {
        val use = HashMap<String, LongArray>(); val sizes = c.getSystemService(StorageStatsManager::class.java); val sees = seesUse()
        if (sees) for (s in years()) { if (s.totalTimeInForeground <= 0 || s.lastTimeUsed < 1_000_000_000_000) continue; val v = use.getOrPut(s.packageName) { LongArray(2) }; v[0] = maxOf(v[0], s.lastTimeUsed); v[1] += s.totalTimeInForeground }
        val roles = roles(); val opens = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0).map { it.activityInfo.packageName }.toSet()
        val pool = Executors.newFixedThreadPool(6)
        try {
            return pool.invokeAll(pm.getInstalledApplications(0).map { a -> Callable {
                var code = 0L; var data = 0L; var cache = 0L; var outer = 0L
                try { val s = sizes.queryStatsForPackage(StorageManager.UUID_DEFAULT, a.packageName, Process.myUserHandle()); code = s.appBytes; data = s.dataBytes; cache = s.cacheBytes; outer = s.externalCacheBytes }
                catch (_: Exception) { if (a.flags and ApplicationInfo.FLAG_SYSTEM == 0) code = (listOf(a.sourceDir) + (a.splitSourceDirs?.toList() ?: emptyList())).sumOf { File(it).length() } }
                val u = use[a.packageName]
                AppInfo(a.packageName, pm.getApplicationLabel(a).toString().trim().ifEmpty { a.packageName }, a.flags and ApplicationInfo.FLAG_SYSTEM != 0, code, data, minOf(cache, data),
                    runCatching { pm.getPackageInfo(a.packageName, 0).firstInstallTime / 1000 }.getOrDefault(0), u?.let { it[0] / 1000 }, ((u?.get(1) ?: 0) / 60_000).toInt(), roles[a.packageName] ?: "", a.packageName in opens, minOf(outer, cache, data))
            } }).map { it.get() }
        } finally { pool.shutdown() }
    }
    private fun years() = c.getSystemService(UsageStatsManager::class.java).let { m -> val now = System.currentTimeMillis(); m.queryUsageStats(UsageStatsManager.INTERVAL_YEARLY, now - 5L * 365 * DAY * 1000, now) ?: emptyList() }
    /** The day the phone's record of opened apps begins. */
    fun since(): Long? = if (seesUse()) years().minOfOrNull { it.firstTimeStamp }?.takeIf { it > 1_000_000_000_000 }?.div(1000) else null

    /** Apps that do something without being opened. */
    private fun roles(): Map<String, String> {
        val out = HashMap<String, String>()
        runCatching { c.getSystemService(InputMethodManager::class.java).enabledInputMethodList.forEach { out[it.packageName] = "working" } }
        runCatching { c.getSystemService(AccessibilityManager::class.java).getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK).forEach { out[it.resolveInfo.serviceInfo.packageName] = "working" } }
        runCatching { (Settings.Secure.getString(c.contentResolver, "enabled_notification_listeners") ?: "").split(":").filter { '/' in it }.forEach { out[it.substringBefore('/')] = "working" } }
        runCatching { Telephony.Sms.getDefaultSmsPackage(c)?.let { out[it] = "working" } }
        runCatching { pm.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName?.takeIf { it != "android" }?.let { out[it] = "working" } }
        runCatching { c.getSystemService(DevicePolicyManager::class.java).activeAdmins?.forEach { out[it.packageName] = "admin" } }
        out[c.packageName] = "self"
        return out
    }

    /** Which app each installer file is for. */
    fun installers(root: Node): Map<String, String> {
        val l = ArrayList<String>(); root.eachFile { if (it.size > 1_000_000 && ending(it.name) == "apk" && l.size < 150) l.add(it.path) }
        return l.mapNotNull { p -> runCatching { pm.getPackageArchiveInfo(p, 0)?.packageName }.getOrNull()?.let { p to it } }.toMap()
    }

    // Pages of the phone's own settings, and other apps.
    private fun app(id: String) = Uri.fromParts("package", id, null)
    fun filesPage() = first(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, app(c.packageName)), Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
    fun usePage() = first(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, app(c.packageName)), Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
    fun appPage(id: String) = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app(id))
    fun dataPage(id: String) = first(Intent("com.android.settings.APP_STORAGE_SETTINGS", app(id)), appPage(id))
    @Suppress("DEPRECATION") fun uninstall(id: String) = Intent(Intent.ACTION_UNINSTALL_PACKAGE, app(id)).putExtra(Intent.EXTRA_RETURN_RESULT, true)
    fun clearCaches() = Intent(StorageManager.ACTION_CLEAR_APP_CACHE)
    private fun first(vararg l: Intent) = l.firstOrNull { it.resolveActivity(pm) != null } ?: l.last()

    fun open(path: String, folder: Boolean): Intent {
        if (folder) return Intent(Intent.ACTION_VIEW).setDataAndType(DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:" + path.removePrefix("$HOME/").takeIf { path != HOME }.orEmpty()), DocumentsContract.Document.MIME_TYPE_DIR)
        val u = FileProvider.getUriForFile(c, "${c.packageName}.files", File(path))
        return Intent(Intent.ACTION_VIEW).setDataAndType(u, MimeTypeMap.getSingleton().getMimeTypeFromExtension(ending(path.substringAfterLast('/'))) ?: "*/*").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    val hasClaudeApp get() = has(CLAUDE)
    /** The Claude app takes a message and shows the answer itself. */
    fun askClaudeApp(text: String): Intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text).let { if (hasClaudeApp) it.setPackage(CLAUDE) else Intent.createChooser(it, "Ask an AI app") }
    companion object { private const val CLAUDE = "com.anthropic.claude" }
}
