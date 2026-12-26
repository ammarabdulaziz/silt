import AppKit

/// One thing the user can understand and decide about.
public struct Item: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public var title: String
    public var category: Category
    /// Everything inside.
    public internal(set) var bytes: Int64
    /// `bytes` without the items listed separately beneath it.
    public var ownBytes: Int64
    public var changed: Date?
    public var opened: Date?
    public var verdict: Verdict
    public var what: String
    public var effect: String
    public var owners: [String] = []
    public var how: String?
    public var parent: String?
    public var isFolder = true
    public var isProject = false
    /// False when Silt only has a guess. These are what the AI is asked about.
    public var known = true
    /// The text came from the AI, not from Silt's own rules.
    public var fromAI = false
    public var fileID: FileID?
    /// Set when this is an extra copy. The other copy must still exist when this one is removed.
    public var twinOf: String?
    public var note: String?
    /// Items made of many like pieces, such as one per Chrome profile, share a family name.
    public var family: String?
    /// Set on files picked one by one from the same folder, so the lists can show them as one line.
    public var batch: String?
    /// False for a shelf such as the camera folder, where you pick single things instead.
    public var whole = true
    /// It may go onto the list in one piece.
    public var canGo: Bool { verdict != .keep && whole }

    public init(path: String, title: String, category: Category, bytes: Int64, ownBytes: Int64, changed: Date? = nil, verdict: Verdict, what: String, effect: String) {
        self.path = path; self.title = title; self.category = category; self.bytes = bytes; self.ownBytes = ownBytes
        self.changed = changed; self.verdict = verdict; self.what = what; self.effect = effect
    }

    public static func == (a: Item, b: Item) -> Bool { a.path == b.path && a.what == b.what && a.verdict == b.verdict && a.note == b.note && a.twinOf == b.twinOf }
    public func hash(into h: inout Hasher) { h.combine(path) }
    public var lastUsed: Date? { opened ?? changed }
}

public struct InstalledApp: Sendable { public let name: String, id: String, path: String }

public struct Inventory: @unchecked Sendable {
    public init() {}
    public var items: [Item] = []
    /// Bytes in things too small to list, by category.
    public var small: [Category: Int64] = [:]
    public var roots: [Node] = []
    public var apps: [InstalledApp] = []
    /// Folders Silt was not allowed to read.
    public var hidden: [String] = []
    public var fullAccess = false
    public var used: Int64 = 0, total: Int64 = 1
    public var files = 0
    public var home = ""
    /// Copies of itself that Chrome left in a hidden macOS folder. A restart clears them.
    public var chromeCopies = 0
    /// Set when this is a phone and not the Mac.
    public var phone: PhoneFiles?
    /// Large single files the lists fold into a shelf. The AI should still know them.
    public var also: [Item] = []
    /// Lines worth telling the AI that no single item shows.
    public var facts: [String] = []

    public var free: Int64 { total - used }
    public func bytes(_ c: Category) -> Int64 {
        let listed = items.reduce(Int64(0)) { $0 + ($1.category == c ? $1.ownBytes : 0) } + (small[c] ?? 0)
        return c == .system ? listed + unseen : listed
    }
    /// macOS itself, other accounts, and folders Silt could not read.
    public var unseen: Int64 { max(0, used - roots.reduce(0) { $0 + $1.size }) }
    /// Marks what other programs point at, so neither the lists nor the AI suggest it.
    public mutating func mark(with rail: Guardrail) {
        for k in items.indices where items[k].verdict != .keep {
            if let by = rail.dependent(on: items[k].path) {
                items[k].verdict = .keep; items[k].note = "In use by \(by.prefix(1).lowercased() + by.dropFirst())"
                items[k].how = "It is named in \(by.prefix(1).lowercased() + by.dropFirst()). Change that first if you want to remove it."
            }
        }
        // A folder holding something kept is kept too.
        let kept = items.filter { $0.verdict == .keep && $0.how?.hasPrefix("It is named in") == true }.map(\.path)
        for k in items.indices where items[k].verdict != .keep {
            if let inner = kept.first(where: { $0.hasPrefix(items[k].path + "/") }) {
                items[k].verdict = .keep; items[k].how = "It holds \((inner as NSString).lastPathComponent), which is in use."
            }
        }
    }
    public func node(_ path: String) -> Node? { roots.lazy.compactMap { $0.find(path) }.first }
    public func fileID(_ path: String) -> FileID? { phone.map { $0.id(path) } ?? FileID.of(path) }
    /// The way back from `short`.
    public func full(_ p: String) -> String {
        guard phone != nil else { return p.hasPrefix("~") ? home + p.dropFirst() : p }
        if p == "All apps" { return PhoneRules.caches }
        if p == "Phone" || p.hasPrefix("Phone/") { return home + p.dropFirst(5) }
        if p == "/sdcard" || p.hasPrefix("/sdcard/") { return home + p.dropFirst(7) }
        return p.hasPrefix("/") || p.hasPrefix(PhoneRules.apps + "/") ? p : PhoneRules.apps + "/" + p
    }
    public func short(_ path: String) -> String {
        if phone != nil { return path == PhoneRules.caches ? "All apps" : path == home ? "Phone" : path.hasPrefix(home + "/") ? "Phone" + path.dropFirst(home.count) : path.hasPrefix(PhoneRules.apps + "/") ? String(path.dropFirst(PhoneRules.apps.count + 1)) : path }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

public enum Survey {
    static let personalFolders: Set<String> = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"]

    public static func isPersonal(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/"), let first = path.dropFirst(home.count + 1).split(separator: "/", maxSplits: 1).first else { return false }
        return !first.hasPrefix(".") && first != "Library" && first != "Applications"
    }

    /// Without Full Disk Access these make macOS ask about every app in turn, so leave them out.
    static func offLimits(_ home: String) -> Set<String> {
        Set(["Library/Containers", "Library/Group Containers", "Library/Mail", "Library/Messages", "Library/Safari", "Library/Calendars", "Library/Photos",
             "Library/Accounts", "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB", "Library/Application Support/com.apple.TCC", ".Trash"].map { home + "/" + $0 })
    }

    public static func run(home: String = NSHomeDirectory(), others: [String] = ["/Applications", "/opt/homebrew", "/Library", "/usr/local", "/private/var/vm"],
                           fullAccess: Bool? = nil, scanner: Scanner = Scanner()) -> Inventory {
        let home = Disk.realpath(home) ?? home
        let access = fullAccess ?? Disk.hasFullAccess(home)
        var skip: Set<String> = [home + "/Library/CloudStorage", home + "/Library/Mobile Documents"]
        if !access { skip.formUnion(offLimits(home)) }
        var inv = Inventory()
        inv.home = home; inv.fullAccess = access
        inv.roots = [scanner.scan(home, skipping: skip) { isPersonal($0, home: home) }]
        for o in others where FileID.of(o) != nil { inv.roots.append(scanner.scan(o)) }
        // macOS keeps temporary files in T and C. X beside them holds copies that share their storage, so its size means nothing.
        if let temp = Disk.realpath(NSTemporaryDirectory()), temp.hasPrefix("/private/var/folders/"), !others.isEmpty {
            let base = (temp as NSString).deletingLastPathComponent
            for d in ["T", "C"] where FileID.of(base + "/" + d) != nil { inv.roots.append(scanner.scan(base + "/" + d)) }
            inv.chromeCopies = ((try? FileManager.default.contentsOfDirectory(atPath: base + "/X/com.google.Chrome.code_sign_clone")) ?? []).count
        }
        let cap = Disk.capacity()
        inv.used = cap.total - cap.free; inv.total = cap.total; inv.files = scanner.filesSeen
        inv.hidden = (access ? [] : ["Library/Containers", "Library/Group Containers"].map { home + "/" + $0 }) + scanner.unreadable
        inv.apps = installedApps(home)
        var sorter = Sorter(home: home, apps: inv.apps)
        for r in inv.roots { sorter.place(r) }
        inv.items = sorter.items.sorted { $0.bytes > $1.bytes }
        inv.small = sorter.small
        return inv
    }

    public static func installedApps(_ home: String) -> [InstalledApp] {
        var out: [InstalledApp] = []
        for dir in ["/Applications", home + "/Applications", "/Applications/Utilities", "/Applications/Setapp", "/System/Applications"] {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".app") {
                let p = dir + "/" + f
                out.append(InstalledApp(name: String(f.dropLast(4)), id: Bundle(path: p)?.bundleIdentifier ?? "", path: p))
            }
        }
        return out
    }
}

/// Turns the measured tree into items. Every byte ends up in exactly one item or in `small`.
struct Sorter {
    let home: String
    let apps: [InstalledApp]
    var items: [Item] = []
    var small: [Category: Int64] = [:]

    struct Pattern { let rule: Int; let parts: [String] }
    struct State { let pattern: Int; let depth: Int; let star: String? }
    /// How to tell a file from another one put in its place later.
    var ids: (String) -> FileID? = FileID.of
    /// Folders that only hold unrelated things.
    var shelves = Survey.personalFolders
    static let patterns: [Pattern] = Knowledge.rules.enumerated().flatMap { i, r in r.paths.map { Pattern(rule: i, parts: $0.split(separator: "/").map(String.init)) } }

    init(home: String, apps: [InstalledApp]) { self.home = home; self.apps = apps }

    static func fits(_ pattern: String, _ name: String) -> String?? {
        guard let star = pattern.firstIndex(of: "*") else { return pattern == name ? .some(nil) : nil }
        let a = pattern[..<star], b = pattern[pattern.index(after: star)...]
        guard name.count >= a.count + b.count, name.hasPrefix(a), name.hasSuffix(b) else { return nil }
        return .some(String(name.dropFirst(a.count).dropLast(b.count)))
    }

    mutating func place(_ root: Node) {
        if root.name == home {
            let start = Self.patterns.indices.map { State(pattern: $0, depth: 0, star: nil) }
            for c in root.children { visit(c, start, in: root) }
            small[.documents, default: 0] += root.small
        } else if root.name == "/Applications" {
            for c in root.children { application(c) }
            small[.apps, default: 0] += root.small
        } else {
            let brew = root.name == "/opt/homebrew"
            for c in root.children where c.isDir && c.size > 100_000_000 {
                var i = item(c, title: brew ? "Homebrew \(c.name)" : root.name.hasPrefix("/private/var") ? "macOS temporary files: \(c.name)" : "\(root.name)/\(c.name)", brew ? .dev : .system, .keep,
                             what: "Files shared by the whole Mac.", effect: "Tools or apps would stop working.")
                if brew && c.name == "Cellar" { i.title = "Homebrew tools"; i.what = "Programs you installed with brew."; i.how = "Run brew list to see them and brew uninstall to remove one. brew cleanup clears old versions." }
                if brew && c.name == "var" { i.title = "Homebrew databases and logs"; i.what = "Data for services such as MySQL, PostgreSQL or Redis installed with brew."; i.effect = "Your local databases would be lost."; i.how = "Drop old databases from your database app, for example TablePlus." }
                add(i)
            }
            small[brew ? .dev : .system, default: 0] += root.size - root.children.filter { $0.isDir && $0.size > 100_000_000 }.reduce(0) { $0 + $1.size }
        }
    }

    func item(_ n: Node, title: String, _ c: Category, _ v: Verdict, what: String, effect: String) -> Item {
        var i = Item(path: n.path, title: title, category: c, bytes: n.size, ownBytes: n.size, changed: n.changedDate, verdict: v, what: what, effect: effect)
        i.isFolder = n.isDir
        return i
    }
    mutating func add(_ i: Item) { var i = i; i.fileID = ids(i.path); items.append(i) }

    /// Adds `i` after giving anything found by `inside` its own line beneath it.
    mutating func add(_ i: Item, inside: (inout Sorter) -> Void) {
        let mark = items.count
        inside(&self)
        var i = i
        // Never offer a folder that holds something Silt keeps. List what is inside instead.
        if i.verdict != .keep, items[mark...].contains(where: { $0.verdict == .keep }) {
            small[i.category, default: 0] += i.bytes - items[mark...].reduce(0) { $0 + $1.ownBytes }
            return
        }
        // A folder that is only a wrapper around what is listed inside it adds nothing.
        let inner = items[mark...].filter { $0.parent == nil }.reduce(0) { $0 + $1.bytes }
        if !i.isProject, i.verdict != .keep, inner > 0, i.bytes - inner < 5_000_000 { small[i.category, default: 0] += i.bytes - inner; return }
        for k in mark..<items.count where items[k].parent == nil { items[k].parent = i.path; i.ownBytes -= items[k].bytes }
        add(i)
    }

    // MARK: Known places

    private mutating func visit(_ n: Node, _ states: [State], in parent: Node, rulesOnly: Bool = false) {
        var alive: [State] = [], done: State?
        for s in states {
            let p = Self.patterns[s.pattern]
            guard s.depth < p.parts.count, let star = Self.fits(p.parts[s.depth], n.name) else { continue }
            let next = State(pattern: s.pattern, depth: s.depth + 1, star: star ?? s.star)
            if next.depth == p.parts.count { if done == nil || star == nil { done = next } } else { alive.append(next) }
        }
        if let d = done {
            let r = Knowledge.rules[Self.patterns[d.pattern].rule], parts = Self.patterns[d.pattern].parts
            var title = r.title.replacingOccurrences(of: "{*}", with: pretty(d.star ?? n.name))
            title = title.replacingOccurrences(of: "{last}", with: pretty(parts.last!)).replacingOccurrences(of: "{first}", with: pretty(parts[0]))
            if parts.first == ".npm", let j = try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: n.path + "/package.json"))) as? [String: Any],
               let tool = (j["dependencies"] as? [String: Any])?.keys.sorted().first { title = "Tool you ran with npx: \(tool)" }
            guard n.size >= 10_000_000 else { small[r.category, default: 0] += n.size; return }
            var i = item(n, title: title, r.category, r.verdict, what: r.what, effect: r.effect)
            i.owners = r.owners; i.how = r.how
            i.family = r.title.replacingOccurrences(of: #"[ :(]*\{\*\}\)?"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if r.title.contains("{last}") || r.title.contains("{first}") { i.family = nil }
            add(i) { s in if !alive.isEmpty { for c in n.children { s.visit(c, alive, in: n, rulesOnly: true) } } }
            return
        }
        if rulesOnly {
            if !alive.isEmpty { for c in n.children { visit(c, alive, in: n, rulesOnly: true) } }
            return
        }
        let rel = String(n.path.dropFirst(home.count + 1))
        let special = ["Library", "Library/Application Support", "Library/Caches", "Library/Containers", "Library/Group Containers", "Library/Logs", "Library/Developer", "Library/Android", "Library/pnpm", ".cache", ".t3", ".local", ".local/share", ".npm", ".gradle", ".android", ".bun", ".m2", ".ollama"].contains(rel)
        if special || (!alive.isEmpty && !Survey.personalFolders.contains(rel) && !rel.hasPrefix("Library/Application Support/")) {
            for c in n.children { visit(c, alive, in: n) }
            small[rel.hasPrefix("Library") ? .appData : .dev, default: 0] += n.small
            return
        }
        if rel.hasPrefix("Library/") { library(n, rel, alive) }
        else if n.name.hasPrefix(".") || rel.hasPrefix(".") { hiddenFolder(n) }
        else if rel == "Applications" { for c in n.children { application(c) }; small[.apps, default: 0] += n.small }
        else { personal(n, depth: 0) }
    }

    private func pretty(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "--", with: "/")
        if t.hasPrefix("com.") || t.hasPrefix("net.") || t.hasPrefix("org."), let a = app(for: s) { return a.name }
        if ["com.", "net.", "org.", "ru.", "de.", "ai.", "io.", "app."].contains(where: t.hasPrefix), case let p = t.split(separator: "."), p.count > 2 { return String(["app", "desktop", "mac", "macos", "stable"].contains(p.last!.lowercased()) ? p[p.count - 2] : p.last!) }
        while t.hasPrefix(".") || t.hasPrefix("_") || t.hasPrefix("@") { t.removeFirst() }
        return t
    }

    private func app(for folder: String) -> InstalledApp? {
        var f = folder.lowercased()
        // Group containers start with a team ID or "group."
        if let dot = f.firstIndex(of: "."), f.distance(from: f.startIndex, to: dot) == 10 { f = String(f[f.index(after: dot)...]) }
        if f.hasPrefix("group.") { f.removeFirst(6) }
        let squashed = Installers.squash(f)
        if let id = ["code": "com.microsoft.vscode", "zoom.us": "us.zoom.xos"][f], let a = apps.first(where: { $0.id.lowercased() == id }) { return a }
        return apps.first { $0.id.lowercased() == f || $0.name.lowercased() == f }
            ?? apps.first { !$0.id.isEmpty && f.hasPrefix($0.id.lowercased() + ".") }
            ?? apps.filter { let n = Installers.squash($0.name); return n.count >= 4 && squashed.hasPrefix(n) }.max { $0.name.count < $1.name.count }
    }

    private mutating func library(_ n: Node, _ rel: String, _ alive: [State]) {
        let parts = rel.split(separator: "/").map(String.init)
        let cache = parts[1] == "Caches", logs = parts[1] == "Logs"
        guard n.size >= 20_000_000 else { small[.appData, default: 0] += n.size; return }
        // Some containers are named by a code. Their real name is in a file inside.
        let label = UUID(uuidString: n.name) == nil ? n.name : ((NSDictionary(contentsOfFile: n.path + "/.com.apple.containermanagerd.metadata.plist")?["MCMMetadataIdentifier"] as? String) ?? n.name)
        let owner = app(for: label)
        let apple = label.lowercased().hasPrefix("com.apple") || label.hasPrefix("group.com.apple") || label.hasPrefix("Apple")
        let name = owner?.name ?? pretty(label)
        var i: Item
        if apple || parts.count == 2 {
            i = item(n, title: apple ? "macOS: \(label)" : name, .system, .keep, what: "Files macOS manages by itself.", effect: "Parts of macOS could misbehave.")
        } else if cache {
            i = item(n, title: "\(name) temporary files", .appData, .safe, what: "Files \(name) keeps so it does not have to download or work them out again.", effect: "\(name) makes them again when it needs them.")
        } else if logs {
            i = item(n, title: "\(name) logs", .appData, .safe, what: "Notes the program wrote about what it did.", effect: "Nothing you will notice.")
        } else if let owner {
            i = item(n, title: "\(owner.name) data", .appData, .yours, what: "Settings, accounts and saved work for \(owner.name).", effect: "\(owner.name) starts as if new. Anything saved only inside it is lost.")
            i.known = false
        } else {
            i = item(n, title: "\(name) data", .appData, .yours, what: "Data from a program called \(name). Silt found no app with that name installed.", effect: "If the program is gone, nothing. If it is still in use, it starts as if new.")
            i.known = false; i.note = "App not found"
        }
        if let owner { i.owners = [owner.id] }
        add(i) { s in if !alive.isEmpty { for c in n.children { s.visit(c, alive, in: n, rulesOnly: true) } } }
    }

    private mutating func hiddenFolder(_ n: Node) {
        guard n.isDir else { small[.dev, default: 0] += n.size; return }
        if n.marks.isProject && n.size >= 10_000_000 { project(n); return }
        if n.hasProject && n.size > 300_000_000 {
            for c in n.children { hiddenFolder(c) }
            small[.dev, default: 0] += n.small
            return
        }
        guard n.size >= 40_000_000 else { small[.dev, default: 0] += n.size; return }
        var i = item(n, title: pretty(n.name), n.mainKind == .model ? .models : .dev, .yours, what: "A hidden folder made by a program, not by you.", effect: "Silt is not sure what depends on it.")
        i.known = false
        add(i)
    }

    private mutating func application(_ n: Node) {
        guard n.name.hasSuffix(".app") else {
            if n.isDir { for c in n.children { application(c) }; small[.apps, default: 0] += n.small } else { small[.apps, default: 0] += n.size }
            return
        }
        let name = String(n.name.dropLast(4)), path = n.path
        var i = item(n, title: name, .apps, .yours, what: "An app you installed.", effect: "The app goes to the Trash. Its settings and data stay, and are listed under App data.")
        i.owners = [apps.first { $0.path == path }?.id ?? Bundle(path: path)?.bundleIdentifier ?? ""].filter { !$0.isEmpty }
        i.opened = MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
        // The folder's own date is when it was built, which says nothing about use.
        i.changed = nil
        if path.dropLast(n.name.count + 1) != "/Applications", path.hasPrefix("/Applications") {
            i.verdict = .keep; i.how = "It sits in a subfolder of Applications. Remove it with its own uninstaller."
        }
        add(i)
    }

    // MARK: The user's own folders

    mutating func personal(_ n: Node, depth: Int) {
        let ext = (n.name as NSString).pathExtension.lowercased()
        let packaged = n.isDir && Scanner.packages.contains(ext)
        guard n.isDir, !packaged else {
            guard n.size >= 1_000_000 else { small[Category.of(n.mainKind), default: 0] += n.size; return }
            if ext == "app" {
                add(item(n, title: n.name, .installers, .yours, what: "An app sitting outside the Applications folder.", effect: "The app goes to the Trash."))
            } else {
                let c = isBackup(n) ? Category.backups : Category.of(Kind.of(n.name))
                add(item(n, title: n.name, c, .yours, what: describe(Kind.of(n.name), ext), effect: "You lose it unless you have another copy."))
            }
            return
        }
        // A folder holding several projects is a shelf, not a project, unless it is a repository itself.
        let several = n.children.filter { $0.hasProject || $0.marks.isProject }.count
        if n.marks.isProject && (n.marks.contains(.git) || several < 3) {
            if n.size >= 5_000_000 { project(n) } else { small[.projects, default: 0] += n.size }
            return
        }
        if n.hasProject || (depth == 0 && shelves.contains(n.name)) || (n.size > 8_000_000_000 && depth < 3) {
            for c in n.children { personal(c, depth: depth + 1) }
            small[Category.of(n.children.isEmpty ? n.mainKind : nil), default: 0] += n.small
            return
        }
        guard n.size >= 5_000_000 else { small[Category.of(n.mainKind), default: 0] += n.size; return }
        let c = isBackup(n) ? Category.backups : Category.of(n.mainKind)
        add(item(n, title: n.name, c, .yours, what: "A folder with \(n.files.formatted()) file\(n.files == 1 ? "" : "s"), \(n.mainKind.map { "mostly \(plural($0))" } ?? "of mixed kinds").", effect: "You lose it unless you have another copy."))
    }

    private func isBackup(_ n: Node) -> Bool {
        var m: Node? = n
        while let x = m, x.parent != nil { if x.name.lowercased().contains("backup") { return true }; m = x.parent }
        return false
    }

    private func plural(_ k: Kind) -> String {
        switch k {
        case .video: return "videos"; case .image: return "images"; case .audio: return "audio"; case .document: return "documents"
        case .archive: return "zips and installers"; case .code: return "code"; case .model: return "AI models"; case .other: return "other files"
        }
    }

    private func describe(_ k: Kind, _ ext: String) -> String { Self.describe(k, ext) }
    static func describe(_ k: Kind, _ ext: String) -> String {
        switch k {
        case .video: return "A video."
        case .image: return "An image or design file."
        case .audio: return "An audio file."
        case .document: return ext == "sql" ? "A database export. It may be your only backup." : "A document."
        case .archive: return ["dmg", "pkg", "exe", "msi"].contains(ext) ? "An installer. You need it only to install the app again." : ["apk", "aab", "ipa", "wgt"].contains(ext) ? "A built phone or TV app." : "A compressed archive."
        case .model: return "An AI model."
        case .code: return "A code file."
        case .other: return "A file."
        }
    }

    private mutating func project(_ n: Node) {
        let type = Knowledge.projectType(n.marks)
        let plain: Set<String> = ["source", "src", "app", "web", "main", "frontend", "backend", "api", "admin", "server", "client", "website", "mobile"]
        let name = plain.contains(n.name.lowercased()) ? "\(n.parent.map { ($0.name as NSString).lastPathComponent } ?? "")/\(n.name)" : n.name
        var i = item(n, title: name, isBackup(n) ? .backups : .projects, .yours,
                     what: n.marks.contains(.worktree) ? "A second working copy (git worktree) of a \(type) project, usually made for an AI agent." : "A \(type) project.",
                     effect: "Your code goes to the Trash. Silt checks for unsaved git work before you confirm.")
        i.isProject = true
        add(i) { s in s.parts(of: n, project: name, depth: 0) }
    }

    private mutating func parts(of n: Node, project: String, depth: Int) {
        for c in n.children where c.isDir {
            if let r = Knowledge.rebuildable(c.name, in: n.marks) ?? (c.marks.contains(.venv) ? ("Python packages (\(c.name))", "A Python virtual environment.", "Create it again and run pip install.") : nil) {
                guard c.size >= 5_000_000 else { continue }
                add(item(c, title: "\(project): \(r.0)", .projects, .safe, what: r.1, effect: r.2))
            } else if depth < 6, c.name != ".git" { parts(of: c, project: project, depth: depth + 1) }
        }
    }
}
