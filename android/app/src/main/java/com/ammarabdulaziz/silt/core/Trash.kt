package com.ammarabdulaziz.silt.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Something in Silt's trash, and where it came from. */
data class Removal(val title: String, val original: String, val trashed: String, val bytes: Long, val date: Long, val inode: Long) {
    /** Silt on the Mac wrote down where this came from, so only it can put it back. */
    val fromMac get() = original.isEmpty()
}

/**
 * Moves files to a hidden folder on the same storage, puts them back, and deletes them for good.
 * The list is kept beside the files, so it is still there if Silt is installed again.
 */
class Trash(private val disk: Disk, private val home: String = HOME) {
    private val folder = "$home/.Silt/trash"; private val book = File("$home/.Silt/removed.json")

    @Synchronized fun load(): List<Removal> = runCatching {
        val a = JSONArray(book.readText())
        (0 until a.length()).map { a.getJSONObject(it) }.map { Removal(it.getString("title"), it.getString("original"), it.getString("trashed"), it.getLong("bytes"), it.getLong("date"), it.getLong("inode")) }
    }.getOrElse { if (book.exists()) book.renameTo(File(book.path + ".unreadable")); emptyList() }

    @Synchronized private fun save(l: List<Removal>): Boolean = runCatching {
        book.parentFile!!.mkdirs(); val next = File(book.path + ".new")
        next.outputStream().use { o -> o.write(JSONArray(l.map { JSONObject().put("title", it.title).put("original", it.original).put("trashed", it.trashed).put("bytes", it.bytes).put("date", it.date).put("inode", it.inode) }).toString().toByteArray()); o.fd.sync() }
        next.renameTo(book)
    }.getOrDefault(false)

    /** What is in the trash now, newest first, with things the Mac put there. */
    fun present(measure: (String) -> Long = { size(it) }): List<Removal> {
        val mine = load().filter { r -> disk.stat(r.trashed)?.inode == r.inode }; val known = mine.map { it.trashed }.toSet()
        val others = (disk.list(folder) ?: emptyList()).flatMap { d -> (disk.list("$folder/$d") ?: emptyList()).map { "$folder/$d/$it" } }.filter { it !in known }.mapNotNull { p ->
            val s = disk.stat(p) ?: return@mapNotNull null
            Removal(p.substringAfterLast('/'), "", p, measure(p), s.changed, s.inode)
        }
        return mine.sortedByDescending { it.date } + others
    }
    private fun size(p: String): Long { val s = disk.stat(p) ?: return 0; return if (s.isDir) (disk.list(p) ?: emptyList()).sumOf { size("$p/$it") } else s.size }

    /** Checks every item again, then moves it. Returns what stayed, and why. */
    fun remove(items: List<Item>, inv: Inventory, guard: Guard, step: (Int) -> Unit = {}): Pair<List<Removal>, List<Pair<Item, Refusal>>> {
        val stay = ArrayList<Pair<Item, Refusal>>(); val go = ArrayList<Pair<Item, Removal>>()
        val now = nowSeconds()
        for (i in items) {
            val n = inv.node(i.path)
            val why = when {
                i.verdict == Verdict.Keep -> Refusal.Phone
                !i.whole -> Refusal.Pick
                Act.of(i.path, home) != Act.Move -> Refusal.Outside
                else -> guard.check(i.path) ?: if (n == null) Refusal.Gone else i.twinOf?.let { k -> if (items.any { covers(it.path, k) } || !same(i, k)) Refusal.LastCopy else null } ?: now(i.path, n)
            }
            if (why != null) stay.add(i to why) else go.add(i to Removal(i.title, i.path, "$folder/${UUID.randomUUID()}/${i.path.substringAfterLast('/')}", i.bytes, now, n!!.inode))
        }
        if (go.isEmpty()) return emptyList<Removal>() to stay
        // The list is written before the first move, so nothing in the trash is ever forgotten.
        if (!save(go.map { it.second } + load())) return emptyList<Removal>() to stay + go.map { it.first to Refusal.Failed }
        val moved = ArrayList<Removal>()
        go.forEachIndexed { k, (i, r) -> val why = move(r.original, r.trashed, r.inode); if (why == null) moved.add(r) else stay.add(i to why); step(k + 1) }
        if (moved.size < go.size) { val lost = go.map { it.second }.toSet() - moved.toSet(); save(load().filter { it !in lost || disk.stat(it.trashed) != null }) }
        return moved to stay
    }

    private fun same(i: Item, keep: String): Boolean {
        val a = if (i.isFolder) Twins.folderDigest(disk, i.path) else Twins.digest(i.path, false)
        return a != null && a == if (i.isFolder) Twins.folderDigest(disk, keep) else Twins.digest(keep, false)
    }
    /** Whether something is still what the scan saw. */
    private fun now(path: String, n: Node): Refusal? {
        val s = disk.stat(path) ?: return Refusal.Gone
        return if (s.inode != n.inode || s.isDir != n.isDir || (!s.isDir && (s.length != n.length || s.changed != n.changed))) Refusal.Changed else null
    }

    /** One end of every move is Silt's own trash, and nothing leaves the shared storage. */
    private fun move(from: String, to: String, inode: Long): Refusal? {
        if (!from.startsWith("$home/") || !to.startsWith("$home/") || from.startsWith("$folder/") == to.startsWith("$folder/") || (from + "/" + to).split("/").any { it == ".." || it == "." }) return Refusal.Outside
        val s = disk.stat(from) ?: return Refusal.Gone
        if (s.inode != inode) return Refusal.Changed
        if (!disk.makeFolders(to.substringBeforeLast('/')) || disk.stat(to) != null) return Refusal.Failed
        if (!disk.rename(from, to) || disk.stat(to) == null || disk.stat(from) != null) return Refusal.Failed
        if (from.startsWith("$folder/")) disk.delete(from.substringBeforeLast('/'))
        return null
    }

    /** Returns what could not go back, and why. */
    fun putBack(list: List<Removal>): List<Pair<Removal, String>> {
        val bad = list.mapNotNull { r ->
            if (r.fromMac) return@mapNotNull r to "Put it back with Silt on your Mac, which knows where it came from."
            if (disk.stat(r.original) != null) return@mapNotNull r to "Something else is in its old place now."
            when (move(r.trashed, r.original, r.inode)) { null -> null; Refusal.Gone, Refusal.Changed -> r to "It is no longer in Silt's trash."; else -> r to "The phone would not move it back." }
        }
        forget(list - bad.map { it.first }.toSet()); return bad
    }

    /** The only permanent step for files, and only for things in Silt's own trash. */
    fun deleteForGood(list: List<Removal>, step: (Int) -> Unit = {}): List<Removal> {
        val bad = ArrayList<Removal>()
        list.forEachIndexed { k, r ->
            val rest = r.trashed.removePrefix("$folder/").split("/")
            val fine = r.trashed.startsWith("$folder/") && rest.size == 2 && rest.none { it == ".." || it == "." || it.isEmpty() }
            if (!fine || disk.stat(r.trashed)?.inode.let { it != null && it != r.inode } || !wipe(r.trashed)) bad.add(r) else disk.delete(r.trashed.substringBeforeLast('/'))
            step(k + 1)
        }
        forget(list - bad.toSet()); return bad
    }
    private fun wipe(p: String): Boolean { val s = disk.stat(p) ?: return true; if (s.isDir) disk.list(p)?.forEach { wipe("$p/$it") }; return disk.delete(p) }
    private fun forget(l: List<Removal>) { if (l.isNotEmpty()) { val out = l.map { it.trashed }.toSet(); save(load().filter { it.trashed !in out }) } }
}
