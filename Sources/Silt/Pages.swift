import SiltCore
import SwiftUI

// MARK: Overview

struct Overview: View {
    @EnvironmentObject var m: Model
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 28) {
                    Dial(part: m.full, size: 168, word: "used")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(m.disk.free.sizeText) free").font(.ui(33, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                        Text("of \(m.disk.total.sizeText) on \(m.deviceName)").font(.ui(15)).foregroundStyle(.secondary)
                        if let inv = m.inv { DiskBand(inv: inv).padding(.top, 12) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.horizontal, 26).padding(.vertical, 22).slab(28)
                if let inv = m.inv {
                    AskField(prompt: "Ask about your \(m.onPhone ? "phone" : "disk"), or say how much space you need")
                    if !inv.fullAccess { AccessNote() }
                    decide
                    suggestions
                } else { Scanning() }
            }
            .padding(28).frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    /// What only the user can judge, one click away.
    var decide: some View {
        let b = m.toDecide, s = m.setsToDecide.filter { !$0.inProject }, a = m.appsToDecide
        return VStack(alignment: .leading, spacing: 12) {
            Text("Decide for yourself").font(.ui(20, .bold))
            HStack(spacing: 12) {
                door(.big, .silver, "Large files", "doc", b.count, "file", b.reduce(0) { $0 + $1.bytes })
                door(.sets, .sky, "Many small files", "square.stack.3d.up", s.count, "folder", s.reduce(0) { $0 + $1.bytes })
                door(.apps, .amber, "Unused apps", "square.grid.2x2", a.count, "app", a.reduce(0) { $0 + $1.item.bytes + $1.dataBytes })
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
    func door(_ p: Page, _ wash: Wash, _ title: String, _ icon: String, _ n: Int, _ unit: String, _ bytes: Int64) -> some View {
        Button { m.page = p } label: {
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: icon).font(.system(size: 21, weight: .medium)).foregroundStyle(wash.ink).frame(height: 24).padding(.bottom, 8).accessibilityHidden(true)
                Text(title).font(.ui(15, .semibold))
                Text(n == 0 ? "Nothing left" : bytes.sizeText).font(.ui(22, .bold)).monospacedDigit()
                Text(n == 0 ? "You have decided on everything here." : "in \(n) \(unit)\(n == 1 ? "" : "s")").foregroundStyle(.secondary)
            }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(wash.fill, in: RoundedRectangle(cornerRadius: 20)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder var suggestions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(m.plan == nil ? "Good places to start" : "Claude's plan for \(m.here)").font(.ui(20, .bold))
                Spacer()
                if m.planning { ProgressView().controlSize(.small); Text("Claude is writing a plan for \(m.here)").foregroundStyle(.secondary) }
                else if m.kind == .claude { Button(m.plan == nil ? "Ask Claude for a plan" : "New plan") { Task { await m.makePlan() } }.controlSize(.small) }
            }
            if let e = m.planError { Text(e).foregroundStyle(.secondary) }
            if let p = m.plan { Text(p.summary).font(.ui(17)).foregroundStyle(.secondary).lineSpacing(2).frame(maxWidth: 680, alignment: .leading).textSelection(.enabled) }
            VStack(spacing: 0) {
                ForEach(Array(m.shown.enumerated()), id: \.element.id) { n, s in StepRow(step: s, wash: Wash.allCases[n % Wash.allCases.count]) }
            }.box()
            if m.twins == nil { HStack { ProgressView().controlSize(.small); Text("Comparing files to find copies").foregroundStyle(.secondary) } }
        }
    }
}

struct StepRow: View {
    @EnvironmentObject var m: Model
    let step: Step
    var wash = Wash.silver
    @State private var open = false
    var body: some View {
        let all = !step.items.isEmpty && step.items.allSatisfy { m.covered($0.path) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: {
                    HStack(spacing: 13) {
                        Chip(symbol: step.items.first.map { $0.verdict == .safe ? $0.verdict.icon : $0.category.icon(m.onPhone) } ?? "lightbulb", wash: wash)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 7) { Text(step.title).font(.ui(15, .semibold)); if !step.items.isEmpty { Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)) } }
                            Text(step.why).foregroundStyle(.secondary).lineSpacing(1).frame(maxWidth: 560, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(step.items.isEmpty).accessibilityHint(open ? "Hides the items" : "Shows \(step.items.count) items")
                if step.bytes > 0 { Text(step.bytes.sizeText).font(.ui(17, .semibold)).monospacedDigit() }
                Group {
                    if step.byHand { if !step.items.isEmpty { Button(open ? "Hide" : "Show how") { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } } }
                    else if all { Button("On the list") { m.drop(step.items) }.buttonStyle(.onList()).help("Take these off the list") }
                    else { Button("Add to list") { m.add(step.items) } }
                }.frame(width: 116, alignment: .trailing)
            }.padding(.vertical, 10).line()
            if open {
                LazyVStack(spacing: 0) {
                    ForEach(step.items) { i in
                        ItemRow(item: i)
                        if step.byHand, let how = i.how { Text(how).font(.ui(13)).padding(.leading, 56).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    }
                }.padding(.bottom, 12).padding(.leading, 8)
            }
        }
    }
}

/// The whole disk as one strip. Every segment opens its category.
struct DiskBand: View {
    @EnvironmentObject var m: Model
    let inv: Inventory
    @State private var over: Category?
    var body: some View {
        let parts = Category.sorted(inv).map { ($0, inv.bytes($0)) }.filter { $0.1 > 0 }
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { c, b in
                        let w = max(4, (g.size.width - CGFloat(parts.count) * 2) * CGFloat(b) / CGFloat(inv.total))
                        Button { m.page = .category(c) } label: {
                            c.color.overlay(alignment: .bottomLeading) {
                                if w > 62 {
                                    VStack(alignment: .leading, spacing: 0) { Text(c.name(m.onPhone)).fontWeight(.semibold); Text(b.sizeText).opacity(0.85).monospacedDigit() }
                                        .font(.ui(12, .semibold)).foregroundStyle(.white).lineLimit(1).padding(8)
                                }
                            }.brightness(over == c ? 0.08 : 0)
                        }
                        .buttonStyle(.plain).frame(width: w).onHover { over = $0 ? c : (over == c ? nil : over) }
                        .accessibilityLabel("\(c.name(m.onPhone)), \(b.sizeText)")
                    }
                    Rectangle().fill(.white.opacity(0.09)).accessibilityLabel("Free, \(m.disk.free.sizeText)")
                }
            }
            .frame(height: 48).clipShape(RoundedRectangle(cornerRadius: 12))
            Text(over.map { "\($0.name(m.onPhone)): \(inv.bytes($0).sizeText)" } ?? "Point at a color to see what it is. Click to open it.").font(.ui(13)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }
}

private struct PickPhone: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    /// Switches the window to the phone's side.
    var pickPhone: () -> Void { get { self[PickPhone.self] } set { self[PickPhone.self] = newValue } }
}

/// Progress while a scan runs. Before that, the button that starts one.
struct Scanning: View {
    @EnvironmentObject var m: Model
    @Environment(\.pickPhone) private var pickPhone
    var body: some View { if m.scanning { progress } else { ask } }

    var ask: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Nothing scanned yet").font(.ui(17, .bold))
            Text("A scan measures every file, takes about a minute and changes nothing. After it, you see what takes space here.").foregroundStyle(.secondary).frame(maxWidth: 560, alignment: .leading)
            HStack(spacing: 10) {
                Button("Scan this Mac") { m.scan() }.buttonStyle(.main)
                Button("Scan my phone") { pickPhone() }
            }.controlSize(.large)
        }.padding(.top, 12)
    }

    var progress: some View {
        VStack(alignment: .leading, spacing: 10) {
            if m.onPhone { ProgressView().progressViewStyle(.linear) } else { ProgressView(value: min(Double(m.bytesSeen), Double(m.disk.total - m.disk.free)), total: Double(max(m.disk.total - m.disk.free, 1))) }
            Text(m.onPhone ? "Looking at every file and app" : "Looking at every file").font(.ui(17, .bold))
            Text("\(m.filesSeen.formatted()) files, \(m.bytesSeen.sizeText) so far. This takes \(m.onPhone ? "less than" : "about") a minute. Nothing is changed.").foregroundStyle(.secondary).monospacedDigit()
        }.padding(.top, 12)
    }
}

struct AccessNote: View {
    var body: some View {
        HStack(spacing: 14) {
            Chip(symbol: "eye.slash", wash: .amber)
            VStack(alignment: .leading, spacing: 3) {
                Text("Silt can't see your chats, mail or Trash yet").font(.ui(15, .semibold))
                Text("macOS hides them until you allow Full Disk Access. Turn on Silt in the list, then reopen it.").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open System Settings") { openAccessSettings() }
        }.padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: Ask

struct AskField: View {
    @EnvironmentObject var m: Model
    let prompt: String
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle.magnifyingglass").font(.ui(17)).foregroundStyle(.secondary)
            TextField(prompt, text: $m.draft).textFieldStyle(.plain).font(.ui(17)).focused($typing).onSubmit { m.ask(m.draft) }
            if m.asking { Button("Stop") { m.stopAsking() } }
            else { Button("Ask") { m.ask(m.draft) }.buttonStyle(.main).disabled(m.draft.trimmingCharacters(in: .whitespaces).isEmpty || m.inv == nil) }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(typing ? Theme.act : Theme.line, lineWidth: typing ? 2 : 1))
    }
}

struct AskPage: View {
    @EnvironmentObject var m: Model
    var ideas: [String] { m.onPhone ? ["Free 20 GB without touching my photos or chats", "Which apps have I stopped using?", "Which year of camera videos takes the most space?", "What did I download and forget about?", "What in WhatsApp can go?"] : mac }
    let mac = ["Free 30 GB without touching my projects or chats", "What is the biggest thing I have forgotten about?", "What is inside my Library folder and can any of it go?", "Which AI models do I have more than once?", "What did I download this year and never open?"]
    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        PageTitle(title: "Ask", detail: m.kind == .off ? "Choose an AI in Settings to ask questions." : "Answers come from \(m.engineLabel), using the names, sizes and dates on \(m.here). It can suggest things. It can't remove them.")
                        if m.turns.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(ideas, id: \.self) { i in
                                    Button { m.ask(i) } label: { Text(i).font(.ui(17)).padding(.vertical, 11).line().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                                }
                            }.box().disabled(m.inv == nil || m.kind == .off)
                        }
                        ForEach(m.turns) { TurnView(turn: $0).id($0.id) }
                    }.padding(28).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
                }
                .onChange(of: m.turns.count) { if let l = m.turns.last { withAnimation { reader.scrollTo(l.id, anchor: .top) } } }
            }
            AskField(prompt: m.turns.isEmpty ? "Ask about your \(m.onPhone ? "phone" : "disk")" : "Ask a follow-up").padding(.horizontal, 28).padding(.vertical, 14).frame(maxWidth: 900)
        }
    }
}

struct TurnView: View {
    @EnvironmentObject var m: Model
    let turn: Turn
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(turn.question).font(.ui(20, .bold)).textSelection(.enabled)
            if let r = turn.reply {
                Text(r.text).font(.ui(17)).lineSpacing(3).frame(maxWidth: 680, alignment: .leading).textSelection(.enabled)
                if !r.items.isEmpty {
                    let can = r.items.filter(\.canGo)
                    HStack {
                        Text("\(r.items.count) thing\(r.items.count == 1 ? "" : "s"), \(r.items.reduce(Int64(0)) { $0 + $1.bytes }.sizeText)").font(.ui(15, .semibold)).monospacedDigit()
                        Spacer()
                        if !can.isEmpty { Button(can.allSatisfy { m.covered($0.path) } ? "On the list" : "Add all to list") { can.allSatisfy { m.covered($0.path) } ? m.drop(can) : m.add(can) } }
                    }.padding(.top, 4)
                    VStack(spacing: 0) { ForEach(r.items) { ItemRow(item: $0) } }.box()
                }
            } else if let e = turn.error {
                HStack { Text(e).foregroundStyle(.secondary); Button("Try again") { m.ask(turn.question) } }
            } else { HStack { ProgressView().controlSize(.small); Text("Looking through your \(m.onPhone ? "phone" : "disk")").foregroundStyle(.secondary) } }
        }
    }
}

// MARK: One category

struct CategoryPage: View {
    @EnvironmentObject var m: Model
    let category: Category
    enum Order: String, CaseIterable { case size = "Largest first", oldest = "Longest unused first", name = "Name" }
    @State private var order = Order.size
    @State private var find = ""
    @State private var open: Set<String> = []

    struct Group: Identifiable { let id: String; let lead: Item?; let title: String; let items: [Item]; var bytes: Int64 { lead?.bytes ?? items.reduce(0) { $0 + $1.bytes } } }

    var body: some View {
        if let inv = m.inv {
            let rows = groups(inv)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(title: category.name(m.onPhone), detail: about(inv)) { Text(inv.bytes(category).sizeText).font(.ui(28, .bold)).monospacedDigit() }
                    HStack {
                        HStack(spacing: 8) { Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("Find in this list", text: $find).textFieldStyle(.plain) }.padding(.horizontal, 12).frame(maxWidth: 280, minHeight: 34).background(Theme.card, in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.line))
                        Spacer()
                        Choose(title: "Sort", pick: $order, all: Order.allCases.map { ($0, $0.rawValue) })
                    }
                    if rows.isEmpty { Text(find.isEmpty ? "Nothing large enough to list here." : "Nothing here matches \u{201C}\(find)\u{201D}.").foregroundStyle(.secondary) }
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { g in
                            if let lead = g.lead, g.items.isEmpty { ItemRow(item: lead).padding(.leading, 18) } else { header(g); if open.contains(g.id) || !find.isEmpty { ForEach(g.items) { i in ItemRow(item: i, indent: 54, showsIcon: false, title: g.lead.map { short(i.title, in: $0.title) }) } } }
                        }
                    }.box().opacity(rows.isEmpty ? 0 : 1)
                    if category == .system, inv.unseen > 0 { Text(m.onPhone ? "\(inv.unseen.sizeText) belongs to Android itself, Secure Folder, second copies of apps, and space the phone does not explain. Silt can't see inside these." : "\(inv.unseen.sizeText) belongs to macOS itself, virtual memory, other accounts on this Mac, and folders macOS does not let Silt read.").foregroundStyle(.secondary) }
                    if let s = inv.small[category], s > 50_000_000 { Text("Another \(s.sizeText) is spread over many small files. The map shows where.").foregroundStyle(.secondary) }
                }.padding(28).frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)
            }
            // A single line that hides everything is not much of a page.
            .onAppear { if rows.count == 1, !rows[0].items.isEmpty { open.insert(rows[0].id) } }
        } else { ScrollView { Scanning().padding(28) } }
    }

    func short(_ t: String, in project: String) -> String { t.hasPrefix(project + ": ") ? String(t.dropFirst(project.count + 2)) : t }

    func header(_ g: Group) -> some View {
        HStack(spacing: 0) {
            Button { if !open.insert(g.id).inserted { open.remove(g.id) } } label: { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(open.contains(g.id) || !find.isEmpty ? 90 : 0)).frame(width: 18, height: 34).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel(open.contains(g.id) ? "Hide what is inside \(g.title)" : "Show what is inside \(g.title)")
            if let lead = g.lead { ItemRow(item: lead) } else {
                let can = g.items.filter(\.canGo), all = !can.isEmpty && can.allSatisfy { m.covered($0.path) }
                HStack(spacing: 10) {
                    Button { all ? m.drop(can) : m.add(can) } label: {
                        Image(systemName: all ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 18)).foregroundStyle(all ? AnyShapeStyle(Color.leaving) : AnyShapeStyle(.secondary)).frame(width: 26, height: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(can.isEmpty).accessibilityLabel(all ? "Take \(g.title) off the list" : "Add all \(g.title) to the list")
                    Button { if !open.insert(g.id).inserted { open.remove(g.id) } } label: {
                        HStack(spacing: 10) {
                            FileIcon(path: g.items[0].path, size: 26)
                            VStack(alignment: .leading, spacing: 1) { Text(g.title); Text("\(g.items.count) items").font(.ui(13)).foregroundStyle(.secondary) }
                            Spacer()
                            Text(g.bytes.sizeText).monospacedDigit().font(.ui(14, .semibold))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.padding(.vertical, 7).line()
            }
        }
    }

    func groups(_ inv: Inventory) -> [Group] {
        let mine = inv.items.filter { $0.category == category && (find.isEmpty || $0.title.localizedCaseInsensitiveContains(find) || $0.path.localizedCaseInsensitiveContains(find)) }
        let here = Set(mine.map(\.path))
        let inside = Dictionary(grouping: mine.filter { $0.parent.map(here.contains) ?? false }, by: { $0.parent! })
        let tops = mine.filter { !($0.parent.map(here.contains) ?? false) }
        let families = Dictionary(grouping: tops.filter { $0.family != nil }, by: { $0.family! }).filter { $0.value.count > 1 }
        var out = tops.filter { i in i.family.map { families[$0] == nil } ?? true }.map { Group(id: $0.path, lead: $0, title: $0.title, items: sorted(inside[$0.path] ?? [])) }
        out += families.map { Group(id: "family:" + $0.key, lead: nil, title: $0.key, items: sorted($0.value)) }
        switch order {
        case .size: return out.sorted { $0.bytes > $1.bytes }
        case .oldest: return out.sorted { used($0) < used($1) }
        case .name: return out.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
    func used(_ g: Group) -> Date { (g.lead?.lastUsed ?? g.items.compactMap(\.lastUsed).max()) ?? .distantFuture }
    func sorted(_ i: [Item]) -> [Item] { i.sorted { $0.bytes > $1.bytes } }

    func about(_ inv: Inventory) -> String {
        if m.onPhone {
            switch category {
            case .chats: return "What you sent and received. Look through a folder before you remove it, because some of these may be the only copy."
            case .photos: return "Pictures outside the camera folder. Look through the camera folder under Many small files."
            case .installers: return "You rarely need these after the app is installed."
            case .appData: return "What apps saved for you. Clearing it signs you out and can't be undone."
            case .system: return "The phone's own software and places Silt can't see. Silt leaves these alone."
            default: break
            }
        }
        switch category {
        case .projects: return "Your code. Open a project to clear its packages and build files without touching your work."
        case .video: return "Films, series and recordings."
        case .photos: return "Pictures and design files outside the Photos app."
        case .audio: return "Songs, recitations and recordings."
        case .documents: return "Documents, books and mixed folders."
        case .installers: return "You rarely need these after the app is installed or the zip is unpacked."
        case .chats: return "Silt keeps these and shows how to clear them inside each app."
        case .browsers: return "Your profiles stay. Caches and offline copies can go."
        case .models: return "Language and speech models. Large, but they can be downloaded again."
        case .dev: return "Tools, packages and emulators you use to build things."
        case .apps: return "The date shows when you last opened each app."
        case .appData: return "What apps save about you and your work."
        case .backups: return "Folders with backup in their name. Check them before you remove any."
        case .system: return "macOS and shared files. Silt leaves these alone."
        }
    }
}

// MARK: Duplicates

struct TwinsPage: View {
    @EnvironmentObject var m: Model
    @State private var keep: [String: String] = [:]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let inv = m.inv, let twins = m.twins {
                    let extras = twins.flatMap { Advice.extras($0, keep: keep[$0.id], in: inv) }
                    PageTitle(title: "Duplicates", detail: twins.isEmpty ? "No identical files or folders in your own folders." : "\(twins.count) \(twins.count == 1 ? "set" : "sets") of identical files and folders, compared byte for byte. Silt looks in your own folders, not inside projects or apps.") {
                        if !twins.isEmpty {
                            let all = extras.allSatisfy { m.covered($0.path) }
                            Button(all ? "On the list" : "Add all \(twins.reduce(Int64(0)) { $0 + $1.extra }.sizeText) of extra copies") { all ? m.drop(extras) : m.add(extras) }
                        }
                    }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(twins) { g in TwinRow(group: g, keep: Binding(get: { keep[g.id] ?? g.keep }, set: { new in
                            // The kept copy changed, so anything listed for this set no longer holds.
                            m.basket.removeAll { g.paths.contains($0.path) && $0.twinOf != nil }; keep[g.id] = new
                        }), inv: inv) }
                    }.box().opacity(twins.isEmpty ? 0 : 1)
                } else if m.inv != nil {
                    PageTitle(title: "Duplicates", detail: "Comparing files to find copies"); ProgressView().controlSize(.small)
                } else { Scanning() }
            }.padding(28).frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
}

struct TwinRow: View {
    @EnvironmentObject var m: Model
    let group: TwinGroup
    @Binding var keep: String
    let inv: Inventory
    var body: some View {
        let extras = Advice.extras(group, keep: keep, in: inv), all = extras.allSatisfy { m.covered($0.path) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                FileIcon(path: group.keep, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text((group.keep as NSString).lastPathComponent).font(.ui(15, .semibold)).lineLimit(1).truncationMode(.middle)
                    Text("\(group.paths.count) copies of \(group.bytes.sizeText) each").font(.ui(13)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(group.extra.sizeText).monospacedDigit().font(.ui(14, .semibold))
                Button(all ? "On the list" : group.paths.count == 2 ? "Remove the other" : "Remove the others") { all ? m.drop(extras) : m.add(extras) }.buttonStyle(.onList(all)).frame(width: 156, alignment: .trailing)
            }
            ForEach(group.paths, id: \.self) { p in
                HStack(spacing: 8) {
                    Button { keep = p } label: {
                        HStack(spacing: 8) {
                            Image(systemName: keep == p ? "largecircle.fill.circle" : "circle").foregroundStyle(keep == p ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                            Text(keep == p ? "Keep" : m.covered(p) ? "Goes" : "Extra").font(.ui(13, .semibold)).foregroundStyle(m.covered(p) ? AnyShapeStyle(Color.leaving) : keep == p ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)).frame(width: 42, alignment: .leading)
                            Text(inv.short(p)).font(.ui(13)).foregroundStyle(m.covered(p) ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(keep == p ? "Keeping \(inv.short(p))" : "Keep \(inv.short(p)) instead")
                    Spacer(minLength: 8)
                    if let d = group.changed[p] { Text(ago(d)).font(.ui(13)).foregroundStyle(.secondary) }
                    Button { m.show(p) } label: { Image(systemName: m.onPhone ? "smartphone" : "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(.secondary).help(m.onPhone ? "Open on phone" : "Show in Finder").accessibilityLabel("Show \(inv.short(p)) in Finder")
                }.padding(.leading, 44)
            }
        }.padding(.vertical, 12).line()
    }
}

// MARK: Removed

struct RemovedPage: View {
    @EnvironmentObject var m: Model
    @State private var confirming: [Removal]?
    @State private var working = false
    /// Files picked from one folder come back together.
    func lumps(_ all: [Removal]) -> [(id: String, title: String, list: [Removal])] {
        let groups = Dictionary(grouping: all.filter { $0.batch != nil }, by: { $0.batch! }).filter { $0.value.count > 1 }
        var seen = Set<String>()
        return all.compactMap { r in
            guard let b = r.batch, let g = groups[b] else { return (r.id, r.title, [r]) }
            return seen.insert(b).inserted ? ("batch:" + b, "\(g.count.formatted()) files from \((b as NSString).lastPathComponent)", g) : nil
        }
    }
    var body: some View {
        let here = m.inTrash, total = here.reduce(Int64(0)) { $0 + $1.bytes }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageTitle(title: here.isEmpty ? "Removed" : "\(total.sizeText) in \(m.onPhone ? "Silt's trash" : "the Trash")", detail: here.isEmpty ? "Things you remove with Silt wait here, so you can put them back." : "This space is still in use. Check that everything works, then delete these for good to get it back.") {
                    if !here.isEmpty {
                        HStack {
                            if working { ProgressView().controlSize(.small) }
                            Button("Put all back") { m.putBack(here) }
                            Button("Delete for good\u{2026}") { confirming = here }.buttonStyle(.leave)
                        }.disabled(working || m.removing || !m.connected)
                    }
                }
                if m.onPhone, !m.connected { Text("Connect the phone to put things back or delete them for good.").foregroundStyle(.secondary) }
                if !m.lastDone.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(m.lastFreed > 0 ? "Done, and \(m.lastFreed.sizeText) is free again" : "Done").font(.ui(15, .semibold))
                        ForEach(m.lastDone) { i in Text("**\(i.title)** \(i.path == PhoneRules.caches ? "cleared" : i.path.hasSuffix("/data") ? "cleared for good" : "uninstalled")").foregroundStyle(.secondary) }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
                }
                if !m.lastFailed.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(m.lastFailed.count) thing\(m.lastFailed.count == 1 ? "" : "s") stayed").font(.ui(15, .semibold))
                        ForEach(Array(m.lastFailed.enumerated()), id: \.offset) { _, f in Text("**\(f.title)** \(f.reason)").foregroundStyle(.secondary) }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
                }
                LazyVStack(spacing: 0) {
                    ForEach(lumps(here), id: \.id) { id, title, list in let r = list[0]
                        HStack(spacing: 12) {
                            FileIcon(path: r.trashed, size: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(title).lineLimit(1)
                                Text("From \(m.inv?.short(list.count > 1 ? r.batch! : r.original) ?? r.original), \(ago(r.date))").font(.ui(13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(list.reduce(Int64(0)) { $0 + $1.bytes }.sizeText).monospacedDigit()
                            Button("Put back") { m.putBack(list) }.accessibilityLabel("Put \(title) back").disabled(working || m.removing || !m.connected)
                        }.padding(.vertical, 8).line()
                    }
                }.box().opacity(here.isEmpty ? 0 : 1)
            }.padding(28).frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity)
        }
        .confirmationDialog("Delete \(confirming?.count ?? 0) things for good?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { list in
            Button("Delete for good", role: .destructive) { working = true; Task { await m.deleteForGood(list); working = false } }
        } message: { _ in Text("This frees up to \(total.sizeText) and can't be undone. \(m.onPhone ? "Only things you removed with Silt are deleted." : "Other things in your Trash are not touched.")") }
    }
}
