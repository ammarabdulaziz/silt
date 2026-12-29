import AppKit
import SiltCore
import SwiftUI

typealias Category = SiltCore.Category

enum Page: Hashable { case overview, ask, map, big, sets, apps, twins, category(Category), removed }

struct Turn: Identifiable { let id = UUID(); let question: String; var reply: Reply?; var error: String? }

/// Everything the pages show about one device.
struct Found: @unchecked Sendable {
    var inv: Inventory, rail: Guardrail, big: [BigFile], sets: [FileSet], apps: [AppUse]
    static func make(_ inv: Inventory, chosen: [String], rail: ([String]) -> Guardrail, apps find: (Inventory, Guardrail) -> [AppUse]) -> Found {
        var i = inv, rail = rail(i.items.filter { $0.verdict == .keep }.map(\.path))
        let big = BigFiles.find(in: i, rail: rail), sets = FileSets.find(in: i, rail: rail), apps = find(i, rail)
        // So the lists and the AI know which apps sit unused.
        let unused = Dictionary(apps.filter { $0.group == .never || $0.group == .tried }.map { ($0.id, evidence($0)) }, uniquingKeysWith: { a, _ in a })
        for k in i.items.indices { if let n = unused[i.items[k].path] { i.items[k].note = n } }
        if i.phone != nil { let known = Set(i.items.map(\.path)); i.also = big.compactMap { $0.standing == .alone && !known.contains($0.path) ? $0.item : nil } }
        rail.chosen = chosen
        return Found(inv: i, rail: rail, big: big, sets: sets, apps: apps)
    }
}

/// One for the Mac and one for the phone. They share the pages and nothing else.
@MainActor final class Model: ObservableObject {
    let onPhone: Bool
    init(onPhone: Bool = false) {
        self.onPhone = onPhone; notes = NoteStore.load(phone: onPhone)
        // A phone's own lists are loaded when it is found.
        decisions = onPhone ? Decisions() : Decisions.load(); removed = onPhone ? [] : Ledger.load()
        if onPhone { disk = (0, 1) }
    }
    @Published var phone: Phone?
    @Published var links: [PhoneLink] = []
    @Published var connection = Connection.looking
    @Published var scanError: String?
    @Published var removing = false
    /// The file on its way from the phone to be looked at.
    @Published var fetching: String?
    /// Removed things that are still in Silt's trash on the phone.
    @Published var waiting: Set<String> = []
    /// Whether the phone has said what is still in Silt's trash since it was connected.
    var settled = false
    /// What the last removal did that has no way back, and the space it gave.
    @Published var lastDone: [Item] = []
    @Published var lastFreed: Int64 = 0
    var chosenPhone: String?, reading: PhoneReading?, phoneRules: PhoneRules?, gone: [String] = []

    @Published var page: Page = .overview
    @Published var inv: Inventory?
    @Published var twins: [TwinGroup]?
    @Published var scanning = false
    @Published var filesSeen = 0
    @Published var bytesSeen: Int64 = 0
    @Published var disk = Disk.capacity()
    /// How much of it is in use, from 0 to 1.
    var full: Double { disk.total > 0 ? Double(disk.total - disk.free) / Double(disk.total) : 0 }

    @Published var steps: [Step] = []
    @Published var plan: (summary: String, steps: [Step])?
    @Published var planning = false
    @Published var planError: String?
    @Published var turns: [Turn] = []
    @Published var draft = ""

    @Published var focus: Item?
    @Published var mapPath: String?
    @Published var basket: [Item] = [] { didSet { listed = PathSet(basket.map(\.path)) } }
    private var listed = PathSet([])
    @Published var big: [BigFile] = []
    @Published var sets: [FileSet] = []
    @Published var apps: [AppUse] = []
    @Published var openSet: FileSet?
    @Published var decisions: Decisions
    @Published var notes: [String: Note]
    @Published var describing = false
    @Published var describeError: String?
    /// Apps shown in Finder because only Finder can remove them.
    @Published var handed: Set<String> = []
    /// Apps that left through Finder and what they left behind.
    @Published var leftBehind: [AppUse] = []
    @Published var refusal: String?
    @Published var reviewing = false
    @Published var removed: [Removal]
    @Published var lastBatch: [String] = []
    @Published var lastFailed: [(title: String, reason: String)] = []
    @Published var setup = false
    @AppStorage("engine") var engineName = ""

    private(set) var rail = Guardrail()
    private(set) var kept: [String] = []
    var job: Task<Void, Never>?
    private var chatJob: Task<Void, Never>?

    var kind: EngineKind { EngineKind(rawValue: engineName) ?? .off }
    var engine: Engine? { switch kind { case .claude: return ClaudeEngine(); case .onDevice: return OnDeviceEngine(); case .off: return nil } }
    var engineLabel: String { kind == .onDevice ? "the on-device model" : "Claude" }
    var shown: [Step] {
        let kept = decisions.paths
        return suggested.compactMap { s in
            var s = s; let had = !s.items.isEmpty
            s.items.removeAll { i in kept.contains { $0 == i.path || $0.hasPrefix(i.path + "/") } }
            return had && s.items.isEmpty ? nil : s
        }
    }
    private var suggested: [Step] {
        guard let p = plan else { return steps }
        // The restart tip is a fact Silt measured, so it stays whatever the AI says.
        return p.steps + steps.filter { $0.id == "restart" || ($0.id == "twins" && !p.steps.contains { $0.items.contains { $0.twinOf != nil } }) }
    }

    /// Silt never scans by itself. It waits until the user asks.
    func start() { if engineName.isEmpty { setup = true } }

    // MARK: Scanning

    func scan() {
        guard !scanning, !removing else { return }
        job?.cancel()
        if onPhone { scanPhone(); return }
        scanning = true; plan = nil; planError = nil; twins = nil; steps = []; basket = []; focus = nil; mapPath = nil; openSet = nil; handed = []; leftBehind = []
        let scanner = Scanner(), notes = notes, chosen = decisions.paths
        let ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.filesSeen = scanner.filesSeen; self?.bytesSeen = scanner.bytesSeen }
        }
        job = Task {
            let f = await Task.detached(priority: .userInitiated) { () -> Found in
                var i = Survey.run(scanner: scanner)
                i.checkInstallers()
                i.mark(with: Guardrail())
                i.apply(notes)
                return Found.make(i, chosen: chosen, rail: { Guardrail(kept: $0) }, apps: { AppUses.find(in: $0, rail: $1) })
            }.value
            ticker.invalidate()
            take(f); scanning = false; disk = Disk.capacity()
            steps = Advice.steps(f.inv, twins: [], apps: apps)
            let t = await Task.detached(priority: .userInitiated) {
                Duplicates.find(in: f.inv.roots[0], excluding: Set(f.inv.items.filter { $0.category == .dev }.map(\.path)))
            }.value
            twins = t; steps = Advice.steps(f.inv, twins: t, apps: apps)
            await think()
        }
    }
    func take(_ f: Found) {
        rail = f.rail; kept = f.inv.items.filter { $0.verdict == .keep }.map(\.path)
        big = f.big; sets = f.sets; apps = f.apps; inv = f.inv
    }
    func think() async {
        async let a: Void = makePlan()
        async let b: Void = explainUnknown()
        _ = await (a, b)
    }

    func makePlan() async {
        guard let inv, let engine, kind == .claude, !planning else { return }
        planning = true; planError = nil
        do { plan = try await Advisor(engine: engine, inventory: inv, twins: twins ?? []).plan(rail: rail) } catch { planError = error.localizedDescription }
        planning = false
    }

    private func explainUnknown() async {
        guard let snapshot = inv, let engine, kind == .claude else { return }
        let ask = Array(snapshot.items.filter { !$0.known && $0.bytes > 50_000_000 }.prefix(40))
        guard !ask.isEmpty, let new = try? await Advisor(engine: engine, inventory: snapshot, twins: []).explain(ask) else { return }
        take(new)
    }

    private func take(_ new: [String: Note]) {
        notes.merge(new) { $1 }; NoteStore.save(notes, phone: onPhone)
        inv?.apply(new)
        if let f = focus, let i = inv?.items.first(where: { $0.path == f.path }), f.twinOf == nil { focus = i }
    }

    // MARK: Asking

    func ask(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        page = .ask; draft = ""
        let turn = Turn(question: q); turns.append(turn)
        guard let inv else { answer(turn.id, nil, onPhone ? "Silt has not finished looking at your phone. Ask again when it has." : "Silt is still looking at your disk. Ask again when it finishes."); return }
        guard let engine else { answer(turn.id, nil, "No AI is set up. Choose one in Settings."); return }
        let history = turns.compactMap { t in t.reply.map { (t.question, $0.text) } }
        let advisor = Advisor(engine: engine, inventory: inv, twins: twins ?? []), rail = rail
        chatJob = Task {
            do { let r = try await advisor.chat(q, history: history, rail: rail); answer(turn.id, r, nil) }
            catch { answer(turn.id, nil, Task.isCancelled ? "Stopped." : error.localizedDescription) }
        }
    }
    var asking: Bool { turns.last.map { $0.reply == nil && $0.error == nil } ?? false }
    func stopAsking() { chatJob?.cancel() }
    private func answer(_ id: UUID, _ r: Reply?, _ e: String?) {
        guard let k = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[k].reply = r; turns[k].error = e
    }

    // MARK: The list of things to remove

    func inBasket(_ i: Item) -> Bool { basket.contains { $0.path == i.path } }
    func covered(_ path: String) -> Bool { listed.covers(path) }
    var basketBytes: Int64 { basket.reduce(0) { $0 + $1.bytes } }

    func add(_ items: [Item]) {
        var said: String?
        for i in items where !covered(i.path) {
            if i.verdict == .keep { said = said ?? "\(i.title) stays. \(i.how ?? i.effect)"; continue }
            if !i.whole { said = said ?? "\(i.title) stays. \(Refusal.pick)"; continue }
            do { try rail.check(i.path, quick: true) } catch { said = said ?? "\(i.title) stays. \(error)"; continue }
            if let other = i.twinOf, covered(other) { said = said ?? "\(i.title) stays, because its other copy is already on the list."; continue }
            // Whatever was kept because of this file has to be rethought if this one goes.
            if let t = basket.first(where: { $0.twinOf == i.path || ($0.twinOf?.hasPrefix(i.path + "/") ?? false) }) { said = said ?? "\(i.title) stays, because it is the copy kept for \(t.title)."; continue }
            basket.removeAll { $0.path.hasPrefix(i.path + "/") }
            basket.append(i)
        }
        refusal = said
    }

    /// Adds files picked inside a set. There can be thousands, so the checks run in the background.
    func add(_ files: [SetFile], from set: FileSet) async {
        let rail = rail, inv = inv, fresh = files.filter { !covered($0.path) }
        let ok = await Task.detached(priority: .userInitiated) { FileSets.items(fresh, from: set, rail: rail, in: inv) }.value
        basket.append(contentsOf: ok.filter { !covered($0.path) })
        refusal = ok.count < fresh.count ? "\(fresh.count - ok.count) of these files stay, because something else uses them." : nil
    }

    // MARK: Deciding one at a time

    func keep(_ id: String, bytes: Int64) {
        decisions.keep(id, bytes: bytes); decided()
        basket.removeAll { $0.path == id || id.hasPrefix($0.path + "/") }
    }
    func askAgain(_ id: String) { decisions.forget(id); decided() }
    private func decided() { decisions.save(phone?.serial); rail.chosen = decisions.paths }

    var toDecide: [BigFile] { big.filter { $0.standing == .alone && !decisions.settled($0.id, bytes: $0.bytes) } }
    var setsToDecide: [FileSet] { sets.filter { $0.keeper == nil && $0.sort != .cache && !decisions.settled($0.id, bytes: $0.bytes) } }
    var appsToDecide: [AppUse] { apps.filter { ($0.group == .never || $0.group == .tried) && !$0.shortcut && $0.item.verdict != .keep && !decisions.settled($0.id, bytes: 0) } }

    /// Finder is the only one that can ask for the password these apps need.
    func handToFinder(_ u: AppUse) { handed.insert(u.id); reveal(u.id) }
    func checkHanded() {
        let gone = handed.filter { FileID.of($0) == nil }
        guard !gone.isEmpty else { return }
        leftBehind += apps.filter { gone.contains($0.id) && !$0.data.isEmpty }
        handed.subtract(gone); forget(Array(gone)); disk = Disk.capacity()
    }

    func describeApps() async {
        let rare = apps.filter { $0.group != .used && !$0.shortcut && notes[$0.id] == nil }, used = apps.filter { $0.group == .used && !$0.shortcut }
        await describe(rare.isEmpty) { try await $0.describe(Array(rare.prefix(50)), beside: used) }
    }
    func describeFiles() async {
        let ask = toDecide.filter { notes[$0.id] == nil }.compactMap(\.item)
        await describe(ask.isEmpty) { try await $0.describe(Array(ask.prefix(50))) }
    }
    private func describe(_ nothing: Bool, _ job: (Advisor) async throws -> [String: Note]) async {
        guard !nothing, !describing, kind == .claude, let engine, let inv else { return }
        describing = true; describeError = nil
        do { notes.merge(try await job(Advisor(engine: engine, inventory: inv, twins: []))) { $1 }; NoteStore.save(notes, phone: onPhone) } catch { describeError = error.localizedDescription }
        describing = false
    }
    func drop(_ items: [Item]) { let p = Set(items.map(\.path)); basket.removeAll { p.contains($0.path) } }
    func toggle(_ i: Item) { inBasket(i) ? drop([i]) : add([i]) }

    func focus(path: String) {
        guard let inv else { return }
        if let i = inv.items.first(where: { $0.path == path }) { focus = i; return }
        if let i = inv.item(at: path, rail: rail) { focus = i; return }
        guard let n = inv.node(path) else { return }
        let holder = inv.items.filter { path.hasPrefix($0.path + "/") }.max { $0.path.count < $1.path.count }
        var i = Item(path: path, title: n.name, category: holder?.category ?? .system, bytes: n.size, ownBytes: 0, changed: n.changedDate, verdict: .keep,
                     what: holder.map { "Part of \($0.title). \($0.what)" } ?? "A folder with \(n.files.formatted()) files.", effect: holder?.effect ?? "")
        i.how = holder?.how ?? "Open it to see what is inside and pick single things."
        i.isFolder = n.isDir
        focus = i
    }

    func remove(_ items: [Item]) async {
        if onPhone { await removeFromPhone(items); return }
        let kept = kept, chosen = decisions.paths
        let out = await Task.detached(priority: .userInitiated) { () -> Outcome in
            var rail = Guardrail(kept: kept); rail.chosen = chosen
            return Remover.remove(items, rail: rail)
        }.value
        for r in out.removed { if let k = sets.firstIndex(where: { $0.path == r.batch }) { sets[k].count -= 1; sets[k].bytes -= r.bytes } }
        removed.insert(contentsOf: out.removed, at: 0); save(removed)
        lastBatch = out.removed.map(\.id); lastFailed = out.failed.map { ($0.item.title, $0.reason) }
        forget(out.removed.map(\.original))
        reviewing = false; page = .removed; disk = Disk.capacity()
    }

    func save(_ r: [Removal]) { Ledger.save(r, phone?.serial) }
    /// Removed things that can still come back.
    var inTrash: [Removal] { onPhone ? removed.filter { waiting.contains($0.id) } : removed.filter(\.inTrash) }

    func forget(_ paths: [String]) {
        let out = PathSet(paths)
        func gone(_ p: String) -> Bool { out.covers(p) }
        big.removeAll { gone($0.path) }
        sets.removeAll { gone($0.path) || $0.count <= 0 }
        apps.removeAll { gone($0.id) }
        for k in apps.indices { apps[k].data.removeAll { gone($0.path) } }
        inv?.items.removeAll { gone($0.path) }
        basket.removeAll { gone($0.path) }
        if let f = focus, gone(f.path) { focus = nil }
        func trim(_ s: [Step]) -> [Step] { s.compactMap { x in var x = x; let had = !x.items.isEmpty; x.items.removeAll { gone($0.path) }; return had && x.items.isEmpty ? nil : x } }
        steps = trim(steps)
        if let p = plan { plan = (p.summary, trim(p.steps)) }
        twins = twins?.compactMap { g in
            let left = g.paths.filter { !gone($0) }
            return left.count > 1 ? TwinGroup(id: left[0], paths: left, bytes: g.bytes, isFolder: g.isFolder, kind: g.kind, changed: g.changed, keep: left.contains(g.keep) ? g.keep : left[0]) : nil
        }
        for k in turns.indices { turns[k].reply?.items.removeAll { gone($0.path) } }
    }

    func putBack(_ list: [Removal]) {
        if onPhone { Task { await putBackOnPhone(list) }; return }
        lastFailed = []
        for r in list {
            do { try Remover.putBack(r); removed.removeAll { $0.id == r.id } }
            catch let e as Refusal { _ = e; lastFailed.append((r.title, "It is no longer in the Trash.")) }
            catch { lastFailed.append((r.title, error.localizedDescription)) }
        }
        save(removed)
    }

    func deleteForGood(_ list: [Removal]) async {
        if onPhone { await deleteForGoodOnPhone(list); return }
        let failed = await Task.detached(priority: .userInitiated) { () -> [(String, String, String)] in
            list.compactMap { r in do { try Remover.deleteForGood(r); return nil } catch { return (r.id, r.title, error.localizedDescription) } }
        }.value
        let bad = Set(failed.map(\.0))
        removed.removeAll { r in list.contains { $0.id == r.id } && !bad.contains(r.id) }
        lastFailed = failed.map { ($0.1, $0.2) }
        save(removed); disk = Disk.capacity()
    }

    func quit(_ id: String) { NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() } }
}

func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
func openAccessSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
/// Files picked from one folder, shown as one line. Everything else stands alone.
struct Lump: Identifiable {
    let id: String, title: String, items: [Item]
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    static func of(_ items: [Item]) -> [Lump] {
        let groups = Dictionary(grouping: items.filter { $0.batch != nil }, by: { $0.batch! }).filter { $0.value.count > 1 }
        var seen = Set<String>()
        return items.compactMap { i in
            guard let b = i.batch, let g = groups[b] else { return Lump(id: i.path, title: i.title, items: [i]) }
            return seen.insert(b).inserted ? Lump(id: "batch:" + b, title: "\(g.count.formatted()) files from \((b as NSString).lastPathComponent)", items: g) : nil
        }
    }
}

func day(_ d: Date) -> String { d.formatted(Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? .dateTime.day().month(.wide) : .dateTime.day().month(.wide).year()) }

/// What this Mac knows about how much an app is used, in one or two sentences.
func evidence(_ u: AppUse) -> String {
    if let a = u.phone { return phoneEvidence(u, a) }
    let since = u.since.map { " since \(day($0))" } ?? ""
    let fresh = u.added != nil && u.since == u.added
    let on = u.days == 1 ? "Opened on 1 day" : "Opened on \(u.days) days"
    switch u.group {
    case .never: return fresh ? "Added or updated \(ago(u.added!)). Never opened since." : "No record of you opening it\(since)." + (u.saved.map { " It last saved something \(ago($0))." } ?? "")
    case .tried: return u.days == 0 ? "Last opened \(ago(u.opened!))." : "\(on)\(since), last \(ago(u.opened!))."
    case .quiet: return "Last opened \(ago(u.opened!))."
    case .background: return (u.running ? "Running now." : "Starts by itself in the background.") + (u.opened.map { " You last opened it \(ago($0))." } ?? " No record of you opening it\(since).")
    case .unclear: return u.opened == nil ? "No record of you opening it\(since)" + (u.saved.map { ", but it saved something \(ago($0))." } ?? ".") : "\(on) since it was updated \(ago(u.added ?? u.opened!)). It is older than that."
    case .used: return "Last opened \(ago(u.opened!))" + (u.days > 0 ? ", on \(u.days) day\(u.days == 1 ? "" : "s")\(since)." : ".")
    }
}
func ago(_ d: Date) -> String { d.timeIntervalSinceNow > -86_400 ? "today" : RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date()) }
