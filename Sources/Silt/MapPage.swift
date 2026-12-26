import SiltCore
import SwiftUI

/// The disk drawn to scale. Bigger box, more space.
struct MapPage: View {
    @EnvironmentObject var m: Model
    struct Tile: Identifiable { let id: String; let name: String; let bytes: Int64; let node: Node?; let path: String; let category: Category; let inner: [(String, Int64)] }

    var body: some View {
        if let inv = m.inv {
            let here = m.mapPath ?? inv.home
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(title: "Map", detail: "Every box is a folder or file, drawn to scale. Click a box to learn about it. Double-click to go inside.")
                crumbs(here, inv)
                let tiles = tiles(here, inv)
                if tiles.isEmpty { Text("Nothing here is larger than 1 MB.").foregroundStyle(.secondary); Spacer() }
                GeometryReader { g in
                    let rects = Self.layout(tiles.map { Double($0.bytes) }, in: CGRect(origin: .zero, size: g.size))
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(tiles.enumerated()), id: \.element.id) { n, t in
                            TileView(tile: t, size: rects[n].size, open: { if t.node?.isDir == true, t.node?.children.isEmpty == false { m.mapPath = t.path } })
                                .frame(width: max(0, rects[n].width - 2), height: max(0, rects[n].height - 2)).offset(x: rects[n].minX, y: rects[n].minY)
                        }
                    }
                }
            }.padding(28)
        } else { ScrollView { Scanning().padding(28) } }
    }

    var homeName: String { m.onPhone ? "Phone storage" : "Home" }

    func crumbs(_ here: String, _ inv: Inventory) -> some View {
        let root = inv.roots.first { here == $0.name || here.hasPrefix($0.name + "/") }?.name ?? inv.home
        let parts = here == root ? [] : here.dropFirst(root.count + 1).split(separator: "/").map(String.init)
        return HStack(spacing: 6) {
            Menu(root == inv.home ? homeName : root == "/Applications" ? "Applications" : root == PhoneRules.apps ? "Apps" : root) {
                Button(homeName) { m.mapPath = nil }
                ForEach(inv.roots.dropFirst().filter { $0.size > 500_000_000 }, id: \.name) { r in Button("\(r.name == PhoneRules.apps ? "Apps" : r.name)  \(r.size.sizeText)") { m.mapPath = r.name } }
            }.menuStyle(.button).fixedSize()
            ForEach(Array(parts.enumerated()), id: \.offset) { n, p in
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                Button(p) { m.mapPath = root + "/" + parts[0...n].joined(separator: "/") }.buttonStyle(.plain).fontWeight(n == parts.count - 1 ? .semibold : .regular).lineLimit(1)
            }
            Spacer()
            if let n = inv.node(here) { Text(n.size.sizeText).monospacedDigit().foregroundStyle(.secondary) }
            Button { m.mapPath = parts.count > 1 ? root + "/" + parts.dropLast().joined(separator: "/") : root == inv.home ? nil : root } label: { Label("Up", systemImage: "arrow.up") }.disabled(parts.isEmpty).keyboardShortcut(.upArrow, modifiers: .command)
        }
    }

    func tiles(_ here: String, _ inv: Inventory) -> [Tile] {
        guard let n = inv.node(here) else { return [] }
        let near = inv.items.filter { $0.path.hasPrefix(here + "/") || here == $0.path || here.hasPrefix($0.path + "/") }
        let above = near.filter { here == $0.path || here.hasPrefix($0.path + "/") }.max { $0.path.count < $1.path.count }
        var weight: [String: [Category: Int64]] = [:]
        for i in near where i.path.hasPrefix(here + "/") {
            let first = String(i.path.dropFirst(here.count + 1).split(separator: "/", maxSplits: 1)[0])
            weight[first, default: [:]][i.category, default: 0] += i.ownBytes
        }
        var out: [Tile] = [], rest = n.small, count = n.smallCount
        for c in n.children {
            if out.count >= 48 || c.size < n.size / 600 { rest += c.size; count += 1; continue }
            let cat = weight[c.name]?.max { $0.value < $1.value }?.key ?? above?.category ?? (here == PhoneRules.apps ? .apps : .documents)
            out.append(Tile(id: c.name, name: here == PhoneRules.apps ? near.first { $0.path == here + "/" + c.name }?.title ?? c.name : c.name, bytes: c.size, node: c, path: here + "/" + c.name, category: cat, inner: c.children.prefix(9).map { ($0.name, $0.size) }))
        }
        if rest > n.size / 600 { out.append(Tile(id: "\0rest", name: "\(count.formatted()) smaller things", bytes: rest, node: nil, path: here, category: .system, inner: [])) }
        return out.sorted { $0.bytes > $1.bytes }
    }

    /// Squarified treemap: fills the shorter side with rows whose boxes stay close to square.
    static func layout(_ v: [Double], in r: CGRect) -> [CGRect] {
        let sum = v.reduce(0, +)
        guard sum > 0, r.width > 1, r.height > 1 else { return v.map { _ in .zero } }
        let a = v.map { max($0, 0) * Double(r.width * r.height) / sum }
        var out: [CGRect] = [], left = r, k = 0
        while k < a.count {
            let side = Double(min(left.width, left.height))
            func worst(_ s: Double, _ lo: Double, _ hi: Double) -> Double { side <= 0 || s <= 0 || lo <= 0 ? .infinity : max(side * side * hi / (s * s), s * s / (side * side * lo)) }
            var end = k + 1, s = a[k], lo = a[k], hi = a[k]
            while end < a.count, worst(s + a[end], min(lo, a[end]), max(hi, a[end])) <= worst(s, lo, hi) { s += a[end]; lo = min(lo, a[end]); hi = max(hi, a[end]); end += 1 }
            let depth = side > 0 ? CGFloat(s / side) : 0
            var at: CGFloat = 0
            for j in k..<end {
                let len = depth > 0 ? CGFloat(a[j]) / depth : 0
                out.append(left.width >= left.height ? CGRect(x: left.minX, y: left.minY + at, width: depth, height: len) : CGRect(x: left.minX + at, y: left.minY, width: len, height: depth))
                at += len
            }
            if left.width >= left.height { left = CGRect(x: left.minX + depth, y: left.minY, width: max(0, left.width - depth), height: left.height) }
            else { left = CGRect(x: left.minX, y: left.minY + depth, width: left.width, height: max(0, left.height - depth)) }
            k = end
        }
        return out
    }
}

struct TileView: View {
    @EnvironmentObject var m: Model
    let tile: MapPage.Tile
    let size: CGSize
    let open: () -> Void
    @State private var over = false
    var body: some View {
        let going = tile.node != nil && m.covered(tile.path), picked = tile.node != nil && m.focus?.path == tile.path
        let color = tile.node == nil ? Color(0x6E6E6E) : tile.category.color
        ZStack(alignment: .topLeading) {
            color.brightness(over ? 0.06 : 0)
            // A faint look at what is inside, so big folders are not blank.
            if size.width > 120, size.height > 90, tile.inner.count > 1 {
                Canvas { c, s in
                    let area = CGRect(x: 5, y: 40, width: s.width - 10, height: s.height - 45)
                    for (n, r) in MapPage.layout(tile.inner.map { Double($0.1) }, in: area).enumerated() where r.width > 5 && r.height > 5 {
                        let box = r.insetBy(dx: 1, dy: 1)
                        c.fill(Path(roundedRect: box, cornerRadius: 2), with: .color(.white.opacity(0.13)))
                        if box.width > 56, box.height > 18 {
                            var inside = c; inside.clip(to: Path(box.insetBy(dx: 4, dy: 2)))
                            inside.draw(Text(tile.inner[n].0).font(.system(size: 10.5).width(.condensed)).foregroundStyle(.white.opacity(0.9)), at: CGPoint(x: box.minX + 5, y: box.minY + 3), anchor: .topLeading)
                        }
                    }
                }.allowsHitTesting(false)
            }
            if size.width > 44, size.height > 22 {
                VStack(alignment: .leading, spacing: 0) {
                    Text(tile.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if size.height > 38 { Text(tile.bytes.sizeText).font(.system(size: 11)).monospacedDigit().opacity(0.9) }
                }.fontWidth(.condensed).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 5)
            }
            if going { Color.leaving.opacity(0.82); if size.width > 60, size.height > 30 { Label("On the list", systemImage: "checkmark.circle.fill").font(.callout.bold()).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity) } }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay { if picked { RoundedRectangle(cornerRadius: 4).strokeBorder(.primary, lineWidth: 3) } }
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .onTapGesture(count: 2, perform: open)
        .simultaneousGesture(TapGesture().onEnded { if tile.node != nil { m.focus(path: tile.path) } })
        .help("\(tile.name), \(tile.bytes.sizeText)")
        .accessibilityElement().accessibilityLabel("\(tile.name), \(tile.bytes.sizeText), \(tile.category.name(m.onPhone))").accessibilityAddTraits(.isButton)
        .accessibilityAction { if tile.node != nil { m.focus(path: tile.path) } }.accessibilityAction(named: "Go inside", open)
    }
}
