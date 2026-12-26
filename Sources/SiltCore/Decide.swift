import AppKit

// MARK: Large files

/// One file of `Scanner.bigAt` or more, and whether it can go by itself.
public struct BigFile: Identifiable, Sendable {
    public enum Standing: Sendable { case alone, part, kept }
    public var id: String { path }
    public let path: String
    public let bytes: Int64
    public let kind: Kind
    public let standing: Standing
    /// What the list of things to remove would hold. Only for files that stand alone.
    public let item: Item?
    /// The bigger thing this file belongs to.
    public let holder: Item?
    public let changed: Date?
    public var opened: Date?
    /// The website it was downloaded from.
    public var from: String?
    public var name: String { (path as NSString).lastPathComponent }
    public var lastUsed: Date? { opened ?? changed }
}

public enum BigFiles {
    /// The part of an address people know, such as google.com.
    static func site(_ host: String) -> String {
        let p = host.split(separator: ".")
        return p.suffix(p.count > 2 && p.last!.count == 2 && p[p.count - 2].count <= 3 ? 3 : 2).joined(separator: ".")
    }

    public static func find(in inv: Inventory, rail: Guardrail) -> [BigFile] {
        guard let root = inv.roots.first else { return [] }
        let items = Dictionary(inv.items.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [BigFile] = []

        func add(_ n: Node, _ path: String, _ holder: Item?, sealed: Bool) {
            let kind = Kind.of(n.name), own = items[path]
            let owner = own ?? holder
            // A file can go alone when the user put it there. Pieces of tools and installed code can't.
            let mine = Survey.isPersonal(path, home: inv.home) || owner?.isProject == true || owner?.category == .projects
            var standing = BigFile.Standing.part, item: Item?
            if owner?.verdict == .keep || (owner == nil && !mine) { standing = .kept }
            else if own != nil || (mine && !sealed && owner?.category != .dev) {
                if var i = inv.item(at: path, rail: rail) {
                    if own == nil {
                        i.what = Sorter.describe(kind, (n.name as NSString).pathExtension.lowercased()) + (holder.map { " It is in \($0.title)." } ?? "")
                        i.effect = "You lose it unless you have another copy."
                        if owner?.isProject != true { i.category = .of(kind) }
                    }
                    i.note = i.note ?? Installers.note(for: i, apps: inv.apps, also: ["Downloads", "Desktop", "Documents"].map { inv.home + "/" + $0 })
                    standing = .alone; item = i
                } else { standing = .kept }
            }
            let meta = inv.phone == nil ? MDItemCreate(nil, path as CFString) : nil
            var f = BigFile(path: path, bytes: n.size, kind: kind, standing: standing, item: item, holder: own == nil ? holder : (own!.verdict == .keep ? own : nil), changed: n.changedDate)
            f.opened = meta.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            if standing == .alone, let urls = meta.flatMap({ MDItemCopyAttribute($0, kMDItemWhereFroms) as? [String] }) {
                f.from = urls.reversed().lazy.compactMap { URL(string: $0)?.host }.first.map(site)
            }
            out.append(f)
        }
        func walk(_ n: Node, _ path: String, _ holder: Item?, _ sealed: Bool) {
            for c in n.children where c.size >= Scanner.bigAt {
                let p = path + "/" + c.name, ext = (c.name as NSString).pathExtension.lowercased()
                // Apps have their own page, and their insides mean nothing alone. Other packages look like one file in Finder.
                if ext == "app", c.isDir { continue }
                if c.isDir, !Scanner.packages.contains(ext) { walk(c, p, items[p] ?? holder, sealed || Scanner.opaque.contains(c.name)) }
                else { add(c, p, holder, sealed: sealed) }
            }
        }
        walk(root, inv.home, nil, false)
        return out.sorted { $0.bytes > $1.bytes }
    }
}

// MARK: Many small files

/// A folder where no file is large, but many alike add up.
public struct FileSet: Identifiable, Sendable {
    /// Files people sort through together. Photos and videos share a camera roll, so they count as one.
    public enum Sort: String, Sendable, CaseIterable {
        case media, audio, documents, archives, models, cache
        static func of(_ k: Kind) -> Sort? {
            switch k {
            case .image, .video: return .media
            case .audio: return .audio
            case .document: return .documents
            case .archive: return .archives
            case .model: return .models
            case .other, .code: return nil
            }
        }
    }
    public var id: String { loose ? path + "#" + sort.rawValue : path }
    public let path: String
    public let sort: Sort
    /// Files lying directly in a shared folder such as Downloads, so the folder itself can't go.
    public let loose: Bool
    public var count: Int
    public var bytes: Int64
    /// The commonest endings, largest first. Empty for caches.
    public let endings: [Tally]
    /// Everything else in the same folder.
    public let otherBytes: Int64
    /// In the code of a project, where other files may point at these.
    public let inProject: Bool
    /// The whole folder as something to remove. Nil when loose or kept.
    public let item: Item?
    /// Set when an app owns the files. Its text says how to clear them there.
    public let keeper: Item?
    public let changed: Date?
    public let samples: [String]
    public var average: Int64 { bytes / Int64(max(count, 1)) }
}

/// One file inside a set, read fresh from the disk when the user opens it.
public struct SetFile: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let bytes: Int64
    public let date: Date
    public let kind: Kind
    public var name: String { (path as NSString).lastPathComponent }
}

public enum FileSets {
    public static let minimumBytes: Int64 = 100_000_000, minimumCount = 20
    static let ours: Set<Category> = [.projects, .video, .photos, .audio, .documents, .installers, .chats, .models, .backups]

    public static func find(in inv: Inventory, rail: Guardrail) -> [FileSet] {
        guard let root = inv.roots.first else { return [] }
        let items = Dictionary(inv.items.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [FileSet] = []

        func split(_ t: [Tally]) -> [FileSet.Sort: (count: Int, bytes: Int64, endings: [Tally])] {
            var d: [FileSet.Sort: (count: Int, bytes: Int64, endings: [Tally])] = [:]
            for x in t where x.count > 0 {
                guard let s = FileSet.Sort.of(Kind.of("a." + x.text)) else { continue }
                var v = d[s] ?? (0, 0, []); v.count += x.count; v.bytes += x.bytes; v.endings.append(x); d[s] = v
            }
            return d.mapValues { ($0.count, $0.bytes, $0.endings.sorted { $0.bytes > $1.bytes }) }
        }
        func enough(_ v: (count: Int, bytes: Int64, endings: [Tally])) -> Bool { v.bytes >= minimumBytes && v.count >= minimumCount }
        func samples(_ n: Node, _ path: String, _ s: FileSet.Sort, deep: Bool) -> [String] {
            var found: [String] = []
            func look(_ n: Node, _ p: String) {
                for c in n.children where found.count < 4 {
                    if c.isDir { if deep { look(c, p + "/" + c.name) } } else if c.size < Scanner.bigAt, FileSet.Sort.of(Kind.of(c.name)) == s { found.append(p + "/" + c.name) }
                }
            }
            look(n, path)
            return found
        }
        func walk(_ n: Node, _ path: String, _ outer: Item?) {
            let own = items[path], holder = own ?? outer
            if let own, own.verdict == .safe {
                // A cache is one decision, whatever is in it.
                if n.size >= minimumBytes * 2, n.files >= 200, n.size / Int64(n.files) < 5_000_000 {
                    out.append(FileSet(path: path, sort: .cache, loose: false, count: n.files, bytes: n.size, endings: [], otherBytes: 0, inProject: own.category == .projects, item: own, keeper: nil, changed: n.changedDate, samples: []))
                }
                return
            }
            let ext = (n.name as NSString).pathExtension.lowercased()
            guard !Scanner.opaque.contains(n.name), n.parent == nil || !Scanner.packages.contains(ext) else { return }
            let parts = split(n.tallies), total = parts.values.reduce(Int64(0)) { $0 + $1.bytes }
            let eligible = holder.map { ours.contains($0.category) } ?? (n.parent == nil || Survey.isPersonal(path, home: inv.home))
            func inner() { for c in n.children where c.isDir { walk(c, path + "/" + c.name, holder) } }
            // Tallies stop at small sizes. Caches below still need a visit, so only leaf-size folders end here.
            guard eligible, total >= minimumBytes else { if n.size >= minimumBytes { inner() }; return }

            // Shelves that hold unrelated things are never one decision. Only what lies loose in them is.
            if holder == nil || own?.isProject == true {
                var direct = n.tallies
                for c in n.children where c.isDir { for t in c.tallies { if let k = direct.firstIndex(where: { $0.ending == t.ending }) { direct[k].count -= t.count; direct[k].bytes -= t.bytes } } }
                for (s, v) in split(direct) where enough(v) {
                    out.append(FileSet(path: path, sort: s, loose: true, count: v.count, bytes: v.bytes, endings: v.endings, otherBytes: 0, inProject: holder != nil, item: nil, keeper: holder?.verdict == .keep ? holder : nil,
                                       changed: nil, samples: samples(n, path, s, deep: false)))
                }
                inner(); return
            }
            let most = n.children.lazy.filter(\.isDir).map { split($0.tallies).values.reduce(Int64(0)) { $0 + $1.bytes } }.max() ?? 0
            // On a phone, chat folders are kept as a whole but sorted through one by one.
            if inv.phone != nil, holder?.verdict == .keep, inv.items.contains(where: { $0.canGo && $0.path.hasPrefix(path + "/") }) { inner(); return }
            guard most * 10 < total * 8, let (s, v) = parts.max(by: { $0.value.bytes < $1.value.bytes }), v.bytes * 10 >= total * 6, enough(v) else { inner(); return }
            let kept = holder?.verdict == .keep
            var item = kept || holder?.whole == false && own != nil ? nil : inv.item(at: path, rail: rail)
            if own == nil, item != nil { item!.what = "A folder with \(n.files.formatted()) files in \(holder!.title)."; item!.effect = "You lose it unless you have another copy." }
            out.append(FileSet(path: path, sort: s, loose: false, count: v.count, bytes: v.bytes, endings: v.endings, otherBytes: max(0, n.size - v.bytes), inProject: holder?.category == .projects, item: item, keeper: kept ? holder : nil,
                               changed: n.changedDate, samples: samples(n, path, s, deep: true)))
        }
        walk(root, inv.home, nil)
        // What lies loose in a folder is quick to count exactly.
        out = out.compactMap { s in
            guard s.loose else { return s }
            var s = s; let l = list(s, in: inv, dates: false); s.count = l.count; s.bytes = l.reduce(0) { $0 + $1.bytes }
            return s.bytes >= minimumBytes && s.count >= minimumCount ? s : nil
        }
        return out.sorted { $0.bytes > $1.bytes }
    }

    /// The day written in names such as 20230422_172017.jpg. Cameras and chat apps write it there, and it survives copying, which file dates do not.
    static func named(_ name: String) -> Date? {
        guard let m = name.firstMatch(of: day), let y = Int(m.1), let mo = Int(m.2), let d = Int(m.3) else { return nil }
        guard let date = Calendar.current.date(from: DateComponents(year: y, month: mo, day: d, hour: 12)), date <= Date(timeIntervalSinceNow: 86_400) else { return nil }
        return date
    }
    nonisolated(unsafe) static let day = #/(?:^|[^0-9])(20[0-2][0-9])[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12][0-9]|3[01])(?:[^0-9]|$)/#

    /// When a photo or video was taken, as recorded inside it.
    static func taken(_ path: String) -> Date? { MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemContentCreationDate) as? Date } }

    /// The files of a set as they are now.
    public static func list(_ set: FileSet, in inv: Inventory? = nil, dates: Bool = true) -> [SetFile] {
        // A phone was read once, in full. Each file is checked again before it moves.
        if let phone = inv?.phone {
            return phone.files(in: set.path, deep: !set.loose).compactMap { path, e in
                let name = (path as NSString).lastPathComponent, kind = Kind.of(name)
                guard FileSet.Sort.of(kind) == set.sort, e.size < Scanner.bigAt else { return nil }
                return SetFile(path: path, bytes: e.size, date: named(name) ?? Date(timeIntervalSince1970: Double(e.changed)), kind: kind)
            }.sorted { $0.bytes > $1.bytes }
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .contentModificationDateKey, .creationDateKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: set.path), includingPropertiesForKeys: Array(keys), options: set.loose ? [.skipsSubdirectoryDescendants] : []) else { return [] }
        var out: [SetFile] = []
        // The enumerator may spell the folder another way, for example with /private in front.
        let root = Disk.realpath(set.path) ?? set.path
        for case let u as URL in e {
            guard let v = try? u.resourceValues(forKeys: keys) else { continue }
            if v.isDirectory == true {
                if Scanner.opaque.contains(u.lastPathComponent) || Scanner.packages.contains(u.pathExtension.lowercased()) { e.skipDescendants() }
                continue
            }
            let kind = Kind.of(u.lastPathComponent), bytes = Int64(v.totalFileAllocatedSize ?? 0)
            // Larger ones have a page of their own.
            guard v.isRegularFile == true, FileSet.Sort.of(kind) == set.sort, bytes < Scanner.bigAt else { continue }
            var p = u.path
            if !p.hasPrefix(root + "/"), let r = Disk.realpath(u.deletingLastPathComponent().path) { p = r + "/" + u.lastPathComponent }
            let date = named(u.lastPathComponent) ?? (dates && set.sort == .media ? taken(p) : nil) ?? v.contentModificationDate ?? v.creationDate ?? .distantPast
            out.append(SetFile(path: p, bytes: bytes, date: date, kind: kind))
        }
        return out.sorted { $0.bytes > $1.bytes }
    }

    /// Turns picked files into items, leaving out anything the rules refuse.
    public static func items(_ files: [SetFile], from set: FileSet, rail: Guardrail, in inv: Inventory? = nil) -> [Item] {
        guard set.keeper == nil else { return [] }
        return files.compactMap { f in
            guard (try? rail.check(f.path, quick: true)) != nil else { return nil }
            var i = Item(path: f.path, title: f.name, category: .of(f.kind), bytes: f.bytes, ownBytes: 0, changed: f.date, verdict: .yours,
                         what: Sorter.describe(f.kind, (f.name as NSString).pathExtension.lowercased()), effect: "You lose it unless you have another copy.")
            i.isFolder = false; i.fileID = inv.map { $0.fileID(f.path) } ?? FileID.of(f.path); i.batch = set.path; i.owners = set.item?.owners ?? []
            return i
        }
    }
}

// MARK: Apps

/// An installed app and what this Mac knows about how much it is used.
public struct AppUse: Identifiable, Sendable {
    public enum Group: Int, CaseIterable, Sendable { case never, tried, quiet, background, unclear, used }
    public var id: String { item.path }
    public var item: Item
    public var bundleID = ""
    public var group = Group.used
    /// Nil when macOS has no record of the app being opened.
    public var opened: Date?
    /// Days it was opened on.
    public var days = 0
    /// When this copy arrived. Updating an app replaces it, which also clears macOS's record.
    public var added: Date?
    /// The day the record for this app starts.
    public var since: Date?
    /// When the app last saved settings or data. It can be older than macOS's own record.
    public var saved: Date?
    public var running = false
    /// A background service that starts something inside the app.
    public var helper = false
    public var password = false
    /// A tiny app Chrome made to open one website.
    public var shortcut = false
    public var fromStore = false
    /// Only known for a phone.
    public var phone: PhoneApp?
    /// Folders it made in the Library that may go with it.
    public var data: [Item] = []
    public var dataBytes: Int64 { data.reduce(0) { $0 + $1.bytes } }
}

public enum AppUses {
    /// What macOS noted about one app.
    public struct Record: Sendable {
        public var opened: Date?, days: [Date], added: Date?
        public init(opened: Date? = nil, days: [Date] = [], added: Date? = nil) { self.opened = opened; self.days = days; self.added = added }
        public static func of(_ path: String) -> Record {
            guard let m = MDItemCreate(nil, path as CFString) else { return Record() }
            func get<T>(_ k: String) -> T? { MDItemCopyAttribute(m, k as CFString) as? T }
            return Record(opened: get("kMDItemLastUsedDate"), days: get("kMDItemUsedDates") ?? [], added: get("kMDItemDateAdded"))
        }
    }

    /// Sorts one app by the evidence. A missing record proves little when the record itself is young.
    static func group(_ u: AppUse, now: Date) -> AppUse.Group {
        func days(_ d: Date?) -> Double { d.map { now.timeIntervalSince($0) / 86_400 } ?? .infinity }
        if u.running || u.helper, u.opened == nil || u.days <= 2 { return .background }
        guard u.opened != nil else {
            // Nothing saved at all means a new app that never ran. Something saved lately means the record is missing something.
            if u.saved == nil { return .never }
            return days(u.since) < 14 || days(u.saved) < 30 ? .unclear : .never
        }
        // Updated lately, but it had saved things long before: the few days on record are not the whole story.
        let updated = days(u.added) < 21 && u.data.contains { i in (birth(i.path).map { days($0) } ?? 0) > days(u.added) + 3 }
        if days(u.opened) >= 30 { return u.days <= 2 && !updated ? .tried : .quiet }
        if u.days <= 2, days(u.opened) >= 2 { return updated ? .unclear : .tried }
        return .used
    }

    static func birth(_ path: String) -> Date? {
        var st = stat()
        return lstat(path, &st) == 0 ? Date(timeIntervalSince1970: Double(st.st_birthtimespec.tv_sec)) : nil
    }
    static func written(_ path: String) -> Date? {
        var st = stat()
        return lstat(path, &st) == 0 ? Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)) : nil
    }

    public static func find(in inv: Inventory, rail: Guardrail, running: Set<String>? = nil, now: Date = Date(), record: (String) -> Record = Record.of) -> [AppUse] {
        let on = running ?? Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let list = inv.items.filter { $0.category == .apps && $0.path.hasSuffix(".app") && ($0.verdict != .keep || $0.path.hasPrefix(inv.home)) }
        let records = list.map { record($0.path) }
        func apple(_ i: Item) -> Bool { i.owners.first?.hasPrefix("com.apple.") ?? false }
        // macOS keeps its own apps' history elsewhere, so only the others say when the record begins.
        let start = zip(list, records).filter { !apple($0.0) }.flatMap(\.1.days).min()
        let services = helpers(inv.home)

        return zip(list, records).compactMap { i, r -> AppUse? in
            guard !apple(i), i.owners.first != "local.silt.app" else { return nil }
            var u = AppUse(item: i)
            u.bundleID = i.owners.first ?? ""
            u.shortcut = [".app.", "-crx-"].contains { u.bundleID.contains($0) } && i.path.contains(" Apps.localized/")
            u.opened = r.opened; u.added = r.added
            u.days = Set(r.days.map { Calendar.current.startOfDay(for: $0) }).count
            u.since = [start, r.added].compactMap { $0 }.max()
            u.running = on.contains(u.bundleID)
            u.helper = services.contains { $0.contains(i.path + "/") }
            u.password = i.path.hasPrefix("/Applications/") && Guardrail.needsPassword(i.path)
            let fm = FileManager.default
            u.fromStore = fm.fileExists(atPath: i.path + "/Contents/_MASReceipt") || fm.fileExists(atPath: i.path + "/WrappedBundle")

            let library = inv.home + "/Library/", id = u.bundleID
            let theirs = inv.items.filter { !id.isEmpty && $0.owners.contains(id) && $0.path.hasPrefix(library) }
            var paths = theirs.filter { $0.verdict != .keep }.map(\.path)
            if !id.isEmpty { paths += ["Application Support/\(id)", "Caches/\(id)", "HTTPStorages/\(id)", "WebKit/\(id)", "Containers/\(id)", "Saved Application State/\(id).savedState"].map { library + $0 } }
            // Another app may use the same folder, so a name match counts only when no other app claims it.
            var seen = Set<String>()
            u.data = paths.filter { seen.insert($0).inserted }.compactMap { p in inv.item(at: p, rail: rail) }.filter { $0.verdict != .keep && $0.bytes > 0 }
            let tops = u.data
            u.data = tops.filter { d in !tops.contains { $0.path != d.path && d.path.hasPrefix($0.path + "/") } }.sorted { $0.bytes > $1.bytes }
            u.saved = ([written(library + "Preferences/\(id).plist")] + theirs.map(\.changed) + u.data.map(\.changed)).compactMap { $0 }.max()
            u.group = i.verdict == .keep ? .background : group(u, now: now)
            return u
        }.sorted { $0.item.bytes + $0.dataBytes > $1.item.bytes + $1.dataBytes }
    }

    static func helpers(_ home: String) -> [String] {
        [home + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"].flatMap { d in
            ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".plist") }.compactMap { f in
                (NSDictionary(contentsOfFile: d + "/" + f) as? [String: Any]).map { p in ([p["Program"] as? String ?? ""] + (p["ProgramArguments"] as? [String] ?? [])).joined(separator: "\n") + "/" }
            }
        }
    }
}

// MARK: What the user decided

/// What the user said to keep, so Silt never asks twice and never lets it onto the list with something bigger.
public struct Decisions: Codable, Sendable {
    /// Path or set id, and its size at the time. Zero for apps, whose size changes with every update.
    public private(set) var kept: [String: Int64] = [:]
    public init() {}

    public mutating func keep(_ id: String, bytes: Int64) { kept[id] = bytes }
    public mutating func forget(_ id: String) { kept[id] = nil }
    /// False again once the thing has grown by a fifth, because that is a new question.
    public func settled(_ id: String, bytes: Int64) -> Bool { kept[id].map { $0 == 0 || Double(bytes) <= Double($0) * 1.2 } ?? false }
    public var paths: [String] { kept.keys.filter { !$0.contains("#") } }

    static func file(_ phone: String?) -> URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Silt/kept\(phone.map { "-" + $0 } ?? "").json") }
    /// Each phone has its own list, by serial number.
    public static func load(_ phone: String? = nil) -> Decisions { (try? Data(contentsOf: file(phone))).flatMap { try? JSONDecoder().decode(Decisions.self, from: $0) } ?? Decisions() }
    public func save(_ phone: String? = nil) {
        try? FileManager.default.createDirectory(at: Self.file(phone).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.file(phone), options: .atomic)
    }
}
