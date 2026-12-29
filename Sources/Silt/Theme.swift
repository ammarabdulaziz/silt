import CoreText
import SiltCore
import SwiftUI

/// The look shared with the Android app: graphite, with the only strong colours left to the files.
enum Theme {
    static let ink = Color(light: 0x1B2026, dark: 0xF1F2F4), soft = Color(light: 0x5D6268, dark: 0xAEB2B7), faint = Color(light: 0x9BA0A6, dark: 0x6E7378)
    static let ground = Color(light: 0xF4F5F7, dark: 0x17191C), card = Color(light: 0xFFFFFF, dark: 0x222528), line = Color(light: 0xE1E4E7, dark: 0x373A3E), press = Color(light: 0xE9EBEE, dark: 0x32353A)
    /// The main button. Dark on light and silver on dark, so it never looks switched off.
    static let act = Color(light: 0x1B2026, dark: 0xC8D0D9), onAct = Color(light: 0xFFFFFF, dark: 0x15191E), onLeaving = Color(light: 0xFFFFFF, dark: 0x2A0A02)
    static let silver = Color(0xC8D0D9), onSlab = Color(0xD2D7DC)

    /// Called once, before the first window.
    static func loadFonts() {
        let dir = Bundle.main.resourceURL?.appendingPathComponent("fonts")
        let all = dir.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        CTFontManagerRegisterFontURLs(all.filter { $0.pathExtension == "ttf" } as CFArray, .process, true, nil)
    }
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Weight = .medium) -> Font {
        .custom(weight == .bold ? "Urbanist-Bold" : weight == .semibold ? "Urbanist-SemiBold" : "Urbanist-Medium", fixedSize: size)
    }
}

/// The soft colours behind cards and small squares.
enum Wash: CaseIterable {
    case silver, sky, amber, violet, mint
    private var pair: (light: (UInt32, UInt32), dark: (UInt32, UInt32)) {
        switch self {
        case .silver: return ((0xE4E8EC, 0xF3F5F7), (0x43474C, 0x33373B))
        case .sky: return ((0xCDF1FF, 0xEBFAFF), (0x1B5269, 0x1F3844))
        case .amber: return ((0xFFEFD3, 0xFFF9EE), (0x645029, 0x3F3829))
        case .violet: return ((0xE7DEFC, 0xF6F2FE), (0x433865, 0x302D42))
        case .mint: return ((0xCEEFE7, 0xECF9F5), (0x1E5145, 0x203835))
        }
    }
    var fill: LinearGradient { LinearGradient(colors: [Color(light: pair.light.0, dark: pair.dark.0), Color(light: pair.light.1, dark: pair.dark.1)], startPoint: .topLeading, endPoint: .bottomTrailing) }
    var ink: Color {
        switch self {
        case .silver: return Color(light: 0x47525E, dark: 0xDDE3EA)
        case .sky: return Color(light: 0x0379AC, dark: 0x62CDFA)
        case .amber: return Color(light: 0x9A6100, dark: 0xFFB52E)
        case .violet: return Color(light: 0x7A4BE6, dark: 0xB79CFA)
        case .mint: return Color(light: 0x0B7F63, dark: 0x2FCFA7)
        }
    }
}

/// A small tinted square with a symbol in it.
struct Chip: View {
    let symbol: String, wash: Wash
    var size: CGFloat = 44
    var body: some View { Image(systemName: symbol).font(.system(size: size * 0.4, weight: .medium)).foregroundStyle(wash.ink).frame(width: size, height: size).background(wash.fill, in: RoundedRectangle(cornerRadius: size * 0.28)).accessibilityHidden(true) }
}

/// The dark panel with a beam of light across it.
struct Slab: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(0x434950), Color(0x24282D)], startPoint: .topLeading, endPoint: .bottomTrailing)
            EllipticalGradient(colors: [Color(0x6D7681), Color(0x6D7681).opacity(0)], center: UnitPoint(x: 0.78, y: 0), startRadiusFraction: 0, endRadiusFraction: 0.7)
            Beam().fill(.white.opacity(0.09))
        }
    }
    private struct Beam: SwiftUI.Shape {
        func path(in r: CGRect) -> Path {
            // The same angle on every size of panel.
            let run = r.height * 1.9, top = r.width * 0.5 + run * 0.36
            return Path { p in p.move(to: r.origin); p.addLine(to: CGPoint(x: r.minX + top, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + max(top - run, 0), y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath() }
        }
    }
}
extension View {
    func slab(_ radius: CGFloat) -> some View { foregroundStyle(.white, Theme.onSlab, Theme.onSlab.opacity(0.6)).background(Slab()).clipShape(RoundedRectangle(cornerRadius: radius)) }
    /// A white or dark box that holds a list.
    func box(_ pad: CGFloat = 6) -> some View { padding(pad).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card, in: RoundedRectangle(cornerRadius: 20)) }
    /// One line of a list. The one being looked at is darker.
    func line(on: Bool = false) -> some View { padding(.horizontal, 10).background(on ? Theme.press : .clear, in: RoundedRectangle(cornerRadius: 15)) }
}

/// How full the disk is.
struct Dial: View {
    let part: Double
    let size: CGFloat
    var word: String? = nil
    var body: some View {
        let p = min(1, max(0.004, part)), turn = 260.0 / 360
        ZStack {
            Group {
                Circle().trim(from: 0, to: turn).stroke(.white.opacity(0.13), style: StrokeStyle(lineWidth: size * 0.028, lineCap: .round))
                Circle().trim(from: 0, to: turn * p).stroke(AngularGradient(colors: [Theme.silver, Color(0x87919C)], center: .center, startAngle: .zero, endAngle: .degrees(260)), style: StrokeStyle(lineWidth: size * 0.055, lineCap: .round))
            }.rotationEffect(.degrees(140)).padding(size * 0.03)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) { Text("\(Int((part * 100).rounded()))").font(.ui(size * 0.25, .bold)); Text("%").font(.ui(size * 0.13, .bold)) }
                if let word { Text(word).font(.ui(13)).foregroundStyle(.secondary) }
            }
        }.frame(width: size, height: size).padding(.bottom, -size * 0.1).accessibilityElement(children: .ignore).accessibilityLabel("\(Int((part * 100).rounded())) percent used")
    }
}

// MARK: Buttons

/// Every button in the app. The plain one has an outline, the main one is filled, and red is only for removing.
struct Soft: ButtonStyle {
    enum Role { case plain, main, leave, onList }
    var role = Role.plain
    @Environment(\.isEnabled) private var on
    @Environment(\.controlSize) private var size
    func makeBody(configuration c: Configuration) -> some View { Drawn(c: c, role: role, on: on, large: size == .large, small: size == .small) }
    private struct Drawn: View {
        let c: Configuration, role: Role, on: Bool, large: Bool, small: Bool
        @State private var over = false
        var body: some View {
            let filled = role == .main || role == .leave
            c.label.font(.ui(large ? 15 : small ? 13 : 14, .semibold)).lineLimit(1)
                .foregroundStyle(role == .main ? Theme.onAct : role == .leave ? Theme.onLeaving : role == .onList ? .leaving : Theme.ink)
                .padding(.horizontal, large ? 16 : small ? 10 : 12).frame(minHeight: large ? 42 : small ? 28 : 34)
                .background(role == .main ? Theme.act : role == .leave ? .leaving : over && on ? Theme.press : Theme.card, in: RoundedRectangle(cornerRadius: large ? 14 : 11))
                .overlay { if !filled { RoundedRectangle(cornerRadius: large ? 14 : 11).strokeBorder(Theme.line) } }
                .brightness(filled && over && on ? 0.06 : 0).opacity(on ? c.isPressed ? 0.75 : 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 11)).onHover { over = $0 }
        }
    }
}
extension ButtonStyle where Self == Soft {
    static var soft: Soft { Soft() }
    static var main: Soft { Soft(role: .main) }
    static var leave: Soft { Soft(role: .leave) }
    static func onList(_ on: Bool = true) -> Soft { Soft(role: on ? .onList : .plain) }
}

/// A choice from a short list, in one button.
struct Choose<T: Hashable>: View {
    let title: String
    @Binding var pick: T
    let all: [(T, String)]
    var body: some View {
        Menu {
            Picker(title, selection: $pick) { ForEach(all, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.inline).labelsHidden()
        } label: { HStack(spacing: 7) { Text(all.first { $0.0 == pick }?.1 ?? title); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.soft) } }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.soft).fixedSize().accessibilityLabel(title)
    }
}

/// Two choices side by side.
struct Segments<T: Hashable>: View {
    @Binding var pick: T
    let all: [(T, String)]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.0) { v, t in
                Button { pick = v } label: { Text(t).font(.ui(14, .semibold)).foregroundStyle(pick == v ? Theme.onAct : Theme.soft).frame(maxWidth: .infinity).padding(.vertical, 6).background(pick == v ? Theme.act : .clear, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityAddTraits(pick == v ? .isSelected : [])
            }
        }.padding(3).background(Theme.ground, in: RoundedRectangle(cornerRadius: 13))
    }
}
