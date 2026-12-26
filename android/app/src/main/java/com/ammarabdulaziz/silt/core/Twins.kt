package com.ammarabdulaziz.silt.core

import java.io.IOException
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.util.concurrent.Callable
import java.util.concurrent.Executors

/** Files or folders with exactly the same contents. */
class TwinGroup(val paths: List<String>, val bytes: Long, val isFolder: Boolean, val kind: Kind, val changed: Map<String, Long>) {
    /** The copy Silt suggests keeping comes first. */
    val keep get() = paths[0]
    val id get() = paths[0]
    val extra get() = bytes * (paths.size - 1)
}

object Twins {
    /** SHA-256 of a file, or of its first and last 64 KB. Null when it can't be read or changes meanwhile. */
    fun digest(path: String, edges: Boolean): String? = try {
        RandomAccessFile(path, "r").use { r ->
            val m = MessageDigest.getInstance("SHA-256"); val size = r.length(); val buf = ByteArray(if (edges) 65536 else 1 shl 20)
            if (edges && size > 2 * buf.size) { r.readFully(buf); m.update(buf); r.seek(size - buf.size); r.readFully(buf); m.update(buf) }
            else { var seen = 0L; while (true) { val n = r.read(buf); if (n <= 0) break; m.update(buf, 0, n); seen += n }; if (seen != size) return null }
            m.digest().joinToString("") { "%02x".format(it) }
        }
    } catch (_: IOException) { null }

    /** One digest for the names and contents of everything in a folder, as it is on the phone now. */
    fun folderDigest(disk: Disk, folder: String): String? {
        val m = MessageDigest.getInstance("SHA-256"); var any = false
        fun go(dir: String, rel: String): Boolean {
            for (n in (disk.list(dir) ?: return false).sorted()) {
                val s = disk.stat("$dir/$n") ?: return false; val r = "$rel/$n"
                if (s.isDir) { if (!go("$dir/$n", r)) return false } else { val d = digest("$dir/$n", false) ?: return false; m.update("$r\u0000$d\u0000".toByteArray()); any = true }
            }
            return true
        }
        return if (go(folder, "") && any) m.digest().joinToString("") { "%02x".format(it) } else null
    }

    private fun <T> parallel(l: List<T>, width: Int, f: (T) -> String?): List<String?> {
        val pool = Executors.newFixedThreadPool(width)
        try { return pool.invokeAll(l.map { Callable { if (Thread.interrupted()) null else f(it) } }).map { it.get() } } finally { pool.shutdownNow() }
    }

    fun find(disk: Disk, root: Node, smallest: Long = 250_000): List<TwinGroup> {
        val folders = HashMap<Long, ArrayList<Node>>(); val files = HashMap<Long, ArrayList<Node>>()
        fun gather(n: Node, rel: String) {
            for (c in n.children) {
                val r = if (rel.isEmpty()) c.name else "$rel/${c.name}"
                if (c.isDir) {
                    if (!Inventory.isPersonal(r) && r != "Android") continue
                    if (c.size >= 2_000_000 && c.files > 1) folders.getOrPut(c.signature) { ArrayList() }.add(c)
                    gather(c, r)
                } else if (c.length >= smallest && Inventory.isPersonal(r)) files.getOrPut(c.length) { ArrayList() }.add(c)
            }
        }
        gather(root, "")
        fun split(groups: List<List<Node>>, width: Int, read: (Node) -> String?): List<List<Node>> {
            val flat = groups.flatMapIndexed { i, g -> g.map { i to it } }; val keys = parallel(flat, width) { read(it.second) }
            return flat.zip(keys).filter { it.second != null }.groupBy({ it.first.first to it.second }, { it.first.second }).values.filter { it.size > 1 }
        }
        // Whole folders first: one line for a copied folder beats a thousand for its files. Only the topmost pair counts.
        val pairs = folders.values.filter { it.size > 1 }; val paired = pairs.flatten().toHashSet()
        fun under(n: Node, set: Set<Node>): Boolean { var p = n.parent; while (p != null) { if (p in set) return true; p = p.parent }; return false }
        val same = split(pairs.map { g -> g.filter { !under(it, paired) } }.filter { it.size > 1 }, 2) { folderDigest(disk, it.path) }
        val covered = same.flatten().toHashSet()
        val loose = files.values.filter { it.size > 1 }.map { g -> g.filter { !under(it, covered) } }.filter { it.size > 1 }
        val full = split(split(loose, 6) { digest(it.path, true) }, 3) { digest(it.path, false) }
        return (same.map { group(it, true) } + full.map { group(it, false) }).sortedByDescending { it.extra }
    }

    private fun group(g: List<Node>, folder: Boolean): TwinGroup {
        val l = g.map { it to it.path }.sortedWith(compareBy({ clutter(it.second) }, { it.first.changed }, { it.second }))
        return TwinGroup(l.map { it.second }, g[0].size, folder, g[0].mainKind ?: Kind.Other, l.associate { it.second to it.first.changed })
    }
    private val copy = Regex("(\\(\\d+\\)|\\bcopy( \\d+)?|[ _-]\\d)$")
    /** Higher means more likely to be the stray copy. */
    fun clutter(path: String): Int {
        val name = path.substringAfterLast('/').substringBeforeLast('.').lowercase(); var s = path.count { it == '/' }
        if ("/Download/" in path) s += 40
        if ("/Android/media/" in path) s += 50
        if (copy.containsMatchIn(name)) s += 60
        if ("backup" in path.lowercase() || "archive" in path.lowercase()) s += 15
        return s
    }

    /** The extra copies in a group, which can go only while the kept one survives. */
    fun extras(g: TwinGroup, inv: Inventory, guard: Guard, keep: String = g.keep): List<Item> = g.paths.filter { it != keep }.mapNotNull { p ->
        if (guard.check(p) != null) return@mapNotNull null
        val n = inv.node(p) ?: return@mapNotNull null
        (inv.listed(p) ?: Item(p, p.substringAfterLast('/'), Category.of(g.kind), n.size, n.size, verdict = Verdict.Yours, what = "", effect = "")).copy(what = "An exact copy of ${inv.short(keep)}.",
            effect = "You still have the other copy. Silt compares them again before this one goes.", isFolder = g.isFolder, changed = g.changed[p], twinOf = keep, known = true)
    }
}
