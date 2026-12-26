package com.ammarabdulaziz.silt

import com.ammarabdulaziz.silt.core.*
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.io.File
import java.io.RandomAccessFile
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path

/** The same calls on this computer's own disk. Sizes are lengths, so tests can use empty files of any size. */
object HereDisk : Disk {
    override fun stat(path: String): Stat? = runCatching {
        val a = Files.readAttributes(Path.of(path), "unix:ino,size,lastModifiedTime,isDirectory,isRegularFile", NOFOLLOW_LINKS); val dir = a["isDirectory"] as Boolean; val n = a["size"] as Long
        Stat(a["ino"] as Long, if (dir) 0 else n, n, (a["lastModifiedTime"] as java.nio.file.attribute.FileTime).to(java.util.concurrent.TimeUnit.SECONDS), dir, a["isRegularFile"] as Boolean)
    }.getOrNull()
    override fun list(path: String) = File(path).list()?.toList()
    override fun rename(from: String, to: String) = File(from).renameTo(File(to))
    override fun delete(path: String) = File(path).delete()
    override fun makeFolders(path: String) = File(path).let { it.isDirectory || it.mkdirs() }
}

class CoreTest {
    private lateinit var home: String
    private val chat = "Android/media/com.whatsapp/WhatsApp"
    @Before fun start() { home = Files.createTempDirectory("silt").toRealPath().toString() }
    @After fun stop() { File(home).deleteRecursively() }

    private fun put(rel: String, mb: Double, fill: Byte = 0, daysOld: Int = 0) {
        val f = File("$home/$rel"); f.parentFile!!.mkdirs()
        RandomAccessFile(f, "rw").use { it.setLength((mb * 1_000_000).toLong()); if (fill > 0) { it.seek(it.length() / 2); it.write(ByteArray(200) { fill }) } }
        f.setLastModified(System.currentTimeMillis() - daysOld * 86_400_000L)
    }
    private fun app(id: String, label: String = id, system: Boolean = false, code: Long = 50_000_000, data: Long = 30_000_000, cache: Long = 10_000_000, opened: Long? = null, minutes: Int = 0, role: String = "", opens: Boolean = true, outer: Long = 0) = AppInfo(id, label, system, code, data, cache, 1, opened, minutes, role, opens, outer)
    private val apps = listOf(app("com.example.one", "One"), app("com.whatsapp", "WhatsApp"), app("com.sec.thing", "Samsung Thing", system = true), app("com.ammarabdulaziz.silt", "Silt", role = "self"))
    private fun look(l: List<AppInfo> = apps): Inventory { val root = Walker(HereDisk, home).walk(); return Inventory.make(home, root, l, 1, 10_000_000_000, 64_000_000_000, emptyMap()) }
    private fun Inventory.at(rel: String) = listed("$home/$rel")
    private fun Inventory.pick(rel: String, chosen: List<String> = emptyList()) = item("$home/$rel", guard(chosen))
    private fun there(rel: String) = File("$home/$rel").exists()

    @Test fun countsEverythingOnce() {
        put("DCIM/Camera/20230101_101010.mp4", 300.0); put("DCIM/.thumbnails/a", 9.0); put("Download/film.mp4", 150.0); put("Download/x.txt", 0.01); put("$chat/Media/WhatsApp Video/v.mp4", 40.0); put("$chat/Databases/msgstore.db.crypt15", 20.0)
        put("Mine/a.pdf", 8.0); put("note.txt", 0.2); put(".hidden/a", 6.0); put("Android/media/com.gone.app/x", 7.0); put("DCIM/Trip/a.jpg", 12.0)
        val inv = look()
        assertEquals(inv.used, Category.entries.sumOf { inv.bytes(it) })
        assertEquals("App not found", inv.at("Android/media/com.gone.app")!!.note)
        assertTrue(inv.items.all { it.ownBytes >= 0 }); assertTrue(inv.small.values.all { it >= 0 })
    }

    @Test fun keepsWhatMustStay() {
        put("$chat/Databases/msgstore.db.crypt15", 100.0); put("$chat/Databases/msgstore-2026-01-02.1.db.crypt15", 100.0, daysOld = 3); put("$chat/Media/WhatsApp Images/Sent/a.jpg", 30.0); put("DCIM/Camera/a.jpg", 5.0); put("Download/a.zip", 5.0); put("Android/.Trash/x", 5.0); put(".Silt/trash/u/x", 5.0)
        val inv = look(); val g = inv.guard(emptyList())
        assertEquals(Verdict.Keep, inv.at(chat)!!.verdict); assertEquals(Verdict.Keep, inv.at("$chat/Databases")!!.verdict)
        assertTrue(inv.at("$chat/Databases/msgstore-2026-01-02.1.db.crypt15")!!.canGo)
        assertNull(inv.pick("$chat/Databases/msgstore.db.crypt15"))
        assertTrue(inv.at("$chat/Media/WhatsApp Images")!!.canGo)
        for (p in listOf("Android", "Android/media", "Android/media/com.whatsapp", "Android/data", "Android/data/com.x", "Android/obb/com.x", ".Silt", ".Silt/trash/u/x", "Android/.Trash/x", "DCIM", "Download", "DCIM/Camera", chat, "$chat/Databases", "Download/../DCIM/Camera/a.jpg", "Download//a.zip", "Download/")) assertNotNull(p, g.check("$home/$p"))
        for (p in listOf(home, "/data/app", "/", "", "apps/com.sec.thing", "apps/com.ammarabdulaziz.silt", "apps/com.example.one/data", "apps/com.unknown.app", "apps/x;reboot", "apps")) assertNotNull(p, g.check(p))
        assertNull(g.check("apps/com.example.one")); assertNull(g.check(CACHES)); assertNull(g.check("$home/Download/a.zip"))
        assertFalse(inv.at("DCIM/Camera")!!.canGo)
        assertFalse(inv.listed("apps/com.example.one/data")!!.canGo)
    }

    @Test fun keepsTheOnlyBackupWhenAllAreDated() {
        put("$chat/Databases/msgstore-2026-01-02.1.db.crypt15", 100.0, daysOld = 3); put("$chat/Databases/msgstore-2026-01-03.1.db.crypt15", 100.0, daysOld = 2); put("$chat/Databases/msgstore-2026-01-04.1.db.crypt15", 3.0, daysOld = 1)
        val inv = look()
        assertTrue(inv.at("$chat/Databases/msgstore-2026-01-02.1.db.crypt15")!!.canGo)
        assertEquals("a cut-off newer copy does not count", Verdict.Keep, inv.at("$chat/Databases/msgstore-2026-01-03.1.db.crypt15")!!.verdict)
    }

    @Test fun offersOnlyCachesThatCanGo() {
        val inv = look(listOf(app("a.big", "Big", data = 200_000_000, cache = 150_000_000, outer = 30_000_000), app("a.small", "Small", data = 30_000_000, cache = 5_000_000)))
        assertEquals(30_000_000, inv.listed(CACHES)!!.bytes); assertTrue(inv.listed(CACHES)!!.canGo)
        val c = inv.listed("apps/a.big/cache")!!; assertEquals(120_000_000, c.bytes); assertFalse(c.canGo); assertNotNull(inv.guard(emptyList()).check(c.path)); assertNull(inv.listed("apps/a.small/cache"))
        assertEquals(inv.used, Category.entries.sumOf { inv.bytes(it) })
        val s = suggest(inv, inv.guard(emptyList()), emptyList(), emptyList()); assertTrue(s.first { it.id == "caches" }.byHand); assertTrue(s.none { !it.byHand && c in it.items })
    }

    @Test fun findsWhatToDecide() {
        put("Download/film.mp4", 150.0); put("$chat/Media/WhatsApp Video/big.mp4", 120.0); put("Android/.Trash/old.mp4", 130.0)
        repeat(30) { put("DCIM/Camera/2023010${it % 9 + 1}_1010$it.jpg", 4.0) }; repeat(25) { put("Download/f$it.pdf", 5.0) }; repeat(22) { put("$chat/Media/WhatsApp Images/i$it.jpg", 6.0) }
        val inv = look(); val g = inv.guard(emptyList())
        val big = BigFile.find(inv, g).associate { it.name to it.standing }
        assertEquals(mapOf("film.mp4" to BigFile.Standing.Alone, "big.mp4" to BigFile.Standing.Alone, "old.mp4" to BigFile.Standing.Kept), big)
        val sets = FileSet.find(inv, g).associateBy { it.path.removePrefix("$home/") }
        assertEquals(setOf("DCIM/Camera", "Download", "$chat/Media/WhatsApp Images"), sets.keys)
        assertTrue(sets["Download"]!!.loose); assertNull(sets["DCIM/Camera"]!!.item); assertNotNull(sets["$chat/Media/WhatsApp Images"]!!.item)
        assertEquals("30 JPG", sets["DCIM/Camera"]!!.makeup); assertEquals(2023, yearOf(sets["DCIM/Camera"]!!.files[0].date))
        val now = nowSeconds(); fun group(a: AppInfo) = AppUse.group(a, now)
        assertEquals(AppUse.Group.Never, group(app("a.b"))); assertEquals(AppUse.Group.Used, group(app("a.b", opened = now - DAY))); assertEquals(AppUse.Group.Tried, group(app("a.b", opened = now - 90 * DAY, minutes = 2)))
        assertEquals(AppUse.Group.Quiet, group(app("a.b", opened = now - 90 * DAY, minutes = 200))); assertEquals(AppUse.Group.Background, group(app("a.b", role = "working")))
        val kept = Decisions().keep("$home/Download/film.mp4", 150_000_000)
        assertTrue(Decisions.read(kept.json()).settled("$home/Download/film.mp4", 160_000_000)); assertFalse(kept.settled("$home/Download/film.mp4", 190_000_000))
        assertEquals("still listed as kept", BigFile.Standing.Alone, BigFile.find(inv, inv.guard(kept.paths)).first { it.name == "film.mp4" }.standing)
        assertEquals(Refusal.Chosen, inv.guard(kept.paths).check("$home/Download/film.mp4"))
    }

    @Test fun findsCopies() {
        put("Pictures/a.jpg", 3.0, 1); put("Download/a (1).jpg", 3.0, 1); put("Download/other.jpg", 3.0, 2)
        for (d in listOf("Documents/Trip", "Download/Trip")) { put("$d/1.pdf", 2.0, 3); put("$d/2.pdf", 2.0, 4) }
        put("Download/Trap/1.pdf", 2.0, 3); put("Download/Trap/2.pdf", 2.0, 9)
        val inv = look(); val t = Twins.find(HereDisk, inv.root).map { it.isFolder to it.paths.map { p -> p.removePrefix("$home/") } }.toSet()
        assertTrue(t.toString(), t.contains(true to listOf("Documents/Trip", "Download/Trip"))); assertTrue(t.toString(), t.contains(false to listOf("Pictures/a.jpg", "Download/a (1).jpg")))
        assertTrue(t.none { "Download/other.jpg" in it.second }); assertTrue(t.none { it.first && "Download/Trap" in it.second })
    }

    @Test fun removesAndPutsBack() {
        val odd = "Download/it's a \u0639\u064a\u062f & \$HOME; film (1).mp4"
        put(odd, 3.0); put("Download/changed.pdf", 2.0); put("Download/Folder/a.pdf", 6.0); put("Download/plain.pdf", 2.0)
        val inv = look(); val g = inv.guard(emptyList()); val trash = Trash(HereDisk, home)
        put("Download/changed.pdf", 2.1)
        val (moved, stay) = trash.remove(listOf(inv.pick(odd)!!, inv.pick("Download/changed.pdf")!!, inv.pick("Download/Folder")!!), inv, g)
        assertEquals(2, moved.size); assertEquals(listOf(Refusal.Changed), stay.map { it.second }); assertFalse(there(odd)); assertFalse(there("Download/Folder")); assertTrue(there("Download/changed.pdf"))
        assertEquals(moved.toSet(), Trash(HereDisk, home).present().toSet())
        put("Download/Folder", 0.001)
        assertEquals("never overwrites", 1, trash.putBack(moved).size); assertTrue(there(odd)); assertEquals(1000, File("$home/Download/Folder").length()); assertEquals(1, trash.present().size)
        // A list that lies can't make Silt delete anything else.
        val lie = Removal("x", "", "$home/Download/plain.pdf", 0, 0, HereDisk.stat("$home/Download/plain.pdf")!!.inode)
        for (p in listOf("$home/Download/plain.pdf", "$home/.Silt/trash", "$home/.Silt/trash/../../Download", "$home/.Silt/trash/a/../..", "$home/.Silt/trash/a")) assertEquals(p, 1, trash.deleteForGood(listOf(lie.copy(trashed = p))).size)
        assertTrue(there("Download/plain.pdf"))
        assertEquals(0, trash.deleteForGood(trash.present()).size); assertEquals(0, trash.present().size); assertEquals(0, File("$home/.Silt/trash").list()!!.size)
        // Things the Mac moved here can be seen and deleted, not put back.
        put(".Silt/trash/mac/film.mp4", 4.0); val mac = trash.present().single(); assertTrue(mac.fromMac); assertEquals(4_000_000, mac.bytes); assertEquals(1, trash.putBack(listOf(mac)).size); assertEquals(0, trash.deleteForGood(listOf(mac)).size)
    }

    @Test fun refusesWhatMayNotGo() {
        put("$chat/Databases/msgstore.db.crypt15", 50.0); put("DCIM/Camera/a.jpg", 5.0); put("Download/a.pdf", 5.0)
        val inv = look(); val trash = Trash(HereDisk, home)
        val all = inv.items + inv.at(chat)!!.copy(verdict = Verdict.Yours)
        val (moved, stay) = trash.remove(all.filter { it.path != "$home/Download/a.pdf" }, inv, inv.guard(emptyList()))
        assertEquals(0, moved.size); assertEquals(all.size - 1, stay.size); assertTrue(there("DCIM/Camera/a.jpg")); assertTrue(there("$chat/Databases/msgstore.db.crypt15"))
        assertEquals(listOf(Refusal.Chosen), trash.remove(listOf(inv.at("Download/a.pdf")!!), inv, inv.guard(listOf("$home/Download/a.pdf"))).second.map { it.second })
    }

    @Test fun keepsTheLastCopy() {
        put("Pictures/a.jpg", 3.0, 1); put("Download/a.jpg", 3.0, 1)
        for (d in listOf("Documents/Trip", "Download/Trip")) { put("$d/1.pdf", 2.0, 3); put("$d/2.pdf", 2.0, 4) }
        val inv = look(); val g = inv.guard(emptyList()); val trash = Trash(HereDisk, home); val extras = Twins.find(HereDisk, inv.root).flatMap { Twins.extras(it, inv, g) }
        assertEquals(2, extras.size)
        put("Documents/Trip/2.pdf", 2.0, 8); File("$home/Pictures/a.jpg").delete()
        assertEquals(listOf(Refusal.LastCopy, Refusal.LastCopy), trash.remove(extras, inv, g).second.map { it.second })
        put("Documents/Trip/2.pdf", 2.0, 4)
        assertEquals(1, trash.remove(extras, inv, g).first.size); assertTrue(there("Documents/Trip/1.pdf")); assertFalse(there("Download/Trip")); assertTrue(there("Download/a.jpg"))
        // Both copies on one list: neither goes.
        put("Pictures/b.jpg", 3.0, 7); put("Download/b.jpg", 3.0, 7); val again = look(); val b = Twins.find(HereDisk, again.root).flatMap { Twins.extras(it, again, g) }
        assertEquals(Refusal.LastCopy, trash.remove(b + again.pick("Pictures/b.jpg")!!, again, g).second.first().second); assertTrue(there("Download/b.jpg"))
    }

    @Test fun followsMovesInTheTree() {
        put("Download/New/a.pdf", 6.0); put("Download/b.pdf", 3.0); put("DCIM/Trip/a.jpg", 9.0)
        val inv = look(); val trash = Trash(HereDisk, home); val w = Walker(HereDisk, home); val before = inv.root.size
        val moved = trash.remove(listOf(inv.pick("Download/New")!!), inv, inv.guard(emptyList())).first
        val other = inv.root.copy(); other.total(); w.refresh(other, "$home/Download/New"); other.total(); assertNotNull(inv.root.find("Download/New")); assertNull(other.find("Download/New"))
        w.refresh(inv.root, "$home/Download/New"); w.refresh(inv.root, "$home/.Silt"); inv.root.total()
        assertEquals("the trash still takes the space", look().root.size, inv.root.size); assertNull(inv.root.find("Download/New"))
        trash.putBack(moved); w.refresh(inv.root, "$home/Download/New"); w.refresh(inv.root, "$home/.Silt"); inv.root.total()
        assertEquals(6_000_000, inv.root.find("Download/New/a.pdf")!!.size); assertTrue(inv.root.size - before < 5000)
    }

    @Test fun checksWhatTheAISays() = runBlocking {
        put("Download/film.mp4", 150.0); put("$chat/Databases/msgstore.db.crypt15", 50.0); put("Download/F/a.pdf", 3.0); put("Download/F/b.pdf", 3.0)
        val inv = look(); val g = inv.guard(emptyList()); val a = Advisor(inv, g, emptyList()); val lines = a.digest().lines()
        fun id(s: String) = lines.first { s in it }.substringBefore(" |")
        var asked = ""
        val plan = a.plan { _, p, _ -> asked = p; JSONObject().put("summary", "s").put("steps", JSONArray(listOf(listOf(id("film.mp4"), id("WhatsApp chat backup"), "i999", "junk", id("Samsung Thing"), id("One data")), listOf(id("film.mp4"))).map { JSONObject().put("title", "t").put("why", "w").put("items", JSONArray(it)) })) }
        assertEquals(listOf(listOf("$home/Download/film.mp4")), plan.second.map { s -> s.items.map { it.path } }); assertTrue("film.mp4" in asked)
        var round = 0
        val r = a.chat({ _, p, _ -> round++; JSONObject().put("answer", "ok").put("items", JSONArray()).put("paths", JSONArray(listOf("Phone/Download/F/a.pdf", "Download/../x", "Phone/$chat/Databases", "/etc/hosts"))).put("look", JSONArray(if (round == 1) listOf("Phone/Download/F") else emptyList<String>())).also { if (round == 2) assertTrue("b.pdf" in p) } }, "q", emptyList())
        assertEquals(2, round); assertEquals(listOf("$home/Download/F/a.pdf"), r.items.filter { it.canGo }.map { it.path }); assertTrue(r.items.none { ".." in it.path || !it.path.startsWith(home) })
    }
}
