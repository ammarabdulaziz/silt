import SiltCore
import SwiftUI

@main struct SiltApp: App {
    @StateObject private var mac = Model()
    @StateObject private var phone = Model(onPhone: true)
    @State private var onPhone = ProcessInfo.processInfo.environment["SILT_PHONE"] != nil
    private var m: Model { onPhone ? phone : mac }
    var body: some Scene {
        Window("Silt", id: "main") {
            Root(onPhone: $onPhone).environmentObject(m).environment(\.pickPhone) { onPhone = true }.frame(minWidth: 1080, idealWidth: 1400, minHeight: 640, idealHeight: 880)
                .onAppear {
                    // Open roomy the first time. After that macOS remembers the size the user chose.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        guard !UserDefaults.standard.bool(forKey: "sized"), let w = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil && $0.frame.width > 600 }), let s = w.screen?.visibleFrame else { return }
                        let size = NSSize(width: min(1400, s.width - 40), height: min(900, s.height - 40))
                        w.setFrame(NSRect(x: s.midX - size.width / 2, y: s.midY - size.height / 2, width: size.width, height: size.height), display: true)
                        UserDefaults.standard.set(true, forKey: "sized")
                    }
                    m.start(); onPhone ? Snapshots.phone(phone) : Snapshots.runIfAsked(mac)
                }
                // The phone is looked for only while its side is open.
                .task(id: onPhone) { if onPhone { await phone.watch() } else { mac.start() } }
        }
        .defaultSize(width: 1400, height: 880)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) { Button("Settings\u{2026}") { m.setup = true }.keyboardShortcut(",") }
            CommandGroup(replacing: .newItem) { Button(m.inv == nil ? "Scan" : "Scan again") { m.scan() }.keyboardShortcut("r").disabled(m.scanning || !m.connected) }
        }
    }
}

struct Root: View {
    @EnvironmentObject var m: Model
    @Binding var onPhone: Bool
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
                    Section(m.onPhone ? "On \(m.deviceName)" : "On this Mac") {
                        ForEach(Category.sorted(inv).filter { !m.onPhone || inv.bytes($0) > 0 }) { c in
                            HStack {
                                Label { Text(c.name(m.onPhone)) } icon: { Image(systemName: c.icon(m.onPhone)).foregroundStyle(c.color) }
                                Spacer(minLength: 6)
                                Text(inv.bytes(c).sizeText).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                            }.tag(Page.category(c))
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 262, max: 330)
            .safeAreaInset(edge: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Device", selection: $onPhone) { Text("Mac").tag(false); Text("Phone").tag(true) }.pickerStyle(.segmented).labelsHidden()
                    if m.onPhone {
                        let ready = m.links.filter { $0.state == .ready }
                        if ready.count > 1 { Menu(m.deviceName) { ForEach(ready) { l in Button("\(l.model) (\(l.serial))") { m.use(l) } } }.fixedSize().disabled(m.scanning || m.removing) }
                        if m.inv != nil, !m.connected { Label("Phone not connected", systemImage: "cable.connector.slash").font(.callout).foregroundStyle(.secondary) }
                    }
                }.padding(.horizontal, 12).padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button(m.scanning ? "Scanning\u{2026}" : m.inv != nil ? "Scan again" : m.onPhone ? "Scan phone" : "Scan Mac") { m.scan() }.disabled(m.scanning || m.removing || !m.connected)
                    Spacer()
                    Button { m.setup = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings").help("Settings")
                }.padding(12).background(.bar)
            }
        } detail: {
            HStack(spacing: 0) {
                Group { if m.onPhone, m.inv == nil, !m.scanning, m.page != .removed || m.phone == nil { ConnectPage() } else { switch m.page {
                case .overview: Overview()
                case .ask: AskPage()
                case .map: MapPage()
                case .big: BigPage()
                case .sets: SetsPage()
                case .apps, .category(.apps): AppsPage()
                case .twins: TwinsPage()
                case .category(let c): CategoryPage(category: c).id(c)
                case .removed: RemovedPage()
                } } }
                .id(m.onPhone)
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
    @MainActor static func shot(_ dir: String, _ name: String, _ w: NSWindow? = nil) async {
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard let win = w ?? NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil && $0.frame.width > 600 }) else { return }
        // The public call was withdrawn, but capturing our own window through it still needs no permission.
        typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let i = unsafeBitCast(f, to: Grab.self)(.null, 8, UInt32(win.windowNumber), 1)?.takeRetainedValue() else { return }
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }

    @MainActor static func runIfAsked(_ m: Model) {
        guard let dir = ProcessInfo.processInfo.environment["SILT_SNAP"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func shot(_ name: String, _ w: NSWindow? = nil) async { await Self.shot(dir, name, w) }
        Task {
            if m.setup { try? await Task.sleep(nanoseconds: 800_000_000); await shot("0-setup", NSApp.windows.first { $0.sheetParent != nil }); m.engineName = "claude"; m.setup = false }
            await shot("0-start"); m.scan(); await shot("1-scanning")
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

    /// The same for the phone's pages. Reads the phone and removes nothing. Set SILT_PHONE to its serial number.
    @MainActor static func phone(_ m: Model) {
        guard let dir = ProcessInfo.processInfo.environment["SILT_SNAP"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000); m.setup = false; await shot(dir, "p0-looking")
            while m.connection != .ready { try? await Task.sleep(nanoseconds: 300_000_000) }
            await shot(dir, "p0-start"); m.scan(); await shot(dir, "p1-scanning")
            while m.twins == nil { try? await Task.sleep(nanoseconds: 300_000_000) }
            for _ in 0..<200 where m.planning { try? await Task.sleep(nanoseconds: 300_000_000) }
            await shot(dir, "p2-overview")
            m.page = .big; m.focus = m.toDecide.first?.item; try? await Task.sleep(nanoseconds: 3_000_000_000); await shot(dir, "p3-big")
            m.page = .sets; m.focus = nil; try? await Task.sleep(nanoseconds: 3_000_000_000); await shot(dir, "p4-sets")
            m.openSet = m.setsToDecide.first { $0.sort == .media }; try? await Task.sleep(nanoseconds: 5_000_000_000); await shot(dir, "p5-look"); m.openSet = nil
            m.page = .apps; m.focus = m.appsToDecide.first?.item; try? await Task.sleep(nanoseconds: 2_000_000_000); await shot(dir, "p6-apps")
            m.page = .twins; m.focus = nil; try? await Task.sleep(nanoseconds: 1_000_000_000); await shot(dir, "p7-twins")
            m.page = .map; await shot(dir, "p8-map"); m.mapPath = PhoneRules.apps; await shot(dir, "p9-map-apps")
            m.page = .category(.chats); await shot(dir, "p10-chats"); m.page = .category(.appData); await shot(dir, "p11-data"); m.page = .removed; await shot(dir, "p12-removed")
            if let inv = m.inv {
                m.add(inv.items.filter { $0.path == PhoneRules.caches } + inv.items.filter { $0.category == .installers && $0.canGo }.prefix(2) + m.appsToDecide.prefix(1).map(\.item) + inv.items.filter { $0.path.hasSuffix("/data") && $0.canGo }.suffix(1))
            }
            m.reviewing = true; try? await Task.sleep(nanoseconds: 2_000_000_000); await shot(dir, "p13-review", NSApp.windows.first { $0.sheetParent != nil }); m.reviewing = false; m.basket = []
            // With SILT_PROBE set to a file made for this, take it through the app's own trash, back, and away for good.
            if let probe = ProcessInfo.processInfo.environment["SILT_PROBE"], let phone = m.phone, let i = m.inv?.item(at: probe, rail: m.rail) {
                func there() -> Bool { ((try? phone.shell("[ -e '\(probe)' ] && echo yes")) ?? "").contains("yes") }
                @MainActor func mine() -> [Removal] { m.inTrash.filter { $0.original == probe } }
                m.add([i]); await m.remove(m.basket); await shot(dir, "p15-removed"); print("gone:", !there(), "in trash:", mine().count, "failed:", m.lastFailed, "listed:", m.inv?.node(probe) != nil)
                await m.putBackOnPhone(mine()); print("back:", there(), "in trash:", mine().count, "listed:", m.inv?.node(probe) != nil)
                m.add([i]); await m.remove(m.basket); await m.deleteForGood(mine()); print("gone for good:", !there(), "in trash:", mine().count, "failed:", m.lastFailed)
            }
            if ProcessInfo.processInfo.environment["SILT_ASK"] != nil {
                m.ask("Free 20 GB without touching my photos or chats"); while m.asking { try? await Task.sleep(nanoseconds: 300_000_000) }
                await shot(dir, "p14-ask")
            }
            exit(0)
        }
    }
}
