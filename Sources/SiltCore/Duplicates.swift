import CryptoKit
import Foundation

/// Files or folders with exactly the same contents.
public struct TwinGroup: Identifiable, Sendable {
    public let id: String
    public let paths: [String]
    /// Size of one copy.
    public let bytes: Int64
    public let isFolder: Bool
    public let kind: Kind
    public let changed: [String: Date]
    /// The copy Silt suggests keeping.
    public let keep: String
    public init(id: String, paths: [String], bytes: Int64, isFolder: Bool, kind: Kind, changed: [String: Date], keep: String) {
        self.id = id; self.paths = paths; self.bytes = bytes; self.isFolder = isFolder; self.kind = kind; self.changed = changed; self.keep = keep
    }
    public var extra: Int64 { bytes * Int64(paths.count - 1) }
}

public enum Duplicates {
    /// How to read contents. A phone does its own reading, so nothing is copied over the cable.
    public struct Reader: Sendable {
        var edges: @Sendable ([String]) -> [String?], full: @Sendable ([String]) -> [String?], folders: @Sendable ([String]) -> [String?]
        public static let mac = Reader(edges: { parallel($0, width: 6) { digest($0, edgesOnly: true) } }, full: { parallel($0, width: 4) { digest($0, edgesOnly: false) } }, folders: { parallel($0, width: 4) { folderDigest($0) } })
    }

    public static func find(in home: Node, reader: Reader = .mac, minimum: Int64 = 250_000, excluding: Set<String> = [], progress: @escaping (Double) -> Void = { _ in }) -> [TwinGroup] {
        // Whole folders first: one line for a copied folder beats a thousand for its files.
        var bySignature: [UInt64: [Node]] = [:]
        var files: [Int64: [Node]] = [:]
        func gather(_ n: Node) {
            for c in n.children {
                if c.isDir {
                    // Projects and packages count as one thing. Their insides are not loose files.
                    guard c.personal else { continue }
                    if c.size >= 2_000_000, c.files > 1 { bySignature[c.signature, default: []].append(c) }
                    if !c.marks.isProject || c.hasProject { gather(c) }
                } else if c.personal, c.length >= minimum { files[c.length, default: []].append(c) }
            }
        }
        for c in home.children where c.personal && !excluding.contains(c.path) { gather(c) }

        var folders = bySignature.values.filter { $0.count > 1 }
        // Skip a folder whose parent is already in a group of its own.
        let paired = Set(folders.joined().map { ObjectIdentifier($0) })
        folders = folders.map { $0.filter { n in var p = n.parent; while let x = p { if paired.contains(ObjectIdentifier(x)) { return false }; p = x.parent }; return true } }.filter { $0.count > 1 }

        var out = split(folders, reader.folders).map { group($0, isFolder: true) }
        let covered = Set(out.flatMap(\.paths))
        func isCovered(_ n: Node) -> Bool { var p = n.parent; while let x = p { if covered.contains(x.path) { return true }; p = x.parent }; return false }

        progress(0.3)
        let same = files.values.filter { $0.count > 1 }.map { $0.filter { !isCovered($0) } }.filter { $0.count > 1 }
        let likely = split(same, reader.edges)
        progress(0.6)
        for g in split(likely, reader.full) {
            // Copies made by Finder share their storage until one is edited, so removing one frees nothing.
            var seen = Set<UInt64>(), real: [Node] = []
            for n in g { if let c = cloneID(n.path) { if seen.insert(c).inserted { real.append(n) } } else { real.append(n) } }
            if real.count > 1 { out.append(group(real, isFolder: false)) }
        }
        progress(1)
        return out.sorted { $0.extra > $1.extra }
    }

    private static func group(_ g: [Node], isFolder: Bool) -> TwinGroup {
        let paths = g.map(\.path)
        let dates = Dictionary(uniqueKeysWithValues: g.map { ($0.path, Date(timeIntervalSince1970: $0.changed)) })
        let keep = paths.min { a, b in let x = clutter(a), y = clutter(b); return x != y ? x < y : dates[a]! != dates[b]! ? dates[a]! < dates[b]! : a < b }!
        return TwinGroup(id: keep, paths: [keep] + paths.filter { $0 != keep }.sorted(), bytes: g[0].size, isFolder: isFolder, kind: g[0].mainKind ?? Kind.of(g[0].name), changed: dates, keep: keep)
    }

    /// Higher means more likely to be the stray copy.
    static func clutter(_ path: String) -> Int {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        var s = path.split(separator: "/").count
        if path.contains("/Downloads/") || path.contains("/Download/") { s += 40 }
        if path.contains("/Android/media/") { s += 50 }
        if name.range(of: #"(\(\d+\)|\bcopy( \d+)?|[ _-]\d)$"#, options: .regularExpression) != nil { s += 60 }
        if path.lowercased().contains("backup") || path.lowercased().contains("archive") { s += 15 }
        return s
    }

    /// Splits each group into subgroups with equal keys, dropping anything alone or unreadable.
    private static func split(_ groups: [[Node]], _ read: ([String]) -> [String?]) -> [[Node]] {
        let flat = groups.enumerated().flatMap { i, g in g.map { (i, $0) } }
        let keys = read(flat.map { $0.1.path })
        var out: [String: [Node]] = [:]
        for (k, f) in zip(keys, flat) { if let k { out["\(f.0)|\(k)", default: []].append(f.1) } }
        return out.values.filter { $0.count > 1 }
    }

    static func parallel<T, R>(_ input: [T], width: Int, _ work: @escaping (T) -> R) -> [R] {
        let lock = NSLock()
        var out = [R?](repeating: nil, count: input.count), next = 0
        DispatchQueue.concurrentPerform(iterations: max(1, min(width, input.count))) { _ in
            while true {
                lock.lock(); let i = next; next += 1; lock.unlock()
                guard i < input.count else { return }
                let r = autoreleasepool { work(input[i]) }
                lock.lock(); out[i] = r; lock.unlock()
            }
        }
        return out.map { $0! }
    }

    /// SHA-256 of a file, or of its first and last 64 KB. Nil for links, iCloud placeholders and unreadable files.
    public static func digest(_ path: String, edgesOnly: Bool) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        _ = fcntl(fd, F_NOCACHE, 1)
        var h = SHA256()
        let chunk = edgesOnly ? 65_536 : 1 << 20
        let buf = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16_384)
        defer { buf.deallocate() }
        var total: Int64 = 0
        while true {
            let n = read(fd, buf, chunk)
            if n < 0 { return nil }
            if n == 0 { break }
            total += Int64(n)
            h.update(bufferPointer: UnsafeRawBufferPointer(start: buf, count: n))
            if edgesOnly {
                let m = pread(fd, buf, chunk, max(0, st.st_size - off_t(chunk)))
                if m > 0 { h.update(bufferPointer: UnsafeRawBufferPointer(start: buf, count: m)) }
                break
            }
        }
        if !edgesOnly && total != st.st_size { return nil }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// One digest for a folder's names, contents and links.
    public static func folderDigest(_ root: String) -> String? {
        guard let e = FileManager.default.enumerator(atPath: root) else { return nil }
        var h = SHA256(), names: [String] = []
        while let f = e.nextObject() as? String { if (f as NSString).lastPathComponent != ".DS_Store" { names.append(f) } }
        for f in names.sorted() {
            var st = stat()
            guard lstat(root + "/" + f, &st) == 0 else { return nil }
            h.update(data: Data((f + "\0\(st.st_mode & S_IFMT)\0").utf8))
            if st.st_mode & S_IFMT == S_IFREG {
                guard let d = digest(root + "/" + f, edgesOnly: false) else { return nil }
                h.update(data: Data(d.utf8))
            } else if st.st_mode & S_IFMT == S_IFLNK {
                h.update(data: Data(((try? FileManager.default.destinationOfSymbolicLink(atPath: root + "/" + f)) ?? "?").utf8))
            }
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func attribute(_ path: String, _ which: Int32) -> UInt64? {
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.forkattr = attrgroup_t(which)
        var buf = [UInt8](repeating: 0, count: 32)
        guard getattrlist(path, &want, &buf, buf.count, UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0 else { return nil }
        return buf.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
    }
    public static func cloneID(_ path: String) -> UInt64? { attribute(path, ATTR_CMNEXT_CLONEID) }

    /// Space that really comes back if these go, leaving out storage shared with files that stay.
    public static func freed(by paths: [String]) -> Int64 {
        var total: Int64 = 0, links: [UInt64: (seen: UInt16, of: UInt16, size: Int64)] = [:]
        func one(_ p: String) {
            var st = stat()
            guard lstat(p, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return }
            if st.st_nlink > 1 { let l = links[st.st_ino]; links[st.st_ino] = ((l?.seen ?? 0) + 1, st.st_nlink, Int64(st.st_blocks) * 512); return }
            // Asking about shared storage is slow, so only do it where it can matter.
            total += st.st_blocks >= 32 ? min(Int64(st.st_blocks) * 512, Int64(attribute(p, ATTR_CMNEXT_PRIVATESIZE) ?? UInt64(st.st_blocks) * 512)) : Int64(st.st_blocks) * 512
        }
        for p in paths {
            one(p)
            if let e = FileManager.default.enumerator(atPath: p) { while let f = e.nextObject() as? String { autoreleasepool { one(p + "/" + f) } } }
        }
        return total + links.values.reduce(0) { $0 + ($1.seen >= $1.of ? $1.size : 0) }
    }
}

/// Installers for apps that are already installed, and zips that are already unpacked.
public enum Installers {
    static func squash(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    public static func note(for item: Item, apps: [InstalledApp], also: [String] = []) -> String? {
        guard item.category == .installers, !item.isFolder else { return nil }
        let name = (item.path as NSString).lastPathComponent, ext = (name as NSString).pathExtension.lowercased()
        if ["dmg", "pkg"].contains(ext) {
            let n = squash((name as NSString).deletingPathExtension)
            if let a = apps.filter({ let s = squash($0.name); return s.count >= 4 && n.hasPrefix(s) }).max(by: { $0.name.count < $1.name.count }) { return "\(a.name) is already installed" }
        }
        if ext == "zip", let where_ = unpacked(item.path, also: also) { return "Already unpacked in \((where_ as NSString).lastPathComponent)" }
        return nil
    }

    /// The folder holding every file in the zip at its full size, if there is one. Looks beside the zip, then in `also`.
    public static func unpacked(_ zip: String, also: [String] = []) -> String? {
        guard let entries = list(zip), !entries.isEmpty else { return nil }
        let dir = (zip as NSString).deletingLastPathComponent
        let base = ((zip as NSString).lastPathComponent as NSString).deletingPathExtension
        let real = entries.filter { !$0.name.hasPrefix("__MACOSX/") && !$0.name.hasSuffix(".DS_Store") && !$0.name.hasSuffix("/") }
        guard !real.isEmpty, !real.contains(where: { $0.name.split(separator: "/").contains("..") || $0.name.hasPrefix("/") }) else { return nil }
        let tops = Set(real.map { String($0.name.split(separator: "/")[0]) })
        for root in [dir + "/" + base, dir] + also.filter({ $0 != dir }) {
            if root != dir + "/" + base && (tops.count != 1 || !real[0].name.contains("/")) { continue }
            let all = real.allSatisfy { e in
                var st = stat()
                return lstat(root + "/" + e.name, &st) == 0 && st.st_mode & S_IFMT == S_IFREG && UInt64(st.st_size) == e.size
            }
            if all { return root == dir + "/" + base ? root : root + "/" + tops.first! }
        }
        return nil
    }

    /// Reads the zip's own table of contents. Gives up on anything unusual.
    static func list(_ path: String) -> [(name: String, size: UInt64)]? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped), d.count > 22 else { return nil }
        return d.withUnsafeBytes { b -> [(String, UInt64)]? in
            func u16(_ o: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: o, as: UInt16.self)) }
            func u32(_ o: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
            var e = b.count - 22
            let stop = max(0, e - 65_535)
            while e >= stop, u32(e) != 0x0605_4b50 { e -= 1 }
            guard e >= stop else { return nil }
            let count = u16(e + 10)
            var o = u32(e + 16)
            guard count > 0, count < 0xffff, o < 0xffff_ffff else { return nil }
            var out: [(String, UInt64)] = []
            for _ in 0..<count {
                guard o + 46 <= b.count, u32(o) == 0x0201_4b50 else { return nil }
                let n = u16(o + 28), size = u32(o + 24)
                guard o + 46 + n <= b.count, size < 0xffff_ffff, let name = String(bytes: b[(o + 46)..<(o + 46 + n)], encoding: .utf8) else { return nil }
                out.append((name, UInt64(size)))
                o += 46 + n + u16(o + 30) + u16(o + 32)
            }
            return out
        }
    }
}
