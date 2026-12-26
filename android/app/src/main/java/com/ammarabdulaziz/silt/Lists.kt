package com.ammarabdulaziz.silt

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ammarabdulaziz.silt.core.*

private val edge = PaddingValues(start = 20.dp, end = 20.dp, bottom = 28.dp)

/** Keep or Remove, and a way back from either. */
@Composable private fun Choice(m: Model, id: String, bytes: Long, item: Item?, keepOnly: Boolean = false) = Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
    if (m.decisions.settled(id, bytes)) Plain("Ask me again") { m.askAgain(id) }
    else if (item != null && m.covered(item.path)) OnList(m.inBasket(item)) { m.drop(listOf(item)) }
    else { Plain("Keep") { m.keep(id, bytes) }; if (item != null && !keepOnly) Plain("Remove") { m.askAgain(id); m.add(listOf(item)) } }
}
@Composable private fun Describe(m: Model, t: String, missing: Boolean, go: () -> Unit) { if (m.describing) Doing("Claude is looking at the names") else if (missing && m.hasKey) Plain(t) { go() }; m.describeError?.let { Text(it, Modifier.padding(top = 8.dp), color = quiet) } }

/** A folded group inside a longer list. */
private fun <T> LazyListScope.fold(key: String, title: String, detail: String, l: List<T>, bytes: Long, open: Set<String>, toggle: (String) -> Unit, id: (T) -> String, row: @Composable (T) -> Unit) {
    if (l.isEmpty()) return
    item(key = key) { FoldHead(title, detail, bytes, key in open) { toggle(key) } }
    if (key in open) items(l, key = { key + id(it) }) { row(it) }
}

// Large files

@Composable fun Big(m: Model) = Needs(m) { l ->
    var from by rememberSaveable { mutableIntStateOf(100) }; var old by rememberSaveable { mutableStateOf(false) }; var open by rememberSaveable { mutableStateOf(setOf<String>()) }
    val toggle = { k: String -> open = if (k in open) open - k else open + k }
    val all = l.big.filter { it.bytes >= from * 1_000_000L }.let { if (old) it.sortedBy { f -> f.node.date } else it }
    val (kept, mine) = all.filter { it.standing == BigFile.Standing.Alone }.partition { m.decisions.settled(it.path, it.bytes) }; val locked = all.filter { it.standing != BigFile.Standing.Alone }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = edge) {
        item {
            Title(if (mine.isEmpty()) "Large files" else "${count(mine.size, "large file")} to decide on", "Each one takes real space by itself. Choose Keep and Silt will not ask about it again.", mine.sumOf { it.bytes })
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) { Choose(from, listOf(100 to "100 MB or more", 500 to "500 MB or more", 1000 to "1 GB or more")) { from = it }; Choose(old, listOf(false to "Largest first", true to "Oldest first")) { old = it } }
            Describe(m, "Ask Claude what these are", mine.any { m.note(it.path) == null }) { m.describeFiles() }
            if (mine.isEmpty()) Text(if (kept.isEmpty()) "No file of yours is this large." else "You have decided on every file here.", Modifier.padding(vertical = 12.dp), color = quiet)
        }
        items(mine, key = { it.path }) { BigRow(m, l, it) }
        fold("kept", "You keep these", "Silt also refuses to remove a folder that holds one of them.", kept, kept.sumOf { it.bytes }, open, toggle, { it.path }) { BigRow(m, l, it) }
        fold("locked", "Silt leaves these alone", "Other parts of the phone look after them.", locked, locked.sumOf { it.bytes }, open, toggle, { it.path }) { f ->
            Row(Modifier.fillMaxWidth().clickable { (f.holder ?: m.item(f.path))?.let { m.focus = it } }.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) { Column(Modifier.weight(1f).padding(end = 12.dp)) { Text(f.name, maxLines = 1, overflow = TextOverflow.MiddleEllipsis); Text(f.holder?.let { "Belongs to ${it.title}" } ?: l.inv.short(f.path), color = quiet, style = MaterialTheme.typography.bodySmall) }; Text(f.bytes.sizeText, style = MaterialTheme.typography.titleSmall) }
        }
    }
}
@Composable private fun BigRow(m: Model, l: Look, f: BigFile) = Column(Modifier.fillMaxWidth().clickable { m.focus = f.item }.padding(vertical = 12.dp)) {
    val twin = m.twins?.firstOrNull { f.path in it.paths }?.paths?.firstOrNull { it != f.path }
    Row {
        Picture(f.path, f.item?.category ?: Category.Documents, Modifier.size(88.dp, 66.dp), px = 300)
        Column(Modifier.weight(1f).padding(start = 14.dp)) {
            Row { Text(f.name, Modifier.weight(1f).padding(end = 8.dp), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.MiddleEllipsis); Text(f.bytes.sizeText, style = MaterialTheme.typography.titleMedium) }
            Text(m.note(f.path)?.what ?: f.item?.what ?: "", style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text("${if (nowSeconds() - f.node.date < DAY) "Today" else month(f.node.date)}  ·  ${l.inv.short(f.path.substringBeforeLast('/'))}", color = quiet, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            (twin?.let { "The same file is also in ${l.inv.short(it.substringBeforeLast('/'))}" } ?: f.item?.note)?.let { Text(it, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium) }
        }
    }
    Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.End) { Choice(m, f.path, f.bytes, f.item) }
    Hair()
}

// Many small files

@Composable fun Sets(m: Model) = Needs(m) { l ->
    var open by rememberSaveable { mutableStateOf(setOf<String>()) }; val (kept, mine) = l.sets.partition { m.decisions.settled(it.id, it.bytes) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = edge) {
        item { Title("Many small files", "No single file here is large, but together they are. Look through a folder and pick what can go, or decide on all of it at once.", mine.sumOf { it.bytes }); if (mine.isEmpty()) Text("Nothing left to decide.", color = quiet) }
        items(mine, key = { it.id }) { SetRow(m, l, it) }
        fold("kept", "You keep these", "Silt asks again only if one grows by a fifth.", kept, kept.sumOf { it.bytes }, open, { k -> open = if (k in open) open - k else open + k }, { it.id }) { SetRow(m, l, it) }
    }
}
@Composable private fun SetRow(m: Model, l: Look, s: FileSet) = Column(Modifier.fillMaxWidth().clickable { m.go(Page.OneSet(s.id)) }.padding(vertical = 12.dp)) {
    Row {
        if (s.sort == Sort.Media && s.count >= 4) Column(Modifier.size(88.dp, 66.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) { for (r in 0..1) Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(2.dp)) { for (c in 0..1) Picture(s.files[r * 2 + c].path, Category.Photos, Modifier.weight(1f).fillMaxHeight(), glyph = 14.dp) } }
        else Picture(s.files[0].path, Category.of(Kind.of(s.files[0].name)), Modifier.size(88.dp, 66.dp))
        Column(Modifier.weight(1f).padding(start = 14.dp)) {
            Row { Text(s.title, Modifier.weight(1f).padding(end = 8.dp), style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis); Text(s.bytes.sizeText, style = MaterialTheme.typography.titleMedium) }
            Text("${s.makeup}, about ${s.average.sizeText} each", style = MaterialTheme.typography.bodyMedium)
            Text(l.inv.short(s.path), color = quiet, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            if (s.otherBytes > s.bytes / 20) Text("The folder also holds ${s.otherBytes.sizeText} of other files", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium)
        }
    }
    Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
        if (!m.decisions.settled(s.id, s.bytes) && s.item?.let { m.covered(it.path) } != true) Plain("Look through") { m.go(Page.OneSet(s.id)) }
        Choice(m, s.id, s.bytes, s.item, s.loose)
    }
    Hair()
}

private enum class Order(val title: String) { Size("Largest first"), Oldest("Oldest first"), Newest("Newest first"), Name("Name") }

/** Every file of a set, to pick from. */
@Composable fun OneSet(m: Model, id: String) = Needs(m) { l ->
    val s = l.sets.firstOrNull { it.id == id }
    if (s == null) { Column(Modifier.padding(edge)) { Title("All done here", "What is left in this folder is too little to list.") }; return@Needs }
    var picked by remember(s) { mutableStateOf(setOf<String>()) }; var year by rememberSaveable { mutableStateOf<Int?>(null) }; var end by rememberSaveable { mutableStateOf<String?>(null) }; var order by rememberSaveable { mutableStateOf(Order.Size) }
    val files = s.files
    val years = remember(s) { files.groupBy { yearOf(it.date) }.toSortedMap(reverseOrder()).map { (y, f) -> y to "$y: ${count(f.size, "file")}, ${f.sumOf { it.size }.sizeText}" } }
    val ends = remember(s) { files.groupBy { ending(it.name).uppercase() }.toList().sortedByDescending { p -> p.second.sumOf { it.size } }.take(12).map { (e, f) -> e to "$e: ${count(f.size, "file")}, ${f.sumOf { it.size }.sizeText}" } }
    val shown = remember(s, year, end, order) { files.filter { (year == null || yearOf(it.date) == year) && (end == null || ending(it.name).uppercase() == end) }.let { f -> when (order) { Order.Size -> f; Order.Oldest -> f.sortedBy { it.date }; Order.Newest -> f.sortedByDescending { it.date }; Order.Name -> f.sortedBy { it.name.lowercase() } } } }
    val media = s.sort == Sort.Media
    Column(Modifier.fillMaxSize()) {
        LazyVerticalGrid(if (media) GridCells.Adaptive(104.dp) else GridCells.Fixed(1), Modifier.weight(1f), contentPadding = PaddingValues(start = 20.dp, end = 20.dp, bottom = 20.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(if (media) 10.dp else 0.dp)) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column {
                    Title(s.title, "${count(files.size, "file")} in ${l.inv.short(s.path)}. Tap the ones you do not need. Hold one to look at it.", s.bytes)
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (years.size > 1) Choose(year, listOf<Pair<Int?, String>>(null to "Every year") + years, year?.toString()) { year = it }
                        if (ends.size > 1) Choose(end, listOf<Pair<String?, String>>(null to "Every kind") + ends, end) { end = it }
                        Choose(order, Order.entries.map { it to it.title }) { order = it }
                    }
                }
            }
            items(shown, key = { it.rel }) { f ->
                val path = f.path; val listed = m.covered(path); val on = path in picked; val tap = { if (!listed) picked = if (on) picked - path else picked + path }; val hold = { m.item(path)?.let { m.focus = it.copy(path = path, title = f.name, bytes = f.size, isFolder = false) }; Unit }
                val act = Modifier.combinedClickable(onLongClickLabel = "Look at it", onLongClick = hold, onClick = tap).semantics { selected = on || listed; contentDescription = f.name }
                if (media) Column(act) {
                    Box(Modifier.fillMaxWidth().aspectRatio(1.15f)) {
                        Picture(path, Category.of(Kind.of(f.name)), Modifier.fillMaxSize().alpha(if (listed) 0.4f else 1f).then(if (on) Modifier.border(3.dp, leaving, RoundedCornerShape(8.dp)) else Modifier), px = 300)
                        if (Kind.of(f.name) == Kind.Video) Icon(Icons.Outlined.PlayArrow, null, Modifier.align(Alignment.BottomStart).padding(4.dp).background(Color(0x99000000), RoundedCornerShape(6.dp)).size(20.dp), tint = Color.White)
                        if (on || listed) Icon(Icons.Filled.CheckCircle, null, Modifier.align(Alignment.TopEnd).padding(5.dp).background(Color.White, RoundedCornerShape(12.dp)), tint = leaving)
                    }
                    Text(if (listed) "On the list" else "${f.size.sizeText}, ${month(f.date)}", color = quiet, style = MaterialTheme.typography.labelSmall, maxLines = 1)
                } else Column(act) {
                    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (on || listed) Icons.Filled.CheckCircle else Icons.Outlined.RadioButtonUnchecked, null, tint = if (on || listed) leaving else quiet)
                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(f.name, maxLines = 1, overflow = TextOverflow.MiddleEllipsis); Text(if (listed) "On the list" else day(f.date), color = quiet, style = MaterialTheme.typography.bodySmall) }
                        Text(f.size.sizeText, style = MaterialTheme.typography.titleSmall)
                    }
                    Hair(36.dp)
                }
            }
        }
        Hair()
        val can = shown.map { it.path }.filter { !m.covered(it) }; val all = can.isNotEmpty() && can.all { it in picked }; val chosen = files.filter { it.path in picked }
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp).then(if (m.basket.isEmpty()) Modifier.navigationBarsPadding() else Modifier), verticalAlignment = Alignment.CenterVertically) {
            Plain(if (all) "Pick none" else "Pick all ${can.size.text}", enabled = can.isNotEmpty()) { picked = if (all) emptySet() else picked + can }
            Text(if (chosen.isEmpty()) "" else "${chosen.size.text}, ${chosen.sumOf { it.size }.sizeText}", Modifier.weight(1f).padding(horizontal = 10.dp), color = quiet, style = MaterialTheme.typography.bodyMedium)
            Leave("Add to list", enabled = chosen.isNotEmpty()) { m.pick(s, chosen); picked = emptySet() }
        }
    }
}

// Apps

private val groups = listOf(
    Triple(AppUse.Group.Never, "Not opened", "There is no record of you opening these."), Triple(AppUse.Group.Tried, "Opened briefly, then left", "Apps you may have installed to try."),
    Triple(AppUse.Group.Quiet, "Not opened for a month or more", "You used these before."), Triple(AppUse.Group.Background, "Working in the background", "You may not open these yourself, but they do something for you."), Triple(AppUse.Group.Used, "In use", "Opened in the last month."))

@Composable fun Unused(m: Model) = Needs(m) { l ->
    if (!l.seesUse) {
        Column(Modifier.padding(edge)) {
            if (m.seesUse) { Title("Scan again to see your apps", "Usage access is on now. A new scan reads how big your apps are and when you last opened them."); Main("Scan again", Modifier.fillMaxWidth()) { m.scan() } }
            else { Title("Silt can't see which apps you use", "Turn on usage access for Silt. It shows how much space each app takes and when you last opened it. This stays on the phone."); Main("Open settings", Modifier.fillMaxWidth()) { m.open(m.phone.usePage()) } }
        }
        return@Needs
    }
    var open by rememberSaveable { mutableStateOf(setOf("Never", "Tried", "Quiet")) }; val toggle = { k: String -> open = if (k in open) open - k else open + k }
    val (own, theirs) = l.apps.partition { it.app.own }; val (kept, mine) = own.partition { m.decisions.settled(it.app.path, 0) }; val unused = m.unused(l); fun sum(a: List<AppUse>) = a.sumOf { it.item.bytes }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = edge) {
        item { Title(if (unused.isEmpty()) "Apps" else "${count(unused.size, "app")} you may not need", (l.inv.since?.let { "This phone's record of what you open starts on ${day(it)}. " } ?: "") + "Sizes include what each app saved.", sum(unused)); Describe(m, "Ask Claude what these are for", unused.any { m.note(it.app.path) == null }) { m.describeApps() } }
        groups.forEach { (g, t, d) -> val a = mine.filter { it.group == g }; fold(g.name, t, d, a, sum(a), open, toggle, { it.app.id }) { AppRow(m, it) } }
        fold("theirs", "Came with the phone", "Parts of Android and Samsung's software. Silt does not remove these.", theirs, sum(theirs), open, toggle, { it.app.id }) { AppRow(m, it) }
        fold("kept", "You keep these", "Silt does not ask about them again.", kept, sum(kept), open, toggle, { it.app.id }) { AppRow(m, it) }
    }
}
@Composable private fun AppRow(m: Model, u: AppUse) = Column(Modifier.fillMaxWidth().clickable { m.focus = u.item }.padding(vertical = 12.dp)) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Picture(u.app.path, Category.Apps, Modifier.size(44.dp))
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) { Text(u.app.label, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis); m.note(u.app.path)?.let { Text(it.what, style = MaterialTheme.typography.bodyMedium) }; Text(u.evidence, color = quiet, style = MaterialTheme.typography.bodySmall) }
        Column(horizontalAlignment = Alignment.End) { Text(u.item.bytes.sizeText, style = MaterialTheme.typography.titleMedium); if (u.app.data >= 1_000_000) Text("${u.app.data.sizeText} is data", color = quiet, style = MaterialTheme.typography.bodySmall) }
    }
    if (u.app.own) Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
        val on = m.covered(u.app.path); if (!on && !m.decisions.settled(u.app.path, 0) && u.app.data - u.app.cache >= 5_000_000) Plain("Clear data") { m.openData(u.app.id) }
        Choice(m, u.app.path, 0, u.item)
    }
    Hair()
}

// Duplicates

@Composable fun Duplicates(m: Model) = Needs(m) { l ->
    val twins = m.twins
    if (twins == null) { Column(Modifier.padding(edge)) { Title("Duplicates"); Doing("Comparing files to find copies") }; return@Needs }
    val extras = twins.flatMap { m.extras(it) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = edge) {
        item {
            Title("Duplicates", if (twins.isEmpty()) "No identical files or folders." else "${count(twins.size, "set")} of identical files and folders, compared byte for byte. One copy of each stays.", if (twins.isEmpty()) null else extras.sumOf { it.bytes })
            if (extras.isNotEmpty()) { if (extras.all { m.covered(it.path) }) OnList { m.drop(extras) } else Plain("Add all extra copies") { m.add(extras) } }
        }
        items(twins, key = { it.id }) { g ->
            val keep = m.keeps[g.id]?.takeIf { it in g.paths } ?: g.keep; val out = m.extras(g)
            Column(Modifier.padding(vertical = 14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Picture(keep, Category.of(g.kind), Modifier.size(52.dp), g.isFolder)
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(keep.substringAfterLast('/'), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.MiddleEllipsis); Text("${g.paths.size} copies of ${g.bytes.sizeText} each", color = quiet, style = MaterialTheme.typography.bodyMedium) }
                    Text(g.extra.sizeText, style = MaterialTheme.typography.titleSmall)
                }
                g.paths.forEach { p ->
                    val goes = m.covered(p)
                    Row(Modifier.fillMaxWidth().clickable(onClickLabel = "Keep this one") { m.keepCopy(g, p) }.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(p == keep, null); Text(if (p == keep) "Keep" else if (goes) "Goes" else "Extra", Modifier.width(56.dp).padding(start = 8.dp), color = if (goes) leaving else if (p == keep) MaterialTheme.colorScheme.onSurface else quiet, style = MaterialTheme.typography.labelLarge)
                        Text(l.inv.short(p), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = if (p == keep) MaterialTheme.colorScheme.onSurface else quiet)
                        IconButton({ m.openPath(p, g.isFolder) }) { Icon(Icons.Outlined.Visibility, "Look at ${l.inv.short(p)}", Modifier.size(20.dp), tint = quiet) }
                    }
                }
                if (out.isNotEmpty()) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { if (out.all { m.covered(it.path) }) OnList { m.drop(out) } else Plain(if (g.paths.size == 2) "Remove the other" else "Remove the others") { m.add(out) } }
            }
            Hair()
        }
    }
}

// One kind

private fun about(c: Category) = when (c) {
    Category.Video -> "Films, series and recordings."; Category.Photos -> "Pictures outside the camera folder. Look through the camera folder under Many small files."; Category.Audio -> "Songs, recitations and recordings."; Category.Documents -> "Documents, books and mixed folders."
    Category.Installers -> "You rarely need these after the app is installed."; Category.Chats -> "What you sent and received. Look through a folder before you remove it, because some of these may be the only copy."; Category.Models -> "Language and speech models. Large, but they can be downloaded again."
    Category.Apps -> "The date shows when you last opened each app."; Category.AppData -> "What apps saved for you. Clearing it signs you out and can't be undone."; Category.Backups -> "Folders with backup in their name. Check them before you remove any."; Category.System -> "The phone's own software and places Silt can't see. Silt leaves these alone."
}
private class Line(val id: String, val lead: Item?, val title: String, val items: List<Item>) { val bytes = lead?.bytes ?: items.sumOf { it.bytes } }

@Composable fun OneKind(m: Model, c: Category) = Needs(m) { l ->
    val inv = l.inv; var find by rememberSaveable { mutableStateOf("") }; var order by rememberSaveable { mutableIntStateOf(0) }; var open by rememberSaveable { mutableStateOf(setOf<String>()) }
    val rows = remember(inv, find, order) {
        val mine = inv.items.filter { it.category == c && (find.isBlank() || it.title.contains(find.trim(), true) || it.path.contains(find.trim(), true)) }; val here = mine.map { it.path }.toSet()
        val inside = mine.filter { it.parent in here }.groupBy { it.parent }; val tops = mine.filter { it.parent !in here }; val families = tops.filter { it.family != null }.groupBy { it.family!! }.filter { it.value.size > 1 }
        val out = tops.filter { it.family == null || it.family !in families }.map { Line(it.path, it, it.title, inside[it.path] ?: emptyList()) } + families.map { (k, v) -> Line("family:$k", null, k, v) }
        when (order) { 0 -> out.sortedByDescending { it.bytes }; 1 -> out.sortedBy { r -> r.lead?.let { it.opened ?: it.changed } ?: 0 }; else -> out.sortedBy { it.title.lowercase() } }
    }
    // A single line that hides everything is not much of a page.
    LaunchedEffect(Unit) { if (rows.size == 1 && rows[0].items.isNotEmpty()) open = open + rows[0].id }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = edge) {
        item {
            Title(c.title, about(c), inv.bytes(c))
            if (inv.items.count { it.category == c } > 5) OutlinedTextField(find, { find = it }, Modifier.fillMaxWidth(), placeholder = { Text("Find in this list") }, singleLine = true, shape = RoundedCornerShape(14.dp), leadingIcon = { Icon(Icons.Outlined.Search, null) })
            Row(Modifier.padding(vertical = 8.dp)) { Choose(order, listOf(0 to "Largest first", 1 to "Longest unused first", 2 to "Name")) { order = it } }
            if (c == Category.AppData) Describe(m, "Ask Claude what the unknown ones are", inv.items.any { !it.known && m.note(it.path) == null }) { m.describeFolders() }
            if (rows.isEmpty()) Text(if (find.isBlank()) "Nothing large enough to list here." else "Nothing here matches “$find”.", color = quiet)
        }
        rows.forEach { r ->
            val shown = r.id in open || find.isNotBlank()
            item(key = r.id) {
                if (r.lead != null) ItemRow(m, r.lead) else { val on = r.items.filter { it.canGo }; FoldHead(r.title, count(r.items.size, "item"), r.bytes, shown) { open = if (r.id in open) open - r.id else open + r.id }; if (on.isNotEmpty()) Row(Modifier.padding(start = 24.dp, bottom = 8.dp)) { if (on.all { m.covered(it.path) }) OnList { m.drop(on) } else Plain("Add all ${on.size} to the list") { m.add(on) } } }
                if (r.lead != null && r.items.isNotEmpty() && !shown) TextButton({ open = open + r.id }, Modifier.padding(start = 42.dp)) { Text("Show ${count(r.items.size, "part")} of it") }
                if (r.items.isEmpty() || !shown) Hair(54.dp)
            }
            if (shown && r.items.isNotEmpty()) { items(r.items, key = { "in" + it.path }) { ItemRow(m, it, 24.dp) }; item { Hair() } }
        }
        item {
            val s = inv.small[c] ?: 0
            if (c == Category.System && inv.unseen > 0) Text("${inv.unseen.sizeText} belongs to Android itself, Secure Folder, second copies of apps, and space the phone does not explain. Silt can't see inside these." + if (!l.seesUse) " Without usage access, it also holds what your apps saved." else "", Modifier.padding(top = 16.dp), color = quiet)
            if (s > 50_000_000) Text("Another ${s.sizeText} is spread over many small files. The map shows where.", Modifier.padding(top = 16.dp), color = quiet)
        }
    }
}

// The storage drawn to scale

private class Tile(val name: String, val path: String?, val bytes: Long, val color: Color, val folder: Boolean, val inner: List<Pair<String, Long>>)

@Composable fun Map(m: Model) = Needs(m) { l ->
    val here = m.mapPath; val inv = l.inv; val apps = here == "apps"
    val tiles = remember(inv, here) { if (apps) appTiles(inv) else tiles(inv, here) }
    androidx.activity.compose.BackHandler(!apps && here != HOME) { m.mapPath = here.substringBeforeLast('/') }
    Column(Modifier.fillMaxSize().padding(start = 20.dp, end = 20.dp, bottom = 16.dp)) {
        Title("Map", if (apps) "Every box is an app with what it saved, drawn to scale. Tap one to learn about it." else "Every box is a folder or file, drawn to scale. Tap a folder to go inside. Hold a box to learn about it.")
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            FilterChip(!apps && here == HOME, { m.mapPath = HOME }, { Text("Phone storage") }); if (here == HOME || apps) FilterChip(apps, { m.mapPath = "apps" }, { Text("Apps") })
            if (!apps && here != HOME) { val parts = here.removePrefix("$HOME/").split("/"); parts.forEachIndexed { n, p -> Text("›", color = quiet); Text(p, Modifier.clickable { m.mapPath = HOME + "/" + parts.take(n + 1).joinToString("/") }.padding(vertical = 12.dp), fontWeight = if (n == parts.lastIndex) FontWeight.SemiBold else FontWeight.Normal, maxLines = 1) } }
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
            Text((if (apps) inv.apps.sumOf { it.total } else inv.node(here)?.size ?: 0).sizeText, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            if (!apps && here != HOME) TextButton({ m.item(here)?.let { m.focus = it } }) { Text("About this folder") }
        }
        if (tiles.isEmpty()) Text("Nothing here is large enough to draw.", color = quiet)
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val d = LocalDensity.current; val w = constraints.maxWidth.toFloat(); val h = constraints.maxHeight.toFloat(); val rects = remember(tiles, w, h) { layout(tiles.map { it.bytes.toDouble() }, Rect(0f, 0f, w, h)) }
            tiles.forEachIndexed { n, t -> val r = rects[n]; if (r.width > 1 && r.height > 1) key(t.path ?: t.name) { with(d) { Box(Modifier.offset(r.left.toDp(), r.top.toDp()).size((r.width - 3f).coerceAtLeast(1f).toDp(), (r.height - 3f).coerceAtLeast(1f).toDp())) { TileBox(m, t, r.width.toDp().value, r.height.toDp().value) } } } }
        }
    }
}
@Composable private fun TileBox(m: Model, t: Tile, w: Float, h: Float) {
    val going = t.path != null && m.covered(t.path); val learn = { t.path?.let { p -> m.item(p)?.let { m.focus = it } }; Unit }; val into = { if (t.folder) m.mapPath = t.path!! else learn() }
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(5.dp)).background(if (going) leaving else t.color).then(if (t.path == null) Modifier else Modifier.combinedClickable(onClickLabel = if (t.folder) "Go inside" else "Learn about it", onLongClickLabel = "Learn about it", onLongClick = learn, onClick = into)).semantics { contentDescription = "${t.name}, ${t.bytes.sizeText}" }) {
        val ink = if (going) onLeaving else Color.White
        // A faint look at what is inside, so big folders are not blank.
        if (w > 110 && h > 100 && t.inner.size > 1 && !going) BoxWithConstraints(Modifier.fillMaxSize().padding(start = 5.dp, end = 5.dp, top = 42.dp, bottom = 5.dp)) {
            val d = LocalDensity.current; val rects = layout(t.inner.map { it.second.toDouble() }, Rect(0f, 0f, constraints.maxWidth.toFloat(), constraints.maxHeight.toFloat()))
            t.inner.forEachIndexed { n, (name, _) -> val r = rects[n]; with(d) { val iw = r.width.toDp() - 2.dp; val ih = r.height.toDp() - 2.dp; if (iw > 5.dp && ih > 5.dp) Box(Modifier.offset(r.left.toDp(), r.top.toDp()).size(iw, ih).background(Color.White.copy(alpha = 0.13f), RoundedCornerShape(2.dp))) { if (iw > 52.dp && ih > 18.dp) Text(name, Modifier.padding(horizontal = 4.dp, vertical = 2.dp), color = Color.White.copy(alpha = 0.92f), fontSize = 10.5.sp, lineHeight = 13.sp, fontFamily = narrow, maxLines = 1, overflow = TextOverflow.Ellipsis) } } }
        }
        if (w > 42 && h > 22) Column(Modifier.padding(horizontal = 6.dp, vertical = 4.dp)) {
            Text(t.name, color = ink, fontSize = 12.5.sp, lineHeight = 15.sp, fontWeight = FontWeight.SemiBold, fontFamily = narrow, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (h > 40) Text(if (going) "On the list" else t.bytes.sizeText, color = ink.copy(alpha = 0.92f), fontSize = 11.sp, lineHeight = 14.sp, fontFamily = narrow, maxLines = 1)
        }
    }
}
private fun tiles(inv: Inventory, here: String): List<Tile> {
    val n = inv.node(here) ?: return emptyList(); val above = inv.listed(here) ?: inv.holder(here); val weight = HashMap<String, HashMap<Category, Long>>()
    for (i in inv.items) if (i.path.startsWith("$here/")) weight.getOrPut(i.path.removePrefix("$here/").substringBefore('/')) { HashMap() }.merge(i.category, i.ownBytes, Long::plus)
    val out = ArrayList<Tile>(); var rest = 0L; var less = 0
    for (c in n.children) {
        if (out.size >= 30 || c.size < n.size / 400) { rest += c.size; less++; continue }
        val cat = weight[c.name]?.maxByOrNull { it.value }?.key ?: above?.category ?: Category.of(c.mainKind)
        out.add(Tile(c.name, "$here/${c.name}", c.size, cat.color, c.isDir && c.children.isNotEmpty(), c.children.take(8).map { it.name to it.size }))
    }
    if (rest > n.size / 400) out.add(Tile("${less.text} smaller", null, rest, Color(0xFF6E6E6E), false, emptyList()))
    return out.sortedByDescending { it.bytes }
}
private fun appTiles(inv: Inventory): List<Tile> {
    val l = inv.apps.filter { it.total > 1_000_000 }.sortedByDescending { it.total }; val rest = l.drop(36)
    return (l.take(36).map { Tile(it.label, it.path, it.total, (if (it.own) Category.Apps else Category.System).color, false, emptyList()) } + if (rest.isEmpty()) emptyList() else listOf(Tile("${rest.size} smaller", null, rest.sumOf { it.total }, Color(0xFF6E6E6E), false, emptyList()))).sortedByDescending { it.bytes }
}

/** Squarified treemap: fills the shorter side with rows whose boxes stay close to square. */
fun layout(v: List<Double>, r: Rect): List<Rect> {
    val sum = v.sum(); if (sum <= 0 || r.width <= 1 || r.height <= 1) return v.map { Rect.Zero }
    val a = v.map { maxOf(it, 0.0) * r.width * r.height / sum }; val out = ArrayList<Rect>(); var left = r; var k = 0
    while (k < a.size) {
        val side = minOf(left.width, left.height).toDouble()
        fun worst(s: Double, lo: Double, hi: Double) = if (side <= 0 || s <= 0 || lo <= 0) Double.POSITIVE_INFINITY else maxOf(side * side * hi / (s * s), s * s / (side * side * lo))
        var end = k + 1; var s = a[k]; var lo = a[k]; var hi = a[k]
        while (end < a.size && worst(s + a[end], minOf(lo, a[end]), maxOf(hi, a[end])) <= worst(s, lo, hi)) { s += a[end]; lo = minOf(lo, a[end]); hi = maxOf(hi, a[end]); end++ }
        val depth = if (side > 0) (s / side).toFloat() else 0f; var at = 0f; val tall = left.width >= left.height
        for (j in k until end) { val len = if (depth > 0) (a[j] / depth).toFloat() else 0f; out.add(if (tall) Rect(Offset(left.left, left.top + at), androidx.compose.ui.geometry.Size(depth, len)) else Rect(Offset(left.left + at, left.top), androidx.compose.ui.geometry.Size(len, depth))); at += len }
        left = if (tall) Rect(left.left + minOf(depth, left.width), left.top, left.right, left.bottom) else Rect(left.left, left.top + minOf(depth, left.height), left.right, left.bottom)
        k = end
    }
    return out
}
