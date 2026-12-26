import Foundation

/// Something Silt moved to the Trash, with what it takes to put it back.
public struct Removal: Codable, Identifiable, Sendable {
    public var id: String { trashed }
    public let title: String, original: String, trashed: String
    public let bytes: Int64
    public let date: Date
    public let fileID: FileID
    /// Missing in lists saved before Silt 2.1.
    public var batch: String?
    public init(title: String, original: String, trashed: String, bytes: Int64, date: Date, fileID: FileID, batch: String? = nil) {
        self.batch = batch
        self.title = title; self.original = original; self.trashed = trashed; self.bytes = bytes; self.date = date; self.fileID = fileID
    }
    public var inTrash: Bool { FileID.of(trashed) == fileID }
}

public struct Outcome: Sendable {
    public var removed: [Removal] = []
    public var failed: [(item: Item, reason: String)] = []
    public var bytes: Int64 { removed.reduce(0) { $0 + $1.bytes } }
    public init() {}
}

/// Paths that answer quickly whether something is one of them, or inside one.
public struct PathSet: Sendable {
    let paths: Set<String>
    public init<S: Sequence>(_ p: S) where S.Element == String { paths = Set(p) }
    public func covers(_ path: String) -> Bool {
        if paths.isEmpty { return false }
        var p = path[...]
        while !p.isEmpty {
            if paths.contains(String(p)) { return true }
            guard let slash = p.lastIndex(of: "/") else { return false }
            p = p[..<slash]
        }
        return false
    }
}

public enum Remover {
    public typealias Trash = (URL) throws -> URL
    public static let systemTrash: Trash = { u in
        var n: NSURL?
        try FileManager.default.trashItem(at: u, resultingItemURL: &n)
        return n! as URL
    }

    /// Checks every item again with fresh facts, then moves it to the Trash. Nothing is deleted outright.
    public static func remove(_ items: [Item], rail: Guardrail, trash: Trash = systemTrash) -> Outcome {
        var out = Outcome()
        let going = items.map(\.path)
        for item in items {
            do {
                if item.verdict == .keep { throw Refusal.protected }
                try rail.check(item.path, owners: item.owners)
                guard let id = item.fileID, FileID.of(item.path) == id else { throw Refusal.changed }
                if let other = item.twinOf {
                    guard !going.contains(where: { Guardrail.contains($0, other) }), !Guardrail.contains(item.path, other) else { throw Refusal.lastCopy }
                    let hash: (String) -> String? = item.isFolder ? { Duplicates.folderDigest($0) } : { Duplicates.digest($0, edgesOnly: false) }
                    guard let a = hash(item.path), a == hash(other) else { throw Refusal.lastCopy }
                }
                let landed = try trash(URL(fileURLWithPath: item.path))
                out.removed.append(Removal(title: item.title, original: item.path, trashed: landed.path, bytes: item.bytes, date: Date(), fileID: id, batch: item.batch))
            } catch let r as Refusal { out.failed.append((item, r.description)) } catch { out.failed.append((item, error.localizedDescription)) }
        }
        return out
    }

    public static func putBack(_ r: Removal) throws {
        guard r.inTrash else { throw Refusal.changed }
        let parent = (r.original as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        // moveItem never overwrites, so a new file at the old place is safe.
        try FileManager.default.moveItem(atPath: r.trashed, toPath: r.original)
    }

    /// The only permanent step, and only for things Silt itself put in the Trash.
    public static func deleteForGood(_ r: Removal, trashFolders: [String] = [NSHomeDirectory() + "/.Trash"]) throws {
        let dir = (r.trashed as NSString).deletingLastPathComponent
        guard r.inTrash, trashFolders.contains(dir) else { throw Refusal.changed }
        try FileManager.default.removeItem(atPath: r.trashed)
    }
}

public enum Ledger {
    static func file(_ phone: String?) -> URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Silt/removed\(phone.map { "-" + $0 } ?? "").json") }
    public static func load(_ phone: String? = nil) -> [Removal] { (try? Data(contentsOf: file(phone))).flatMap { try? JSONDecoder().decode([Removal].self, from: $0) } ?? [] }
    public static func save(_ r: [Removal], _ phone: String? = nil) {
        try? FileManager.default.createDirectory(at: file(phone).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(r).write(to: file(phone), options: .atomic)
    }
}
