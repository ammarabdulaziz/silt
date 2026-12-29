package com.ammarabdulaziz.silt

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ammarabdulaziz.silt.core.*

private val edge = PaddingValues(start = 20.dp, end = 20.dp, bottom = 28.dp)

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun Silt(m: Model) = Theme {
    val page = m.pages.last(); val bar = remember { SnackbarHostState() }; val keep = rememberSaveableStateHolder()
    LaunchedEffect(m.say) { m.say?.let { bar.showSnackbar(it); m.say = null } }
    // Leaving must not throw the scan away, because only the user can start another.
    val activity = androidx.activity.compose.LocalActivity.current
    BackHandler(m.look != null || m.scanning || m.busy != null) { activity?.moveTaskToBack(true) }
    BackHandler(m.pages.size > 1 || m.tab != Tab.Overview) { if (m.pages.size > 1) m.back() else m.home(Tab.Overview) }
    Scaffold(
        snackbarHost = { SnackbarHost(bar) },
        topBar = {
            TopAppBar(title = { if (page == Page.Tabs) Row(verticalAlignment = Alignment.CenterVertically) { Image(painterResource(R.drawable.logo), null, Modifier.padding(start = 4.dp, end = 10.dp).size(32.dp)); Text("Silt", style = MaterialTheme.typography.titleLarge) } },
                navigationIcon = { if (page != Page.Tabs) IconButton({ m.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") } },
                actions = {
                    if (page == Page.Tabs) {
                        if (m.look != null && !m.scanning) IconButton({ m.scan() }, enabled = m.busy == null) { Icon(Icons.Outlined.Refresh, "Scan again") }
                        IconButton({ m.go(Page.Settings) }) { Icon(Icons.Outlined.Settings, "Settings") }
                    }
                })
        },
        bottomBar = {
            Column {
                AnimatedVisibility(m.basket.isNotEmpty() && page != Page.Review && m.busy == null) {
                    Row(Modifier.fillMaxWidth().background(panel).then(if (page == Page.Tabs) Modifier else Modifier.navigationBarsPadding()).padding(horizontal = 20.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) { Text("To remove", style = MaterialTheme.typography.titleSmall); Text("${count(m.basket.size, "thing")}, ${m.basketBytes.sizeText}", color = quiet, style = MaterialTheme.typography.bodyMedium) }
                        Leave("Review") { m.go(Page.Review) }
                    }
                }
                if (page == Page.Tabs) NavigationBar(containerColor = panel) {
                    listOf(Triple(Tab.Overview, "Overview", Icons.Outlined.DonutLarge), Triple(Tab.Ask, "Ask", Icons.AutoMirrored.Outlined.Chat), Triple(Tab.Map, "Map", Icons.Outlined.SpaceDashboard), Triple(Tab.Removed, "Removed", Icons.Outlined.DeleteOutline)).forEach { (t, n, i) ->
                        NavigationBarItem(m.tab == t, { m.home(t) }, { BadgedBox({ if (t == Tab.Removed && m.trash.isNotEmpty()) Badge(containerColor = quiet, contentColor = panel) { Text("${m.trash.size}") } }) { Icon(i, null) } }, label = { Text(n) })
                    }
                }
            }
        }
    ) { inset ->
        Box(Modifier.fillMaxSize().padding(inset).consumeWindowInsets(inset)) {
            keep.SaveableStateProvider(if (page == Page.Tabs) m.tab.name else page.toString()) {
                when (page) {
                    Page.Tabs -> when (m.tab) { Tab.Overview -> Overview(m); Tab.Ask -> Ask(m); Tab.Map -> Map(m); Tab.Removed -> Removed(m) }
                    Page.Big -> Big(m); Page.Sets -> Sets(m); is Page.OneSet -> OneSet(m, page.id); Page.Apps -> Unused(m); Page.Twins -> Duplicates(m); is Page.Kind -> OneKind(m, page.c); Page.Review -> Review(m); Page.Settings -> SettingsPage(m)
                }
            }
            m.busy?.let { Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).clickable(enabled = false) {}, contentAlignment = Alignment.Center) { Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) { CircularProgressIndicator(); Text(it, style = MaterialTheme.typography.titleMedium) } } }
        }
    }
    m.focus?.let { About(m, it) }
    m.sure?.let { s ->
        AlertDialog({ m.answer(false) }, { TextButton({ m.answer(true) }, colors = ButtonDefaults.textButtonColors(contentColor = leaving)) { Text("Uninstall for good") } }, dismissButton = { TextButton({ m.answer(false) }) { Text("Keep it") } },
            title = { Text("Uninstall ${s.item.title}?") }, text = { Text("${s.item.effect}\n\nThis can't be undone. Android asks once more after this.") })
    }
}

/** Pages that need a scan say so, and never start one. */
@Composable fun Needs(m: Model, content: @Composable (Look) -> Unit) { val l = m.look; if (l != null && !m.scanning) content(l) else Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(edge)) { Start(m) } }

@Composable private fun Start(m: Model) {
    if (m.scanning) {
        Title("Looking at every file and app"); LinearProgressIndicator(Modifier.fillMaxWidth()); Spacer(Modifier.height(14.dp))
        Text("${m.filesSeen.text} files, ${m.bytesSeen.sizeText} so far. Nothing is changed.", color = quiet, style = MaterialTheme.typography.bodyLarge); Spacer(Modifier.height(16.dp)); Plain("Stop") { m.stopScan() }
        return
    }
    if (!m.seesFiles) {
        Title("Let Silt see your files", "Android asks you to allow this once. Silt needs it to measure your files and to move what you choose to its trash. Names and sizes stay on the phone unless you ask Claude something.")
        Text("On the next page, turn on “Allow access to manage all files”. Then come back here.", style = MaterialTheme.typography.bodyLarge); Spacer(Modifier.height(20.dp))
        Main("Open settings", Modifier.fillMaxWidth()) { m.open(m.phone.filesPage()) }
        return
    }
    if (!m.seesUse && !m.skippedUse) {
        Title("See how big your apps are", "With usage access, Silt can also show how much space each app takes and which ones you stopped opening. This stays on the phone too.")
        Text("On the next page, choose Silt and turn on usage access. Then come back here.", style = MaterialTheme.typography.bodyLarge); Spacer(Modifier.height(20.dp))
        Main("Open settings", Modifier.fillMaxWidth()) { m.open(m.phone.usePage()) }; Spacer(Modifier.height(8.dp)); TextButton({ m.skipUse() }, Modifier.fillMaxWidth()) { Text("Go on without it") }
        return
    }
    Title("Nothing scanned yet", "A scan measures every file and app and changes nothing. After it, you see what takes space on this phone.")
    m.scanError?.let { Text(it, Modifier.padding(bottom = 12.dp)) }
    Spacer(Modifier.height(8.dp)); Main("Scan this phone", Modifier.fillMaxWidth()) { m.scan() }
}

// Overview

@Composable private fun Overview(m: Model) = Needs(m) { l ->
    val inv = l.inv; var open by rememberSaveable { mutableStateOf(setOf<String>()) }; var every by rememberSaveable { mutableStateOf(false) }
    val kinds = remember(inv) { inv.order().map { it to inv.bytes(it) } }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = edge) {
        item {
            Column(Modifier.fillMaxWidth().padding(top = 4.dp).slab().padding(20.dp)) {
            Row(Modifier.fillMaxWidth().padding(bottom = 18.dp), verticalAlignment = Alignment.CenterVertically) {
                Dial(if (m.total > 0) 1f - m.free.toFloat() / m.total else 0f, 118.dp)
                Column(Modifier.weight(1f).padding(start = 18.dp)) { Text("${m.free.sizeText} free", color = Color.White, style = MaterialTheme.typography.headlineMedium); Text("of ${m.total.sizeText} on ${m.phone.name}", color = onSlab, style = MaterialTheme.typography.bodyLarge) }
            }
            Row(Modifier.fillMaxWidth().height(40.dp).clip(RoundedCornerShape(12.dp)), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                kinds.forEach { (c, b) -> Box(Modifier.weight(maxOf(b.toFloat() / inv.total, 0.004f)).fillMaxHeight().background(c.color).clickable(onClickLabel = c.title) { m.go(Page.Kind(c)) }) }
                Box(Modifier.weight(maxOf(m.free.toFloat() / inv.total, 0.004f)).fillMaxHeight().background(Color.White.copy(alpha = 0.09f)))
            }
            }
            Spacer(Modifier.height(12.dp))
        }
        item { Column(Modifier.clip(RoundedCornerShape(20.dp)).background(panel).padding(vertical = 6.dp)) { (if (every) kinds else kinds.take(5)).forEach { (c, b) ->
            Row(Modifier.fillMaxWidth().clickable { m.go(Page.Kind(c)) }.heightIn(min = 48.dp).padding(start = 16.dp, end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(12.dp).clip(RoundedCornerShape(3.dp)).background(c.color)); Text(c.title, Modifier.weight(1f).padding(horizontal = 12.dp)); Text(b.sizeText, style = MaterialTheme.typography.titleSmall)
                Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = quiet)
            }
        }; if (kinds.size > 5) TextButton({ every = !every }, Modifier.padding(start = 4.dp)) { Text(if (every) "Show fewer" else "Show all ${kinds.size} kinds") } } }
        item {
            Heading("Decide for yourself")
            val big = l.big.filter { it.standing == BigFile.Standing.Alone && !m.decisions.settled(it.path, it.bytes) }; val sets = l.sets.filter { !m.decisions.settled(it.id, it.bytes) }; val apps = m.unused(l)
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(Modifier.height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Door(Wash.Silver, Icons.AutoMirrored.Outlined.InsertDriveFile, "Large files", if (big.isEmpty()) "Nothing left to decide" else count(big.size, "file"), big.sumOf { it.bytes }) { m.go(Page.Big) }
                Door(Wash.Sky, Icons.Outlined.PhotoLibrary, "Many small files", if (sets.isEmpty()) "Nothing left to decide" else count(sets.size, "folder"), sets.sumOf { it.bytes }) { m.go(Page.Sets) }
                }
                Row(Modifier.height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Door(Wash.Amber, Icons.Outlined.Apps, "Unused apps", if (!l.seesUse) "Needs usage access" else if (apps.isEmpty()) "Nothing left to decide" else count(apps.size, "app"), apps.sumOf { it.item.bytes }) { m.go(Page.Apps) }
                Door(Wash.Violet, Icons.Outlined.ContentCopy, "Duplicates", m.twins?.let { if (it.isEmpty()) "No identical files" else count(it.size, "set") } ?: "Comparing files", m.twins?.sumOf { it.extra } ?: 0) { m.go(Page.Twins) }
                }
            }
            Heading(if (m.plan == null) "Good places to start" else "Claude's plan for this phone")
            if (m.planning) Doing("Claude is writing a plan for this phone") else if (m.hasKey) Plain(if (m.plan == null) "Ask Claude for a plan" else "New plan") { m.makePlan() }
            m.planError?.let { Text(it, Modifier.padding(top = 8.dp), color = quiet) }
            m.plan?.let { Text(it.first, Modifier.padding(vertical = 8.dp), color = quiet, style = MaterialTheme.typography.bodyLarge) }
        }
        val steps = m.plan?.second ?: m.steps
        if (steps.isEmpty()) item { Text(if (m.twins == null) "Comparing files to find copies" else "Silt found nothing obvious to remove. The lists above show where the space goes.", color = quiet) }
        steps.forEachIndexed { n, s ->
            item(key = s.id) {
                val all = s.items.isNotEmpty() && s.items.all { m.covered(it.path) }
                Column(Modifier.card()) {
                    FoldHead(s.title, s.why, s.bytes, s.id in open, { Chip(s.items.firstOrNull()?.let { if (it.verdict == Verdict.Safe) it.verdict.icon else it.category.icon } ?: Icons.Outlined.Lightbulb, Wash.entries[n % Wash.entries.size]) }) { open = if (s.id in open) open - s.id else open + s.id }
                    Row(Modifier.padding(start = 68.dp, end = 12.dp, bottom = 12.dp)) { if (s.byHand) { if (s.id !in open) Plain("Show them") { open = open + s.id } } else if (all) OnList { m.drop(s.items) } else Plain("Add ${if (s.items.size == 1) "it" else "all ${s.items.size}"} to the list") { m.add(s.items) } }
                }
            }
            if (s.id in open) { items(s.items, key = { s.id + it.path }) { ItemRow(m, it, 16.dp) } }
        }
        if (m.twins == null && steps.isNotEmpty()) item { Doing("Comparing files to find copies") }
    }
}
fun Model.unused(l: Look) = if (!l.seesUse) emptyList() else l.apps.filter { it.app.own && (it.group == AppUse.Group.Never || it.group == AppUse.Group.Tried || it.group == AppUse.Group.Quiet) && !decisions.settled(it.app.path, 0) }

@Composable private fun RowScope.Door(w: Wash, icon: androidx.compose.ui.graphics.vector.ImageVector, t: String, d: String, b: Long, go: () -> Unit) = Column(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(20.dp)).background(w.fill).clickable(onClick = go).padding(16.dp)) {
    Icon(icon, null, Modifier.padding(bottom = 10.dp), tint = w.ink); Text(t, style = MaterialTheme.typography.titleMedium)
    if (b > 0) Text(b.sizeText, style = MaterialTheme.typography.titleLarge); Text(d, color = quiet, style = MaterialTheme.typography.bodySmall)
}

// Ask

@Composable private fun Ask(m: Model) = Needs(m) { _ ->
    var text by rememberSaveable { mutableStateOf("") }; val list = rememberLazyListState(); val focus = LocalFocusManager.current
    val send = { if (text.isNotBlank() && !m.isAsking) { m.ask(text); if (m.hasKey) text = ""; focus.clearFocus() } }
    LaunchedEffect(m.turns.size) { if (m.turns.isNotEmpty()) list.animateScrollToItem(m.turns.size) }
    Column(Modifier.fillMaxSize().imePadding()) {
        LazyColumn(Modifier.weight(1f), list, contentPadding = edge) {
            item {
                Title("Ask", if (m.hasKey) "Claude answers from the names, sizes and dates on this phone. It never sees inside your files. It can suggest things. It can't remove them."
                    else "Silt hands your question to ${if (m.phone.hasClaudeApp) "the Claude app" else "an AI app you choose"}, with a list of what takes space here: names, places, sizes and dates. The answer appears there${if (m.phone.hasClaudeApp) " and uses your subscription" else ""}.")
                if (!m.hasKey) TextButton({ m.go(Page.Settings) }, contentPadding = PaddingValues(0.dp)) { Text("Get answers inside Silt instead") }
                if (m.turns.isEmpty()) listOf("Free 20 GB without touching my photos or chats", "Which apps have I stopped using?", "Which year of camera videos takes the most space?", "What did I download and forget about?", "What in WhatsApp can go?").forEach { q ->
                    Text(q, Modifier.card { m.ask(q) }.padding(16.dp), style = MaterialTheme.typography.bodyLarge)
                }
            }
            items(m.turns) { t ->
                Column(Modifier.padding(top = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(t.question, style = MaterialTheme.typography.titleLarge)
                    val r = t.reply; val e = t.error
                    if (r != null) {
                        SelectionContainer { Text(r.text, style = MaterialTheme.typography.bodyLarge) }
                        if (r.items.isNotEmpty()) {
                            val can = r.items.filter { it.canGo }
                            Row(verticalAlignment = Alignment.CenterVertically) { Text("${count(r.items.size, "thing")}, ${r.items.sumOf { it.bytes }.sizeText}", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall); if (can.isNotEmpty()) { if (can.all { m.covered(it.path) }) OnList { m.drop(can) } else Plain(if (can.size == r.items.size) "Add all to list" else "Add ${can.size} to list") { m.add(can) } } }
                            r.items.forEach { ItemRow(m, it) }
                        }
                    } else if (e != null) { Text(e, color = quiet); Plain("Try again") { m.ask(t.question) } } else Doing("Looking through your phone")
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(text, { text = it }, Modifier.weight(1f), placeholder = { Text(if (m.turns.isEmpty()) "Ask about your phone" else "Ask a follow-up") }, maxLines = 4, shape = RoundedCornerShape(16.dp), colors = OutlinedTextFieldDefaults.colors(unfocusedContainerColor = panel, focusedContainerColor = panel, unfocusedBorderColor = line), keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send), keyboardActions = KeyboardActions(onSend = { send() }))
            Spacer(Modifier.width(8.dp))
            if (m.isAsking) IconButton({ m.stopAsking() }) { Icon(Icons.Outlined.Stop, "Stop") } else FilledIconButton({ send() }, enabled = text.isNotBlank()) { Icon(if (m.hasKey) Icons.AutoMirrored.Outlined.Send else Icons.AutoMirrored.Outlined.OpenInNew, if (m.hasKey) "Ask" else "Ask in the Claude app") }
        }
    }
}

// Settings

@Composable private fun SettingsPage(m: Model) = Column(Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(edge)) {
    var key by remember { mutableStateOf("") }
    Title("Settings")
    Heading("Claude")
    Text("Without a key, questions open in the Claude app and use your subscription.", style = MaterialTheme.typography.bodyLarge); Spacer(Modifier.height(10.dp))
    if (m.hasKey) {
        Text("With your API key, plans and answers appear inside Silt. Anthropic bills each question to the key's account.", color = quiet, style = MaterialTheme.typography.bodyLarge); Spacer(Modifier.height(12.dp)); Plain("Forget the key") { m.forgetKey() }
    } else {
        Text("With an API key, plans and answers appear inside Silt. A key comes from the Claude Console and is billed by use. That is separate from a Claude subscription.", color = quiet, style = MaterialTheme.typography.bodyLarge); Spacer(Modifier.height(12.dp))
        OutlinedTextField(key, { key = it }, Modifier.fillMaxWidth(), label = { Text("API key") }, singleLine = true, shape = RoundedCornerShape(16.dp), colors = OutlinedTextFieldDefaults.colors(unfocusedContainerColor = panel, focusedContainerColor = panel, unfocusedBorderColor = line), visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { m.saveKey(key) }))
        m.keyError?.let { Text(it, Modifier.padding(top = 8.dp)) }; Spacer(Modifier.height(12.dp))
        if (m.checkingKey) Doing("Checking the key") else Main("Save the key", enabled = key.isNotBlank()) { m.saveKey(key) }
    }
    Heading("What Claude gets")
    Text("Names, places, sizes and dates of files, chat files included, and the names of your apps. Only when you ask something. Never what is inside a file.", style = MaterialTheme.typography.bodyLarge)
    Heading("What Silt may see")
    Allowed("All files", m.seesFiles) { m.open(m.phone.filesPage()) }; Allowed("App sizes and use", m.seesUse) { m.open(m.phone.usePage()) }
    Heading("Kept by you")
    Text(if (m.decisions.kept.isEmpty()) "Things you choose to keep are never suggested or removed." else "You chose to keep ${count(m.decisions.kept.size, "thing")}. Silt does not suggest or remove them. Each list shows its own under “You keep these”.", style = MaterialTheme.typography.bodyLarge)
}
@Composable private fun Allowed(t: String, on: Boolean, go: () -> Unit) = Row(Modifier.card(go).heightIn(min = 56.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) { Text(t, Modifier.weight(1f)); Text(if (on) "Allowed" else "Not allowed", color = quiet); Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = quiet) }

// Removed

@Composable private fun Removed(m: Model) {
    var asking by remember { mutableStateOf(false) }; val here = m.trash; val sum = here.sumOf { it.bytes }
    /** Files removed together from one folder come back together. */
    val lumps = remember(here) { here.groupBy { if (it.fromMac) it.trashed else "${it.date} ${it.original.substringBeforeLast('/')}" }.values.flatMap { if (it.size > 3) listOf(it) else it.map(::listOf) } }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = edge) {
        item {
            Title(if (here.isEmpty()) "Removed" else "${sum.sizeText} in Silt's trash", if (here.isEmpty()) "Files you remove with Silt wait here, so you can put them back." else "This space is still in use. Check that nothing is missing, then delete these for good to get it back.")
            if (here.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { Leave("Delete for good…") { asking = true }; if (here.any { !it.fromMac }) Plain("Put all back", Modifier.height(48.dp)) { m.putBack(here.filter { !it.fromMac }) } }
            m.outcome?.let { o ->
                if (o.done.isNotEmpty() || o.freed > 0) Panel(Modifier.padding(top = 16.dp)) { Text(if (o.freed > 1_000_000) "Done, and ${o.freed.sizeText} is free again" else "Done", style = MaterialTheme.typography.titleMedium); o.done.forEach { Text("${it.first}: ${it.second}", color = quiet) } }
                if (o.stayed.isNotEmpty()) Panel(Modifier.padding(top = 16.dp)) { Text("${count(o.stayed.size, "thing")} stayed", style = MaterialTheme.typography.titleMedium); o.stayed.take(30).forEach { Text("${it.first}: ${it.second}", color = quiet) }; if (o.stayed.size > 30) Text("and ${o.stayed.size - 30} more", color = quiet) }
            }
            Spacer(Modifier.height(12.dp))
        }
        items(lumps, key = { it[0].trashed }) { g ->
            val r = g[0]; val folder = r.original.substringBeforeLast('/'); val t = if (g.size > 1) "${g.size.text} files from ${folder.substringAfterLast('/')}" else r.title
            Row(Modifier.card().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Picture(r.trashed, Category.of(Kind.of(r.trashed)), Modifier.size(42.dp))
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) { Text(t, maxLines = 1, overflow = TextOverflow.MiddleEllipsis); Text(if (r.fromMac) "Removed with Silt on your Mac, ${r.bytes.sizeText}" else "${g.sumOf { it.bytes }.sizeText}, removed ${ago(r.date)}", color = quiet, style = MaterialTheme.typography.bodySmall) }
                if (!r.fromMac) Plain("Put back") { m.putBack(g) }
            }
        }
    }
    if (asking) AlertDialog({ asking = false }, { TextButton({ asking = false; m.deleteForGood(here) }, colors = ButtonDefaults.textButtonColors(contentColor = leaving)) { Text("Delete for good") } }, dismissButton = { TextButton({ asking = false }) { Text("Cancel") } },
        title = { Text("Delete ${count(here.size, "thing")} for good?") }, text = { Text("This frees up to ${sum.sizeText} and can't be undone. Only things you removed with Silt are deleted${if (here.any { it.fromMac }) ", including what Silt on your Mac moved here" else ""}.") })
}

// The last stop before anything happens

@Composable private fun Review(m: Model) {
    val all = m.basket; val files = all.filter { it.act == Act.Move }; val caches = all.filter { it.act == Act.ClearCaches }; val apps = all.filter { it.act is Act.Uninstall }
    LaunchedEffect(all.isEmpty()) { if (all.isEmpty() && m.busy == null && m.pages.last() == Page.Review) m.back() }
    Column(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.weight(1f), contentPadding = edge) {
            item {
                Title("Remove ${count(all.size, "thing")}?", listOfNotNull(
                    if (files.isEmpty()) null else "${files.sumOf { it.bytes }.sizeText} of files moves to Silt's trash. You can put it back, and the space is free once you delete it for good.",
                    if (caches.isEmpty()) null else "About ${caches[0].bytes.sizeText} of temporary files is cleared straight away. Android asks you to confirm it.",
                    if (apps.isEmpty()) null else "${count(apps.size, "app")} can't come back with what ${if (apps.size == 1) "it" else "they"} saved. You confirm each one by itself.").joinToString(" "))
            }
            fun section(t: String, l: List<Item>) {
                if (l.isEmpty()) return
                item(key = t) { Row(verticalAlignment = Alignment.Bottom) { Heading(t, Modifier.weight(1f)); Text(l.sumOf { it.bytes }.sizeText, Modifier.padding(bottom = 10.dp), color = quiet) } }
                val lumps = l.groupBy { it.batch ?: it.path }.values.flatMap { if (it.size > 1) listOf(it) else it.map(::listOf) }
                items(lumps, key = { it[0].path }) { g ->
                    val i = g[0]; var show by remember { mutableStateOf(false) }
                    Row(Modifier.card().padding(start = 12.dp, top = 12.dp, bottom = 12.dp)) {
                        Picture(i.path, i.category, Modifier.size(42.dp), i.isFolder)
                        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                            Text(if (g.size > 1) "${g.size.text} files from ${i.batch!!.substringAfterLast('/')}" else i.title); Text(g.sumOf { it.bytes }.sizeText + "  ·  " + (m.look?.inv?.short(if (g.size > 1) i.batch!! else i.path) ?: ""), color = quiet, style = MaterialTheme.typography.bodySmall)
                            Text(if (g.size > 1) "You lose them unless you have other copies." else i.effect, color = quiet, style = MaterialTheme.typography.bodyMedium)
                            if (g.size > 1) { TextButton({ show = !show }, contentPadding = PaddingValues(0.dp)) { Text(if (show) "Hide the names" else "Show every name") }; if (show) Text(g.joinToString("\n") { it.path.removePrefix(i.batch!! + "/") }, color = quiet, style = MaterialTheme.typography.bodySmall) }
                        }
                        IconButton({ m.drop(g) }) { Icon(Icons.Outlined.Close, "Take ${i.title} off the list", Modifier.size(20.dp), tint = quiet) }
                    }
                }
            }
            section("No way back from these", apps); section("Cleared straight away", caches)
            Category.entries.forEach { c -> section(c.title, files.filter { it.category == c }) }
        }
        Hair()
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp).navigationBarsPadding(), horizontalArrangement = Arrangement.spacedBy(10.dp)) { Plain("Clear the list", Modifier.height(48.dp)) { m.clear() }; Leave("Remove", Modifier.weight(1f), all.isNotEmpty()) { m.remove() } }
    }
}

// One thing

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun About(m: Model, i: Item) = ModalBottomSheet({ m.focus = null }, sheetState = rememberModalBottomSheetState(true), containerColor = panel) {
    val inv = m.look?.inv ?: return@ModalBottomSheet; val node = inv.node(i.path); val app = i.app; val n = m.note(i.path)
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        val seen = !i.isFolder && app == null && Kind.of(i.path) in listOf(Kind.Image, Kind.Video)
        if (seen) Picture(i.path, i.category, Modifier.fillMaxWidth().height(200.dp).clickable { m.openPath(i.path, false) }, px = 800, glyph = 40.dp, fit = true)
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (!seen) { Picture(i.path, i.category, Modifier.size(56.dp), i.isFolder, glyph = 28.dp); Spacer(Modifier.width(14.dp)) }
            Column { Text(i.title, style = MaterialTheme.typography.titleLarge, maxLines = 3, overflow = TextOverflow.Ellipsis); Text(i.bytes.sizeText, style = MaterialTheme.typography.titleMedium) }
        }
        if (app == null && i.path != CACHES) SelectionContainer { Text(inv.short(i.path), color = quiet, style = MaterialTheme.typography.bodyMedium) }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) { Icon(if (i.byHand && i.verdict != Verdict.Keep) Icons.Outlined.TouchApp else i.verdict.icon, null, Modifier.size(18.dp)); Text(if (i.byHand && i.verdict != Verdict.Keep) if (i.verdict == Verdict.Safe) "Rebuilds itself, but only you can clear it" else "Only you can clear this" else i.verdict.label, style = MaterialTheme.typography.titleSmall) }
        Fact("What it is", n?.what ?: i.what); Fact(if (i.verdict == Verdict.Keep) "If it were gone" else if (i.byHand) "If you clear it" else "If you remove it", n?.effect ?: i.effect)
        i.how?.let { Fact("What you can do", it) }; i.note?.let { Fact("Good to know", it) }
        if (app != null && !i.byHand) m.look?.apps?.firstOrNull { it.app.id == app }?.let { u -> if (m.look!!.seesUse) Fact("How you use it", u.evidence) } else i.changed?.let { Fact("Last changed", ago(it).replaceFirstChar(Char::uppercase)) }
        if (n != null) Text("Explained by Claude. It can be wrong.", color = quiet, style = MaterialTheme.typography.bodySmall)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!i.whole) Main("Look through it", Modifier.fillMaxWidth()) { m.look?.sets?.firstOrNull { it.path == i.path }?.let { m.go(Page.OneSet(it.id)) } ?: m.openMap(i.path) }
            if (i.canGo) { if (m.inBasket(i)) Plain("Take off the list", Modifier.fillMaxWidth().height(48.dp)) { m.drop(listOf(i)) } else Leave(if (m.covered(i.path)) "On the list with its folder" else "Add to list", Modifier.fillMaxWidth(), !m.covered(i.path)) { m.askAgain(i.path); m.add(listOf(i)); m.focus = null } }
            if (i.byHand && i.verdict != Verdict.Keep) Main("Clear it on its page", Modifier.fillMaxWidth()) { m.openData(app!!) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val w = Modifier.weight(1f).height(48.dp)
                if (app != null) { if (!i.byHand) Plain("Open its page", w) { m.openApp(app) } } else if (i.path != CACHES) { Plain(if (i.isFolder) "Open folder" else "Open", w) { m.openPath(i.path, i.isFolder) }; if (i.isFolder) Plain("Show on map", w) { m.openMap(i.path) } }
            }
            Plain("Ask Claude about this", Modifier.fillMaxWidth().height(48.dp), !m.isAsking) { m.focus = null; m.ask("Tell me about ${inv.short(i.path)} (${i.title}). What is it, do I still need it, and what happens if I remove it?") }
        }
        if (node != null && node.isDir && node.children.isNotEmpty()) {
            Text("Largest things inside", style = MaterialTheme.typography.titleSmall)
            node.children.take(8).forEach { c -> Row(Modifier.fillMaxWidth().clickable { m.item(i.path + "/" + c.name)?.let { m.focus = it } }.padding(vertical = 8.dp)) { Text(c.name, Modifier.weight(1f).padding(end = 12.dp), maxLines = 1, overflow = TextOverflow.MiddleEllipsis); Text(c.size.sizeText, color = quiet) } }
            if (node.children.size > 8) Text("and ${(node.children.size - 8).text} more", color = quiet)
        }
    }
}
@Composable private fun Fact(t: String, s: String) { if (s.isNotEmpty()) Column { Text(t, style = MaterialTheme.typography.titleSmall); Text(s, color = quiet, style = MaterialTheme.typography.bodyLarge) } }
