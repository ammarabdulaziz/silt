import Foundation

/// One suggestion: what to do, why, and exactly which items it covers.
public struct Step: Identifiable, Sendable {
    public let id: String
    public var title: String
    public var why: String
    public var items: [Item]
    /// Done inside another app, or by restarting. Nothing here goes to Silt's list.
    public var byHand = false
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

public enum Advice {
    /// Turns the extra copies in a group into items that can be removed only while the kept copy survives.
    public static func extras(_ g: TwinGroup, keep: String? = nil, in inv: Inventory) -> [Item] {
        let keep = keep ?? g.keep
        return g.paths.filter { $0 != keep }.map { p in
            let known = inv.items.first { $0.path == p }
            var i = known ?? Item(path: p, title: (p as NSString).lastPathComponent, category: .of(g.kind), bytes: g.bytes, ownBytes: g.bytes, verdict: .yours, what: "", effect: "")
            i.what = "An exact copy of \(inv.short(keep))."
            i.effect = "You still have the other copy. Silt compares them again before this one goes."
            i.isFolder = g.isFolder; i.changed = g.changed[p]; i.fileID = inv.fileID(p); i.twinOf = keep; i.known = true
            return i
        }
    }

    public static func steps(_ inv: Inventory, twins: [TwinGroup], apps: [AppUse] = [], now: Date = Date()) -> [Step] {
        let items = inv.items
        func old(_ d: Date?, _ days: Double) -> Bool { d.map { now.timeIntervalSince($0) > days * 86_400 } ?? false }
        var out: [Step] = []
        func step(_ id: String, _ title: String, _ why: String, _ list: [Item], byHand: Bool = false, atLeast: Int64 = 50_000_000) {
            if list.reduce(0, { $0 + $1.bytes }) >= atLeast { out.append(Step(id: id, title: title, why: why, items: list.sorted { $0.bytes > $1.bytes }, byHand: byHand)) }
        }
        step("cache", "Clear temporary files", "Your apps\(inv.phone == nil ? " and tools" : "") keep these to save time. They make them again when needed.", items.filter { $0.verdict == .safe && $0.category != .projects })
        let projects = Dictionary(uniqueKeysWithValues: items.filter(\.isProject).map { ($0.path, $0) })
        step("packages", "Clear packages from projects you have not touched in a month", "Your code stays. Each project gets its packages back with one install command.",
             items.filter { i in i.verdict == .safe && i.category == .projects && old(i.parent.flatMap { projects[$0]?.changed }, 30) })
        step("twins", "Remove extra copies", "These files are identical, byte for byte. One copy of each stays.", twins.flatMap { extras($0, in: inv) })
        step("installers", "Remove installers and zips you have already used", "The app is installed, or the zip is already unpacked beside it.", items.filter { $0.category == .installers && $0.note != nil && $0.note != "App not found" })
        step("orphans", "Check data from apps you no longer have", "Silt found no installed app for these folders. Look at each one before you remove it.", items.filter { $0.note == "App not found" })
        step("apps", "Look at apps you do not use", inv.phone == nil ? "This Mac has no record of you opening them, or you opened them once or twice and left them. You can install them again later." : "The phone has no record of you opening them, or you tried them and left. You can install them again, but what they saved on the phone is lost.",
             apps.filter { ($0.group == .never || $0.group == .tried) && !$0.password }.map(\.item))
        step("models", "Choose which AI models you still need", "Several tools each downloaded their own.", items.filter { $0.category == .models && $0.verdict == .yours })
        step("videos", "Watch or remove large videos", "Only you know if you still want them.", items.filter { $0.category == .video && $0.canGo && $0.bytes > 200_000_000 })
        if inv.phone != nil {
            step("copies", "Remove older copies of your chat backup", "WhatsApp keeps a week of them. The newest one stays.", items.filter { $0.family == PhoneKnowledge.oldBackups })
            step("received", "Sort through photos and videos from chats", "Your messages stay. Look through each folder first, because some of these may be the only copy.", items.filter { $0.category == .chats && $0.verdict == .yours && $0.family != PhoneKnowledge.oldBackups && $0.bytes > 200_000_000 })
        }
        step("chats", "Clear chat media from inside the app", "Doing it in the app keeps your messages and login safe.", items.filter { inv.phone == nil && $0.category == .chats && $0.how != nil && $0.bytes > 500_000_000 }, byHand: true)
        if inv.chromeCopies > 20 {
            out.append(Step(id: "restart", title: "Restart your Mac", why: "Chrome has left \(inv.chromeCopies) copies of itself in a hidden macOS folder. They share most of their storage, so expect a few GB. macOS clears them when it restarts.", items: [], byHand: true))
        }
        return out
    }
}
