import Foundation
import SiltCore
let args = CommandLine.arguments
if args.count > 1, args[1] == "scan" {
    let t = Date(), inv = Survey.run(fullAccess: true)
    print(String(format: "scan %.1fs", -t.timeIntervalSinceNow), inv.files, "files", inv.roots.map { "\($0.name) \($0.size.sizeText)" }, "used", inv.used.sizeText, "unseen", inv.unseen.sizeText, "items", inv.items.count)
    for c in Category.allCases { print("  ", c.rawValue, inv.bytes(c).sizeText, "small", (inv.small[c] ?? 0).sizeText, "count", inv.items.filter { $0.category == c }.count) }
    for i in inv.items.prefix(args.count > 2 ? Int(args[2])! : 60) { print(i.ownBytes.sizeText, "/", i.bytes.sizeText, "|", i.category.rawValue, "|", i.verdict, i.known ? "" : "UNKNOWN", "|", i.title, "|", inv.short(i.path), i.note ?? "") }
    let u = Date(), d = Duplicates.find(in: inv.roots[0], excluding: Set(inv.items.filter { $0.category == .dev }.map(\.path)))
    print(String(format: "duplicates %.1fs", -u.timeIntervalSinceNow), d.count, d.reduce(Int64(0)) { $0 + $1.extra }.sizeText)
    for g in d.prefix(15) { print(g.extra.sizeText, g.isFolder ? "FOLDER" : "file", g.paths.map(inv.short)) }
    let v = Date(); for i in inv.items { if let n = Installers.note(for: i, apps: inv.apps) { print(i.bytes.sizeText, i.title, "->", n) } }
    print(String(format: "installers %.1fs", -v.timeIntervalSinceNow), "unreadable", inv.hidden.count, inv.hidden.prefix(5))
}
if args.count > 2, args[1] == "tree" {
    let t = Date(), s = Scanner(), n = s.scan(args[2])
    print(String(format: "%.1fs", -t.timeIntervalSinceNow), s.filesSeen, n.size.sizeText)
    func show(_ n: Node, _ d: Int) { for c in n.children.prefix(8) where c.size > n.size / 30 { print(String(repeating: "  ", count: d), c.size.sizeText, c.files, c.name); if d < (args.count > 3 ? Int(args[3])! : 2) { show(c, d + 1) } } }
    show(n, 0)
}
if args.count > 2, args[1] == "real" {
    // Counts storage shared between copies once.
    let t = Date(); var seen: [UInt64: Int64] = [:], loose: Int64 = 0, apparent: Int64 = 0
    var skip = Set<UInt64>()
    if args.count > 3, let e = FileManager.default.enumerator(atPath: args[3]) { while let f = e.nextObject() as? String { if let c = Duplicates.cloneID(args[3] + "/" + f) { skip.insert(c) } } }
    let e = FileManager.default.enumerator(atPath: args[2])!
    while let f = e.nextObject() as? String { autoreleasepool {
        var st = stat(); let p = args[2] + "/" + f
        guard lstat(p, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_blocks > 0 else { return }
        let b = Int64(st.st_blocks) * 512; apparent += b
        if let c = Duplicates.cloneID(p) { if !skip.contains(c) { seen[c] = b } } else { loose += b }
    } }
    print("apparent", apparent.sizeText, "real", (seen.values.reduce(0, +) + loose).sizeText, "unique", seen.count, "loose", loose.sizeText, -t.timeIntervalSinceNow)
}
if args.count > 1, args[1] == "ai" {
    let t = Date()
    var inv = Survey.run(fullAccess: true); inv.checkInstallers()
    let tw = Duplicates.find(in: inv.roots[0], excluding: Set(inv.items.filter { $0.category == .dev }.map(\.path)))
    print("ready", -t.timeIntervalSinceNow)
    inv.mark(with: Guardrail(kept: []))
    let rail = Guardrail(kept: inv.items.filter { $0.verdict == .keep }.map(\.path))
    for s in Advice.steps(inv, twins: tw) { print("STEP", s.bytes.sizeText, s.items.count, s.title, s.byHand) }
    let refused = inv.items.filter { $0.verdict != .keep }.compactMap { i -> String? in do { try rail.check(i.path, owners: i.owners); return nil } catch { return "\(i.title) | \(inv.short(i.path)) | \(error)" } }
    print("REFUSED", refused.count); refused.prefix(60).forEach { print("  ", $0) }
    let claude = Advisor(engine: ClaudeEngine()!, inventory: inv, twins: tw), local = Advisor(engine: OnDeviceEngine()!, inventory: inv, twins: tw)
    let snap = inv, sem = DispatchSemaphore(value: 0)
    Task {
        await withTaskGroup(of: String.self) { g in
            g.addTask { let t = Date(); do { let p = try await claude.plan(rail: rail); return "PLAN \(-t.timeIntervalSinceNow)\n\(p.summary)\n" + p.steps.map { "  \($0.bytes.sizeText) \($0.byHand ? "BY HAND " : "")\($0.title) :: \($0.why)\n      \($0.items.map(\.title).prefix(8))" }.joined(separator: "\n") } catch { return "PLAN failed \(error.localizedDescription)" } }
            for q in ["Free 30 GB without touching my projects or chats", "What is inside .t3 and can any of it go?"] {
                g.addTask { let t = Date(); do { let r = try await claude.chat(q, rail: rail); return "Q \(q) \(-t.timeIntervalSinceNow)\n\(r.text)\n   \(r.items.reduce(Int64(0)) { $0 + $1.bytes }.sizeText) \(r.items.map { "\($0.title) [\($0.verdict)]" })" } catch { return "Q failed \(error.localizedDescription)" } }
            }
            g.addTask { let t = Date(); do { let r = try await claude.explain(Array(snap.items.filter { !$0.known }.prefix(25))); return "EXPLAIN \(-t.timeIntervalSinceNow)\n" + r.map { "  \(snap.short($0.key)): \($0.value.what) | \($0.value.effect) | \($0.value.advice)" }.joined(separator: "\n") } catch { return "EXPLAIN failed \(error.localizedDescription)" } }
            g.addTask { let t = Date(); do { let r = try await local.chat("Which movies can I remove?", rail: rail); return "LOCAL \(-t.timeIntervalSinceNow)\n\(r.text)\n   \(r.items.map(\.title))" } catch { return "LOCAL failed \(error.localizedDescription)" } }
            for await s in g { print(s, "\n") }
        }
        sem.signal()
    }
    sem.wait()
}

if args.count > 1, args[1] == "ping" {
    // Asks Claude about one made-up folder, to test the connection.
    var i = Item(path: "/x/.cache/puppeteer", title: "puppeteer", category: .dev, bytes: 800_000_000, ownBytes: 0, verdict: .yours, what: "", effect: ""); i.known = false
    let item = i, s = DispatchSemaphore(value: 0)
    Task { do { print(try await Advisor(engine: ClaudeEngine()!, inventory: Inventory(), twins: []).explain([item])) } catch { print("failed:", error.localizedDescription) }; s.signal() }
    s.wait()
}
if args.count > 1 { exit(0) }

// No arguments: check the safety rules in a throwaway home folder.
let fm = FileManager.default
var failures = 0
func expect(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failures += 1 } }
let base = NSTemporaryDirectory() + "silt-checks-" + UUID().uuidString
try! fm.createDirectory(atPath: base, withIntermediateDirectories: true)
let H = Disk.realpath(base)!
func put(_ rel: String, _ size: Int = 2_000_000, byte: UInt8 = 1) {
    let p = H + "/" + rel
    try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    fm.createFile(atPath: p, contents: Data(repeating: byte, count: size))
}
func exists(_ rel: String) -> Bool { fm.fileExists(atPath: H + "/" + rel) }
func sh(_ c: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", c]; p.currentDirectoryURL = URL(fileURLWithPath: H); p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); p.waitUntilExit() }

put(".npm/_cacache/a", 20_000_000); put(".ssh/id", 100); put(".cache/uv/x", 12_000_000)
put("Library/Caches/Google/Chrome/Default/a", 30_000_000)
put("Library/Application Support/Google/Chrome/Default/Bookmarks", 15_000_000)
put("Library/Application Support/Google/Chrome/Default/Service Worker/x", 25_000_000)
put("Library/Application Support/Mystery/data", 60_000_000)
put("Desktop/Projects/shop/package.json", 10); put("Desktop/Projects/shop/src/main.js", 6_000_000); put("Desktop/Projects/shop/node_modules/lib/a.js", 9_000_000)
put("Desktop/Projects/blog/package.json", 10); put("Desktop/Projects/blog/src/main.js", 6_000_000)
put("Desktop/loose/node_modules/a", 6_000_000)
put("Downloads/film.mp4", 5_000_000, byte: 7); put("Movies/film.mp4", 5_000_000, byte: 7); put("Downloads/film (1).mp4", 5_000_000, byte: 7)
put("Downloads/other.mp4", 5_000_000, byte: 8)
put("Downloads/set/a.pdf", 3_000_000, byte: 3); put("Downloads/set/b.pdf", 3_000_000, byte: 4)
put("Documents/set/a.pdf", 3_000_000, byte: 3); put("Documents/set/b.pdf", 3_000_000, byte: 4)
put("Downloads/model.gguf", 5_000_000, byte: 9)
put("Downloads/pack/one.bin", 2_000_000, byte: 5)
sh("cd Downloads && /usr/bin/zip -0 -qr pack.zip pack && /usr/bin/zip -0 -q partial.zip pack/one.bin && mkdir half && cp partial.zip half/pack.zip")
sh("cp -c Downloads/other.mp4 Downloads/cloned.mp4")
try! "alias t='run ~/Downloads/model.gguf'".write(toFile: H + "/.zshrc", atomically: true, encoding: .utf8)
try! fm.createSymbolicLink(atPath: H + "/linkdir", withDestinationPath: H + "/Documents")
put("Downloads/hard1.bin", 4_000_000); try! fm.linkItem(atPath: H + "/Downloads/hard1.bin", toPath: H + "/Downloads/hard2.bin")

for i in 0..<26 { put("Pictures/trip/day\(i % 2)/IMG_\(i).JPG", 4_200_000, byte: UInt8(100 + i)) }
put("Pictures/trip/notes.txt", 7_000_000, byte: 90)
put("Downloads/huge.mov", 101_000_000, byte: 91); put("Desktop/Projects/shop/node_modules/big/tool.zip", 101_000_000, byte: 92)
for i in 0..<21 { put("Downloads/scan \(i).pdf", 5_000_000, byte: UInt8(200 + i)) }
for (n, id) in [("Never", "t.never"), ("Tried", "t.tried"), ("Daily", "t.daily"), ("Fresh", "t.fresh"), ("Helper", "t.helper"), ("Odd", "t.odd")] {
    put("Applications/\(n).app/Contents/MacOS/\(n)", 2_000_000, byte: 80)
    try! (["CFBundleIdentifier": id, "CFBundleExecutable": n] as NSDictionary).write(to: URL(fileURLWithPath: H + "/Applications/\(n).app/Contents/Info.plist"))
}
put("Library/Caches/t.never/x", 3_000_000); put("Library/Preferences/t.odd.plist", 100); put("Library/Preferences/t.never.plist", 100)
try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -400 * 86_400)], ofItemAtPath: H + "/Library/Preferences/t.never.plist")
try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -400 * 86_400)], ofItemAtPath: H + "/Library/Caches/t.never/x")

let scanner = Scanner()
let tree = scanner.scan(H) { Survey.isPersonal($0, home: H) }
let duBytes: Int64 = { let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/du"); p.arguments = ["-skx", H]; p.standardOutput = o; try! p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return (Int64(String(decoding: d, as: UTF8.self).split(separator: "\t")[0]) ?? 0) * 1024 }()
expect(abs(tree.size - duBytes) < 200_000, "the scanner agrees with du, hard links counted once (\(tree.size) and \(duBytes))")

let plain = Guardrail(home: H, processes: "", openApps: [:])
var test = Survey.run(home: H, others: [], fullAccess: true)
test.checkInstallers(); test.mark(with: plain)
func item(_ rel: String) -> Item? { test.items.first { $0.path == H + "/" + rel } }
let kept = test.items.filter { $0.verdict == .keep }.map(\.path)
let rail2 = Guardrail(home: H, kept: kept, processes: "node \(H)/Desktop/Projects/blog/src/main.js\n", openApps: ["com.google.Chrome": "Google Chrome"])
func refused(_ rel: String, _ r: Guardrail = rail2) -> Bool { (try? r.check(H + "/" + rel)) == nil }

let sum = test.items.reduce(Int64(0)) { $0 + $1.ownBytes } + test.small.values.reduce(0, +)
expect(sum == test.roots[0].size, "every byte is counted exactly once (\(sum) of \(test.roots[0].size))")
expect(item(".npm/_cacache")?.verdict == .safe, "knows npm downloads rebuild themselves")
expect(item("Library/Application Support/Google/Chrome")?.verdict == .keep, "keeps Chrome profiles")
expect(item("Library/Application Support/Google/Chrome/Default/Service Worker")?.verdict == .yours, "lists Chrome's offline copies by themselves")
expect(item("Library/Application Support/Google") == nil, "never offers a folder that holds something kept")
expect(item("Library/Application Support/Mystery")?.known == false, "marks unknown folders for the AI")
expect(item("Desktop/Projects/shop")?.isProject == true && item("Desktop/Projects/shop/node_modules")?.verdict == .safe, "splits a project into code and packages")
expect(item("Desktop/loose/node_modules") == nil, "node_modules without a package.json is not called rebuildable")
expect(item("Downloads/model.gguf")?.verdict == .keep, "keeps a file the terminal settings point to")
expect(item("Downloads/pack.zip")?.note?.contains("unpacked") == true, "spots a zip that is already unpacked")
expect(Installers.unpacked(H + "/Downloads/half/pack.zip") == nil, "a zip without its files beside it is not called unpacked")

for p in ["", "Documents", "Library", "Library/Caches", ".ssh", ".SSH", ".ssh/id", ".npm", ".cache", "Desktop/Projects", "Documents/../.ssh/id", "linkdir", "linkdir/set", "Library/Application Support/Google", "Library/Application Support/Google/Chrome", "Downloads/model.gguf", "Desktop/Projects/blog"] { expect(refused(p), "refuses ~/\(p)") }
expect((try? rail2.check("/etc/hosts")) == nil && (try? rail2.check("/Applications")) == nil && (try? rail2.check("/Applications/Safari.app/Contents")) == nil && (try? rail2.check("/usr/local/bin")) == nil, "refuses system paths and app insides")
expect(!refused("Downloads/film.mp4") && !refused("Desktop/Projects/shop"), "allows the user's own files and projects")

let tw = Duplicates.find(in: test.roots[0])
let film = tw.first { $0.paths.contains(H + "/Movies/film.mp4") }
expect(film?.paths.count == 3 && film?.keep == H + "/Movies/film.mp4", "finds three copies of a film and keeps the one in Movies")
expect(tw.contains { $0.isFolder && $0.paths.contains(H + "/Documents/set") && $0.keep == H + "/Documents/set" }, "finds a copied folder as one thing")
expect(!tw.contains { !$0.isFolder && $0.paths.contains(H + "/Downloads/set/a.pdf") }, "does not list that folder's files again")
expect(!tw.contains { $0.paths.contains(H + "/Downloads/cloned.mp4") }, "skips copies that share storage and free nothing")
expect(!tw.contains { $0.paths.contains { $0.contains("/Projects/") } }, "leaves the insides of projects out")
expect(Duplicates.freed(by: [H + "/Downloads/hard1.bin"]) == 0 && Duplicates.freed(by: [H + "/Downloads/hard1.bin", H + "/Downloads/hard2.bin"]) >= 4_000_000, "counts freed space honestly for shared files")

// Large files, sets of small ones, and apps.
let big = BigFiles.find(in: test, rail: plain)
expect(big.count == 2 && big.first { $0.path.hasSuffix("huge.mov") }?.standing == .alone, "lists a large file to decide on")
expect(big.first { $0.path.hasSuffix("tool.zip") }.map { $0.standing == .part && $0.item == nil && $0.holder?.path.hasSuffix("node_modules") == true } == true, "a large file inside installed packages is not offered by itself")
let sets = FileSets.find(in: test, rail: plain), trip = sets.first { $0.path == H + "/Pictures/trip" }
expect(trip?.count == 26 && trip?.loose == false && trip?.item != nil && (trip?.otherBytes ?? 0) >= 7_000_000, "adds up 26 photos across two folders as one set, and says what else is there")
expect(sets.count == 2 && sets.contains { $0.loose && $0.path == H + "/Downloads" && $0.sort == .documents && $0.count == 21 && $0.item == nil }, "finds loose documents in Downloads without offering Downloads itself")
let photos = FileSets.list(trip!)
expect(photos.count == 26 && photos.allSatisfy { $0.kind == .image }, "lists every photo of a set and nothing else")
put("Pictures/trip/day0/20230422_172017.jpg", 500_000, byte: 60)
let named = FileSets.list(trip!).first { $0.name.hasPrefix("2023") }.map { Calendar.current.dateComponents([.year, .month, .day], from: $0.date) }
expect(named?.year == 2023 && named?.month == 4 && named?.day == 22, "reads a photo's day from its name")
try! fm.removeItem(atPath: H + "/Pictures/trip/day0/20230422_172017.jpg")
let picked = FileSets.items(Array(photos.prefix(3)), from: trip!, rail: plain)
expect(picked.count == 3 && picked.allSatisfy { $0.batch == H + "/Pictures/trip" && $0.fileID != nil }, "turns picked photos into items that stay together")
var choosy = Guardrail(home: H, processes: "", openApps: [:]); choosy.chosen = [H + "/Pictures/trip/day0", photos[0].path]
func refusal(_ p: String) -> Refusal? { do { try choosy.check(p, quick: true); return nil } catch { return error as? Refusal } }
expect(refusal(photos[0].path) == .chosen && refusal(H + "/Pictures/trip/day0") == .chosen && refusal(H + "/Pictures/trip") == .chosen, "never removes what you keep, or a folder around it")
expect(refusal(photos.first { $0.path != photos[0].path }!.path) == nil, "still allows other files")
var d = Decisions(); d.keep("a", bytes: 100); d.keep("app", bytes: 0)
expect(d.settled("a", bytes: 115) && !d.settled("a", bytes: 130) && d.settled("app", bytes: 9_999) && !d.settled("b", bytes: 1), "asks again only when a kept thing has grown")
let ps = PathSet(["/a/b"]); expect(ps.covers("/a/b") && ps.covers("/a/b/c/d") && !ps.covers("/a/bc") && !ps.covers("/a"), "knows what lies inside a listed folder")

func back(_ n: Double) -> Date { Date(timeIntervalSinceNow: -n * 86_400) }
let logs: [String: AppUses.Record] = ["Never": .init(added: back(200)), "Tried": .init(opened: back(40), days: [back(40)], added: back(41)), "Daily": .init(opened: back(0.1), days: (0..<30).map { back(Double($0)) }, added: back(300)),
                                      "Fresh": .init(added: back(1)), "Helper": .init(added: back(200)), "Odd": .init(added: back(200))]
let uses = AppUses.find(in: test, rail: plain, running: ["t.helper"]) { logs[(($0 as NSString).lastPathComponent as NSString).deletingPathExtension] ?? .init() }
func use(_ n: String) -> AppUse? { uses.first { $0.item.title == n } }
expect(use("Never")?.group == .never && use("Never")?.data.map(\.path) == [H + "/Library/Caches/t.never"], "spots an app you never open, and its data")
expect(use("Tried")?.group == .tried && use("Daily")?.group == .used && use("Fresh")?.group == .never, "tells tried once from used daily")
expect(use("Helper")?.group == .background && use("Odd")?.group == .unclear, "does not call an app unused while it runs, or when it saved something lately")
let older = #"[{"original":"/a","bytes":1,"date":0,"fileID":{"device":1,"inode":2},"title":"t","trashed":"/b"}]"#
expect((try? JSONDecoder().decode([Removal].self, from: Data(older.utf8)))?.first?.original == "/a", "reads the list of removed things saved by Silt 2.0")

// Removing, with a stand-in for the Trash.
let bin = H + "/.bin"; try! fm.createDirectory(atPath: bin, withIntermediateDirectories: true)
let toBin: Remover.Trash = { u in let d = URL(fileURLWithPath: bin + "/" + UUID().uuidString); try fm.moveItem(at: u, to: d); return d }
let free = Guardrail(home: H, kept: kept, processes: "", openApps: ["com.google.Chrome": "Google Chrome"])
var o = Remover.remove(test.items.filter { $0.verdict == .keep || $0.path.contains("Caches/Google") }, rail: free, trash: toBin)
expect(o.removed.isEmpty && exists("Library/Caches/Google/Chrome/Default/a") && exists("Downloads/model.gguf"), "removes nothing that is kept, or whose app is open")

let extras = Advice.extras(film!, in: test)
o = Remover.remove(extras, rail: free, trash: toBin)
expect(o.removed.count == 2 && exists("Movies/film.mp4") && !exists("Downloads/film.mp4"), "removes the extra copies and leaves one")
let gone = Remover.remove(picked, rail: free, trash: toBin).removed
expect(gone.count == 3 && gone.allSatisfy { $0.batch == H + "/Pictures/trip" } && FileSets.list(trip!).count == 23, "removes picked photos and leaves the rest")
gone.forEach { try? Remover.putBack($0) }; expect(FileSets.list(trip!).count == 26, "puts them all back")
let one = o.removed.first { $0.original.hasSuffix("/film.mp4") }!
try! Remover.putBack(one); expect(exists("Downloads/film.mp4"), "puts a file back where it was")
put("Downloads/film (1).mp4", 10)
expect((try? Remover.putBack(o.removed.first { $0.original.hasSuffix("(1).mp4") }!)) == nil && (try! fm.attributesOfItem(atPath: H + "/Downloads/film (1).mp4")[.size] as! Int) == 10, "never overwrites a newer file when putting back")

var again = Advice.extras(film!, in: test).filter { $0.path.hasSuffix("/film.mp4") }
put("Movies/film.mp4", 5_000_000, byte: 6)
o = Remover.remove(again, rail: free, trash: toBin)
expect(o.removed.isEmpty && exists("Downloads/film.mp4"), "keeps a copy when the other one has changed")
put("Movies/film.mp4", 5_000_000, byte: 7); again = Advice.extras(film!, in: test).filter { $0.path.hasSuffix("/film.mp4") }
var both = again; both.append(test.item(at: H + "/Movies/film.mp4", rail: free)!)
o = Remover.remove(both, rail: free, trash: toBin)
expect(exists("Downloads/film.mp4") || exists("Movies/film.mp4"), "never removes the last copy through the duplicates list")

let cache = item(".npm/_cacache")!
try! fm.moveItem(atPath: H + "/.npm/_cacache", toPath: H + "/moved"); put(".npm/_cacache/other", 10)
expect(Remover.remove([cache], rail: free, trash: toBin).removed.isEmpty && exists(".npm/_cacache/other"), "refuses a folder swapped after the scan")
try! fm.removeItem(atPath: H + "/.npm/_cacache"); try! fm.createSymbolicLink(atPath: H + "/.npm/_cacache", withDestinationPath: H + "/Documents")
expect(Remover.remove([cache], rail: free, trash: toBin).removed.isEmpty && exists("Documents/set/a.pdf"), "refuses a folder replaced by a link")

// The AI can only point at things that exist and are allowed.
struct Fake: Engine { let lines = 260; let json: String; func ask(system: String, prompt: String, shape: Shape) async throws -> Data { Data(json.utf8) } }
func reply(_ json: String) -> Reply? { let s = DispatchSemaphore(value: 0); var r: Reply?; let a = Advisor(engine: Fake(json: json), inventory: test, twins: tw); Task { r = try? await a.chat("x", rail: free); s.signal() }; s.wait(); return r }
expect(reply(#"{"answer":"a","items":["i9999","i-1","zz",""],"paths":["~/.ssh","/etc","~/Documents/../.ssh","~/nothing","~/Library/Application Support/Google/Chrome/Default"],"look":[]}"#)?.items.isEmpty == true, "drops made-up ids and forbidden paths from the AI")
expect(reply(#"{"answer":"a","items":[],"paths":["~/Documents/set/a.pdf"],"look":[]}"#)?.items.count == 1, "accepts a real file the AI points to")
var trusting = test; trusting.apply([H + "/Library/Application Support/Mystery": Note(what: "w", effect: "e", advice: "rebuilds itself")])
expect(trusting.items.first { $0.path.hasSuffix("Mystery") }?.verdict == .yours, "the AI cannot mark a folder as safe")

// Work that exists nowhere else.
sh("cd Desktop/Projects/shop && git init -q && git add src && git -c user.name=t -c user.email=t@t commit -qm x && echo hi > new.txt")
let w = Git.warning(H + "/Desktop/Projects/shop") ?? ""
expect(w.contains("uncommitted") && w.contains("no remote"), "warns about unsaved git work")

// The real Trash, with a file made for this test.
put("Downloads/silt-trash-test.txt", 1000)
let probe = test.item(at: H + "/Downloads/silt-trash-test.txt", rail: free) ?? { var i = Item(path: H + "/Downloads/silt-trash-test.txt", title: "t", category: .documents, bytes: 1000, ownBytes: 0, verdict: .yours, what: "", effect: ""); i.fileID = FileID.of(i.path); return i }()
o = Remover.remove([probe], rail: free)
expect(o.removed.count == 1 && !exists("Downloads/silt-trash-test.txt"), "moves a file to the real Trash \(o.failed.map(\.reason))")
if let r = o.removed.first {
    expect(r.inTrash, "finds it there again")
    expect((try? Remover.putBack(r)) != nil && exists("Downloads/silt-trash-test.txt"), "puts it back from the real Trash")
    let r2 = Remover.remove([probe], rail: free).removed.first
    expect(r2 != nil && (try? Remover.deleteForGood(r2!)) != nil && !r2!.inTrash, "deletes only that file for good")
}
expect((try? Remover.deleteForGood(Removal(title: "x", original: "", trashed: H + "/Movies/film.mp4", bytes: 0, date: Date(), fileID: FileID.of(H + "/Movies/film.mp4") ?? FileID.of(H)!))) == nil, "refuses to delete anything outside the Trash for good")

try? fm.removeItem(atPath: H)
print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
