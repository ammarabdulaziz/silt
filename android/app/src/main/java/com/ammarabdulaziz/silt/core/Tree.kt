package com.ammarabdulaziz.silt.core

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

data class Stat(val inode: Long, val size: Long, val length: Long, val changed: Long, val isDir: Boolean, val isFile: Boolean)

/** The few things Silt does to storage. Nothing here copies, follows links or overwrites. */
interface Disk {
    /** Null when nothing is there. Links count as what they are, not what they point at. */
    fun stat(path: String): Stat?
    /** Null when the folder can't be read. */
    fun list(path: String): List<String>?
    fun rename(from: String, to: String): Boolean
    fun delete(path: String): Boolean
    fun makeFolders(path: String): Boolean
}

/** One folder or file. Every file is here, so nothing has to be read twice. */
class Node(val name: String, val isDir: Boolean, var parent: Node?, val inode: Long, val own: Long, val length: Long, private val at: Long) {
    var children: ArrayList<Node> = NONE
    /** Space used, with everything inside. */
    var size = own; private set
    var changed = at; private set
    var files = if (isDir) 0 else 1; private set
    var kinds: LongArray? = null; private set
    /** Files below [BIG] by [Sort], counted all levels down. */
    var setCount: IntArray? = null; private set
    var setBytes: LongArray? = null; private set
    /** The same for two folders with the same names and lengths inside. */
    var signature = 0L; private set

    /** Path below the shared storage. Empty for the top. */
    val rel: String get() { val p = parent ?: return ""; val up = p.rel; return if (up.isEmpty()) name else "$up/$name" }
    val top: Node get() { var n = this; while (true) n = n.parent ?: return n }
    val path: String get() { val r = rel; return if (r.isEmpty()) top.name else top.name + "/" + r }

    val mainKind: Kind? get() {
        if (!isDir) return Kind.of(name)
        val k = kinds ?: return null; val best = k.indices.maxBy { k[it] }
        return if (size > 0 && k[best] * 2 >= size) Kind.entries[best] else null
    }
    fun find(rel: String): Node? {
        if (rel.isEmpty()) return this
        var n = this
        for (c in rel.split("/")) n = n.children.firstOrNull { it.name == c } ?: return null
        return n
    }
    fun eachFile(deep: Boolean = true, f: (Node) -> Unit) { for (c in children) if (!c.isDir) f(c) else if (deep) c.eachFile(true, f) }

    /** The same tree again, so one can change while the pages still read the other. */
    fun copy(up: Node? = null): Node { val n = Node(name, isDir, up, inode, own, length, at); if (children.isNotEmpty()) n.children = children.mapTo(ArrayList(children.size)) { it.copy(n) }; return n }

    /** Adds everything up again. Called once after a walk or a change. */
    fun total() {
        if (!isDir) { signature = mix(name, length); return }
        val k = LongArray(Kind.entries.size); val sc = IntArray(Sort.entries.size); val sb = LongArray(Sort.entries.size)
        size = 0; files = 0; signature = 0; changed = if (children.isEmpty()) at else 0
        for (c in children) {
            c.total(); size += c.size; files += c.files; changed = maxOf(changed, c.changed); signature += if (c.isDir) mix(c.name, c.signature xor -0x61c8864680b583ebL) else c.signature
            if (c.isDir) { for (i in k.indices) k[i] += c.kinds!![i]; for (i in sc.indices) { sc[i] += c.setCount!![i]; sb[i] += c.setBytes!![i] } }
            else { val kind = Kind.of(c.name); k[kind.ordinal] += c.size; Sort.of(kind)?.let { if (c.size < BIG) { sc[it.ordinal]++; sb[it.ordinal] += c.size } } }
        }
        kinds = k; setCount = sc; setBytes = sb
        children.sortByDescending { it.size }
    }

    companion object {
        private val NONE = ArrayList<Node>(0)
        /** From this size a file is worth a decision of its own. */
        const val BIG = 100_000_000L
        private fun mix(name: String, v: Long): Long {
            var h = -0x340d631b7bdddcdbL
            for (c in name) h = (h xor c.code.toLong()) * 0x100000001b3L
            h = h xor v * -0xae502812aa7333L
            h = h xor (h ushr 33); h *= -0x3b314601e57a13adL; return h xor (h ushr 29)
        }
    }
}

/** Measures the shared storage with several threads. */
class Walker(private val disk: Disk, private val home: String) {
    val files = AtomicInteger(); val bytes = AtomicLong()
    val blocked: MutableList<String> = java.util.Collections.synchronizedList(ArrayList())
    @Volatile private var stopped = false
    fun stop() { stopped = true }

    fun walk(): Node {
        val s = disk.stat(home)
        val root = Node(home, true, null, s?.inode ?: 0, 0, 0, 0)
        fill(root, ""); root.total(); return root
    }

    /** Reads one place again after something was moved, and puts what is there now into the tree. */
    fun refresh(root: Node, path: String) {
        val rel = path.removePrefix("$home/"); val name = rel.substringAfterLast('/'); var up = root
        for (c in rel.split("/").dropLast(1)) {
            up = up.children.firstOrNull { it.isDir && it.name == c } ?: run {
                val s = disk.stat(up.path + "/" + c)?.takeIf { it.isDir } ?: return
                Node(c, true, up, s.inode, 0, 0, s.changed).also { n -> attach(up, n) }
            }
        }
        up.children.removeAll { it.name == name }
        val s = disk.stat(path)
        if (s != null && (s.isDir || s.isFile)) { val n = Node(name, s.isDir, up, s.inode, if (s.isDir) 0 else s.size, s.length, s.changed); attach(up, n); if (s.isDir) fill(n, rel) }
    }
    private fun attach(up: Node, n: Node) { up.children = ArrayList(up.children.filter { it.name != n.name } + n) }

    private fun fill(start: Node, rel: String) {
        val pool = Executors.newFixedThreadPool(8); val open = AtomicInteger(1); val done = CountDownLatch(1); var failed: Throwable? = null
        fun job(node: Node, rel: String): Runnable = Runnable {
            try {
                if (!stopped) {
                    val dir = if (rel.isEmpty()) home else "$home/$rel"; val names = disk.list(dir)
                    if (names == null) blocked.add(rel) else {
                        val got = ArrayList<Node>(names.size); val down = ArrayList<Pair<Node, String>>()
                        for (n in names) {
                            val r = if (rel.isEmpty()) n else "$rel/$n"
                            val s = disk.stat("$home/$r") ?: continue
                            if (!s.isDir && !s.isFile) continue
                            val c = Node(n, s.isDir, node, s.inode, if (s.isDir) 0 else s.size, s.length, s.changed)
                            got.add(c)
                            // Android counts these with the app that owns them, and hides them from other apps.
                            if (s.isDir) { if (r != "Android/data" && r != "Android/obb") down.add(c to r) } else { files.incrementAndGet(); bytes.addAndGet(s.size) }
                        }
                        node.children = got; open.addAndGet(down.size)
                        for ((c, r) in down) pool.execute(job(c, r))
                    }
                }
            } catch (t: Throwable) { failed = t } finally { if (open.decrementAndGet() == 0) done.countDown() }
        }
        pool.execute(job(start, rel)); done.await(); pool.shutdown()
        failed?.let { throw it }
        if (stopped) throw java.util.concurrent.CancellationException()
    }
}
