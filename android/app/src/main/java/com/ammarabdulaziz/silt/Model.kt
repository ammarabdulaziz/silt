package com.ammarabdulaziz.silt

import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.ammarabdulaziz.silt.core.*
import kotlinx.coroutines.*

enum class Tab { Overview, Ask, Map, Removed }
sealed interface Page {
    data object Tabs : Page
    data object Big : Page
    data object Sets : Page
    data class OneSet(val id: String) : Page
    data object Apps : Page
    data object Twins : Page
    data class Kind(val c: Category) : Page
    data object Review : Page
    data object Settings : Page
}

/** Everything one scan gave. A change makes a new one, so pages never read half a change. */
class Look(val inv: Inventory, val big: List<BigFile>, val sets: List<FileSet>, val apps: List<AppUse>, val seesUse: Boolean)

class Turn(val question: String) { var reply by mutableStateOf<Reply?>(null); var error by mutableStateOf<String?>(null) }
/** One app about to go for good. */
class Sure(val item: Item, val answer: CompletableDeferred<Boolean>)
class Outcome(val moved: List<Removal>, val done: List<Pair<String, String>>, val stayed: List<Pair<String, String>>, val freed: Long)

class Model(app: Application) : AndroidViewModel(app) {
    val phone = Phone(app); private val store = Store(app); private val bin = Trash(PhoneDisk)
    /** Shows a page of Android's and waits until the user is back. */
    var launch: (suspend (Intent) -> Int)? = null

    var tab by mutableStateOf(Tab.Overview)
    var pages by mutableStateOf(listOf<Page>(Page.Tabs)); private set
    fun go(p: Page) { focus = null; if (pages.last() != p) pages = pages + p }
    fun back() { if (pages.size > 1) pages = pages.dropLast(1) }
    fun home(t: Tab) { focus = null; pages = listOf(Page.Tabs); tab = t }

    var seesFiles by mutableStateOf(phone.seesFiles()); private set
    var seesUse by mutableStateOf(phone.seesUse()); private set
    var skippedUse by mutableStateOf(store.skippedUse); private set
    fun skipUse() { skippedUse = true; store.skippedUse = true }
    var free by mutableLongStateOf(0); private set
    var total by mutableLongStateOf(0); private set

    var scanning by mutableStateOf(false); private set
    var filesSeen by mutableIntStateOf(0); private set
    var bytesSeen by mutableLongStateOf(0); private set
    var scanError by mutableStateOf<String?>(null); private set
    var look by mutableStateOf<Look?>(null); private set
    var twins by mutableStateOf<List<TwinGroup>?>(null); private set
    var steps by mutableStateOf<List<Step>>(emptyList()); private set
    private var walker: Walker? = null; private var comparing: Job? = null

    var basket by mutableStateOf<List<Item>>(emptyList()); private set
    var decisions by mutableStateOf(store.decisions); private set
    var focus by mutableStateOf<Item?>(null)
    /** One line shown for a moment at the bottom. */
    var say by mutableStateOf<String?>(null)
    var mapPath by mutableStateOf(HOME)
    /** Which copy of each set stays, where the user chose another one. */
    var keeps by mutableStateOf<Map<String, String>>(emptyMap()); private set

    var trash by mutableStateOf<List<Removal>>(emptyList()); private set
    var busy by mutableStateOf<String?>(null); private set
    var sure by mutableStateOf<Sure?>(null); private set
    var outcome by mutableStateOf<Outcome?>(null)

    private var engine: Claude? = store.key?.let { Claude(it) }
    var hasKey by mutableStateOf(engine != null); private set
    var checkingKey by mutableStateOf(false); private set
    var keyError by mutableStateOf<String?>(null); private set
    private var notes = store.notes
    var plan by mutableStateOf<Pair<String, List<Step>>?>(null); private set
    var planning by mutableStateOf(false); private set
    var planError by mutableStateOf<String?>(null); private set
    var describing by mutableStateOf(false); private set
    var describeError by mutableStateOf<String?>(null); private set
    val turns = mutableStateListOf<Turn>()
    private var asking: Job? = null
    val isAsking get() = turns.lastOrNull()?.let { it.reply == null && it.error == null } ?: false

    /** Called whenever Silt comes to the front. Looks at permission and the trash. Never scans. */
    fun wake() {
        seesFiles = phone.seesFiles(); seesUse = phone.seesUse()
        viewModelScope.launch { readRoom(); if (seesFiles && busy == null) trash = io { bin.present() } }
        pageApp?.let { id -> pageApp = null; viewModelScope.launch { delay(400); if (look != null && busy == null && !scanning) { update(emptyList(), true); focus = focus?.let { f -> look?.inv?.listed(f.path) ?: f.takeIf { exists(it.path) } } } } }
    }
    private suspend fun <T> io(f: suspend CoroutineScope.() -> T) = withContext(Dispatchers.IO, f)
    private suspend fun readRoom() { val (f, t) = io { phone.room() }; free = f; total = t }

    // Scanning

    fun scan() {
        if (scanning || !phone.seesFiles()) return
        val w = Walker(PhoneDisk, HOME); walker = w; scanning = true; scanError = null; filesSeen = 0; bytesSeen = 0
        viewModelScope.launch {
            val tick = launch { while (true) { filesSeen = w.files.get(); bytesSeen = w.bytes.get(); delay(100) } }
            try {
                comparing?.cancel(); val done = io { val apps = async { phone.apps() }; val since = phone.since(); val root = w.walk(); build(root, apps.await(), since, phone.installers(root)) }
                look = done; twins = null; plan = null; keeps = emptyMap(); mapPath = HOME; basket = basket.filter { exists(it.path) }; trash = io { bin.present() }; readRoom(); suggestAgain(); compare()
            } catch (_: CancellationException) {} catch (_: Exception) { scanError = "The scan stopped early. Try again." }
            finally { tick.cancel(); scanning = false; walker = null }
        }
    }
    fun stopScan() { walker?.stop() }

    private fun build(root: Node, apps: List<AppInfo>, since: Long?, installers: Map<String, String>): Look {
        val (f, t) = phone.room(); val inv = Inventory.make(HOME, root, apps, since, f, t, installers).with(notes); val g = inv.guard(emptyList())
        return Look(inv, BigFile.find(inv, g), FileSet.find(inv, g), AppUse.find(inv), phone.seesUse())
    }
    private fun compare() {
        val root = look?.inv?.root ?: return
        comparing?.cancel(); twins = null
        comparing = viewModelScope.launch { val t = runCatching { runInterruptible(Dispatchers.IO) { Twins.find(PhoneDisk, root) } }; ensureActive(); twins = t.getOrDefault(emptyList()); tidyTwins(); suggestAgain() }
    }
    private fun guard() = look!!.inv.guard(decisions.paths)
    private fun suggestAgain() { val l = look ?: return; steps = suggest(l.inv, guard(), twins ?: emptyList(), if (l.seesUse) l.apps else emptyList()) }
    fun exists(path: String): Boolean = look?.inv?.let { it.listed(path) != null || it.node(path) != null } ?: false
    private fun tidyTwins() { twins = twins?.mapNotNull { g -> val p = g.paths.filter { exists(it) }; if (p.size == g.paths.size) g else if (p.size < 2) null else TwinGroup(p, g.bytes, g.isFolder, g.kind, g.changed) } }

    /** Measures only what changed. */
    private suspend fun update(paths: List<String>, appsToo: Boolean) {
        val l = look ?: return readRoom()
        look = io {
            val root = l.inv.root.copy(); val w = Walker(PhoneDisk, HOME)
            for (p in paths + "$HOME/.Silt") w.refresh(root, p); root.total()
            build(root, if (appsToo) phone.apps() else l.inv.apps, l.inv.since, l.inv.installers)
        }
        readRoom(); tidyTwins(); basket = basket.filter { exists(it.path) }
        plan = plan?.let { (s, p) -> s to p.mapNotNull { x -> val i = x.items.filter { exists(it.path) }; if (i.isEmpty()) null else x.copy(items = i) } }
        var at = mapPath; while (at != HOME && at != "apps" && look!!.inv.node(at) == null) at = at.substringBeforeLast('/'); mapPath = at
        suggestAgain()
    }

    // The list of things to remove

    fun covered(path: String) = basket.any { covers(it.path, path) }
    fun inBasket(i: Item) = basket.any { it.path == i.path }
    val basketBytes get() = basket.sumOf { it.bytes }
    fun add(items: List<Item>) {
        val g = guard(); var refused: String? = null; var b = basket
        for (i in items) {
            if (!i.canGo) continue
            val r = g.check(i.path); if (r != null) { refused = "${i.title} stays. ${r.text}"; continue }
            if (b.any { covers(it.path, i.path) }) continue
            b = b.filter { !covers(i.path, it.path) } + i
        }
        basket = b; say = refused
    }
    fun drop(items: List<Item>) { val p = items.map { it.path }.toSet(); basket = basket.filter { it.path !in p } }
    fun clear() { basket = emptyList() }
    fun toggle(items: List<Item>) { val can = items.filter { it.canGo }; if (can.all { covered(it.path) }) drop(can) else add(can) }

    fun keep(id: String, bytes: Long) { basket = basket.filter { !covers(it.path, id) && !covers(id, it.path) }; decisions = decisions.keep(id, bytes); store.decisions = decisions; suggestAgain() }
    fun askAgain(id: String) { decisions = decisions.forget(id); store.decisions = decisions; suggestAgain() }
    fun keepCopy(g: TwinGroup, path: String) { basket = basket.filter { it.twinOf == null || it.path !in g.paths }; keeps = keeps + (g.id to path) }
    fun extras(g: TwinGroup): List<Item> { val l = look ?: return emptyList(); val k = keeps[g.id]?.takeIf { it in g.paths } ?: g.keep; return Twins.extras(g, l.inv, guard(), k) }
    fun item(path: String): Item? = look?.inv?.let { it.item(path, it.guard(emptyList())) ?: it.holder(path) }
    /** Files picked one by one from a set. */
    fun pick(set: FileSet, files: List<Node>) { val l = look ?: return; val g = guard(); add(files.mapNotNull { l.inv.item(it.path, g)?.copy(batch = set.path, effect = Inventory.LOSE) }) }

    // Removing

    private suspend fun android(i: Intent): Int? = try { launch?.invoke(i) } catch (_: ActivityNotFoundException) { null } catch (_: SecurityException) { null }

    fun remove() {
        val l = look ?: return; if (busy != null) return
        val list = basket; val files = list.filter { it.act == Act.Move }; val caches = list.firstOrNull { it.act == Act.ClearCaches }; val apps = list.filter { it.act is Act.Uninstall }
        viewModelScope.launch {
            busy = "Starting"; outcome = null; val before = io { phone.room().first }
            val done = ArrayList<Pair<String, String>>(); val stayed = ArrayList<Pair<String, String>>(); var moved = emptyList<Removal>()
            try {
                if (files.isNotEmpty()) { busy = "Moving files"; val g = guard(); val (m, s) = io { bin.remove(files, l.inv, g) { n -> busy = "Moved $n of ${files.size}" } }; moved = m; stayed += s.map { it.first.title to it.second.text } }
                if (caches != null) {
                    busy = "Clearing temporary files"
                    val had = l.inv.apps.sumOf { it.outer }
                    if (android(phone.clearCaches()) != android.app.Activity.RESULT_OK) stayed += caches.title to Refusal.Said.text
                    else { // Android says yes even when it cleared nothing, so measure.
                        val left = io { phone.apps() }.sumOf { it.outer }
                        if (left < had) done += caches.title to "${(had - left).sizeText} cleared" else stayed += caches.title to "Android did not clear them."
                    }
                }
                for (a in apps) {
                    val id = (a.act as Act.Uninstall).id; busy = "Uninstalling ${a.title}"
                    guard().check(a.path)?.let { stayed += a.title to it.text; continue }
                    val s = Sure(a, CompletableDeferred()); sure = s; val yes = s.answer.await(); sure = null
                    if (yes) android(phone.uninstall(id))
                    // What counts is whether the app is gone, not what the dialog reported.
                    var n = 0; while (yes && phone.has(id) && n++ < 8) delay(250)
                    if (!phone.has(id)) done += a.title to "uninstalled" else stayed += a.title to if (yes) "It is still installed." else Refusal.Said.text
                }
            } finally {
                sure = null
                withContext(NonCancellable) {
                    busy = "Measuring again"; basket = emptyList()
                    update(moved.map { it.original }, caches != null || apps.isNotEmpty()); trash = io { bin.present() }
                    outcome = Outcome(moved, done, stayed, if (done.isEmpty()) 0 else maxOf(0, free - before)); busy = null; home(Tab.Removed)
                }
            }
        }
    }
    fun answer(yes: Boolean) { sure?.answer?.complete(yes) }

    fun putBack(list: List<Removal>) = work("Putting back") {
        val bad = io { bin.putBack(list) }; outcome = null
        if (bad.isNotEmpty()) outcome = Outcome(emptyList(), emptyList(), bad.map { it.first.title to it.second }, 0) else say = if (list.size == 1) "${list[0].title} is back" else "${count(list.size, "thing")} are back"
        val back = list - bad.map { it.first }.toSet(); update(back.map { it.original }, false); if (back.isNotEmpty() && look != null) compare()
    }
    fun deleteForGood(list: List<Removal>) = work("Deleting") {
        val before = free; val bad = io { bin.deleteForGood(list) { n -> busy = "Deleted $n of ${list.size}" } }; update(emptyList(), false)
        outcome = Outcome(emptyList(), emptyList(), bad.map { it.title to "The phone would not delete it." }, maxOf(0, free - before))
    }
    private fun work(what: String, f: suspend () -> Unit) {
        if (busy != null) return
        busy = what; viewModelScope.launch { try { f(); trash = io { bin.present() } } finally { busy = null } }
    }

    // Other pages of the phone

    private var pageApp: String? = null
    fun open(i: Intent) { viewModelScope.launch { if (android(i) == null) say = "No app on the phone can open this." } }
    fun openPath(path: String, folder: Boolean) = open(phone.open(path, folder))
    fun openData(id: String) { pageApp = id; open(phone.dataPage(id)) }
    fun openApp(id: String) { pageApp = id; open(phone.appPage(id)) }
    fun openMap(path: String) { mapPath = path; home(Tab.Map) }

    // Claude

    fun saveKey(k: String) {
        val key = k.trim(); if (key.isEmpty() || checkingKey) return
        checkingKey = true; keyError = null
        viewModelScope.launch {
            val c = Claude(key)
            try { c.check(); store.key = key; engine = c; hasKey = true } catch (e: AIError) { keyError = e.message } finally { checkingKey = false }
        }
    }
    fun forgetKey() { store.key = null; engine = null; hasKey = false; plan = null }

    private fun advisor(): Advisor { val l = look!!; return Advisor(l.inv, guard(), twins ?: emptyList(), l.big.mapNotNull { it.item }) }
    fun makePlan() {
        val e = engine ?: return; if (planning || look == null) return
        planning = true; planError = null
        viewModelScope.launch { try { plan = advisor().let { a -> io { a.plan(e) } } } catch (x: AIError) { planError = x.message } finally { planning = false } }
    }
    fun ask(q: String) {
        val question = q.trim(); if (question.isEmpty() || look == null) return
        val e = engine ?: return handOver(question)
        asking?.cancel(); turns.removeAll { it.reply == null && it.question == question }
        val past = turns.mapNotNull { t -> t.reply?.let { t.question to it.text } }; val t = Turn(question); turns.add(t); home(Tab.Ask)
        asking = viewModelScope.launch { try { val a = advisor(); t.reply = io { a.chat(e, question, past) } } catch (x: AIError) { t.error = x.message } catch (x: CancellationException) { t.error = "Stopped."; throw x } catch (_: org.json.JSONException) { t.error = "The answer could not be read. Try again." } }
    }
    fun stopAsking() { asking?.cancel() }
    /** Uses the subscription: the Claude app gets the question with the list, and shows the answer itself. */
    fun handOver(q: String) { if (look != null) { val t = advisor().message(q); open(phone.askClaudeApp(t)) } }

    private fun describe(f: suspend (Claude) -> Map<String, Note>) {
        val e = engine ?: return; if (describing) return
        describing = true; describeError = null
        viewModelScope.launch {
            try {
                val got = io { f(e) }; notes = (notes + got).entries.toList().takeLast(600).associate { it.key to it.value }; store.notes = notes
                look = look?.let { Look(it.inv.with(notes), it.big, it.sets, it.apps, it.seesUse) }
            } catch (x: AIError) { describeError = x.message } catch (_: org.json.JSONException) { describeError = "The answer could not be read. Try again." } finally { describing = false }
        }
    }
    fun note(path: String) = notes[path]
    fun describeFiles() { val l = look ?: return; val a = advisor(); describe { a.files(it, l.big.filter { b -> b.standing == BigFile.Standing.Alone && b.path !in notes }.mapNotNull { b -> b.item }.take(40)) } }
    fun describeApps() { val l = look ?: return; val a = advisor(); describe { a.apps(it, l.apps.filter { u -> u.app.own && u.group != AppUse.Group.Used && u.app.path !in notes }.take(40), l.apps.filter { u -> u.group == AppUse.Group.Used }.take(60)) } }
    fun describeFolders() { val l = look ?: return; val a = advisor(); describe { a.explain(it, l.inv.items.filter { i -> !i.known && i.path !in notes }.take(25)) } }
}
