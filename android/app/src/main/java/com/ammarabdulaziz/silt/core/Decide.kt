package com.ammarabdulaziz.silt.core

import org.json.JSONObject

/** One file of 100 MB or more, and whether it can go by itself. */
class BigFile(val node: Node, val path: String, val standing: Standing, val item: Item?, val holder: Item?) {
    enum class Standing { Alone, Part, Kept }
    val bytes get() = node.size
    val name get() = node.name
    val changed get() = node.changed

    companion object {
        fun find(inv: Inventory, guard: Guard): List<BigFile> {
            val out = ArrayList<BigFile>()
            inv.root.eachFile { n ->
                if (n.size < Node.BIG) return@eachFile
                val path = n.path; val own = inv.listed(path); val holder = inv.holder(path); val owner = own ?: holder
                val mine = Inventory.isPersonal(n.rel)
                var standing = Standing.Part; var item: Item? = null
                if (owner?.verdict == Verdict.Keep || (owner == null && !mine)) standing = Standing.Kept
                else if (own != null || mine) {
                    item = inv.item(path, guard)?.takeIf { it.canGo }
                    if (item != null && own == null) item = item.copy(what = Inventory.describe(Kind.of(n.name), ending(n.name)) + (holder?.let { " It is in ${it.title}." } ?: ""), effect = Inventory.LOSE, category = if (holder?.category == Category.Chats) Category.Chats else Category.of(Kind.of(n.name)))
                    standing = if (item != null) Standing.Alone else if (guard.check(path) == Refusal.Chosen) Standing.Alone else Standing.Kept
                    // Something the user keeps still has its line, under "You keep these".
                    if (standing == Standing.Alone && item == null) item = Item(path, n.name, Category.of(Kind.of(n.name)), n.size, n.size, n.changed, Verdict.Yours, Inventory.describe(Kind.of(n.name), ending(n.name)), Inventory.LOSE)
                }
                out.add(BigFile(n, path, standing, item, if (own == null) holder else own.takeIf { it.verdict == Verdict.Keep }))
            }
            return out.sortedByDescending { it.bytes }
        }
    }
}

/** Files people sort through together. Photos and videos share a camera roll, so they count as one. */
enum class Sort {
    Media, Audio, Documents, Archives, Models;
    companion object {
        fun of(k: Kind): Sort? = when (k) { Kind.Image, Kind.Video -> Media; Kind.Audio -> Audio; Kind.Document -> Documents; Kind.Archive -> Archives; Kind.Model -> Models; Kind.Other, Kind.Code -> null }
    }
}

/** A folder where no file is large, but many alike add up. */
class FileSet(val node: Node, val path: String, val sort: Sort,
    /** Files lying directly in a shared folder such as Download, so the folder itself can't go. */
    val loose: Boolean,
    /** The whole folder as something to remove. Null when loose or kept. */
    val item: Item?, val holder: Item?) {
    val id = if (loose) "$path#$sort" else path
    val files: List<Node> = ArrayList<Node>().also { l -> node.eachFile(!loose) { if (it.size < Node.BIG && Sort.of(Kind.of(it.name)) == sort) l.add(it) } }.sortedByDescending { it.size }
    val count = files.size
    val bytes = files.sumOf { it.size }
    val otherBytes = if (loose) 0 else maxOf(0, node.size - bytes)
    val average get() = bytes / maxOf(1, count)
    val title: String get() = if (!loose) node.name else when (sort) {
        Sort.Media -> "Loose photos and videos in ${node.name}"; Sort.Audio -> "Loose audio in ${node.name}"; Sort.Documents -> "Loose documents in ${node.name}"
        Sort.Archives -> "Loose zips and installers in ${node.name}"; Sort.Models -> "Loose files in ${node.name}"
    }
    /** "212 JPG and 51 HEIC". */
    val makeup: String by lazy {
        val all = files.groupingBy { ending(it.name) }.eachCount().toList().sortedByDescending { it.second }
        val top = all.take(3).map { (e, n) -> "${n.text} ${e.uppercase()}" }; val rest = all.drop(3).sumOf { it.second }
        join(if (rest > 0) top + "${rest.text} other" else top)
    }

    companion object {
        const val MIN_BYTES = 100_000_000L; const val MIN_COUNT = 20
        fun find(inv: Inventory, guard: Guard): List<FileSet> {
            val out = ArrayList<FileSet>()
            fun walk(n: Node, path: String, outer: Item?) {
                val own = inv.listed(path); val holder = own ?: outer
                if (own?.verdict == Verdict.Safe) return
                val counts = n.setCount!!; val bytes = n.setBytes!!; val total = bytes.sum()
                val eligible = if (holder != null) holder.category != Category.AppData else n.parent == null || Inventory.isPersonal(n.rel)
                fun inner() { for (c in n.children) if (c.isDir) walk(c, "$path/${c.name}", holder) }
                if (!eligible || total < MIN_BYTES) { if (n.size >= MIN_BYTES) inner(); return }
                // Shelves that hold unrelated things are never one decision. Only what lies loose in them is.
                if (holder == null) {
                    for (s in Sort.entries) {
                        var c = counts[s.ordinal]; var b = bytes[s.ordinal]
                        for (d in n.children) if (d.isDir) { c -= d.setCount!![s.ordinal]; b -= d.setBytes!![s.ordinal] }
                        if (b >= MIN_BYTES && c >= MIN_COUNT) out.add(FileSet(n, path, s, true, null, null))
                    }
                    inner(); return
                }
                // Chat folders are kept as a whole but sorted through one by one.
                if (holder.verdict == Verdict.Keep) { inner(); return }
                val most = n.children.filter { it.isDir }.maxOfOrNull { it.setBytes!!.sum() } ?: 0
                val best = Sort.entries.maxBy { bytes[it.ordinal] }; val b = bytes[best.ordinal]
                if (most * 10 >= total * 8 || b * 10 < total * 6 || b < MIN_BYTES || counts[best.ordinal] < MIN_COUNT) { inner(); return }
                val item = if (own != null && !own.whole) null else (own ?: inv.item(path, guard)?.copy(what = "A folder with ${count(n.files, "file")} in ${holder.title}.", effect = Inventory.LOSE))
                out.add(FileSet(n, path, best, false, item, holder))
            }
            walk(inv.root, inv.home, null)
            return out.sortedByDescending { it.bytes }
        }
    }
}

/** Joins words the way people write them: one, two and three. */
fun join(l: List<String>) = if (l.size < 2) l.joinToString() else l.dropLast(1).joinToString(", ") + " and " + l.last()

/** The date a photo or file is from: the one in its name when there is one. */
val Node.date: Long get() = named(name) ?: changed

/** An installed app and how much it is used. */
class AppUse(val app: AppInfo, val item: Item, val since: Long?, val group: Group) {
    enum class Group { Never, Tried, Quiet, Background, Used }
    val evidence: String get() {
        when (app.role) { "admin" -> return "Looks after this phone."; "working" -> return "Works for you without being opened, for example as a keyboard or for notifications."; "self" -> return "The app you are using now." }
        if (!app.opens) return "Has no icon to open. Another app may use it."
        val from = since?.let { " since ${day(it)}" } ?: ""
        val o = app.opened ?: return "No record of you opening it$from."
        return "Last opened ${ago(o)}, used for ${time(app.minutes)} in all."
    }
    companion object {
        private fun time(m: Int) = if (m < 1) "less than a minute" else if (m < 90) count(m, "minute") else count((m + 30) / 60, "hour")
        fun find(inv: Inventory, now: Long = nowSeconds()): List<AppUse> = inv.apps.mapNotNull { a ->
            val i = inv.listed(a.path) ?: return@mapNotNull null
            AppUse(a, i, listOfNotNull(inv.since, a.added.takeIf { it > 0 }).maxOrNull(), group(a, now))
        }.sortedByDescending { it.item.bytes }
        fun group(a: AppInfo, now: Long): Group = when {
            a.role.isNotEmpty() || !a.opens -> Group.Background
            a.opened == null -> Group.Never
            now - a.opened < 30 * DAY -> Group.Used
            a.minutes <= 5 -> Group.Tried
            else -> Group.Quiet
        }
    }
}

/** What the user said to keep, so Silt never asks twice and never lets it onto the list with something bigger. */
class Decisions(val kept: Map<String, Long> = emptyMap()) {
    fun keep(id: String, bytes: Long) = Decisions(kept + (id to bytes))
    fun forget(id: String) = Decisions(kept - id)
    /** False again once the thing has grown by a fifth, because that is a new question. */
    fun settled(id: String, bytes: Long) = kept[id]?.let { it == 0L || bytes <= it * 1.2 } ?: false
    val paths get() = kept.keys.filter { '#' !in it }
    fun json() = JSONObject(kept).toString()
    companion object { fun read(s: String?) = Decisions(runCatching { JSONObject(s!!).let { o -> o.keys().asSequence().associateWith { o.getLong(it) } } }.getOrDefault(emptyMap())) }
}
