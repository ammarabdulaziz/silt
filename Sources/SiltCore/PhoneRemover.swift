import Foundation

public struct PhoneOutcome: Sendable {
    public var moved = Outcome()
    /// Things with no way back: cleared temporary files, cleared data and uninstalled apps.
    public var done: [Item] = []
    /// How much more space the phone has now.
    public var freed: Int64 = 0
}

public enum PhoneRemover {
    /// Checks every item again, then moves files to Silt's trash on the phone and asks Android to clear or uninstall apps.
    /// `write` gets the full list of moves before the first one, so a pulled cable never leaves a file Silt has forgotten.
    public static func remove(_ items: [Item], rail: Guardrail, from inv: Inventory, on phone: Phone, write: ([Removal]) -> Void) -> PhoneOutcome {
        var out = PhoneOutcome(), going: [(item: Item, entry: PhoneFiles.Entry, to: String)] = [], acts: [(Item, PhoneRules.Act)] = []
        let paths = PathSet(items.map(\.path))
        func stay(_ i: Item, _ why: String) { out.moved.failed.append((i, why)) }
        for i in items {
            do {
                if i.verdict == .keep { throw Refusal.phone }
                if !i.whole { throw Refusal.pick }
                try rail.check(i.path, owners: i.owners)
                guard let act = PhoneRules.act(i.path) else { throw Refusal.outside }
                guard act == .move else { acts.append((i, act)); continue }
                guard let e = inv.phone?.entries[i.path] else { throw Refusal.changed }
                if let other = i.twinOf, paths.covers(other) || Guardrail.contains(i.path, other) { throw Refusal.lastCopy }
                going.append((i, e, PhoneRules.trash + "/" + UUID().uuidString + "/" + (i.path as NSString).lastPathComponent))
            } catch { stay(i, (error as? Refusal)?.description ?? error.localizedDescription) }
        }

        // Extra copies go only while the kept one is still the same.
        for folder in [false, true] {
            let twins = going.filter { $0.item.twinOf != nil && $0.item.isFolder == folder }
            guard !twins.isEmpty else { continue }
            let all = Array(Set(twins.flatMap { [$0.item.path, $0.item.twinOf!] }))
            let read = Dictionary(uniqueKeysWithValues: zip(all, folder ? freshFolders(all, phone) : phone.hashes(all, edges: false)))
            for t in twins where (read[t.item.path] ?? nil) == nil || read[t.item.path]! != read[t.item.twinOf!]! {
                stay(t.item, Refusal.lastCopy.description); going.removeAll { $0.item.path == t.item.path }
            }
        }

        let device = inv.phone?.device ?? 0, now = Date()
        let plan = going.map { g in Removal(title: g.item.title, original: g.item.path, trashed: g.to, bytes: g.item.bytes, date: now, fileID: FileID(device: device, inode: g.entry.inode), batch: g.item.batch) }
        if !plan.isEmpty {
            write(plan)
            // A failure half way still counts what arrived. The rest is settled by `present` when the phone is back.
            var answers: [String] = []
            try? phone.each(["move"], input: going.flatMap { [$0.item.path, $0.to, String($0.entry.inode), String($0.entry.isDir ? -1 : $0.entry.length), String($0.entry.changed)] }) { answers.append($0) }
            for (k, g) in going.enumerated() {
                switch k < answers.count ? answers[k] : "lost" {
                case let a where a.hasPrefix("ok"): out.moved.removed.append(plan[k])
                case "gone": stay(g.item, "It is no longer on the phone.")
                case "changed": stay(g.item, Refusal.changed.description)
                case "lost": stay(g.item, PhoneError.gone.text)
                default: stay(g.item, "The phone would not move it.")
                }
            }
        }
        let before = acts.isEmpty ? nil : phone.capacity()?.free
        for (i, act) in acts {
            let command: String
            switch act {
            case .uninstall(let a): command = "pm uninstall --user 0 \(a)"
            case .clearData(let a): command = "pm clear --user 0 \(a)"
            case .clearCaches: command = "pm trim-caches 999999999999999 && echo Success"
            case .move: continue
            }
            do {
                let said = try phone.shell(command + " 2>&1", limit: 300)
                if said.contains("Success") { out.done.append(i) } else { stay(i, "The phone refused. You can try it on the app's page in the phone's settings.") }
            } catch { stay(i, error.localizedDescription) }
        }
        if let before, let after = phone.capacity()?.free { out.freed = max(0, after - before) }
        return out
    }

    /// Names and contents as they are now, not as they were at the scan.
    static func freshFolders(_ folders: [String], _ phone: Phone) -> [String?] {
        let lists = folders.map { f -> [String]? in
            (try? phone.shell("find \(Phone.quote(f)) -type f -print0")).map { $0.split(separator: "\0").map(String.init).sorted() }
        }
        let every = lists.flatMap { $0 ?? [] }, read = Dictionary(zip(every, phone.hashes(every, edges: false)), uniquingKeysWith: { a, _ in a })
        return zip(folders, lists).map { f, l in
            guard let l, !l.isEmpty else { return nil }
            var s = ""
            for p in l { guard let h = read[p] ?? nil else { return nil }; s += p.dropFirst(f.count) + "\0" + h + "\0" }
            return s
        }
    }

    /// Which removed things are still waiting in Silt's trash. Throws when the phone can't say.
    public static func present(_ list: [Removal], on phone: Phone) throws -> Set<String> {
        guard !list.isEmpty else { return [] }
        // After a restart the phone's files are away until it is unlocked. That must not look like an empty trash.
        let a = try phone.all(["stat"], input: list.map(\.trashed) + [PhoneRules.trash, PhoneRules.home + "/Android"])
        guard a.count == list.count + 2, a.suffix(2).contains(where: { $0 != "-" }) else { throw PhoneError.shut }
        return Set(zip(list, a).compactMap { r, s in s.split(separator: "\t").last.flatMap { UInt64($0) } == r.fileID.inode ? r.id : nil })
    }

    /// Returns what could not go back, and why.
    public static func putBack(_ list: [Removal], on phone: Phone) -> [(Removal, String)] {
        var a: [String] = []
        try? phone.each(["move"], input: list.flatMap { [$0.trashed, $0.original, String($0.fileID.inode), "-2", "0"] }) { a.append($0) }
        return list.enumerated().compactMap { k, r in
            switch k < a.count ? a[k] : "lost" {
            case let s where s.hasPrefix("ok"): return nil
            case "taken": return (r, "Something else is in its old place now.")
            case "gone", "changed": return (r, "It is no longer in Silt's trash.")
            case "lost": return (r, PhoneError.gone.text)
            default: return (r, "The phone would not move it back.")
            }
        }
    }

    /// The only permanent step for files, and only for things Silt itself moved.
    public static func deleteForGood(_ list: [Removal], on phone: Phone) -> [(Removal, String)] {
        let here: Set<String>
        do { here = try present(list, on: phone) } catch { return list.map { ($0, error.localizedDescription) } }
        let go = list.filter { here.contains($0.id) && $0.trashed.hasPrefix(PhoneRules.trash + "/") }
        var a: [String] = []
        if !go.isEmpty { try? phone.each(["delete"], input: go.map(\.trashed), limit: 1800) { a.append($0) } }
        return go.enumerated().compactMap { k, r in k < a.count && a[k] == "ok" ? nil : (r, k < a.count ? "The phone would not delete it." : PhoneError.gone.text) }
    }
}
