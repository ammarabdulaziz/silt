import QuickLook
import QuickLookThumbnailing
import SiltCore
import SwiftUI

// Three pages for things only the user can judge: single large files, folders of many small ones, and apps.

// MARK: Shared pieces

/// A small picture of a file, or its icon until one is ready.
struct Thumb: View {
    let path: String
    let size: CGSize
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFill() } else { FileIcon(path: path, size: min(size.width, size.height) * 0.7) }
        }
        .frame(width: size.width, height: size.height).background(.quinary).clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: path) {
            guard image == nil else { return }
            if isOnPhone(path) { image = await Handset.picture(path); return }
            let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: size, scale: 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).nsImage
        }
        .accessibilityHidden(true)
    }
}

/// Keep or Remove, and a way back from either.
struct Choice: View {
    @EnvironmentObject var m: Model
    let id: String
    let bytes: Int64
    let item: Item?
    var body: some View {
        HStack(spacing: 6) {
            if m.decisions.settled(id, bytes: bytes) { Button("Ask me again") { m.askAgain(id) } }
            else if let item, m.covered(item.path) { Button("On the list") { m.drop([item]) }.tint(.leaving).disabled(!m.inBasket(item)).help("Take it off the list") }
            else {
                Button("Keep") { m.keep(id, bytes: bytes) }.help("Silt stops asking about this one")
                if let item { Button("Remove") { m.askAgain(id); m.add([item]) }.help("Add to the list. Nothing goes until you review it") }
            }
        }
    }
}

/// A heading that folds what is under it.
struct Fold<Content: View>: View {
    let title: String, detail: String
    let bytes: Int64?
    @State var open: Bool
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.bold())
                        Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: 600, alignment: .leading)
                    }
                    Spacer(minLength: 12)
                    if let bytes { Text(bytes.sizeText).font(.title3.weight(.semibold)).monospacedDigit() }
                }.padding(.vertical, 8).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(open ? "Hides the list" : "Shows the list")
            if open { LazyVStack(spacing: 0) { content() }.padding(.top, 4) }
        }
    }
}

/// Offers Claude's description when there are things it has not described.
struct DescribeButton: View {
    @EnvironmentObject var m: Model
    let title: String
    let missing: Bool
    let go: () async -> Void
    var body: some View {
        if m.describing { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Claude is looking at the names").foregroundStyle(.secondary) } }
        else if missing, m.kind == .claude { Button(title) { Task { await go() } } }
    }
}

@MainActor private func place(_ path: String, _ m: Model) -> String { m.inv?.short((path as NSString).deletingLastPathComponent) ?? path }

// MARK: Large files

struct BigPage: View {
    @EnvironmentObject var m: Model
    enum Order: String, CaseIterable { case size = "Largest first", oldest = "Longest untouched first" }
    @State private var order = Order.size
    @AppStorage("bigFrom") private var from = 100

    var body: some View {
        if m.inv == nil { ScrollView { Scanning().padding(28) } } else {
            let all = sorted(m.big.filter { $0.bytes >= Int64(from) * 1_000_000 })
            let alone = all.filter { $0.standing == .alone }
            let open = alone.filter { !m.decisions.settled($0.id, bytes: $0.bytes) }, kept = alone.filter { m.decisions.settled($0.id, bytes: $0.bytes) }
            let part = all.filter { $0.standing == .part }, locked = all.filter { $0.standing == .kept }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PageTitle(title: open.isEmpty ? "Large files" : "\(open.count) large file\(open.count == 1 ? "" : "s") to decide on",
                              detail: "Each one takes real space by itself. Choose Keep and Silt will not ask about it again.") { Text(sum(open).sizeText).font(.system(size: 26, weight: .bold)).monospacedDigit() }
                    HStack {
                        Picker("Show", selection: $from) { Text("100 MB or more").tag(100); Text("500 MB or more").tag(500); Text("1 GB or more").tag(1000) }.labelsHidden().fixedSize()
                        Picker("Sort", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue) } }.labelsHidden().fixedSize()
                        Spacer()
                        DescribeButton(title: "Ask Claude what these are", missing: open.contains { m.notes[$0.id] == nil }) { await m.describeFiles() }
                    }
                    if let e = m.describeError { Text(e).foregroundStyle(.secondary) }
                    if open.isEmpty { Text(kept.isEmpty ? "No file of yours is this large." : "You have decided on every file here.").font(.title3).foregroundStyle(.secondary) }
                    LazyVStack(spacing: 0) { ForEach(open) { BigRow(file: $0); Divider().padding(.leading, 98) } }
                    if !kept.isEmpty { Fold(title: "You keep these", detail: "Silt also refuses to remove a folder that holds one of them.", bytes: sum(kept), open: false) { ForEach(kept) { BigRow(file: $0); Divider().padding(.leading, 98) } } }
                    if !part.isEmpty { Fold(title: "Part of something bigger", detail: "Removing one of these alone would break what it belongs to. Look at the whole thing instead.", bytes: sum(part), open: false) { ForEach(part) { HeldRow(file: $0); Divider() } } }
                    if !locked.isEmpty { Fold(title: "Silt leaves these alone", detail: "Apps and tools you use depend on them.", bytes: sum(locked), open: false) { ForEach(locked) { HeldRow(file: $0); Divider() } } }
                }.padding(28).frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
    func sum(_ f: [BigFile]) -> Int64 { f.reduce(0) { $0 + $1.bytes } }
    func sorted(_ f: [BigFile]) -> [BigFile] { order == .size ? f : f.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) } }
}

struct BigRow: View {
    @EnvironmentObject var m: Model
    let file: BigFile
    var body: some View {
        HStack(spacing: 14) {
            Button { m.focus = file.item } label: {
                HStack(spacing: 14) {
                    Thumb(path: file.path, size: CGSize(width: 84, height: 54))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        Text(m.notes[file.id]?.what ?? file.item?.what ?? "").lineLimit(2).multilineTextAlignment(.leading)
                        Text(facts).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        if let n = extra { Text(n).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle) }
                    }.layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(file.bytes.sizeText).font(.title3.weight(.semibold)).monospacedDigit().fixedSize().layoutPriority(2)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Choice(id: file.id, bytes: file.bytes, item: file.item).frame(width: 132, alignment: .trailing)
        }
        .padding(.vertical, 10)
        .background(m.focus?.path == file.path ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contextMenu { RevealButton(path: file.path) }
    }
    var facts: String {
        [file.opened.map { "Opened \(ago($0))" } ?? file.changed.map { m.onPhone ? "Saved \(ago($0))" : "Saved \(ago($0)), not opened since" }, file.from.map { "from \($0)" }, place(file.path, m)].compactMap { $0 }.joined(separator: "  \u{00B7}  ")
    }
    var extra: String? {
        if let t = m.twins?.first(where: { $0.paths.contains(file.path) }), let other = t.paths.first(where: { $0 != file.path }) { return "The same file is also in \(place(other, m))" }
        return file.item?.note
    }
}

/// A large file that can't be decided on by itself.
struct HeldRow: View {
    @EnvironmentObject var m: Model
    let file: BigFile
    var body: some View {
        HStack(spacing: 12) {
            FileIcon(path: file.path, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Text(file.holder.map { "Belongs to \($0.title)" } ?? place(file.path, m)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.layoutPriority(1)
            Spacer(minLength: 8)
            Text(file.bytes.sizeText).monospacedDigit().fontWeight(.medium).fixedSize().layoutPriority(2)
            if let h = file.holder { Button(file.standing == .part ? "Look at all of it" : "Why") { m.focus = h }.frame(width: 118, alignment: .trailing) } else { Color.clear.frame(width: 118, height: 1) }
        }.padding(.vertical, 7)
    }
}

// MARK: Many small files

extension FileSet {
    /// "212 JPG and 51 HEIC", or a plain count.
    var makeup: String {
        let top = endings.prefix(3).filter { $0.count > 0 }.sorted { $0.count > $1.count }
        guard !top.isEmpty else { return "\(count.formatted()) files" }
        let rest = count - top.reduce(0) { $0 + $1.count }
        let parts = top.map { "\($0.count.formatted()) \($0.text.uppercased())" } + (rest > 0 ? ["\(rest.formatted()) other"] : [])
        return ListFormatter.localizedString(byJoining: parts)
    }
    var title: String {
        let name = (path as NSString).lastPathComponent
        guard loose else { return name }
        switch sort {
        case .media: return "Loose photos and videos in \(name)"
        case .audio: return "Loose audio in \(name)"
        case .documents: return "Loose documents in \(name)"
        case .archives: return "Loose zips and installers in \(name)"
        case .models, .cache: return "Loose files in \(name)"
        }
    }
}

struct SetsPage: View {
    @EnvironmentObject var m: Model
    var body: some View {
        if let s = m.openSet { SetDetail(set: s).id(s.id) }
        else if m.inv == nil { ScrollView { Scanning().padding(28) } } else {
            let free = m.sets.filter { $0.keeper == nil && $0.sort != .cache }
            let open = free.filter { !m.decisions.settled($0.id, bytes: $0.bytes) }, kept = free.filter { m.decisions.settled($0.id, bytes: $0.bytes) }
            let mine = open.filter { !$0.inProject }, code = open.filter(\.inProject)
            let caches = m.sets.filter { $0.sort == .cache }, locked = m.sets.filter { $0.keeper != nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PageTitle(title: "Many small files", detail: "No single file here is large, but together they are. Look through a folder and pick what can go, or decide on all of it at once.") {
                        Text(sum(mine).sizeText).font(.system(size: 26, weight: .bold)).monospacedDigit()
                    }
                    if mine.isEmpty { Text("Nothing left to decide in your own folders.").font(.title3).foregroundStyle(.secondary) }
                    LazyVStack(spacing: 0) { ForEach(mine) { SetRow(set: $0); Divider().padding(.leading, 98) } }
                    if !code.isEmpty { Fold(title: "Inside your projects", detail: "Your code may use these files. Silt warns you when git keeps track of them.", bytes: sum(code), open: false) { ForEach(code) { SetRow(set: $0); Divider().padding(.leading, 98) } } }
                    if !caches.isEmpty { Fold(title: "Files that programs make again", detail: "Temporary files and installed packages. One decision covers each folder.", bytes: sum(caches), open: false) { ForEach(caches) { SetRow(set: $0); Divider().padding(.leading, 98) } } }
                    if !kept.isEmpty { Fold(title: "You keep these", detail: "Silt asks again only if one grows by a fifth.", bytes: sum(kept), open: false) { ForEach(kept) { SetRow(set: $0); Divider().padding(.leading, 98) } } }
                    if !locked.isEmpty { Fold(title: "Inside apps you use", detail: "Remove these in the app itself. Choose How to see the steps.", bytes: sum(locked), open: false) { ForEach(locked) { SetRow(set: $0); Divider().padding(.leading, 98) } } }
                }.padding(28).frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
    func sum(_ s: [FileSet]) -> Int64 { s.reduce(0) { $0 + $1.bytes } }
}

struct SetRow: View {
    @EnvironmentObject var m: Model
    let set: FileSet
    var body: some View {
        HStack(spacing: 14) {
            Button { look() } label: {
                HStack(spacing: 14) {
                    Samples(set: set)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(set.sort == .cache ? set.item?.title ?? set.title : set.title).font(.headline).lineLimit(1).truncationMode(.middle)
                        Text("\(set.makeup), about \(set.average.sizeText) each").lineLimit(1)
                        Text(set.keeper.map { "Belongs to \($0.title)" } ?? m.inv?.short(set.path) ?? set.path).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        if set.otherBytes > set.bytes / 20, set.keeper == nil { Text("The folder also holds \(set.otherBytes.sizeText) of other files").font(.callout.weight(.medium)).lineLimit(1) }
                    }.layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(set.bytes.sizeText).font(.title3.weight(.semibold)).monospacedDigit().fixedSize().layoutPriority(2)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing: 6) {
                if let k = set.keeper { Button("How") { m.focus = k } }
                else if set.sort == .cache { if let i = set.item { let on = m.covered(i.path); Button(on ? "On the list" : "Remove") { on ? m.drop([i]) : m.add([i]) }.tint(on ? .leaving : nil) } }
                else {
                    if !m.decisions.settled(set.id, bytes: set.bytes), set.item.map({ !m.covered($0.path) }) ?? true { Button("Look through") { look() } }
                    if set.loose, !m.decisions.settled(set.id, bytes: set.bytes) { Button("Keep") { m.keep(set.id, bytes: set.bytes) } }
                    else { Choice(id: set.id, bytes: set.bytes, item: set.item) }
                }
            }.frame(width: 238, alignment: .trailing)
        }
        .padding(.vertical, 10)
        .contextMenu {
            RevealButton(path: set.path)
            Button("Show on the map") { m.mapPath = set.path; m.page = .map }
        }
    }
    func look() { if let k = set.keeper { m.focus = k } else if set.sort == .cache { m.focus = set.item } else { m.openSet = set } }
}

/// Four of the files, or the folder's icon.
struct Samples: View {
    let set: FileSet
    var body: some View {
        if set.sort == .media, set.samples.count == 4 {
            VStack(spacing: 2) { ForEach(0..<2, id: \.self) { r in HStack(spacing: 2) { ForEach(0..<2, id: \.self) { c in Thumb(path: set.samples[r * 2 + c], size: CGSize(width: 41, height: 26)) } } } }.frame(width: 84, height: 54)
        } else { FileIcon(path: set.sort == .media || set.samples.isEmpty ? set.path : set.samples[0], size: 42).frame(width: 84, height: 54) }
    }
}

/// Every file of a set, to pick from.
struct SetDetail: View {
    @EnvironmentObject var m: Model
    let set: FileSet
    enum Order: String, CaseIterable { case size = "Largest first", oldest = "Oldest first", newest = "Newest first", name = "Name" }
    @State private var files: [SetFile]?
    @State private var picked: Set<String> = []
    @State private var order = Order.size
    @State private var year: Int?
    @State private var ending: String?
    @State private var look: URL?

    var body: some View {
        let shown = visible
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Button { m.openSet = nil } label: { Label("Many small files", systemImage: "chevron.left") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    PageTitle(title: set.title, detail: files.map { "\($0.count.formatted()) file\($0.count == 1 ? "" : "s") in \(m.inv?.short(set.path) ?? set.path). Click the ones you do not need." } ?? "Reading the folder") {
                        Text((files?.reduce(Int64(0)) { $0 + $1.bytes } ?? set.bytes).sizeText).font(.system(size: 26, weight: .bold)).monospacedDigit()
                    }
                    if let files {
                        filters(files)
                        if set.sort == .media {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 180), spacing: 12)], spacing: 14) { ForEach(shown) { tile($0) } }
                        } else { LazyVStack(spacing: 0) { ForEach(shown) { line($0); Divider().padding(.leading, 70) } } }
                    } else { ProgressView().controlSize(.small) }
                }.padding(28).frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)
            }
            Divider()
            bar(shown)
        }
        .quickLookPreview($look)
        .task { let s = set, i = m.inv; let f = await Task.detached(priority: .userInitiated) { FileSets.list(s, in: i) }.value; files = f }
        .onChange(of: m.removed.count) { let out = PathSet(m.gone); files?.removeAll { m.onPhone ? out.covers($0.path) : FileID.of($0.path) == nil } }
    }

    static func year(_ f: SetFile) -> Int { Calendar.current.component(.year, from: f.date) }
    static func ending(_ f: SetFile) -> String { (f.name as NSString).pathExtension.uppercased() }

    var visible: [SetFile] {
        let f = (files ?? []).filter { (year == nil || Self.year($0) == year) && (ending == nil || Self.ending($0) == ending) }
        switch order {
        case .size: return f
        case .oldest: return f.sorted { $0.date < $1.date }
        case .newest: return f.sorted { $0.date > $1.date }
        case .name: return f.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func filters(_ files: [SetFile]) -> some View {
        let years = Dictionary(grouping: files, by: Self.year).map { ($0.key, $0.value.count, $0.value.reduce(Int64(0)) { $0 + $1.bytes }) }.sorted { $0.0 > $1.0 }
        let kinds = Dictionary(grouping: files, by: Self.ending).map { ($0.key, $0.value.count, $0.value.reduce(Int64(0)) { $0 + $1.bytes }) }.sorted { $0.2 > $1.2 }
        return HStack {
            Picker("Year", selection: $year) {
                Text("Every year").tag(Int?.none)
                ForEach(years, id: \.0) { y, n, b in Text("\(String(y)): \(n.formatted()) files, \(b.sizeText)").tag(Int?.some(y)) }
            }.labelsHidden().fixedSize()
            if kinds.count > 1 {
                Picker("Kind", selection: $ending) {
                    Text("Every kind").tag(String?.none)
                    ForEach(kinds.prefix(12), id: \.0) { k, n, b in Text("\(k): \(n.formatted()) files, \(b.sizeText)").tag(String?.some(k)) }
                }.labelsHidden().fixedSize()
            }
            Picker("Sort", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue) } }.labelsHidden().fixedSize()
            Spacer()
        }
    }

    func toggle(_ f: SetFile) { if picked.remove(f.id) == nil { picked.insert(f.id) } }

    func tile(_ f: SetFile) -> some View {
        let on = picked.contains(f.id), listed = m.covered(f.path)
        return VStack(alignment: .leading, spacing: 4) {
            Button { toggle(f) } label: {
                Thumb(path: f.path, size: CGSize(width: 128, height: 96)).frame(maxWidth: .infinity).opacity(listed ? 0.4 : 1)
                    .overlay(alignment: .topTrailing) { if on || listed { Image(systemName: "checkmark.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, Color.leaving).padding(6) } }
                    .overlay { if on { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.leaving, lineWidth: 3).frame(width: 128, height: 96) } }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(listed).accessibilityLabel(f.name).accessibilityAddTraits(on ? .isSelected : [])
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(f.name).lineLimit(1).truncationMode(.middle)
                    Text(listed ? "On the list" : "\(f.bytes.sizeText), \(f.date.formatted(.dateTime.month(.abbreviated).year()))").foregroundStyle(.secondary).lineLimit(1)
                }.font(.caption)
                Spacer(minLength: 0)
                Button { m.peek(f.path) { look = $0 } } label: { if m.fetching == f.path { ProgressView().controlSize(.mini) } else { Image(systemName: "eye") } }.buttonStyle(.plain).foregroundStyle(.secondary).help("Look at it").accessibilityLabel("Look at \(f.name)")
            }.padding(.horizontal, 4)
        }
        .contextMenu { RevealButton(path: f.path) }
    }

    func line(_ f: SetFile) -> some View {
        let on = picked.contains(f.id), listed = m.covered(f.path)
        return HStack(spacing: 12) {
            Button { toggle(f) } label: {
                HStack(spacing: 12) {
                    Image(systemName: on || listed ? "checkmark.circle.fill" : "circle").font(.system(size: 18)).foregroundStyle(on || listed ? AnyShapeStyle(Color.leaving) : AnyShapeStyle(.tertiary)).frame(width: 22)
                    FileIcon(path: f.path, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.name).lineLimit(1).truncationMode(.middle)
                        Text(listed ? "On the list" : sub(f)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }.layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(day(f.date)).font(.callout).foregroundStyle(.secondary)
                    Text(f.bytes.sizeText).monospacedDigit().fontWeight(.medium).frame(width: 76, alignment: .trailing)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(listed).accessibilityAddTraits(on ? .isSelected : [])
            Button { m.peek(f.path) { look = $0 } } label: { if m.fetching == f.path { ProgressView().controlSize(.mini) } else { Image(systemName: "eye") } }.buttonStyle(.plain).foregroundStyle(.secondary).help("Look at it").accessibilityLabel("Look at \(f.name)")
        }.padding(.vertical, 6)
        .contextMenu { RevealButton(path: f.path) }
    }
    func sub(_ f: SetFile) -> String { let p = String((f.path as NSString).deletingLastPathComponent.dropFirst(set.path.count + 1)); return p.isEmpty ? Self.ending(f) : p }

    func bar(_ shown: [SetFile]) -> some View {
        let free = shown.filter { !m.covered($0.path) }, chosen = (files ?? []).filter { picked.contains($0.id) }, all = !free.isEmpty && free.allSatisfy { picked.contains($0.id) }
        return HStack(spacing: 10) {
            Button(all ? "Pick none" : "Pick all \(free.count.formatted()) shown") { if all { picked = [] } else { picked.formUnion(free.map(\.id)) } }.disabled(free.isEmpty)
            Spacer()
            Text(chosen.isEmpty ? "Nothing picked yet" : "\(chosen.count.formatted()) picked, \(chosen.reduce(Int64(0)) { $0 + $1.bytes }.sizeText)").foregroundStyle(.secondary).monospacedDigit()
            Button("Add to list") { let c = chosen; picked = []; Task { await m.add(c, from: set) } }.buttonStyle(.borderedProminent).tint(.leaving).disabled(chosen.isEmpty)
        }.padding(.horizontal, 28).padding(.vertical, 12)
    }
}

// MARK: Apps

struct AppsPage: View {
    @EnvironmentObject var m: Model
    static let groups: [(AppUse.Group, String, String)] = [
        (.never, "Not opened", "There is no record of you opening these."),
        (.tried, "Opened once or twice, then left", "Apps you may have installed to try."),
        (.quiet, "Not opened for a month or more", "You used these before."),
        (.unclear, "Hard to tell", "The record and the app's own files do not agree. Updates clear the record."),
        (.background, "Working in the background", "You may not open these yourself, but they run or start something."),
        (.used, "In use", "Opened in the last month."),
    ]
    var body: some View {
        if m.inv == nil { ScrollView { Scanning().padding(28) } } else {
            let theirs = m.apps.filter { $0.phone?.own == false }, real = m.apps.filter { !$0.shortcut && $0.phone?.own != false }, open = real.filter { !m.decisions.settled($0.id, bytes: 0) }, kept = real.filter { m.decisions.settled($0.id, bytes: 0) }
            let links = m.apps.filter(\.shortcut), unused = m.appsToDecide
            let start = m.apps.compactMap(\.since).min()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PageTitle(title: unused.isEmpty ? "Apps" : "\(unused.count) apps you may not need", detail: (start.map { "\(m.here.capitalized(first: true))'s record of what you open starts on \(day($0)). " } ?? "") + (m.onPhone ? "Sizes include what each app saved." : "Silt also looks at when each app last saved something.")) {
                        Text(total(unused).sizeText).font(.system(size: 26, weight: .bold)).monospacedDigit()
                    }
                    ForEach(m.leftBehind) { u in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) { Text("\(u.item.title) is gone").font(.headline); Text("It left \(u.dataBytes.sizeText) of its own data behind.").foregroundStyle(.secondary) }
                            Spacer()
                            Button("Add its data to the list") { m.add(u.data); m.leftBehind.removeAll { $0.id == u.id } }
                            Button("Leave it") { m.leftBehind.removeAll { $0.id == u.id } }
                        }.padding(14).background(.quinary, in: RoundedRectangle(cornerRadius: 10))
                    }
                    DescribeButton(title: "Ask Claude what these are for", missing: open.contains { $0.group != .used && m.notes[$0.id] == nil }) { await m.describeApps() }
                    if let e = m.describeError { Text(e).foregroundStyle(.secondary) }
                    ForEach(Self.groups, id: \.0) { g, title, detail in
                        let list = open.filter { $0.group == g }
                        if !list.isEmpty { Fold(title: title, detail: detail, bytes: total(list), open: g == .never || g == .tried || g == .quiet) { ForEach(list) { AppRow(use: $0); Divider().padding(.leading, 52) } } }
                    }
                    if !links.isEmpty { Fold(title: "Website shortcuts", detail: "Small apps Chrome made to open one website. Removing one does not touch the website or your account.", bytes: total(links), open: false) { ForEach(links) { AppRow(use: $0); Divider().padding(.leading, 52) } } }
                    if !theirs.isEmpty { Fold(title: "Came with the phone", detail: "Parts of Android and Samsung's software. Silt does not remove these.", bytes: total(theirs), open: false) { ForEach(theirs) { AppRow(use: $0); Divider().padding(.leading, 52) } } }
                    if !kept.isEmpty { Fold(title: "You keep these", detail: "Silt does not ask about them again.", bytes: total(kept), open: false) { ForEach(kept) { AppRow(use: $0); Divider().padding(.leading, 52) } } }
                }.padding(28).frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.checkHanded() }
        }
    }
    func total(_ a: [AppUse]) -> Int64 { a.reduce(0) { $0 + $1.item.bytes + $1.dataBytes } }
}

struct AppRow: View {
    @EnvironmentObject var m: Model
    let use: AppUse
    var body: some View {
        HStack(spacing: 14) {
            Button { m.focus = m.inv?.items.first { $0.path == use.id } ?? use.item } label: {
                HStack(spacing: 14) {
                    FileIcon(path: use.id, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(use.item.title).font(.headline).lineLimit(1)
                        if let n = m.notes[use.id] { Text(n.what).lineLimit(2).multilineTextAlignment(.leading) }
                        Text(evidence(use)).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                        if m.handed.contains(use.id) { Text("In Finder, press Command-Delete and enter your password. Then come back here.").font(.callout.weight(.medium)) }
                    }.layoutPriority(1)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(use.item.bytes.sizeText).font(.title3.weight(.semibold)).monospacedDigit()
                        if let a = use.phone, a.data >= 1_000_000 { Text("\(a.data.sizeText) of it is data").font(.callout).foregroundStyle(.secondary).monospacedDigit() }
                        if use.dataBytes > 0 { Text("and \(use.dataBytes.sizeText) of data").font(.callout).foregroundStyle(.secondary).monospacedDigit() }
                    }.fixedSize().layoutPriority(2)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            controls.frame(width: 196, alignment: .trailing)
        }
        .padding(.vertical, 10)
        .contextMenu { RevealButton(path: use.id); if use.phone == nil { Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: use.id)) } } }
    }

    @ViewBuilder var controls: some View {
        if m.decisions.settled(use.id, bytes: 0) { Button("Ask me again") { m.askAgain(use.id) } }
        else if use.item.verdict == .keep { Button("Why Silt keeps it") { m.focus = use.item } }
        else if use.phone != nil, let d = m.basket.first(where: { $0.path == use.id + "/data" }) { Button("Data on the list") { m.drop([d]) }.tint(.leaving).help("Take it off the list") }
        else if m.covered(use.id) { Button("On the list") { m.drop([use.item] + use.data) }.tint(.leaving).help("Take it off the list") }
        else {
            HStack(spacing: 6) {
                Button("Keep") { m.keep(use.id, bytes: 0) }
                if use.phone != nil {
                    Menu("Remove") {
                        Button("Uninstall it, \(use.item.bytes.sizeText)") { m.add([use.item]) }
                        if let d = m.inv?.items.first(where: { $0.path == use.id + "/data" }) { Button("Only clear its data, \(d.bytes.sizeText)") { m.add([d]) } }
                    }.fixedSize()
                } else if use.password { Button("Remove in Finder") { m.handToFinder(use) }.help("macOS asks for your password to remove this app, and only Finder can do that") }
                else if use.data.isEmpty { Button("Remove") { m.add([use.item]) } }
                else {
                    Menu("Remove") {
                        Button("App and its data, \((use.item.bytes + use.dataBytes).sizeText)") { m.add([use.item] + use.data) }
                        Button("Only the app, \(use.item.bytes.sizeText)") { m.add([use.item]) }
                    }.fixedSize()
                }
            }
        }
    }
}
