import QuickLook
import SiltCore
import SwiftUI

/// The right-hand column: what the selected thing is, and everything that will go.
struct SidePanel: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 0) {
            if let f = m.focus { About(item: f) } else {
                VStack(spacing: 8) {
                    Chip(symbol: "cursorarrow.click", wash: .silver, size: 52).padding(.bottom, 6)
                    Text("Click anything to see what it is and what happens if you remove it.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            BasketView()
        }
    }
}

struct About: View {
    @EnvironmentObject var m: Model
    let item: Item
    @State private var look: URL?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Preview(path: item.path, isFolder: item.isFolder)
                    Text(item.title).font(.ui(17, .bold)).lineLimit(3).textSelection(.enabled)
                    Text(item.bytes.sizeText).font(.ui(20, .semibold)).monospacedDigit()
                    Text(m.inv?.short(item.path) ?? item.path).font(.ui(13)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(4)
                }
                Label(item.verdict.label, systemImage: item.verdict.icon).font(.ui(13, .semibold)).foregroundStyle(Theme.soft).padding(.horizontal, 11).padding(.vertical, 5).background(Theme.press, in: RoundedRectangle(cornerRadius: 10))
                fact("What it is", item.what)
                if !item.effect.isEmpty { fact(item.verdict == .keep ? "If it were gone" : "If you remove it", item.effect) }
                if let h = item.how { fact("What you can do", h) }
                if let n = item.note { fact("Good to know", n) }
                if let o = item.opened { fact("Last opened", ago(o).capitalized(first: true)) } else if let c = item.changed { fact("Last changed", ago(c).capitalized(first: true)) }
                if item.fromAI { Text("Explained by \(m.engineLabel). It can be wrong.").font(.ui(13)).foregroundStyle(.secondary) }
                actions
                if let n = m.inv?.node(item.path), n.isDir, !n.children.isEmpty { inside(n) }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }.quickLookPreview($look)
    }

    func fact(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.ui(13, .semibold)); Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
    }

    @ViewBuilder var actions: some View {
        let on = m.inBasket(item)
        VStack(spacing: 8) {
            if !item.whole { Button { m.openSet = m.sets.first { $0.path == item.path }; m.page = .sets } label: { Text("Look through it").frame(maxWidth: .infinity) }.controlSize(.large).buttonStyle(.main) }
            if item.canGo {
                Button { m.toggle(item) } label: { Text(on ? "Take off the list" : m.covered(item.path) ? "On the list with its folder" : "Add to list").frame(maxWidth: .infinity) }
                    .controlSize(.large).buttonStyle(on ? .soft : .main).disabled(!on && m.covered(item.path))
            }
            HStack {
                RevealButton(path: item.path, wide: true)
                if !item.isFolder { Button { m.peek(item.path) { look = $0 } } label: { Text(m.fetching == item.path ? "Copying\u{2026}" : "Quick Look").frame(maxWidth: .infinity) }.disabled(m.fetching != nil || (m.onPhone && (item.bytes > Model.lookLimit || !m.connected))).help(m.onPhone && item.bytes > Model.lookLimit ? "Too large to copy just for a look. Open it on the phone." : "") }
                else if item.path == PhoneRules.caches { EmptyView() }
                else { Button { m.mapPath = item.path; m.page = .map } label: { Text("Open on map").frame(maxWidth: .infinity) } }
            }
            if m.kind != .off { Button { m.ask("Tell me about \(m.inv?.short(item.path) ?? item.path). What is it, do I still need it, and what happens if I remove it?") } label: { Text("Ask \(m.engineLabel) about this").frame(maxWidth: .infinity) }.disabled(m.asking) }
        }
    }

    func inside(_ n: Node) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Largest things inside").font(.ui(13, .semibold))
            ForEach(n.children.prefix(8), id: \.name) { c in
                Button { m.focus(path: item.path + "/" + c.name) } label: {
                    HStack { Text(c.name).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); Text(c.size.sizeText).monospacedDigit() }.foregroundStyle(.secondary).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if n.children.count > 8 || n.smallCount > 0 { Text("and \((n.children.count - min(8, n.children.count) + n.smallCount).formatted()) more").foregroundStyle(.tertiary) }
        }.font(.ui(13))
    }
}

extension String { func capitalized(first: Bool) -> String { prefix(1).uppercased() + dropFirst() } }

struct BasketView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("To remove").font(.ui(15, .semibold))
                Spacer()
                if !m.basket.isEmpty { Button("Clear") { m.basket = [] }.buttonStyle(.plain).foregroundStyle(.secondary).font(.ui(13)) }
            }
            if let r = m.refusal { Text(r).font(.ui(13)).foregroundStyle(.secondary).lineLimit(5) }
            if m.basket.isEmpty {
                Text("Nothing yet. Things you add wait here, and nothing goes until you review them.").font(.ui(13)).foregroundStyle(.secondary).lineLimit(5)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Lump.of(m.basket)) { l in let i = l.items[0]
                            HStack(spacing: 8) {
                                Swatch(category: i.category)
                                Button { if l.items.count == 1 { m.focus = i } else { m.openSet = m.sets.first { $0.path == i.batch }; m.page = .sets } } label: { HStack { Text(l.title).lineLimit(1).truncationMode(.middle); Spacer(minLength: 6); Text(l.bytes.sizeText).monospacedDigit().foregroundStyle(.secondary) }.contentShape(Rectangle()) }.buttonStyle(.plain)
                                Button { m.drop(l.items) } label: { Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Take \(l.title) off the list")
                            }.font(.ui(13)).padding(.vertical, 4)
                        }
                    }
                }.frame(maxHeight: min(CGFloat(Lump.of(m.basket).count) * 27, 190))
                Button { m.reviewing = true } label: { Text("Review \(m.basket.count.formatted()) thing\(m.basket.count == 1 ? "" : "s"), \(m.basketBytes.sizeText)").monospacedDigit().frame(maxWidth: .infinity) }
                    .buttonStyle(.leave).controlSize(.large)
            }
        }.padding(18)
    }
}

/// The last stop. Shows every path, checks each one again, and warns about work that exists nowhere else.
struct Review: View {
    @EnvironmentObject var m: Model
    struct Check { var stops: [String: Refusal] = [:]; var owners: [String: String] = [:]; var warnings: [String: String] = [:]; var freed: Int64? }
    @State private var check: Check?
    @State private var working = false
    @State private var agreed = false
    /// Apps the user has confirmed one by one.
    @State private var sure: Set<String> = []
    @State private var unfolded: Set<String> = []

    var body: some View {
        let stops = check?.stops ?? [:]
        let ready = m.basket.filter { stops[$0.path] == nil }, finder = m.basket.filter { stops[$0.path] == .password }, blocked = m.basket.filter { stops[$0.path] != nil && stops[$0.path] != .password }
        let warned = ready.filter { check?.warnings[$0.path] != nil }
        let final = m.onPhone ? ready.filter { PhoneRules.final($0.path) } : []
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(m.onPhone ? "Remove \(ready.count.formatted()) thing\(ready.count == 1 ? "" : "s") from \(m.deviceName)?" : "Move \(ready.count) thing\(ready.count == 1 ? "" : "s") to the Trash?").font(.ui(20, .bold))
                Text(summary(ready)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(20)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !warned.isEmpty { section(warned.count == 1 ? "Look at this first" : "Look at these first", warned) }
                    if !final.isEmpty { section("No way back from these", final) }
                    if !finder.isEmpty { section("Remove these in Finder", finder) }
                    if !blocked.isEmpty { section("These stay for now", blocked, quit: true) }
                    ForEach(Category.allCases) { c in
                        let list = ready.filter { i in i.category == c && check?.warnings[i.path] == nil && !final.contains { $0.path == i.path } }
                        if !list.isEmpty { section(c.name(m.onPhone), list) }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 20)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack {
                if check == nil { ProgressView().controlSize(.small); Text("Checking each one").foregroundStyle(.secondary) }
                else if !warned.isEmpty { Toggle(warned.count == 1 ? "I have looked at the first one" : "I have looked at the first \(warned.count)", isOn: $agreed) }
                else if !m.connected { Text("Connect the phone to go on.").foregroundStyle(.secondary) }
                else if final.contains(where: { !sure.contains($0.path) }) { Text("Confirm each app above first.").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { m.reviewing = false }.disabled(m.onPhone && working).keyboardShortcut(.cancelAction)
                Button { working = true; Task { await m.remove(m.basket.filter { check?.stops[$0.path] == nil }); working = false } } label: { Text(m.onPhone ? working ? "Removing\u{2026}" : "Remove" : working ? "Moving\u{2026}" : "Move to Trash") }
                    .buttonStyle(.leave).disabled(check == nil || ready.isEmpty || working || (!warned.isEmpty && !agreed) || !m.connected || m.removing || final.contains { !sure.contains($0.path) })
            }.padding(16)
        }
        .frame(width: 720, height: 640).sheetLook()
        .task(id: m.basket.map(\.path)) { await recheck() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in Task { await recheck() } }
    }

    func summary(_ ready: [Item]) -> String {
        let bytes = ready.reduce(Int64(0)) { $0 + $1.bytes }
        if m.onPhone {
            let moved = ready.filter { PhoneRules.act($0.path) == .move }, caches = ready.first { $0.path == PhoneRules.caches }, final = ready.filter { PhoneRules.final($0.path) }
            var s: [String] = []
            if !moved.isEmpty { s.append("\(moved.reduce(Int64(0)) { $0 + $1.bytes }.sizeText) of files moves to Silt's trash on the phone. You can put it back, and the space is free once you delete it for good.") }
            if let caches { s.append("About \(caches.bytes.sizeText) of temporary files is cleared straight away.") }
            if !final.isEmpty { s.append("\(final.count) app change\(final.count == 1 ? "" : "s") can't be undone.") }
            return s.joined(separator: " ")
        }
        var s = "\(bytes.sizeText) goes to the Trash. You can put everything back until you delete it for good."
        if let f = check?.freed, Double(f) < Double(bytes) * 0.9 { s += " Some of these files share storage with others, so expect at least \(f.sizeText) of free space in the end." }
        return s
    }

    @ViewBuilder func section(_ title: String, _ items: [Item], quit: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(title).font(.ui(15, .semibold)); Spacer(); Text(items.reduce(Int64(0)) { $0 + $1.bytes }.sizeText).foregroundStyle(.secondary).monospacedDigit() }
            if quit {
                let apps = Dictionary(items.compactMap { i in check?.owners[i.path].flatMap { id in if case .open(let n) = check?.stops[i.path] { return (id, n) }; return nil } }, uniquingKeysWith: { a, _ in a })
                ForEach(apps.sorted { $0.value < $1.value }, id: \.key) { id, name in
                    HStack { Text("\(name) is open and using some of these."); Spacer(); Button("Quit \(name)") { m.quit(id) } }.padding(10).background(Theme.press, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            ForEach(Lump.of(items)) { l in let i = l.items[0], many = l.items.count > 1
                HStack(alignment: .top, spacing: 10) {
                    FileIcon(path: i.path, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l.title)
                        Text(m.inv?.short(many ? i.batch! : i.path) ?? i.path).font(.ui(13)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if let r = check?.stops[i.path] { if case .open = r {} else { Text(r.description).font(.ui(13)) } }
                        else if let w = check?.warnings[i.path] { Text(w).font(.ui(13, .semibold)).foregroundStyle(Color.leaving) }
                        else { Text(many ? "You lose them unless you have other copies." : i.effect).font(.ui(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        if many {
                            Button(unfolded.contains(l.id) ? "Hide the names" : "Show every name") { if unfolded.remove(l.id) == nil { unfolded.insert(l.id) } }.buttonStyle(.link).font(.ui(13))
                            if unfolded.contains(l.id) { Text(l.items.map { String($0.path.dropFirst(i.batch!.count + 1)) }.joined(separator: "\n")).font(.ui(13)).foregroundStyle(.secondary).textSelection(.enabled) }
                        }
                        if m.onPhone, PhoneRules.final(i.path), check?.stops[i.path] == nil {
                            Toggle(PhoneRules.act(i.path) == .uninstall(i.owners.first ?? "") ? "Uninstall \(i.title) and lose what it saved" : "Clear \(i.title) for good", isOn: Binding(get: { sure.contains(i.path) }, set: { if $0 { sure.insert(i.path) } else { sure.remove(i.path) } })).font(.ui(13, .semibold)).padding(.top, 2)
                        }
                        if check?.stops[i.path] == .password { Button("Show in Finder") { reveal(i.path) } }
                    }
                    Spacer(minLength: 8)
                    Text(l.bytes.sizeText).monospacedDigit()
                    Button { m.drop(l.items) } label: { Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary) }.buttonStyle(.plain).padding(.top, 3).accessibilityLabel("Take \(l.title) off the list")
                }
            }
        }.padding(10).box()
    }

    func recheck() async {
        if m.onPhone {
            // Files are compared with the phone at the moment they move. This catches what the rules refuse.
            var c = Check(); let rail = m.rail
            for i in m.basket { do { try rail.check(i.path) } catch { c.stops[i.path] = error as? Refusal ?? .phone } }
            check = c; sure.formIntersection(m.basket.map(\.path)); return
        }
        let items = m.basket, kept = m.inv?.items.filter { $0.verdict == .keep }.map(\.path) ?? [], chosen = m.decisions.paths
        let projects = PathSet(m.inv?.items.filter(\.isProject).map(\.path) ?? [])
        let warnings = check?.warnings ?? [:]
        let found = await Task.detached(priority: .userInitiated) { () -> Check in
            var c = Check(); var rail = Guardrail(kept: kept); rail.chosen = chosen
            var tracked: [String: Bool] = [:]
            for i in items {
                do { try rail.check(i.path, owners: i.owners); if FileID.of(i.path) != i.fileID { c.stops[i.path] = .changed } }
                catch let r as Refusal { c.stops[i.path] = r; c.owners[i.path] = rail.openOwner(i.owners)?.id } catch {}
                if let w = warnings[i.path] { c.warnings[i.path] = w }
                else if i.isProject { c.warnings[i.path] = Git.warning(i.path) }
                else if projects.covers(i.path) {
                    let key = i.batch ?? i.path, known = tracked[key] ?? Git.tracked(key)
                    tracked[key] = known
                    if known { c.warnings[i.path] = i.verdict == .safe ? "Files in here were saved to git, so someone may have edited them by hand." : "Git keeps track of files here, so the project probably uses them." }
                }
            }
            return c
        }.value
        guard !Task.isCancelled else { return }
        check = found
        let paths = items.filter { found.stops[$0.path] == nil }.map(\.path)
        let freed = await Task.detached(priority: .utility) { Duplicates.freed(by: paths) }.value
        if !Task.isCancelled { check?.freed = freed }
    }
}

struct Setup: View {
    @EnvironmentObject var m: Model
    @State private var choice: EngineKind = ClaudeEngine() != nil ? .claude : OnDeviceEngine() != nil ? .onDevice : .off
    let first: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(first ? "How should Silt think?" : "Settings").font(.ui(24, .bold))
                Text("The AI explains folders, writes a plan and answers questions. It never removes anything.").foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                option(.claude, "Claude", ClaudeEngine() == nil ? "Install Claude Code and sign in to use this." : "Best answers. Uses the Claude account already signed in on this Mac and counts toward its usage. Claude receives the names, folder paths, sizes and dates of your files. It never receives what is in them. The same goes for a phone you connect, including its app names and files from chats.", ClaudeEngine() != nil)
                option(.onDevice, "Apple's on-device model", OnDeviceEngine() == nil ? "Turn on Apple Intelligence in System Settings to use this." : "Nothing leaves this Mac. Answers are slower and less accurate, and it does not write a plan.", OnDeviceEngine() != nil)
                option(.off, "No AI", "Silt still sorts your disk, finds duplicates and suggests things using its own rules.", true)
            }.box()
            if !Disk.hasFullAccess() { AccessNote() }
            HStack {
                Spacer()
                if !first { Button("Cancel") { m.setup = false }.keyboardShortcut(.cancelAction) }
                Button(first ? "Continue" : "Save") {
                    let changed = m.engineName != choice.rawValue
                    m.engineName = choice.rawValue; m.setup = false
                    if m.inv != nil, changed { m.plan = nil; if choice == .claude { Task { await m.makePlan() } } }
                }.buttonStyle(.main).keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width: 600).sheetLook().interactiveDismissDisabled(first).onAppear { if !first { choice = m.kind } }
    }
    func option(_ k: EngineKind, _ t: String, _ d: String, _ enabled: Bool) -> some View {
        Button { choice = k } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: choice == k ? "largecircle.fill.circle" : "circle").foregroundStyle(choice == k ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 2) { Text(t).font(.ui(15, .semibold)); Text(d).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 0)
            }.padding(14).background(choice == k ? Theme.press : .clear, in: RoundedRectangle(cornerRadius: 15)).contentShape(Rectangle())
        }.buttonStyle(.plain).contentShape(.focusEffect, RoundedRectangle(cornerRadius: 15)).disabled(!enabled).opacity(enabled ? 1 : 0.5).accessibilityAddTraits(choice == k ? .isSelected : [])
    }
}
