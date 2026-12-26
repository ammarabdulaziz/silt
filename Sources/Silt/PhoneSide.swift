import SiltCore
import SwiftUI
import UniformTypeIdentifiers

/// The phone in use, for the small views that only know a path.
@MainActor enum Handset {
    static var phone: Phone? { didSet { if phone?.serial != oldValue?.serial { pictures = phone.map(PhonePictures.init); cache.removeAllObjects(); Task { _ = await picture("apps/com.android.settings") } } } }
    static var files: PhoneFiles?
    private static var pictures: PhonePictures?
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 1500; return c }()

    /// An app's icon, or a small picture of a photo or video. Nil for anything else.
    static func picture(_ path: String) async -> NSImage? {
        if let i = cache.object(forKey: path as NSString) { return i }
        let kind = Kind.of(path), app = PhoneRules.app(path)
        guard let pictures, app != nil || kind == .video || kind == .image else { return nil }
        guard let d = await pictures.picture(app ?? path, app != nil ? "icon" : kind == .video ? "video" : "image"), let i = NSImage(data: d) else { return nil }
        cache.setObject(i, forKey: path as NSString)
        return i
    }
    private static let blank = NSImage(contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns") ?? NSWorkspace.shared.icon(for: .application)
    static func icon(_ path: String) -> NSImage {
        let ext = (path as NSString).pathExtension
        if PhoneRules.app(path) != nil || path == PhoneRules.caches { return blank }
        if files?.isFolder(path) ?? ext.isEmpty { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
    }
}

func isOnPhone(_ path: String) -> Bool { path.hasPrefix(PhoneRules.home) || path.hasPrefix(PhoneRules.apps + "/") }

/// Finder for the Mac, the phone's own screen for a phone.
struct RevealButton: View {
    @EnvironmentObject var m: Model
    let path: String
    var wide = false
    var body: some View {
        if path != PhoneRules.caches {
            Button { m.show(path) } label: { Text(!isOnPhone(path) ? "Show in Finder" : PhoneRules.app(path) != nil ? "App page on phone" : "Open on phone").frame(maxWidth: wide ? .infinity : nil) }
                .disabled(isOnPhone(path) && !m.connected)
        }
    }
}

/// What to do before Silt can see the phone.
struct ConnectPage: View {
    @EnvironmentObject var m: Model
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch m.connection {
                case .looking:
                    PageTitle(title: "Phone", detail: "Looking for a phone on the cable"); ProgressView().controlSize(.small)
                case .noTool:
                    PageTitle(title: "One thing to install first", detail: "Silt talks to Android phones through adb, Google's free tool for this.")
                    steps(["Open Terminal on this Mac.", "Run: brew install --cask android-platform-tools", "Come back here. Silt notices by itself."])
                case .none:
                    PageTitle(title: "Connect your phone", detail: "Use a cable. Nothing is installed on the phone, and nothing changes until you confirm it.")
                    steps(["On the phone, open Settings, About phone, Software information, and tap Build number seven times.", "Go back to Settings, open Developer options and turn on USB debugging.", "Connect the phone to this Mac with a cable that carries data.", "Tap Allow when the phone asks about this Mac."])
                case .locked:
                    PageTitle(title: "Look at your phone", detail: "It is asking whether this Mac may connect. Unlock it and tap Allow. Tick Always allow to skip this next time.")
                case .asleep:
                    PageTitle(title: "The phone is not answering", detail: "Unplug the cable, unlock the phone and plug it in again.")
                case .ready:
                    PageTitle(title: m.deviceName, detail: m.scanError ?? "\(m.disk.free.sizeText) free of \(m.disk.total.sizeText). A scan takes less than a minute and changes nothing.")
                    Button(m.scanError == nil ? "Scan this phone" : "Try again") { m.scan() }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }.padding(28).frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
    func steps(_ s: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(s.enumerated()), id: \.offset) { n, t in
                HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(n + 1)").font(.headline).monospacedDigit().foregroundStyle(.secondary); Text(t).font(.title3).textSelection(.enabled) }
            }
        }
    }
}

/// The phone's half of the model: finding it, reading it and removing things from it.
extension Model {
    enum Connection: Equatable { case looking, noTool, none, locked, asleep, ready }
    var connected: Bool { !onPhone || connection == .ready }
    var deviceName: String { onPhone ? phone?.name ?? "Phone" : "this Mac" }
    /// "this Mac" or "this phone", inside a sentence.
    var here: String { onPhone ? "this phone" : "this Mac" }

    /// Runs while the phone's side is open.
    func watch() async {
        while !Task.isCancelled { await look(); try? await Task.sleep(nanoseconds: 3_000_000_000) }
    }
    private func look() async {
        guard Phone.adb != nil else { connection = .noTool; return }
        let found = await Task.detached { Phone.links() }.value
        links = found
        let ready = found.filter { $0.state == .ready }, wanted = ProcessInfo.processInfo.environment["SILT_PHONE"]
        // Stay with the phone in use. An emulator is chosen only when there is no real phone.
        guard let l = ready.first(where: { $0.serial == chosenPhone ?? wanted ?? phone?.serial }) ?? (inv == nil ? ready.first { !$0.serial.hasPrefix("emulator") } ?? ready.first : nil) else {
            connection = inv != nil ? .asleep : found.contains { $0.state == .locked } ? .locked : found.isEmpty ? .none : .asleep; return
        }
        let back = connection != .ready
        if phone?.serial != l.serial {
            guard !scanning, !removing else { return }
            let (p, room) = await Task.detached { () -> (Phone, (free: Int64, total: Int64)?) in let p = Phone.open(l); return (p, p.capacity()) }.value
            if let room { disk = room }
            phone = p; Handset.phone = p
            inv = nil; reading = nil; gone = []; basket = []; turns = []; waiting = []; lastDone = []; lastFailed = []
            decisions = Decisions.load(p.serial); removed = Ledger.load(p.serial)
            connection = .ready
        } else { connection = .ready }
        if back { settled = false }
        // Asked again until the phone can say, which after a restart is once it is unlocked.
        if !settled { await settle() }
    }
    func use(_ l: PhoneLink) { chosenPhone = l.serial; Task { await look() } }

    /// Asks the phone which removed things are still in Silt's trash, and drops the ones that are not.
    func settle() async {
        guard let phone, !removing else { return }
        let list = removed
        guard let here = await Task.detached(operation: { try? PhoneRemover.present(list, on: phone) }).value, removed.map(\.id) == list.map(\.id) else { return }
        settled = true
        guard !list.isEmpty else { return }
        waiting = here; removed = list.filter { here.contains($0.id) }; save(removed)
    }

    func scanPhone() {
        guard let phone, connection == .ready else { return }
        scanning = true; scanError = nil; filesSeen = 0; bytesSeen = 0; plan = nil; planError = nil; twins = nil; steps = []; basket = []; focus = nil; mapPath = nil; openSet = nil; gone = []
        if let c = inv { disk = (c.free, c.total) }
        job = Task {
            do {
                let r = try await Task.detached(priority: .userInitiated) {
                    try PhoneReading.take(phone) { n, b in Task { @MainActor in self.filesSeen = max(self.filesSeen, n); self.bytesSeen = max(self.bytesSeen, b) } }
                }.value
                reading = r; await sortPhone()
                scanning = false
                let root = inv!.roots[0], reader = inv!.phone!.reader(phone)
                let t = await Task.detached(priority: .userInitiated) { Duplicates.find(in: root, reader: reader) }.value
                // Things may have been removed while the phone was comparing.
                let out = PathSet(gone)
                twins = t.filter { !$0.paths.contains(where: out.covers) }; steps = Advice.steps(inv!, twins: twins!, apps: apps)
                await think()
            } catch { scanning = false; if inv == nil { scanError = error.localizedDescription } else { lastFailed = [("The scan", error.localizedDescription)] } }
        }
    }

    /// Makes everything the pages show from the last reading, leaving out what has gone since.
    private func sortPhone() async {
        guard var r = reading else { return }
        let notes = notes, chosen = decisions.paths, out = PathSet(gone)
        if !gone.isEmpty { r.records.removeAll { s in s.hasPrefix("f\t") || s.hasPrefix("d\t") ? (s.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).last.map { out.covers(PhoneRules.home + "/" + $0) } ?? false) : false } }
        let now = r
        let f = await Task.detached(priority: .userInitiated) { () -> Found in
            let rules = PhoneSurvey.rules(now)
            var i = PhoneSurvey.inventory(now); i.apply(notes)
            return Found.make(i, chosen: chosen, rail: { Guardrail(phone: rules, kept: $0) }, apps: { i, _ in PhoneSurvey.uses(now, in: i) })
        }.value
        phoneRules = PhoneSurvey.rules(now); Handset.files = f.inv.phone
        take(f); disk = (f.inv.free, f.inv.total)
        steps = Advice.steps(f.inv, twins: twins ?? [], apps: f.apps)
        if let s = openSet { openSet = sets.first { $0.id == s.id } }
    }

    func removeFromPhone(_ items: [Item]) async {
        guard let phone, let inv, let rules = phoneRules, !removing else { return }
        removing = true; defer { removing = false }
        let kept = kept, chosen = decisions.paths, before = removed, serial = phone.serial
        let (out, plan) = await Task.detached(priority: .userInitiated) { () -> (PhoneOutcome, [Removal]) in
            var rail = Guardrail(phone: rules, kept: kept); rail.chosen = chosen
            var plan: [Removal] = []
            let o = PhoneRemover.remove(items, rail: rail, from: inv, on: phone) { plan = $0; Ledger.save($0 + before, serial) }
            return (o, plan)
        }.value
        removed = plan + before; waiting.formUnion(out.moved.removed.map(\.id)); save(removed)
        lastBatch = out.moved.removed.map(\.id); lastDone = out.done; lastFreed = out.freed; lastFailed = out.moved.failed.map { ($0.item.title, $0.reason) }
        gone += out.moved.removed.map(\.original)
        forget(out.moved.removed.map(\.original) + out.done.map(\.path))
        reviewing = false; page = .removed
        removing = false; await settle()
        // Android has new sizes for the apps, so ask again rather than guess.
        if !out.done.isEmpty, let a = await Task.detached(operation: { try? phone.all(["apps"], limit: 180) }).value { reading?.apps = a.compactMap(PhoneApp.init) }
        await capacity(); await sortPhone()
    }
    private func capacity() async {
        guard let phone, let c = await Task.detached(operation: { phone.capacity() }).value else { return }
        reading?.free = c.free; reading?.total = c.total; disk = c
    }

    func putBackOnPhone(_ list: [Removal]) async {
        guard let phone, !removing else { return }
        removing = true
        let bad = await Task.detached { PhoneRemover.putBack(list, on: phone) }.value
        let stuck = Set(bad.map(\.0.id)), ok = list.filter { !stuck.contains($0.id) }
        lastFailed = bad.map { ($0.0.title, $0.1) }; lastDone = []
        let back = Set(ok.map(\.id)); removed.removeAll { back.contains($0.id) }; waiting.subtract(back); save(removed)
        let paths = Set(ok.map(\.original)); gone.removeAll { paths.contains($0) }
        removing = false; await settle(); await sortPhone()
    }

    func deleteForGoodOnPhone(_ list: [Removal]) async {
        guard let phone, !removing else { return }
        removing = true
        let bad = await Task.detached(priority: .userInitiated) { PhoneRemover.deleteForGood(list, on: phone) }.value
        lastFailed = bad.map { ($0.0.title, $0.1) }; lastDone = []
        removing = false; await settle(); await capacity(); await sortPhone()
    }

    // MARK: Looking at one thing

    func show(_ path: String) {
        guard isOnPhone(path) else { reveal(path); return }
        guard let phone else { return }
        let folder = Handset.files?.isFolder(path) ?? false
        Task.detached { do { try phone.show(path, isFolder: folder) } catch { await MainActor.run { self.refusal = error.localizedDescription } } }
    }

    static let lookFolder = FileManager.default.temporaryDirectory.appendingPathComponent("silt-look")
    /// Largest file worth copying to the Mac just to look at.
    static let lookLimit: Int64 = 300_000_000
    /// A file on this Mac to look at. For a phone that means copying it here for the moment.
    func peek(_ path: String, _ done: @escaping (URL) -> Void) {
        guard isOnPhone(path) else { done(URL(fileURLWithPath: path)); return }
        guard let phone, fetching == nil else { return }
        fetching = path
        Task {
            let dir = Self.lookFolder, to = dir.appendingPathComponent((path as NSString).lastPathComponent)
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                try? FileManager.default.removeItem(at: dir)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                return phone.copy(path, to: to)
            }.value
            fetching = nil
            if ok { done(to) } else { refusal = "The phone would not send this file. Check the cable and try again." }
        }
    }
}

/// How an app is used, from the phone's own record.
func phoneEvidence(_ u: AppUse, _ a: PhoneApp) -> String {
    let since = u.since.map { " since \(day($0))" } ?? ""
    let times = a.launches == 1 ? "once" : "\(a.launches.formatted()) times"
    switch a.role { case "admin": return "Looks after this phone."; case "working": return "Works for you without being opened, for example as a keyboard or for notifications."; default: break }
    if !a.opens { return "Has no icon to open. Another app may use it." }
    guard let o = a.opened else { return "No record of you opening it\(since)." }
    return "Last opened \(ago(o))" + (a.launches > 0 ? ", \(times) in all\(since)." : ".")
}
