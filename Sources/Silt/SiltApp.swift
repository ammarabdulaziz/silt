import SiltCore
import SwiftUI

@main struct SiltApp: App {
    @StateObject private var m = Model()
    var body: some Scene {
        Window("Silt", id: "main") {
            Root().environmentObject(m).frame(minWidth: 1080, idealWidth: 1400, minHeight: 640, idealHeight: 880)
                .onAppear {
                    // Open roomy the first time. After that macOS remembers the size the user chose.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        guard !UserDefaults.standard.bool(forKey: "sized"), let w = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil && $0.frame.width > 600 }), let s = w.screen?.visibleFrame else { return }
                        let size = NSSize(width: min(1400, s.width - 40), height: min(900, s.height - 40))
                        w.setFrame(NSRect(x: s.midX - size.width / 2, y: s.midY - size.height / 2, width: size.width, height: size.height), display: true)
                        UserDefaults.standard.set(true, forKey: "sized")
                    }
                    m.start(); Snapshots.runIfAsked(m)
                }
        }
        .defaultSize(width: 1400, height: 880)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) { Button("Settings\u{2026}") { m.setup = true }.keyboardShortcut(",") }
            CommandGroup(replacing: .newItem) { Button("Scan again") { m.scan() }.keyboardShortcut("r").disabled(m.scanning) }
        }
    }
}

struct Root: View {
    @EnvironmentObject var m: Model
    @State private var side = true
    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { m.page }, set: { if let p = $0, p != m.page { m.page = p; m.focus = nil; m.openSet = nil } })) {
                Label("Overview", systemImage: "internaldrive").tag(Page.overview)
                Label("Ask", systemImage: "sparkle.magnifyingglass").tag(Page.ask)
                Label("Map", systemImage: "square.split.2x2").tag(Page.map)
                row("Removed", "trash", m.removed.isEmpty ? nil : m.removed.reduce(0) { $0 + $1.bytes }).tag(Page.removed)
                Section("Decide") {
                    row("Large files", "doc", m.toDecide.reduce(0) { $0 + $1.bytes }).tag(Page.big)
                    row("Many small files", "square.stack.3d.up", m.setsToDecide.filter { !$0.inProject }.reduce(0) { $0 + $1.bytes }).tag(Page.sets)
                    row("Unused apps", "square.grid.2x2", m.appsToDecide.reduce(0) { $0 + $1.item.bytes + $1.dataBytes }).tag(Page.apps)
                    row("Duplicates", "doc.on.doc", m.twins.map { $0.reduce(0) { $0 + $1.extra } }).tag(Page.twins)
                }
                if let inv = m.inv {
                    Section("On this Mac") {
                        ForEach(Category.sorted(inv)) { c in
                            HStack {
                                Label { Text(c.rawValue) } icon: { Image(systemName: c.icon).foregroundStyle(c.color) }
                                Spacer(minLength: 6)
                                Text(inv.bytes(c).sizeText).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                            }.tag(Page.category(c))
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 262, max: 330)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button(m.scanning ? "Scanning\u{2026}" : "Scan again") { m.scan() }.disabled(m.scanning)
                    Spacer()
                    Button { m.setup = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings").help("Settings")
                }.padding(12).background(.bar)
            }
        } detail: {
            HStack(spacing: 0) {
                Group { switch m.page {
                case .overview: Overview()
                case .ask: AskPage()
                case .map: MapPage()
                case .big: BigPage()
                case .sets: SetsPage()
                case .apps, .category(.apps): AppsPage()
                case .twins: TwinsPage()
                case .category(let c): CategoryPage(category: c).id(c)
                case .removed: RemovedPage()
                } }
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if side { Divider(); SidePanel().frame(width: 310) }
            }
            .toolbar { ToolbarItem { Button { side.toggle() } label: { Image(systemName: "sidebar.right") }.help("Show or hide details").accessibilityLabel("Show or hide details") } }
        }
        .sheet(isPresented: $m.reviewing) { Review() }
        .sheet(isPresented: $m.setup) { Setup(first: m.engineName.isEmpty) }
    }
    func row(_ t: String, _ icon: String, _ b: Int64?) -> some View {
        HStack { Label(t, systemImage: icon); Spacer(minLength: 6); if let b, b > 0 { Text(b.sizeText).font(.callout).foregroundStyle(.secondary).monospacedDigit() } }
    }
}

/// Draws each page to a PNG for checking the design. Runs only when SILT_SNAP names a folder. Never removes anything.
enum Snapshots {
    @MainActor static func runIfAsked(_ m: Model) {
        guard let dir = ProcessInfo.processInfo.environment["SILT_SNAP"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func shot(_ name: String, _ w: NSWindow? = nil) async {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let win = w ?? NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil && $0.frame.width > 600 }) else { return }
            // The public call was withdrawn, but capturing our own window through it still needs no permission.
            typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let i = unsafeBitCast(f, to: Grab.self)(.null, 8, UInt32(win.windowNumber), 1)?.takeRetainedValue() else { return }
            try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
        }
        Task {
            if m.setup { try? await Task.sleep(nanoseconds: 800_000_000); await shot("0-setup", NSApp.windows.first { $0.sheetParent != nil }); m.engineName = "claude"; m.setup = false; m.scan() }
            await shot("1-scanning")
            while m.inv == nil || m.twins == nil { try? await Task.sleep(nanoseconds: 300_000_000) }
            await shot("2-rules")
            m.page = .big; m.focus = m.toDecide.first?.item; try? await Task.sleep(nanoseconds: 1_500_000_000); await shot("a-big")
            m.page = .sets; try? await Task.sleep(nanoseconds: 1_500_000_000); await shot("b-sets")
            m.openSet = m.setsToDecide.first { $0.sort == .media && !$0.loose }; try? await Task.sleep(nanoseconds: 4_000_000_000); await shot("c-look")
            m.openSet = m.setsToDecide.first { $0.sort == .documents }; try? await Task.sleep(nanoseconds: 1_500_000_000); await shot("d-documents")
            if let s = m.setsToDecide.first(where: { $0.sort == .media && !$0.loose }) { await m.add(Array(FileSets.list(s).prefix(12)), from: s) }
            m.openSet = nil; m.page = .apps
            if ProcessInfo.processInfo.environment["SILT_ASK"] != nil { await m.describeApps(); print("described", m.notes.count, m.describeError ?? "") }
            await shot("e-apps")
            m.reviewing = true; try? await Task.sleep(nanoseconds: 4_000_000_000); await shot("f-review", NSApp.windows.first { $0.sheetParent != nil }); m.reviewing = false
            m.basket = []; m.focus = nil; m.page = .overview; await shot("g-overview"); m.page = .removed; await shot("h-removed"); m.page = .category(.dev); await shot("i-dev")
            if ProcessInfo.processInfo.environment["SILT_QUICK"] != nil { exit(0) }
            m.page = .map; if let i = m.inv?.items.first(where: { $0.isProject }) { m.focus = i }
            await shot("3-map")
            m.page = .category(.projects); await shot("4-projects")
            m.page = .category(.dev); await shot("5-dev")
            m.page = .twins; if let g = m.twins?.first, let inv = m.inv { m.add(Advice.extras(g, in: inv)) }; await shot("6-twins")
            m.page = .category(.models); if let i = m.inv?.items.first(where: { $0.category == .models && $0.verdict == .keep }) { m.focus = i }; await shot("7-models")
            for _ in 0..<200 where m.planning || (m.plan == nil && m.planError == nil && m.kind == .claude) { try? await Task.sleep(nanoseconds: 300_000_000) }
            m.page = .overview; if let s = m.shown.first { m.add(s.items) }; m.focus = m.shown.first?.items.first; await shot("8-overview")
            m.ask("Free 30 GB without touching my projects or chats")
            while m.asking { try? await Task.sleep(nanoseconds: 300_000_000) }
            await shot("9-ask")
            if let p = m.inv?.items.first(where: { $0.isProject && $0.bytes < 1_500_000_000 }) { m.add([p]) }
            m.reviewing = true; try? await Task.sleep(nanoseconds: 9_000_000_000)
            await shot("10-review", NSApp.windows.first { $0.sheetParent != nil })
            m.reviewing = false
            // With SILT_PROBE set to a throwaway file, take it through the real Trash and back.
            if let probe = ProcessInfo.processInfo.environment["SILT_PROBE"], let i = m.inv?.item(at: probe, rail: m.rail) {
                m.basket = []; m.add([i]); await m.remove(m.basket); await shot("11-removed")
                print("gone:", !FileManager.default.fileExists(atPath: probe), "failed:", m.lastFailed)
                m.putBack(m.removed.filter { $0.original == probe }); print("back:", FileManager.default.fileExists(atPath: probe), "left in ledger:", m.removed.count)
            }
            exit(0)
        }
    }
}
