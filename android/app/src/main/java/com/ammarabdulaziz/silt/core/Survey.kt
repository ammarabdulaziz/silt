package com.ammarabdulaziz.silt.core

data class AppInfo(
    val id: String, val label: String, val system: Boolean, val code: Long, val data: Long, val cache: Long, val added: Long, val opened: Long?, val minutes: Int,
    /** "admin" looks after the phone, "working" runs for you without being opened, such as a keyboard, and "self" is Silt. */
    val role: String,
    /** Has an icon you can tap. */
    val opens: Boolean,
    /** The part of [cache] in shared storage. Android clears that for all apps at once, and nothing else. */
    val outer: Long = 0
) {
    val inner get() = maxOf(0, cache - outer)
    val path get() = "apps/$id"
    val total get() = code + data
    /** Something the user added and may take away. Parts of Android and Samsung stay, even when the store updates them. */
    val own get() = !system && role != "admin" && role != "self" && (opens || listOf("com.samsung.", "com.sec.", "com.google.", "com.android.", "android", "com.qualcomm.").none { id.startsWith(it) })
}

/** One line in the lists: a file, a folder, an app or what an app saved. */
data class Item(
    val path: String, val title: String, val category: Category, val bytes: Long, val ownBytes: Long, val changed: Long? = null, val verdict: Verdict, val what: String, val effect: String,
    val how: String? = null, val note: String? = null, val whole: Boolean = true, val family: String? = null, val parent: String? = null, val twinOf: String? = null, val batch: String? = null,
    val isFolder: Boolean = false, val opened: Long? = null, val known: Boolean = true, val fromAI: Boolean = false
) {
    val act get() = Act.of(path)
    val byHand get() = act is Act.ClearByHand
    /** May be put on the list of things to remove. */
    val canGo get() = verdict != Verdict.Keep && whole && !byHand
    val app get() = when (val a = act) { is Act.Uninstall -> a.id; is Act.ClearByHand -> a.id; else -> null }
}

/** Everything Silt found out, ready for the pages. */
class Inventory(val home: String, val root: Node, val apps: List<AppInfo>, val since: Long?, val free: Long, val total: Long, val items: List<Item>, val small: Map<Category, Long>, val installers: Map<String, String>) {
    val used get() = total - free
    /** Android itself, and what it hides from other apps. */
    val unseen = maxOf(0, used - root.size - apps.sumOf { it.total })
    private val byPath = items.associateBy { it.path }
    fun listed(path: String) = byPath[path]
    fun bytes(c: Category): Long = items.sumOf { if (it.category == c) it.ownBytes else 0 } + (small[c] ?: 0) + if (c == Category.System) unseen else 0
    val kept get() = items.filter { it.verdict == Verdict.Keep && it.path.startsWith("$home/") }.map { it.path }

    fun node(path: String): Node? = if (path == home) root else if (path.startsWith("$home/")) root.find(path.removePrefix("$home/")) else null
    /** "Download/film.mp4", as the user would say it. */
    fun short(path: String): String = if (path == home) "Phone storage" else if (path == CACHES) "All apps" else path.removePrefix("$home/").removePrefix("apps/")
    fun full(short: String): String { val s = short.trim().trimEnd('/').removePrefix("Phone/"); return if (s == "All apps") CACHES else if (s.startsWith("$home/") || s == home) s else if (root.find(s.substringBefore('/')) != null) "$home/$s" else "apps/$s" }

    /** The nearest listed thing around a path. */
    fun holder(path: String): Item? { var p = path.substringBeforeLast('/', ""); while (p.length > home.length) { byPath[p]?.let { return it }; p = p.substringBeforeLast('/', "") }; return null }

    /** The item at a path, or a new one for something Silt measured but did not list. Null if it may not be removed. */
    fun item(path: String, guard: Guard): Item? {
        byPath[path]?.let { return it }
        val n = node(path) ?: return null; val holder = holder(path)
        // Pieces of something kept stay kept.
        if (holder?.verdict == Verdict.Keep || guard.check(path) != null) return null
        return Item(path, n.name, holder?.category?.takeIf { it == Category.Chats || it == Category.AppData } ?: Category.of(n.mainKind), n.size, 0, n.changed.takeIf { it > 0 }, if (holder?.verdict == Verdict.Safe) Verdict.Safe else Verdict.Yours,
            holder?.let { "Part of ${it.title}." } ?: if (n.isDir) "A folder with ${count(n.files, "file")}." else describe(Kind.of(n.name), ending(n.name)), holder?.effect ?: LOSE, parent = holder?.path, isFolder = n.isDir)
    }
    fun guard(chosen: Collection<String>) = Guard(apps.filter { it.own }.map { it.id }.toSet(), kept, chosen, home)

    /** The same lists with better words for things Silt did not recognise. */
    fun with(notes: Map<String, Note>) = Inventory(home, root, apps, since, free, total, items.map { i ->
        val n = notes[i.path]
        // The AI can add a caution, never lift one.
        if (i.known || n == null) i else i.copy(what = n.what, effect = n.effect, fromAI = true, note = i.note ?: when (n.advice) { "keep" -> "Better kept"; "rebuilds itself" -> "Probably rebuilds itself"; else -> null })
    }, small, installers)

    /** The camera folder is one line in the lists. This tells the AI what is in it. */
    fun years(): List<String> {
        val y = sortedMapOf<Int, LongArray>()
        root.find("DCIM/Camera")?.eachFile { f ->
            val v = y.getOrPut(yearOf(named(f.name) ?: f.changed)) { LongArray(4) }; val k = if (Kind.of(f.name) == Kind.Video) 0 else 2
            v[k]++; v[k + 1] += f.size
        }
        return if (y.isEmpty()) emptyList() else listOf("The camera folder by year:") + y.map { (k, v) -> "$k: ${v[0]} videos ${v[1].sizeText}, ${v[2]} photos ${v[3].sizeText}" }
    }

    companion object {
        const val LOSE = "You lose it unless you have another copy."
        fun describe(k: Kind, ext: String) = when (k) {
            Kind.Video -> "A video."
            Kind.Image -> "An image."
            Kind.Audio -> "An audio file."
            Kind.Document -> "A document."
            Kind.Archive -> if (ext in listOf("apk", "apks", "xapk", "aab")) "An app installer. You need it only to install the app again." else if (ext in listOf("exe", "msi", "dmg", "pkg")) "An installer for a computer." else "A compressed archive."
            Kind.Model -> "An AI model."
            Kind.Code -> "A code file."
            Kind.Other -> "A file."
        }
        /** Folders whose files the user did not put there one by one, so copies in them are no surprise. */
        fun isPersonal(rel: String): Boolean {
            if (rel.split("/").any { it.startsWith(".") } || "/WhatsApp/Databases" in rel || "/WhatsApp/Backups" in rel || "/WhatsApp Business/Databases" in rel) return false
            return !(rel == "Android" || rel.startsWith("Android/")) || rel == "Android/media" || rel.startsWith("Android/media/")
        }
        fun make(home: String, root: Node, apps: List<AppInfo>, since: Long?, free: Long, total: Long, installers: Map<String, String>): Inventory {
            val s = Sorter(home, apps.associate { it.id to it.label }, installers)
            for (c in root.children) s.place(c, listOf(c.name))
            s.apps(apps)
            return Inventory(home, root, apps, since, free, total, s.items.sortedByDescending { it.bytes }, s.small, installers)
        }
    }
}

/** Turns folders and apps into items with a category, an explanation and what happens if they go. */
private class Sorter(val home: String, val labels: Map<String, String>, val installers: Map<String, String>) {
    var items = ArrayList<Item>(); val small = HashMap<Category, Long>()
    private val shelves = setOf("Download", "DCIM", "Documents", "Movies", "Music", "Pictures", "Recordings")
    private fun rest(c: Category, b: Long) { small[c] = (small[c] ?: 0) + b }

    private fun item(n: Node, title: String, c: Category, v: Verdict, what: String, effect: String) =
        Item(n.path, title, c, n.size, n.size, n.changed.takeIf { it > 0 }, v, what, effect, isFolder = n.isDir)

    /** Adds [i] after giving anything found by [inside] its own line beneath it. */
    private fun add(i: Item, inside: () -> Unit) {
        val mark = items.size; inside(); val inner = items.subList(mark, items.size)
        // Never offer a folder that holds something Silt keeps. List what is inside instead.
        if (i.verdict != Verdict.Keep && inner.any { it.verdict == Verdict.Keep }) { rest(i.category, i.bytes - inner.sumOf { it.ownBytes }); return }
        val top = inner.filter { it.parent == null }.sumOf { it.bytes }
        // A folder that is only a wrapper around what is listed inside it adds nothing.
        if (i.verdict != Verdict.Keep && top > 0 && i.bytes - top < 5_000_000) { rest(i.category, i.bytes - top); return }
        for (k in inner.indices) if (inner[k].parent == null) inner[k] = inner[k].copy(parent = i.path)
        items.add(i.copy(ownBytes = i.bytes - top))
    }

    fun place(n: Node, rel: List<String>, onlyRules: Boolean = false) {
        var hit: Rule? = null; var star = ""; var deeper = false
        for (r in Knowledge.rules) for (p in r.patterns) {
            if (p.size < rel.size) continue
            var s = ""; if (!rel.indices.all { k -> Knowledge.fits(p[k], rel[k])?.also { if (it.isNotEmpty()) s = it } != null }) continue
            if (p.size > rel.size) deeper = true else if (hit == null) { hit = r; star = s }
        }
        fun inner(rules: Boolean) { for (c in n.children) if (c.isDir || !rules || deeper) place(c, rel + c.name, rules) }
        /** What lies in a folder without a line of its own. */
        val loose = { n.size - n.children.sumOf { it.size } }

        hit?.let { r ->
            if (n.size < 1_000_000) { rest(r.category, n.size); return }
            var i = item(n, r.title.replace("{*}", star.ifEmpty { n.name }).replace("{first}", rel[0]), r.category, r.verdict, r.what, r.effect).copy(how = r.how)
            if (rel == listOf("DCIM", "Camera")) i = i.copy(whole = false, category = Category.of(n.mainKind))
            if (n.name.startsWith("msgstore-")) {
                i = i.copy(family = Knowledge.OLD_BACKUPS, title = named(n.name)?.let { "Chat backup from ${day(it)}" } ?: i.title)
                // WhatsApp may keep only dated copies, so the newest of them can be the only good one. It has to be there and complete.
                val newer = n.parent!!.children.any { !it.isDir && (it.name.startsWith("msgstore.db.") || it.name.startsWith("msgstore-20")) && it.changed > n.changed && it.size * 2 > n.size }
                if (!newer) i = i.copy(verdict = Verdict.Keep, family = null, what = "The newest copy of your chats on this phone.", effect = "If WhatsApp had to be installed again, you could lose your chats.", how = "Silt keeps the newest copy and lists the older ones.")
            }
            add(i) { if (deeper) inner(true) }
            return
        }
        if (onlyRules) { if (deeper) inner(true); return }
        if (n.isDir && (rel == listOf("Android") || rel == listOf("Android", "media") || (deeper && rel[0] !in shelves))) { inner(false); rest(Category.AppData, loose()); return }
        if (rel == listOf("Android", "data") || rel == listOf("Android", "obb")) return
        if (rel.size == 3 && rel[0] == "Android") {
            if (n.size < 1_000_000) { rest(Category.AppData, n.size); return }
            val label = labels[n.name]
            val i = item(n, label?.let { "$it files" } ?: n.name, Category.AppData, Verdict.Yours, label?.let { "Files $it keeps in shared storage." } ?: "Files from an app that is not on the phone.",
                label?.let { "Photos and files $it saved here are lost." } ?: "If the app is gone, nothing. If you install it again, it starts without them.")
            items.add(i.copy(note = if (label == null) "App not found" else null, known = label == null)); return
        }
        if (n.name.startsWith(".")) {
            if (n.size < 5_000_000) { rest(Category.AppData, n.size); return }
            items.add(item(n, n.name, Category.AppData, Verdict.Yours, "A hidden folder made by an app, not by you.", "Silt is not sure what depends on it.").copy(known = false)); return
        }
        // A shelf with special folders inside gives those their own rules first.
        if (deeper && n.isDir) { inner(false); return }
        personal(n, rel.size - 1)
    }

    private fun personal(n: Node, depth: Int) {
        if (!n.isDir) {
            if (n.size < 1_000_000) { rest(Category.of(n.mainKind), n.size); return }
            val k = Kind.of(n.name); val label = installers[n.path]?.let { labels[it] }
            items.add(item(n, n.name, if (isBackup(n)) Category.Backups else Category.of(k), Verdict.Yours, Inventory.describe(k, ending(n.name)), Inventory.LOSE).copy(note = label?.let { "$it is already installed" }))
            return
        }
        if ((depth == 0 && n.name in shelves) || (n.size > 8_000_000_000 && depth < 3)) { for (c in n.children) personal(c, depth + 1); return }
        if (n.size < 5_000_000) { rest(Category.of(n.mainKind), n.size); return }
        items.add(item(n, n.name, if (isBackup(n)) Category.Backups else Category.of(n.mainKind), Verdict.Yours, "A folder with ${count(n.files, "file")}, ${n.mainKind?.let { "mostly ${plural(it)}" } ?: "of mixed kinds"}.", Inventory.LOSE))
    }
    private fun isBackup(n: Node): Boolean { var m: Node? = n; while (m?.parent != null) { if ("backup" in m.name.lowercase()) return true; m = m.parent }; return false }
    private fun plural(k: Kind) = when (k) { Kind.Video -> "videos"; Kind.Image -> "images"; Kind.Audio -> "audio"; Kind.Document -> "documents"; Kind.Archive -> "zips and installers"; Kind.Code -> "code"; Kind.Model -> "AI models"; Kind.Other -> "other files" }

    fun apps(list: List<AppInfo>) {
        for (a in list) {
            if (a.inner < 20_000_000) rest(Category.AppData, a.inner) else items.add(Item(a.path + "/cache", "${a.label} temporary files", Category.AppData, a.inner, a.inner, verdict = Verdict.Safe, what = "Files ${a.label} keeps so it does not have to download or make them again.",
                effect = "${a.label} makes them again when it needs them. You stay signed in, and nothing you saved is touched.", how = "Android lets only you clear this. Open its page and tap Clear cache, not Clear data.", opened = a.opened, parent = a.path))
            if (a.total < 1_000_000) { rest(Category.Apps, a.total - a.cache); continue }
            val own = a.data - a.cache; val split = own >= 5_000_000
            items.add(Item(a.path, a.label, Category.Apps, a.total, a.code, verdict = if (a.own) Verdict.Yours else Verdict.Keep,
                what = if (a.own) "An app you added." else if (a.role == "self") "The app you are using now." else "Part of the phone's own software.",
                effect = if (a.own) Knowledge.loss(a) ?: "The app goes, with everything saved only inside it. You can install it again, but not get that back." else if (a.role == "self") "Your list of removed things stays on the phone." else "The phone could misbehave.",
                how = if (a.own) Knowledge.inside[a.id] else if (a.role == "admin") "It looks after this phone, so it can only be removed in the phone's settings." else if (a.role == "self") "Hold its icon on the home screen to uninstall it." else "To switch the app off, open its page in the phone's settings.", opened = a.opened))
            if (!split) { rest(Category.AppData, own); continue }
            items.add(Item(a.path + "/data", "${a.label} data", Category.AppData, a.data, own, verdict = if (a.own) Verdict.Yours else Verdict.Keep,
                what = "Accounts, settings, downloads and everything else ${a.label} saved." + if (a.cache >= 1_000_000) " ${a.cache.sizeText} of it is temporary files." else "",
                effect = Knowledge.loss(a) ?: "${a.label} starts as if new. It signs you out, and anything saved only inside it is lost for good.",
                how = Knowledge.inside[a.id] ?: "Android lets only you clear this. Open its page, tap Storage, then Clear data.", opened = a.opened, parent = a.path))
        }
        val caches = list.sumOf { it.outer }
        if (caches < 1_000_000) rest(Category.AppData, caches) else items.add(Item(CACHES, "Temporary files in shared storage", Category.AppData, caches, caches, verdict = Verdict.Safe, what = "Files your apps keep so they do not have to download them again.",
            effect = "Apps make them again when they need them. You stay signed in, and nothing you saved is touched.", how = "Android clears these for all apps together, after asking you."))
    }
}

data class Note(val what: String, val effect: String, val advice: String)
