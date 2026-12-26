import QuickLookThumbnailing
import SiltCore
import SwiftUI

extension Color {
    init(_ hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { a in NSColor(Color(a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)) })
    }
    /// One colour with one meaning: this is on its way out. Nothing else in the app uses it.
    static let leaving = Color(light: 0xC93F1E, dark: 0xF0623F)
}

extension Category {
    var color: Color {
        switch self {
        case .projects: return Color(0x3F6FC2)
        case .video: return Color(0x7E57A8)
        case .photos: return Color(0xA85B8C)
        case .audio: return Color(0x5F8238)
        case .documents: return Color(0x8A7A4B)
        case .installers: return Color(0xAD7A1F)
        case .chats: return Color(0x24877A)
        case .browsers: return Color(0x2A7FA3)
        case .models: return Color(0x5C5FB5)
        case .dev: return Color(0x4F6F7D)
        case .apps: return Color(0x6B7A8C)
        case .appData: return Color(0x7D6C60)
        case .backups: return Color(0x8E6238)
        case .system: return Color(0x707070)
        }
    }
    var icon: String {
        switch self {
        case .projects: return "chevron.left.forwardslash.chevron.right"
        case .video: return "film"
        case .photos: return "photo"
        case .audio: return "music.note"
        case .documents: return "doc.text"
        case .installers: return "shippingbox"
        case .chats: return "bubble.left.and.bubble.right"
        case .browsers: return "globe"
        case .models: return "brain"
        case .dev: return "terminal"
        case .apps: return "square.grid.2x2"
        case .appData: return "gearshape"
        case .backups: return "clock.arrow.circlepath"
        case .system: return "apple.logo"
        }
    }
    func icon(_ onPhone: Bool) -> String { self == .system && onPhone ? "smartphone" : icon }
}

extension Category {
    /// Largest first, with macOS last because there is nothing to do there.
    static func sorted(_ inv: Inventory) -> [Category] { allCases.sorted { a, b in a == .system ? false : b == .system ? true : inv.bytes(a) > inv.bytes(b) } }
}

extension Verdict {
    var label: String {
        switch self { case .safe: return "Rebuilds itself"; case .yours: return "Your decision"; case .keep: return "Keep" }
    }
    var icon: String {
        switch self { case .safe: return "arrow.triangle.2.circlepath"; case .yours: return "hand.raised"; case .keep: return "lock" }
    }
}

struct Swatch: View {
    let category: Category
    var body: some View { RoundedRectangle(cornerRadius: 2.5).fill(category.color).frame(width: 10, height: 10).accessibilityHidden(true) }
}

/// The icon Finder shows, so things look the way the user knows them.
struct FileIcon: View {
    let path: String
    var size: CGFloat = 28
    @State private var drawn: NSImage?
    var body: some View {
        Image(nsImage: isOnPhone(path) ? drawn ?? Handset.icon(path) : NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: size, height: size).accessibilityHidden(true)
            .task(id: path) { drawn = nil; if PhoneRules.app(path) != nil { drawn = await Handset.picture(path) } }
    }
}

/// A picture of what is inside a file, falling back to its icon.
struct Preview: View {
    let path: String
    let isFolder: Bool
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 150).clipShape(RoundedRectangle(cornerRadius: 6)) }
            else { FileIcon(path: path, size: 56) }
        }
        .task(id: path) {
            image = nil
            if isOnPhone(path) { if !isFolder { image = await Handset.picture(path) }; return }
            guard !isFolder else { return }
            let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 260, height: 150), scale: 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).nsImage
        }
        .accessibilityHidden(true)
    }
}

/// The round button that puts something on the list, and shows that it is there.
struct AddButton: View {
    @EnvironmentObject var m: Model
    let item: Item
    var body: some View {
        let on = m.covered(item.path)
        Button { m.toggle(item) } label: {
            Image(systemName: !item.canGo ? "lock" : on ? "checkmark.circle.fill" : "plus.circle")
                .font(.system(size: 18)).foregroundStyle(!item.canGo ? AnyShapeStyle(.tertiary) : on ? AnyShapeStyle(Color.leaving) : AnyShapeStyle(.secondary))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.canGo || (on && !m.inBasket(item)))
        .help(!item.whole ? "Look through it and pick single things" : item.verdict == .keep ? "Silt keeps this" : on ? "Take off the list" : "Add to the list of things to remove")
        .accessibilityLabel(!item.canGo ? "\(item.title) is kept" : on ? "Take \(item.title) off the list" : "Add \(item.title) to the list")
    }
}

struct ItemRow: View {
    @EnvironmentObject var m: Model
    let item: Item
    var indent: CGFloat = 0
    var showsIcon = true
    var title: String? = nil
    var body: some View {
        HStack(spacing: 10) {
            AddButton(item: item)
            Button { m.focus = item } label: {
                HStack(spacing: 10) {
                    if showsIcon { FileIcon(path: item.path, size: 26) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title ?? item.title).lineLimit(1).truncationMode(.middle)
                        Text(m.inv?.short(item.path) ?? item.path).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        if let n = item.note { Text(n).font(.callout.weight(.medium)).lineLimit(1) }
                    }.layoutPriority(1)
                    Spacer(minLength: 12)
                    if item.verdict == .safe { Image(systemName: item.verdict.icon).foregroundStyle(.secondary).help(item.verdict.label).accessibilityLabel(item.verdict.label) }
                    if let d = item.lastUsed { Text(ago(d)).font(.callout).foregroundStyle(.secondary).frame(width: 96, alignment: .trailing) } else { Color.clear.frame(width: 96, height: 1) }
                    Text(item.bytes.sizeText).monospacedDigit().fontWeight(.medium).frame(width: 76, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .padding(.leading, indent).padding(.vertical, 6).padding(.horizontal, 10)
        .background(m.focus?.path == item.path ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            RevealButton(path: item.path)
            Button("Show on the map") { m.mapPath = item.isFolder ? item.path : (item.path as NSString).deletingLastPathComponent; m.page = .map }
        }
    }
}

struct PageTitle<Trailing: View>: View {
    let title: String, detail: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 26, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text(detail).foregroundStyle(.secondary).frame(maxWidth: 620, alignment: .leading)
            }
            Spacer(minLength: 16)
            trailing.layoutPriority(1).fixedSize()
        }
    }
}
extension PageTitle where Trailing == EmptyView { init(title: String, detail: String) { self.init(title: title, detail: detail) { EmptyView() } } }
