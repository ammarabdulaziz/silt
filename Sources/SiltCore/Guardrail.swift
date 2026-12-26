import AppKit

public enum Refusal: Error, Equatable, CustomStringConvertible {
    case outside, protected, link, changed, open(String), running(String), needed(String), lastCopy, chosen, password
    /// Only for a phone: a shelf to pick from, and things Android needs.
    case pick, phone

    public var description: String {
        switch self {
        case .outside: return "It is outside the places Silt may clean."
        case .protected: return "It is protected. Removing it could break your Mac, an app or your logins."
        case .link: return "It is a link, or sits behind one."
        case .changed: return "It changed since the scan. Scan again first."
        case .open(let who): return "\(who) is using it. Quit \(who) and try again."
        case .running(let what): return "\(what) is running from inside it. Stop it and try again."
        case .needed(let who): return "It is named in \(who.prefix(1).lowercased() + who.dropFirst()). Change that first."
        case .chosen: return "You chose to keep it, or something inside it."
        case .password: return "macOS wants your password for this one. Show it in Finder, then press Command-Delete."
        case .pick: return "It holds too much to go in one piece. Look through it and pick what you do not need."
        case .phone: return "Android or an app on the phone depends on it."
        case .lastCopy: return "The other copy is gone or has changed, so this one stays."
        }
    }
}

/// The fixed rules that decide what may be removed. Neither the AI nor the user can switch them off.
public struct Guardrail: Sendable {
    public let home: String
    let references: [(path: String, source: String)]
    let processes: String
    let openApps: [String: String]
    /// Paths the inventory marked as kept.
    let kept: [String]
    /// Paths the user said to keep.
    public var chosen: [String] = []
    /// Set when the paths are on a phone, where other rules apply.
    let phone: PhoneRules?

    /// Never removable, along with everything inside.
    static let sealed = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".config", ".claude", ".codex", ".cursor", ".agents", ".docker", ".colima", ".gemini",
        "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Calendars", "Library/Photos", "Library/Preferences",
        "Library/Mobile Documents", "Library/CloudStorage", "Library/Safari", "Library/Accounts",
        "Library/Application Support/AddressBook", "Library/Application Support/com.apple.TCC", "Library/Application Support/Silt",
    ].map { $0.lowercased() }
    /// The folder itself may never go, though things inside may.
    static let roots = [
        "Desktop", "Desktop/Projects", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications", "Library",
        "Library/Caches", "Library/Application Support", "Library/Containers", "Library/Group Containers", "Library/Logs", "Library/LaunchAgents",
        "Library/HTTPStorages", "Library/WebKit", "Library/Saved Application State", "Library/Android", "Library/Developer",
        ".cache", ".npm", ".nvm", ".nvm/versions/node", ".gradle", ".local", ".local/share", ".t3", ".t3/projects", ".t3/worktrees", ".Trash",
    ].map { $0.lowercased() }
    static let configs = [
        ".claude.json", ".claude/settings.json", ".codex/config.toml", ".cursor/mcp.json", ".gemini/config/mcp_config.json",
        ".config/opencode/opencode.json", "Library/Application Support/Claude/claude_desktop_config.json", ".zshrc", ".zprofile", ".bash_profile",
    ]

    public init(home: String = NSHomeDirectory(), kept: [String] = [], processes: String? = nil, openApps: [String: String]? = nil) {
        let real = Disk.realpath(home) ?? home
        self.home = real; self.kept = kept; phone = nil
        references = Self.findReferences(home: real)
        self.processes = processes ?? Self.output("/bin/ps", ["-axwwo", "command="])
        self.openApps = openApps ?? NSWorkspace.shared.runningApplications.reduce(into: [:]) { d, a in if let id = a.bundleIdentifier { d[id] = a.localizedName ?? id } }
    }

    /// The rules for a phone. Nothing on this Mac is looked at.
    public init(phone: PhoneRules, kept: [String] = []) {
        home = PhoneRules.home; self.kept = kept; self.phone = phone; references = []; processes = ""; openApps = [:]
    }

    /// `quick` skips the open-app and process checks, for deciding whether something may be added to the list at all.
    public func check(_ path: String, owners: [String] = [], quick: Bool = false) throws {
        if let phone {
            try phone.check(path)
            if kept.contains(where: { Self.contains(path, $0) && !path.hasPrefix(PhoneRules.apps + "/") }) { throw Refusal.phone }
            if chosen.contains(where: { Self.contains(path, $0) }) { throw Refusal.chosen }
            return
        }
        guard !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." }) else { throw Refusal.outside }
        let parent = (path as NSString).deletingLastPathComponent
        guard Disk.realpath(parent) == parent, FileID.of(path) != nil else { throw Refusal.link }

        if path.hasPrefix("/Applications/") {
            guard path.hasSuffix(".app"), parent == "/Applications" else { throw Refusal.outside }
            if path == Bundle.main.bundlePath { throw Refusal.open("Silt") }
        } else {
            guard path.hasPrefix(home + "/"), path.count > home.count + 1 else { throw Refusal.outside }
            // Compare without case: a normal Mac disk treats .SSH and .ssh as the same folder.
            let low = String(path.dropFirst(home.count + 1)).lowercased()
            for s in Self.sealed where Self.contains(s, low) || Self.contains(low, s) { throw Refusal.protected }
            for r in Self.roots where Self.contains(low, r) { throw Refusal.protected }
            // Never take a piece out of a repository's own records.
            if low.split(separator: "/").contains(".git") { throw Refusal.protected }
        }
        // Something kept may hold removable parts, such as Chrome's caches. The reverse is never allowed.
        if kept.contains(where: { Self.contains(path, $0) }) { throw Refusal.protected }
        if let by = dependent(on: path) { throw Refusal.needed(by) }
        if chosen.contains(where: { Self.contains(path, $0) }) { throw Refusal.chosen }
        guard !quick else { return }
        if path.hasPrefix("/Applications/"), Self.needsPassword(path) { throw Refusal.password }
        for id in owners { if let name = openApps[id] { throw Refusal.open(name) } }
        // Only a folder can have a program running from inside it.
        var st = stat()
        if lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, let r = processes.range(of: path + "/") {
            // Name the program: the first word of that line, without its folder.
            let line = processes[processes.lineRange(for: r)]
            let app = line.range(of: #"/([^/]+)\.app/"#, options: .regularExpression).map { String(line[$0].dropFirst().dropLast(5)) }
            throw Refusal.running(app ?? ((line.split(separator: " ").first.map(String.init) ?? "A program") as NSString).lastPathComponent)
        }
    }

    /// Apps from the App Store and some installers belong to macOS, so only Finder can move them, after asking for a password.
    public static func needsPassword(_ path: String) -> Bool { access(path, W_OK) != 0 }

    public func dependent(on path: String) -> String? { references.first { Self.contains(path, $0.path) }?.source }

    public func openOwner(_ owners: [String]) -> (name: String, id: String)? { owners.lazy.compactMap { id in openApps[id].map { ($0, id) } }.first }

    static func contains(_ outer: String, _ inner: String) -> Bool { !outer.isEmpty && (inner == outer || inner.hasPrefix(outer + "/")) }

    /// Home paths named by agent settings, shell startup files and background services.
    static func findReferences(home: String) -> [(path: String, source: String)] {
        let fm = FileManager.default
        var files = configs.map { (home + "/" + $0, $0.lowercased().contains("claude") ? "Your Claude settings" : $0.hasPrefix(".z") || $0.hasPrefix(".bash") ? "Your terminal settings (\($0))" : "The settings file ~/\($0)") }
        for dir in [home + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".plist") { files.append((dir + "/" + f, "The background service \(f.dropLast(6))")) }
        }
        let h = NSRegularExpression.escapedPattern(for: home)
        guard let re = try? NSRegularExpression(pattern: "(?:" + h + "|\\$HOME|~)(/[^\"'<>:;$\\n]+)") else { return [] }
        var out: [(String, String)] = []
        for (file, source) in files {
            guard let data = fm.contents(atPath: file), data.count < 20_000_000 else { continue }
            var text = String(decoding: data, as: UTF8.self)
            if data.starts(with: Data("bplist".utf8)), let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
               let xml = try? PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0) { text = String(decoding: xml, as: UTF8.self) }
            // Claude's own file lists every folder it was ever opened in. Only its tool settings matter here.
            if file.hasSuffix(".claude.json"), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let m = try? JSONSerialization.data(withJSONObject: o["mcpServers"] ?? [:]) { text = String(decoding: m, as: UTF8.self) }
            if file.hasSuffix("config.toml") { text = text.components(separatedBy: "\n").filter { !$0.hasPrefix("[projects.") }.joined(separator: "\n") }
            text = text.replacingOccurrences(of: "\\/", with: "/")
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let r = Range(m.range(at: 1), in: text) { out.append((home + text[r].trimmingCharacters(in: .whitespaces), source)) }
            }
        }
        return out
    }

    static func output(_ tool: String, _ args: [String]) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }
}

/// Things worth knowing before a project goes.
public enum Git {
    public static func warning(_ path: String) -> String? {
        guard FileManager.default.fileExists(atPath: path + "/.git") else { return "This project is not in git, so this may be the only copy." }
        func git(_ a: [String]) -> String {
            Guardrail.output("/usr/bin/git", ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", path] + a).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var out: [String] = []
        let dirty = git(["status", "--porcelain"]).split(separator: "\n").count
        if dirty > 0 { out.append("\(dirty) uncommitted change\(dirty == 1 ? "" : "s")") }
        if git(["remote"]).isEmpty { out.append("no remote, so its history may exist only here") }
        else {
            let ahead = Int(git(["rev-list", "--count", "HEAD", "--branches", "--not", "--remotes"])) ?? 0
            if ahead > 0 { out.append("\(ahead) commit\(ahead == 1 ? "" : "s") not pushed") }
            if !git(["stash", "list"]).isEmpty { out.append("stashed work") }
        }
        return out.isEmpty ? nil : "Not saved elsewhere: " + out.joined(separator: ", ") + "."
    }
    /// True when git keeps track of a file, or of anything in a folder.
    public static func tracked(_ path: String) -> Bool {
        var st = stat()
        let folder = lstat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR
        let dir = folder ? path : (path as NSString).deletingLastPathComponent, name = folder ? "." : (path as NSString).lastPathComponent
        return !Guardrail.output("/usr/bin/git", ["-c", "core.fsmonitor=false", "-C", dir, "ls-files", "--", name]).prefix(1).isEmpty
    }
}
