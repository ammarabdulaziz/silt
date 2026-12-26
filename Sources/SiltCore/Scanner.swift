import Foundation

/// What kinds of file a folder holds, by bytes. The raw value is a lane in `Node.kinds`.
public enum Kind: Int, CaseIterable, Sendable {
    case other, video, image, audio, document, archive, code, model

    static let table: [String: Kind] = {
        var t: [String: Kind] = [:]
        func add(_ k: Kind, _ list: String) { for e in list.split(separator: " ") { t[String(e)] = k } }
        add(.video, "mp4 mov mkv avi webm m4v wmv flv mpg mpeg ts 3gp")
        add(.image, "jpg jpeg png gif heic heif webp tif tiff bmp raw cr2 cr3 nef arw dng psd psb ai svg eps sketch fig xd")
        add(.audio, "mp3 m4a wav aac flac aif aiff ogg opus wma caf")
        add(.document, "pdf doc docx xls xlsx ppt pptx txt md rtf csv pages numbers key epub odt html htm json xml sql")
        add(.archive, "zip dmg pkg iso tar gz tgz bz2 xz 7z rar apk aab ipa xip exe msi img wgt")
        add(.code, "js mjs cjs jsx tsx php py swift kt java c h cc cpp hpp go rs rb css scss vue dart map lock sh")
        add(.model, "gguf ggml safetensors onnx pt pth mlmodelc tflite ckpt")
        return t
    }()

    public static func of(_ name: String) -> Kind {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return .other }
        let ext = name[name.index(after: dot)...].lowercased()
        if ext == "bin", name.lowercased().hasPrefix("ggml") { return .model }
        return table[ext] ?? .other
    }
}

/// Files that say what sort of project a folder is.
public struct Marks: OptionSet, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let git = Marks(rawValue: 1), node = Marks(rawValue: 2), composer = Marks(rawValue: 4), cargo = Marks(rawValue: 8)
    public static let gradle = Marks(rawValue: 16), pods = Marks(rawValue: 32), python = Marks(rawValue: 64), flutter = Marks(rawValue: 128)
    public static let laravel = Marks(rawValue: 256), wordpress = Marks(rawValue: 512), xcode = Marks(rawValue: 1024), go = Marks(rawValue: 2048)
    public static let venv = Marks(rawValue: 4096), worktree = Marks(rawValue: 8192), swift = Marks(rawValue: 16384)

    static func of(_ name: String, isDir: Bool) -> Marks {
        switch name {
        case ".git": return isDir ? .git : [.git, .worktree]
        case "package.json": return .node
        case "composer.json": return .composer
        case "Cargo.toml": return .cargo
        case "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts": return .gradle
        case "Podfile": return .pods
        case "pyproject.toml", "requirements.txt": return .python
        case "pubspec.yaml": return .flutter
        case "artisan": return .laravel
        case "wp-config.php", "wp-config-sample.php": return .wordpress
        case "go.mod": return .go
        case "Package.swift": return .swift
        case "pyvenv.cfg": return .venv
        default: return name.hasSuffix(".xcodeproj") ? .xcode : []
        }
    }
    public var isProject: Bool { !subtracting([.venv, .worktree]).isEmpty }
}

/// How many files with one ending a folder holds, all levels down. Counts pictures, video, audio, documents, archives and models,
/// and leaves out packages, installed code and files of `Scanner.bigAt` or more.
public struct Tally: Sendable {
    /// `ts` is nearly always code here, not video.
    static func counts(_ k: Kind, _ name: String) -> Bool { k != .other && k != .code && !(k == .video && name.hasSuffix(".ts")) }
    /// The ending in lower case, packed into eight bytes. Zero when there is none, or it is longer.
    public let ending: UInt64
    public var count: Int, bytes: Int64

    public static func pack(_ name: String) -> UInt64 {
        var name = name
        return name.withUTF8 { u in
            guard let dot = u.lastIndex(of: 46), dot > 0, case let n = u.count - dot - 1, n > 0, n <= 8 else { return 0 }
            var v: UInt64 = 0
            for b in u[(dot + 1)...] {
                let c = b >= 65 && b <= 90 ? b + 32 : b
                guard (c >= 97 && c <= 122) || (c >= 48 && c <= 57) else { return 0 }
                v = v << 8 | UInt64(c)
            }
            return v
        }
    }
    public var text: String {
        var v = ending, b: [UInt8] = []
        while v > 0 { b.append(UInt8(v & 255)); v >>= 8 }
        return String(decoding: b.reversed(), as: UTF8.self)
    }
    static func merge(_ from: [Tally], into: inout [Tally]) {
        for t in from {
            if let k = into.firstIndex(where: { $0.ending == t.ending }) { into[k].count += t.count; into[k].bytes += t.bytes } else { into.append(t) }
        }
    }
}

/// One folder or file on disk. Small things are folded into `small` so the tree stays light.
public final class Node: @unchecked Sendable {
    public let name: String
    public let isDir: Bool
    public private(set) unowned(unsafe) var parent: Node?
    public internal(set) var size: Int64 = 0      // space used on disk
    public internal(set) var length: Int64 = 0    // logical length
    public internal(set) var changed: Double = 0  // newest change anywhere inside
    public internal(set) var files: Int = 0
    public internal(set) var small: Int64 = 0     // bytes in entries too small to list
    public internal(set) var smallCount: Int = 0
    public internal(set) var children: [Node] = []
    public internal(set) var kinds = SIMD8<Int64>()
    public internal(set) var marks: Marks = []
    public internal(set) var hasProject = false   // a project sits somewhere below
    public internal(set) var personal = false     // in a folder the user fills by hand, outside any project
    public internal(set) var signature: UInt64 = 0
    public internal(set) var tallies: [Tally] = []
    var pending = 0
    /// Keeps the parent alive until this folder is measured and handed over to it.
    var hold: Node?

    init(name: String, isDir: Bool, parent: Node?) { self.name = name; self.isDir = isDir; self.parent = parent; hold = isDir ? parent : nil }

    public var path: String {
        var parts = [name], n = parent
        while let p = n { parts.append(p.name); n = p.parent }
        return parts.reversed().joined(separator: "/")
    }
    public var changedDate: Date? { changed > 0 ? Date(timeIntervalSince1970: changed) : nil }
    public var mainKind: Kind? {
        guard size > 0, let k = Kind.allCases.max(by: { kinds[$0.rawValue] < kinds[$1.rawValue] }) else { return nil }
        return kinds[k.rawValue] * 2 >= size ? k : nil
    }
    public func child(_ name: String) -> Node? { children.first { $0.name == name } }
    public func find(_ path: String) -> Node? {
        if path == name { return self }
        guard path.hasPrefix(name + "/") else { return nil }
        var n: Node? = self
        for c in path.dropFirst(name.count + 1).split(separator: "/") { n = n?.child(String(c)) }
        return n
    }
}

/// Measures folders with several threads and one bulk system call per folder.
public final class Scanner: @unchecked Sendable {
    private struct Job { let node: Node; let path: String; let personal: Bool; let countProjects: Bool }

    private let cond = NSCondition()
    private var stack: [Job] = []
    private var active = 0, idle = 0
    private var linked = Set<UInt64>()
    private var skip: Set<String> = []
    private var stopped = false
    public private(set) var filesSeen = 0
    public private(set) var bytesSeen: Int64 = 0
    public private(set) var unreadable: [String] = []

    static let keepAt: Int64 = 1_000_000
    static let keepPersonalAt: Int64 = 100_000
    /// From this size a file is worth a decision of its own. Smaller ones are counted as sets.
    public static let bigAt: Int64 = 100_000_000
    /// Folders whose insides never count as projects of their own.
    public static let opaque: Set<String> = ["node_modules", "vendor", ".git", "Pods", "site-packages", "extensions", ".next", "target", "build", ".pnpm-store"]
    public static let packages: Set<String> = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "bundle", "framework", "logicx", "band", "rtfd", "sparsebundle", "xcarchive"]

    public init() {}
    public func stop() { cond.lock(); stopped = true; cond.broadcast(); cond.unlock() }

    /// `personalRoots` are paths under which every file over 100 KB is remembered, for duplicate finding.
    public func scan(_ root: String, skipping: Set<String> = [], isPersonal: @escaping (String) -> Bool = { _ in false }) -> Node {
        // Never pull files down from iCloud just to measure them.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        let top = Node(name: root, isDir: true, parent: nil)
        skip = skipping
        stack = [Job(node: top, path: root, personal: isPersonal(root), countProjects: true)]
        var st = stat(); lstat(root, &st)
        let device = st.st_dev
        DispatchQueue.concurrentPerform(iterations: Int(ProcessInfo.processInfo.environment["T"] ?? "") ?? max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))) { _ in
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: 256 * 1024, alignment: 16)
            defer { buffer.deallocate() }
            var mine: [Job] = []
            while let job = mine.popLast() ?? self.next() { self.list(job, device, buffer, isPersonal, &mine) }
        }
        return top
    }

    private func next() -> Job? {
        cond.lock(); defer { cond.unlock() }
        while stack.isEmpty && active > 0 && !stopped { idle += 1; cond.wait(); idle -= 1 }
        guard !stopped, let j = stack.popLast() else { cond.broadcast(); return nil }
        active += 1
        return j
    }

    private func list(_ job: Job, _ device: dev_t, _ buf: UnsafeMutableRawPointer, _ isPersonal: (String) -> Bool, _ mine: inout [Job]) {
        let node = job.node
        var dirs: [(Node, String)] = []
        var links: [(ino: UInt64, size: Int64, kind: Kind)] = []
        var failed = false
        let fd = open(job.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if fd < 0 { failed = errno == EPERM || errno == EACCES } else {
            defer { close(fd) }
            var want = attrlist()
            want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            want.commonattr = attrgroup_t(bitPattern: Int32(truncatingIfNeeded: 0x8000_0000 as Int64)) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE)
                | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_FILEID)
            want.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE) | attrgroup_t(ATTR_FILE_DATALENGTH)
            while true {
                let n = getattrlistbulk(fd, &want, buf, 256 * 1024, 0)
                if n <= 0 { if n < 0 { failed = true }; break }
                var entry = buf
                for _ in 0..<n {
                    let total = Int(entry.loadUnaligned(as: UInt32.self))
                    var p = entry + 4
                    let got = p.loadUnaligned(as: attribute_set_t.self); p += MemoryLayout<attribute_set_t>.size
                    entry += total
                    var name = "", dev = device, type: UInt32 = 0, changed = 0.0, ino: UInt64 = 0
                    if got.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 {
                        let ref = p.loadUnaligned(as: attrreference_t.self)
                        name = String(cString: (p + Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self)); p += 8
                    }
                    if got.commonattr & attrgroup_t(ATTR_CMN_DEVID) != 0 { dev = p.loadUnaligned(as: dev_t.self); p += 4 }
                    if got.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 { type = p.loadUnaligned(as: UInt32.self); p += 4 }
                    if got.commonattr & attrgroup_t(ATTR_CMN_MODTIME) != 0 { changed = Double(p.loadUnaligned(as: timespec.self).tv_sec); p += 16 }
                    if got.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0 { ino = p.loadUnaligned(as: UInt64.self); p += 8 }
                    guard !name.isEmpty else { continue }

                    if type == VDIR.rawValue {
                        node.marks.formUnion(.of(name, isDir: true))
                        let path = job.path + "/" + name
                        if dev == device, !skip.contains(path) { dirs.append((Node(name: name, isDir: true, parent: node), path)) }
                    } else if type == VREG.rawValue {
                        var count: UInt32 = 1, size: Int64 = 0, length: Int64 = 0
                        if got.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 { count = p.loadUnaligned(as: UInt32.self); p += 4 }
                        if got.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 { size = p.loadUnaligned(as: Int64.self); p += 8 }
                        if got.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH) != 0 { length = p.loadUnaligned(as: Int64.self); p += 8 }
                        node.marks.formUnion(.of(name, isDir: false))
                        node.files += 1
                        if name == ".DS_Store" { continue }
                        let kind = Self.note(name, length: length, changed: changed, in: node)
                        if count > 1 { links.append((ino, size, kind)); continue }
                        Self.take(name, kind, size: size, length: length, changed: changed, in: node, personal: job.personal, tally: job.countProjects)
                    }
                }
            }
        }
        let ext = (node.name as NSString).pathExtension.lowercased()
        let packaged = Self.packages.contains(ext)
        let project = job.countProjects && !packaged && node.marks.isProject
        node.personal = job.personal
        // Inside a project, or a package such as an app, files belong together. They are not loose duplicates.
        let inner = job.personal && !project && !packaged

        cond.lock()
        for l in links where linked.insert(l.ino).inserted {
            node.size += l.size; node.kinds[l.kind.rawValue] += l.size; node.small += l.size; node.smallCount += 1
        }
        if !project { node.marks.subtract([.git]) }
        if failed { unreadable.append(job.path) }
        filesSeen += node.files; bytesSeen += node.size
        node.pending = dirs.count
        for (d, path) in dirs {
            mine.append(Job(node: d, path: path, personal: inner || (node.parent == nil && isPersonal(path)),
                            countProjects: job.countProjects && !packaged && !Self.opaque.contains(d.name)))
        }
        if dirs.isEmpty { Self.finish(node) }
        // Hand over the oldest jobs, which tend to be the biggest, but only when a thread is waiting.
        if idle > 0, mine.count > 1 {
            let give = max(1, mine.count / 2)
            stack.append(contentsOf: mine.prefix(give)); mine.removeFirst(give)
            cond.broadcast()
        }
        if stopped { mine = [] }
        if mine.isEmpty { active -= 1; if active == 0 && stack.isEmpty { cond.broadcast() } }
        cond.unlock()
    }

    static func note(_ name: String, length: Int64, changed: Double, in node: Node) -> Kind {
        node.length += length
        node.changed = max(node.changed, changed)
        node.signature &+= mix(name, UInt64(bitPattern: length))
        return Kind.of(name)
    }

    /// Adds one file to its folder, with a node of its own when it is large enough.
    static func take(_ name: String, _ kind: Kind, size: Int64, length: Int64, changed: Double, in node: Node, personal: Bool, tally: Bool) {
        node.size += size
        node.kinds[kind.rawValue] += size
        if tally, size < bigAt, Tally.counts(kind, name) { Tally.merge([Tally(ending: Tally.pack(name), count: 1, bytes: size)], into: &node.tallies) }
        if size >= (personal ? keepPersonalAt : keepAt) {
            let f = Node(name: name, isDir: false, parent: node)
            f.size = size; f.length = length; f.changed = changed; f.files = 1; f.personal = personal; f.kinds[kind.rawValue] = size
            node.children.append(f)
        } else { node.small += size; node.smallCount += 1 }
    }

    /// Called with the lock held, once everything under `node` is measured.
    static func finish(_ node: Node) {
        var n = node
        while let p = n.parent {
            p.size += n.size; p.length += n.length; p.files += n.files; p.kinds &+= n.kinds
            Tally.merge(n.tallies, into: &p.tallies)
            // Tools rewrite caches and git records on their own. In a project, only the user's files say when it was last worked on.
            if !(p.marks.isProject && (opaque.contains(n.name) || n.name.hasPrefix("."))) { p.changed = max(p.changed, n.changed) }
            p.signature &+= mix(n.name, n.signature ^ 0x9E37_79B9_7F4A_7C15)
            if n.hasProject || (n.marks.isProject && !opaque.contains(n.name)) { p.hasProject = true }
            if n.size >= keepAt { p.children.append(n) } else { n.tallies = []; p.small += n.size; p.smallCount += 1; n.children = [] }
            n.children.sort { $0.size > $1.size }
            n.hold = nil
            p.pending -= 1
            if p.pending > 0 { return }
            n = p
        }
        n.children.sort { $0.size > $1.size }
    }

    private static func mix(_ name: String, _ v: UInt64) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in name.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        h ^= v &* 0xff51_afd7_ed55_8ccd
        h ^= h >> 33; h = h &* 0xc4ce_b9fe_1a85_ec53; h ^= h >> 29
        return h
    }
}

public enum Disk {
    public static func capacity() -> (free: Int64, total: Int64) {
        var s = statfs()
        guard statfs(NSHomeDirectory(), &s) == 0 else { return (0, 1) }
        return (Int64(s.f_bavail) * Int64(s.f_bsize), Int64(s.f_blocks) * Int64(s.f_bsize))
    }
    public static func realpath(_ p: String) -> String? {
        guard let r = Darwin.realpath(p, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }
    /// Without this, macOS hides mail, chats and other apps' data, or interrupts with a prompt for each one.
    public static func hasFullAccess(_ home: String = NSHomeDirectory()) -> Bool {
        let fd = open(home + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return false
    }
}

public struct FileID: Hashable, Codable, Sendable {
    public let device: Int32, inode: UInt64
    /// Nil for links and missing files.
    public static func of(_ path: String) -> FileID? {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT != S_IFLNK else { return nil }
        return FileID(device: st.st_dev, inode: st.st_ino)
    }
}

public extension Int64 {
    var sizeText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
