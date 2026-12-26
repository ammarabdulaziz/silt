import Foundation

/// The fixed rules for a phone. Like the Mac's, neither the AI nor the user can switch them off.
/// Apps have paths too: apps/com.example uninstalls, apps/com.example/data clears everything it saved, and apps/caches clears the temporary files of all apps.
/// Android ignores a request to clear one app's temporary files over a cable, so that is all or nothing.
public struct PhoneRules: Sendable {
    public static let home = "/storage/emulated/0", apps = "apps", caches = apps + "/caches", trash = home + "/.Silt/trash"
    /// Every package, and those the user added.
    let installed: Set<String>, own: Set<String>
    public init(installed: Set<String>, own: Set<String>) { self.installed = installed; self.own = own }

    public enum Act: Equatable, Sendable { case move, uninstall(String), clearData(String), clearCaches }

    /// Nil when the path means nothing Silt can do.
    public static func act(_ path: String) -> Act? {
        guard path.hasPrefix(apps + "/") else { return path.hasPrefix(home + "/") ? .move : nil }
        if path == caches { return .clearCaches }
        let p = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard let id = p.first, id.wholeMatch(of: #/[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+/#) != nil || id == "android" else { return nil }
        switch Array(p.dropFirst()) {
        case []: return .uninstall(id)
        case ["data"]: return .clearData(id)
        default: return nil
        }
    }
    /// The package an app path belongs to.
    public static func app(_ path: String) -> String? {
        switch act(path) { case .uninstall(let a), .clearData(let a): return a; default: return nil }
    }
    /// True when there is no way back.
    public static func final(_ path: String) -> Bool { switch act(path) { case .uninstall, .clearData: return true; default: return false } }

    /// Never removable, along with everything inside.
    static let sealed = [".silt", "android/.trash", "android/obb", "android/data/.nomedia"]
    /// The folder itself may never go, though things inside may.
    static let shelves = ["android", "android/data", "android/media", "dcim", "dcim/camera", "download", "documents", "movies", "music", "pictures", "recordings",
                          "alarms", "audiobooks", "notifications", "podcasts", "ringtones"]

    func check(_ path: String) throws {
        guard !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." }), !path.contains("\0"), !path.contains("//"), !path.hasSuffix("/"), let act = Self.act(path) else { throw Refusal.outside }
        switch act {
        case .uninstall(let id), .clearData(let id): guard own.contains(id) else { throw Refusal.phone }
        case .clearCaches: break
        case .move:
            let low = String(path.dropFirst(Self.home.count + 1)).lowercased(), parts = low.split(separator: "/").map(String.init)
            for s in Self.sealed where Guardrail.contains(s, low) || Guardrail.contains(low, s) { throw Refusal.phone }
            if Self.shelves.contains(low) { throw low == "dcim/camera" || low == "download" ? Refusal.pick : Refusal.phone }
            // An installed app looks after its own folder. Only leftovers of apps that are gone may be moved.
            if parts.count >= 3, parts[0] == "android", parts[1] == "data", installed.contains(where: { $0.lowercased() == parts[2] }) { throw Refusal.phone }
        }
    }
}

public struct PhoneApp: Sendable {
    public let id: String, label: String, system: Bool
    public let code: Int64, data: Int64, cache: Int64
    public let added: Date?, updated: Date?, opened: Date?
    public let minutes: Int, launches: Int
    /// "admin" looks after the phone, "working" runs for you without being opened, such as a keyboard.
    public let role: String
    /// Has an icon you can tap.
    public let opens: Bool
    /// Something the user added and may take away. Parts of Android and Samsung stay, even when the store updates them.
    public var own: Bool {
        !system && role != "admin" && (opens || !["com.samsung.", "com.sec.", "com.google.", "com.android.", "android", "com.qualcomm."].contains { id.hasPrefix($0) })
    }

    /// One record from the helper.
    public init?(_ record: String) {
        let f = record.split(separator: "\t", maxSplits: 13, omittingEmptySubsequences: false).map(String.init)
        guard f.count == 14, f[0] == "a", !f[1].isEmpty else { return nil }
        func n(_ k: Int) -> Int64 { max(0, Int64(f[k]) ?? 0) }
        func d(_ k: Int) -> Date? { n(k) > 0 ? Date(timeIntervalSince1970: Double(n(k))) : nil }
        id = f[1]; system = f[2] == "1"; code = n(3); data = n(4); cache = min(n(5), n(4)); added = d(6); updated = d(7); opened = d(8)
        minutes = Int(n(9)); launches = Int(n(10)); role = f[11]; opens = f[12] == "1"; label = f[13].isEmpty ? f[1] : f[13]
    }
}

/// Every file on the phone as it was at the scan.
public final class PhoneFiles: @unchecked Sendable {
    public struct Entry: Sendable { public let inode: UInt64, size: Int64, length: Int64, changed: Int64, isDir: Bool }
    let device: Int32
    let entries: [String: Entry]
    /// Which package each app installer holds.
    public var installers: [String: String] = [:]
    init(device: Int32, entries: [String: Entry]) { self.device = device; self.entries = entries }

    func id(_ path: String) -> FileID? { entries[path].map { FileID(device: device, inode: $0.inode) } }
    public func isFolder(_ path: String) -> Bool? { entries[path]?.isDir }
    func files(in folder: String, deep: Bool) -> [(String, Entry)] {
        let start = folder + "/"
        return entries.filter { p, e in !e.isDir && p.hasPrefix(start) && (deep || !p.utf8.dropFirst(start.utf8.count).contains(47)) }.map { ($0.key, $0.value) }
    }

    /// One digest for each folder's names and contents.
    func folderDigests(_ folders: [String], _ phone: Phone) -> [String?] {
        let lists = folders.map { files(in: $0, deep: true).map(\.0).sorted() }
        let every = lists.flatMap { $0 }, read = Dictionary(zip(every, phone.hashes(every, edges: false)), uniquingKeysWith: { a, _ in a })
        return zip(folders, lists).map { f, l in
            var s = ""
            for p in l { guard let h = read[p] ?? nil else { return nil }; s += p.dropFirst(f.count) + "\0" + h + "\0" }
            return l.isEmpty ? nil : s
        }
    }
    public func reader(_ phone: Phone) -> Duplicates.Reader {
        let r = phone.reader
        return .init(edges: r.edges, full: r.full, folders: { self.folderDigests($0, phone) })
    }
}

/// What the phone answered, before Silt makes sense of it.
public struct PhoneReading: Sendable {
    public var records: [String] = [], apps: [PhoneApp] = [], since: Date?
    public var free: Int64 = 0, total: Int64 = 1
    public var installers: [String: String] = [:]
    public init() {}

    public static func take(_ phone: Phone, seen: @escaping @Sendable (Int, Int64) -> Void) throws -> PhoneReading {
        var r = PhoneReading()
        let lock = NSLock(); var failed: Error?, appRecords: [String] = []
        let g = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: g) {
            do { let a = try phone.all(["apps"], limit: 180); lock.lock(); appRecords = a; lock.unlock() } catch { lock.lock(); failed = error; lock.unlock() }
        }
        var files = 0, bytes: Int64 = 0
        do {
            try phone.each(["walk"]) { s in
                r.records.append(s)
                if s.hasPrefix("f\t") { files += 1; bytes += s.split(separator: "\t", maxSplits: 3).dropFirst(2).first.flatMap { Int64($0) } ?? 0; if files % 500 == 0 { seen(files, bytes) } }
            }
        } catch { g.wait(); throw error }
        g.wait(); if let failed { throw failed }
        // Every phone has some folders. None at all means it has restarted and is not unlocked yet.
        if !r.records.contains(where: { $0.hasPrefix("d\t") || $0.hasPrefix("f\t") }) { throw PhoneError.shut }
        seen(files, bytes)
        r.apps = appRecords.compactMap(PhoneApp.init)
        r.since = appRecords.first { $0.hasPrefix("since\t") }.flatMap { Double($0.dropFirst(6)) }.map { Date(timeIntervalSince1970: $0) }
        guard !r.apps.isEmpty, let c = phone.capacity() else { throw PhoneError.gone }
        r.free = c.free; r.total = c.total
        let apks = r.records.compactMap { s -> String? in s.hasPrefix("f\t") && s.lowercased().hasSuffix(".apk") ? s.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).last.map { PhoneRules.home + "/" + $0 } : nil }
        if !apks.isEmpty, let ids = try? phone.all(["apks"], input: apks, limit: 90), ids.count == apks.count { r.installers = Dictionary(uniqueKeysWithValues: zip(apks, ids).filter { $0.1 != "-" }) }
        return r
    }
}

public enum PhoneSurvey {
    /// Folders whose files the user did not put there one by one, so copies in them are no surprise.
    static func isPersonal(_ rel: String) -> Bool {
        if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) || rel.contains("/WhatsApp/Databases") || rel.contains("/WhatsApp/Backups") { return false }
        return !rel.hasPrefix("Android/") || rel == "Android/media" || rel.hasPrefix("Android/media/")
    }

    /// Turns a reading into the same inventory the Mac has, so every page works for both.
    public static func inventory(_ r: PhoneReading) -> Inventory {
        let home = PhoneRules.home, installed = Set(r.apps.map(\.id))
        let root = Node(name: home, isDir: true, parent: nil)
        root.personal = true
        var dirs: [String: Node] = ["": root], down: [String: Int] = [:], entries: [String: PhoneFiles.Entry] = [:], device: Int32 = 0, blocked: [String] = [], files = 0
        entries.reserveCapacity(r.records.count)
        for s in r.records {
            if s.hasPrefix("r\t") { device = Int32(truncatingIfNeeded: Int64(s.dropFirst(2)) ?? 0); continue }
            if s.hasPrefix("x\t") { blocked.append(home + "/" + s.dropFirst(2)); continue }
            let f = s.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false)
            guard f.count == 6, let ino = UInt64(f[1]), let size = Int64(f[2]), let length = Int64(f[3]), let at = Int64(f[4]) else { continue }
            let rel = String(f[5]), isDir = f[0] == "d"
            let cut = rel.lastIndex(of: "/"), up = cut.map { String(rel[..<$0]) } ?? "", name = cut.map { String(rel[rel.index(after: $0)...]) } ?? rel
            // Android counts these with the app that owns them, so counting them here would count them twice.
            let place = rel.split(separator: "/", maxSplits: 3)
            if place.count >= 3, place[0] == "Android", place[1] == "data" || place[1] == "obb", installed.contains(String(place[2])) { continue }
            guard let parent = dirs[up] else { continue }
            entries[home + "/" + rel] = .init(inode: ino, size: size, length: length, changed: at, isDir: isDir)
            if isDir {
                let n = Node(name: name, isDir: true, parent: parent)
                n.personal = isPersonal(rel); dirs[rel] = n; down[up, default: 0] += 1
            } else {
                files += 1; parent.files += 1
                let kind = Scanner.note(name, length: length, changed: Double(at), in: parent)
                Scanner.take(name, kind, size: size, length: length, changed: Double(at), in: parent, personal: parent.personal, tally: true)
            }
        }
        for (rel, n) in dirs { n.pending = down[rel] ?? 0 }
        // Finishing a folder hands it to its parent, so start only from folders with nothing below.
        for (rel, n) in dirs where down[rel] == nil { Scanner.finish(n) }

        var inv = Inventory()
        let phone = PhoneFiles(device: device, entries: entries); phone.installers = r.installers
        inv.phone = phone; inv.home = home; inv.fullAccess = true; inv.files = files; inv.hidden = blocked
        inv.used = r.total - r.free; inv.total = r.total
        let labels = Dictionary(r.apps.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
        var sorter = Sorter(home: home, apps: [])
        sorter.ids = phone.id; sorter.shelves = ["Download", "DCIM", "Documents", "Movies", "Music", "Pictures", "Recordings"]
        for c in root.children { sorter.phone(c, [c.name], labels) }
        sorter.small[.documents, default: 0] += root.small
        inv.roots = [root, sorter.apps(r.apps)]
        inv.items = sorter.items.sorted { $0.bytes > $1.bytes }
        inv.small = sorter.small
        for k in inv.items.indices where inv.items[k].path.lowercased().hasSuffix(".apk") && !inv.items[k].isFolder {
            inv.items[k].what = "An app installer. You need it only to install the app again."
            if let id = r.installers[inv.items[k].path], let l = labels[id] { inv.items[k].note = "\(l) is already installed" }
        }
        inv.facts = years(phone)
        return inv
    }

    /// The camera folder is one line in the lists. This tells the AI what is in it.
    static func years(_ phone: PhoneFiles) -> [String] {
        var y: [Int: (Int, Int64, Int, Int64)] = [:]
        for (p, e) in phone.files(in: PhoneRules.home + "/DCIM/Camera", deep: true) {
            let name = (p as NSString).lastPathComponent, d = FileSets.named(name) ?? Date(timeIntervalSince1970: Double(e.changed))
            var v = y[Calendar.current.component(.year, from: d)] ?? (0, 0, 0, 0)
            if Kind.of(name) == .video { v.0 += 1; v.1 += e.size } else { v.2 += 1; v.3 += e.size }
            y[Calendar.current.component(.year, from: d)] = v
        }
        return y.isEmpty ? [] : ["The camera folder by year:"] + y.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.0) videos \($0.value.1.sizeText), \($0.value.2) photos \($0.value.3.sizeText)" }
    }

    public static func rules(_ r: PhoneReading) -> PhoneRules { PhoneRules(installed: Set(r.apps.map(\.id)), own: Set(r.apps.filter(\.own).map(\.id))) }

    /// Sorts the apps by how much they are used.
    public static func uses(_ r: PhoneReading, in inv: Inventory, now: Date = Date()) -> [AppUse] {
        let items = Dictionary(inv.items.filter { $0.path.hasPrefix(PhoneRules.apps + "/") }.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        return r.apps.compactMap { a -> AppUse? in
            guard let item = items[PhoneRules.apps + "/" + a.id] else { return nil }
            var u = AppUse(item: item)
            u.bundleID = a.id; u.phone = a; u.opened = a.opened; u.added = a.added
            u.since = [r.since, a.added].compactMap { $0 }.max(); u.helper = !a.role.isEmpty
            u.group = group(a, now: now)
            return u
        }.sorted { $0.item.bytes > $1.item.bytes }
    }
    static func group(_ a: PhoneApp, now: Date) -> AppUse.Group {
        if !a.role.isEmpty || !a.opens { return .background }
        guard let o = a.opened else { return .never }
        if now.timeIntervalSince(o) < 30 * 86_400 { return .used }
        return a.launches <= 3 ? .tried : .quiet
    }
}

enum PhoneKnowledge {
    static let oldBackups = "Older WhatsApp chat backups"
    private static let chat = "Android/media/com.whatsapp*/WhatsApp*/"
    private static let stay = "Your messages stay, but these are gone from them. WhatsApp can fetch only recent ones again."
    static let rules: [Rule] = [
        Rule(paths: ["Android/media/com.whatsapp*/WhatsApp*"], title: "WhatsApp files", category: .chats, verdict: .keep, what: "Everything you sent and received in WhatsApp, and the backup of your chats.", effect: "You would lose your chat backup.",
             how: "Pick single folders inside it here. Or in WhatsApp open Settings, Storage and data, Manage storage, to see what each chat takes."),
        Rule(paths: [chat + "Media/* Video"], title: "{*} videos", category: .chats, verdict: .yours, what: "Videos you sent and received in chats.", effect: stay),
        Rule(paths: [chat + "Media/* Images"], title: "{*} photos", category: .chats, verdict: .yours, what: "Photos you sent and received in chats.", effect: stay),
        Rule(paths: [chat + "Media/* Documents"], title: "{*} documents", category: .chats, verdict: .yours, what: "PDFs and other files you sent and received in chats.", effect: stay),
        Rule(paths: [chat + "Media/* Voice Notes"], title: "{*} voice messages", category: .chats, verdict: .yours, what: "Voice messages you sent and received.", effect: "The chats stay, but you can no longer play these."),
        Rule(paths: [chat + "Media/* Video Notes"], title: "{*} video messages", category: .chats, verdict: .yours, what: "Short round video messages.", effect: "The chats stay, but you can no longer play these."),
        Rule(paths: [chat + "Media/* Audio"], title: "{*} audio", category: .chats, verdict: .yours, what: "Sound files people shared with you.", effect: stay),
        Rule(paths: [chat + "Media/* Stickers"], title: "{*} stickers", category: .chats, verdict: .yours, what: "Stickers from your chats.", effect: "Old stickers in chats go blank until they load again. Some of your saved stickers may go too."),
        Rule(paths: [chat + "Media/.Links"], title: "WhatsApp link previews", category: .chats, verdict: .yours, what: "The small pictures shown with links in your chats.", effect: "Links still work. Older ones lose their picture."),
        Rule(paths: [chat + "Media/.Statuses", chat + ".Thumbs", chat + ".StickerThumbs", chat + ".trash"], title: "WhatsApp temporary files", category: .chats, verdict: .safe, what: "Statuses you watched, and small previews.", effect: "WhatsApp makes them again when it needs them."),
        Rule(paths: [chat + "Databases"], title: "WhatsApp chat backup", category: .chats, verdict: .keep, what: "Copies of your chats that WhatsApp saves on the phone every night.", effect: "If WhatsApp had to be installed again, you could lose your chats.", how: "Silt lists the older copies by themselves, so you can remove those."),
        Rule(paths: [chat + "Databases/msgstore-20*"], title: "Older chat backup, 20{*}", category: .chats, verdict: .yours, what: "A copy of your chats from an earlier day. A newer copy stays on the phone.", effect: "You can no longer go back to that day. Your chats stay as they are."),
        Rule(paths: ["Android/media/org.telegram*/Telegram/*"], title: "{*} saved by Telegram", category: .chats, verdict: .yours, what: "Files Telegram saved from chats.", effect: "Telegram can load them again while the chat still has them."),
        Rule(paths: ["DCIM/.thumbnails", "Pictures/.thumbnails", "Movies/.thumbnails", "Music/.thumbnails"], title: "Small previews of {first}", category: .appData, verdict: .safe, what: "Small copies of your photos and videos that the phone makes to show them quickly.", effect: "The phone makes them again. Scrolling through the gallery is slower at first."),
        Rule(paths: ["Android/.Trash"], title: "The phone's own recycle bins", category: .documents, verdict: .keep, what: "Things you deleted in Gallery and My Files. The phone deletes them for good after 30 days.", effect: "You could no longer restore them.", how: "Open Gallery or My Files, then the menu, then Recycle bin, and choose Empty."),
        Rule(paths: [".Silt"], title: "Removed with Silt", category: .documents, verdict: .keep, what: "Things you removed with Silt, waiting in case you want them back.", effect: "You could no longer put them back.", how: "Open Removed to delete them for good or put them back."),
        Rule(paths: ["DCIM/Camera"], title: "Camera", category: .video, verdict: .yours, what: "Every photo and video you took with this phone.", effect: "You lose them unless you have another copy.", how: "Large videos are listed one by one under Large files. Look through the rest under Many small files, for example by year."),
    ]
    /// What goes with an app when it holds something people do not expect to lose.
    static func loss(_ a: PhoneApp) -> String? {
        if a.id.hasPrefix("com.whatsapp") { return "Your chats go too. You only get back what is in your last WhatsApp backup, so check that first." }
        let n = (a.id + " " + a.label).lowercased()
        if ["authenticator", "authy", ".otp", "2fas"].contains(where: n.contains) { return "It may hold the codes you sign in with. Without them you can be locked out of your accounts, so move them first." }
        if ["wallet", "bank"].contains(where: n.contains) { return "You have to register again, and cards or accounts saved only here are gone." }
        return nil
    }
    static let patterns: [(Rule, [String])] = rules.flatMap { r in r.paths.map { (r, $0.split(separator: "/").map(String.init)) } }

    /// Where well-known apps clear their own large files, which keeps you signed in.
    static let inside: [String: String] = [
        "org.telegram.messenger": "In Telegram, open Settings, Data and storage, Storage usage, and clear the cache. You stay signed in and nothing is lost from the cloud.",
        "com.google.android.youtube": "In YouTube, open You, then Downloads, to remove saved videos.",
        "com.google.android.apps.youtube.music": "In YouTube Music, open Settings, Downloads and storage, to remove saved songs.",
        "com.google.android.apps.maps": "In Maps, tap your picture, then Offline maps, to remove saved areas.",
        "com.spotify.music": "In Spotify, open Settings, Storage, to remove downloads.",
        "com.netflix.mediaclient": "In Netflix, open Downloads to remove saved films.",
        "com.whatsapp": "This holds your chats. To make it smaller, use Settings, Storage and data, in WhatsApp.",
        "com.whatsapp.w4b": "This holds your chats. To make it smaller, use Settings, Storage and data, in WhatsApp Business.",
        "com.android.chrome": "In Chrome, open Settings, Site settings, Data stored, to clear single sites.",
    ]
}

extension Sorter {
    /// Places one folder or file of the phone's shared storage.
    mutating func phone(_ n: Node, _ rel: [String], _ labels: [String: String], onlyRules: Bool = false) {
        var star: String?, hit: Rule?, deeper = false
        for (r, p) in PhoneKnowledge.patterns where p.count >= rel.count {
            var s: String?, fits = true
            for (a, b) in zip(p, rel) { guard let m = Self.fits(a, b) else { fits = false; break }; if let m { s = m } }
            guard fits else { continue }
            if p.count > rel.count { deeper = true } else if hit == nil { hit = r; star = s }
        }
        func inner(_ s: inout Sorter, rules: Bool) { for c in n.children { s.phone(c, rel + [c.name], labels, onlyRules: rules) } }
        if let r = hit {
            guard n.size >= 1_000_000 else { small[r.category, default: 0] += n.size; return }
            var i = item(n, title: r.title.replacingOccurrences(of: "{*}", with: star ?? n.name).replacingOccurrences(of: "{first}", with: rel[0]), r.category, r.verdict, what: r.what, effect: r.effect)
            i.how = r.how; i.whole = rel != ["DCIM", "Camera"]
            if !i.whole { i.category = Category.of(n.mainKind) }
            if rel.last!.hasPrefix("msgstore-") {
                i.family = PhoneKnowledge.oldBackups
                if let d = FileSets.named(n.name) { i.title = "Chat backup from \(d.formatted(.dateTime.day().month(.wide).year()))" }
                // WhatsApp may keep only dated copies, so the newest of them can be the only good one. It has to be there and complete.
                let newer = n.parent?.children.contains { !$0.isDir && ($0.name.hasPrefix("msgstore.db.") || $0.name.hasPrefix("msgstore-20")) && $0.changed > n.changed && $0.size * 2 > n.size }
                if newer != true { i.verdict = .keep; i.family = nil; i.what = "The newest copy of your chats on this phone."; i.effect = "If WhatsApp had to be installed again, you could lose your chats."; i.how = "Silt keeps the newest copy and lists the older ones." }
            }
            add(i) { s in if deeper { inner(&s, rules: true) } }
            return
        }
        if onlyRules { if deeper { inner(&self, rules: true) }; return }
        if n.isDir, rel == ["Android"] || rel == ["Android", "media"] || rel == ["Android", "data"] || rel == ["Android", "obb"] || (deeper && !shelves.contains(rel[0])) {
            inner(&self, rules: false); small[.appData, default: 0] += n.small; return
        }
        if rel.count == 3, rel[0] == "Android" {
            // Named after the app that made it. Folders of installed apps under data never get here.
            guard n.size >= 1_000_000 else { small[.appData, default: 0] += n.size; return }
            let label = labels[n.name]
            var i = item(n, title: label.map { "\($0) files" } ?? n.name, .appData, .yours, what: label.map { "Files \($0) keeps in shared storage." } ?? "Files from an app that is not on the phone.",
                         effect: label.map { "Photos and files \($0) saved here are lost." } ?? "If the app is gone, nothing. If you install it again, it starts without them.")
            if label == nil { i.note = "App not found" }
            i.known = label == nil; if label != nil { i.known = false }
            add(i); return
        }
        if n.name.hasPrefix(".") {
            guard n.size >= 5_000_000 else { small[.appData, default: 0] += n.size; return }
            var i = item(n, title: n.name, .appData, .yours, what: "A hidden folder made by an app, not by you.", effect: "Silt is not sure what depends on it."); i.known = false
            add(i); return
        }
        // A shelf with special folders inside gives those their own rules first.
        if deeper, n.isDir { inner(&self, rules: false); small[.documents, default: 0] += n.small; return }
        personal(n, depth: rel.count - 1)
    }

    /// Lists the apps, and returns them as a tree for the map.
    mutating func apps(_ list: [PhoneApp]) -> Node {
        let root = Node(name: PhoneRules.apps, isDir: true, parent: nil)
        func node(_ name: String, _ size: Int64, in p: Node, dir: Bool = true) -> Node {
            let n = Node(name: name, isDir: dir, parent: p); n.size = size; n.hold = nil
            if size >= 1_000_000 { p.children.append(n) } else { p.small += size; p.smallCount += 1 }
            return n
        }
        for a in list.sorted(by: { $0.code + $0.data > $1.code + $1.data }) {
            let total = a.code + a.data, path = PhoneRules.apps + "/" + a.id
            root.size += total; root.files += 1
            let n = node(a.id, total, in: root), d = node("data", a.data, in: n)
            _ = node("app", a.code, in: n, dir: false); if a.cache > 0 { _ = node("cache", a.cache, in: d, dir: false) }
            d.small += a.data - a.cache; d.smallCount += 1
            n.children.sort { $0.size > $1.size }
            guard total >= 1_000_000 else { small[.apps, default: 0] += total; continue }

            var i = Item(path: path, title: a.label, category: .apps, bytes: total, ownBytes: a.code, changed: nil, verdict: a.own ? .yours : .keep,
                         what: a.own ? "An app you added." : "Part of the phone's own software.",
                         effect: a.own ? PhoneKnowledge.loss(a) ?? "The app goes, with everything saved only inside it. You can install it again, but not get that back." : "The phone could misbehave.")
            i.opened = a.opened; i.owners = [a.id]; i.how = a.own ? PhoneKnowledge.inside[a.id] : a.role == "admin" ? "It looks after this phone, so it can only be removed in the phone's settings." : "To switch the app off, open its page on the phone."
            items.append(i)

            let own = a.data - a.cache
            guard own >= 5_000_000 else { small[.appData, default: 0] += own; continue }
            var j = Item(path: path + "/data", title: "\(a.label) data", category: .appData, bytes: a.data, ownBytes: own, changed: nil, verdict: a.own ? .yours : .keep,
                         what: "Accounts, settings, downloads and everything else \(a.label) saved." + (a.cache >= 1_000_000 ? " \(a.cache.sizeText) of it is temporary files." : ""),
                         effect: PhoneKnowledge.loss(a) ?? "\(a.label) starts as if new. It signs you out, and anything saved only inside it is lost for good.")
            j.opened = a.opened; j.owners = [a.id]; j.parent = path; j.how = PhoneKnowledge.inside[a.id] ?? (a.own ? nil : "Clear it on the app's page in the phone's settings.")
            items.append(j)
        }
        let caches = list.reduce(Int64(0)) { $0 + $1.cache }
        for a in list where a.code + a.data < 1_000_000 { small[.apps, default: 0] -= a.cache }
        if caches > 0 {
            var i = Item(path: PhoneRules.caches, title: "Temporary files of all apps", category: .appData, bytes: caches, ownBytes: caches, changed: nil, verdict: .safe,
                         what: "Files your apps keep so they do not have to download them again.", effect: "Apps make them again when they need them. You stay signed in, and nothing you saved is touched.")
            i.how = "Android clears these for all apps together. To clear one app only, open its page on the phone, then Storage."
            items.append(i)
        }
        root.children.sort { $0.size > $1.size }
        return root
    }
}
