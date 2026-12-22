// What the shelf, ⌘Tab and Dock previews share: the panel styles (Black, Light, Glass; one each), one window picture style, one window card.
import AppKit
import SwiftUI

enum PanelStyle: String, CaseIterable {
    case black, light, glass
    var title: String { rawValue.capitalized }
    // nil: follow the Mac, which glass does.
    var scheme: ColorScheme? { self == .black ? .dark : self == .light ? .light : nil }
    // `own` is the surface's choice, `shared` the one choice all three had before, then the old shelf Dark/Light.
    // Empty strings (@AppStorage's unset) fail to parse and fall through.
    static func from(own: String?, shared: String?, lightShelf: Bool) -> PanelStyle {
        own.flatMap(PanelStyle.init) ?? shared.flatMap(PanelStyle.init) ?? (lightShelf ? .light : .black)
    }
    static func of(_ surface: Surface) -> PanelStyle {
        let d = UserDefaults.standard
        return from(own: d.string(forKey: surface.rawValue), shared: d.string(forKey: "panelStyle"), lightShelf: d.bool(forKey: "lightShelf"))
    }
    enum Surface: String { case shelf = "shelfStyle", switcher = "switcherStyle", dock = "dockStyle" }
}

// Thumbnail or Full screen, for ⌘Tab and Dock previews alike. A choice made for ⌘Tab before they shared it carries over.
func pictureStyle(stored: String?, legacy: String?) -> SwitcherPreview { (stored ?? legacy) == "full" ? .full : .thumbnail }
// ⌘Tab can also show no pictures at all.
func switcherPictures(preview: String?, style: SwitcherPreview) -> SwitcherPreview { preview == "off" ? .off : style }
var windowPictures: SwitcherPreview { pictureStyle(stored: UserDefaults.standard.string(forKey: "windowPictures"), legacy: UserDefaults.standard.string(forKey: "switcherPreview")) }

extension View {
    // The background of a floating panel.
    @ViewBuilder func stylePanel<S: Shape>(_ style: PanelStyle, _ shape: S) -> some View {
        switch style {
        case .black: background(Color.black, in: shape).overlay(shape.stroke(.white.opacity(0.14), lineWidth: 1))
        case .light: background(Color(white: 0.96), in: shape).overlay(shape.stroke(.black.opacity(0.1), lineWidth: 1))
        case .glass:
            if #available(macOS 26.0, *) { glassEffect(.regular, in: shape) }
            else { background(SwitcherMaterial().clipShape(shape)).overlay(shape.stroke(.primary.opacity(0.12), lineWidth: 0.5)) }
        }
    }
    @ViewBuilder func styleScheme(_ style: PanelStyle) -> some View {
        if let s = style.scheme { environment(\.colorScheme, s) } else { self }
    }
}

// A window in a preview: its picture, with the app's icon and the window's name under it. `k` scales the whole card.
struct TitledWindowCard: View {
    let image: CGImage?
    let icon: NSImage?
    let name: String
    let on: Bool
    let width: CGFloat
    let height: CGFloat       // of the picture
    var k: CGFloat = 1
    var note = "Switch to it once to preview"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 6 * k) {
            WindowCard(image: image, icon: icon, iconSize: 40 * k, note: note)
                .frame(width: width, height: height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(on ? Color.accentColor : .primary.opacity(0.2), lineWidth: on ? 3 : 0.5))
            HStack(spacing: 5) {
                Image(nsImage: icon ?? NSImage()).resizable().frame(width: 14, height: 14)
                Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 8)
            .frame(height: 24 * k)
            .foregroundStyle(on ? Color.white : .primary)
            .background(on ? Color.accentColor : .clear, in: Capsule())
            .frame(width: width)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
    }
}

// A little drawing of the notch, ⌘Tab or the Dock in the chosen style, for Settings and the Welcome Guide.
struct FeatureSketch: View {
    enum Kind { case notch, switcher, dock }
    let kind: Kind
    let style: PanelStyle
    private let apps: [Color] = [.blue, .green, .orange, .purple]

    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 160 // drawn on a 160 × 100 screen
            ZStack(alignment: kind == .notch ? .top : kind == .dock ? .bottom : .center) {
                LinearGradient(colors: [Color(red: 0.48, green: 0.65, blue: 0.83), Color(red: 0.11, green: 0.25, blue: 0.36)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 3 * u) {
                    if kind == .notch { nowPlaying(u) } else { windows(u) }
                    if kind == .switcher { icons(u) }
                }
                .padding(5 * u)
                .padding(.top, kind == .notch ? 6 * u : 0)
                .stylePanel(style, RoundedRectangle(cornerRadius: 9 * u, style: .continuous))
                .styleScheme(style)
                .padding(.bottom, kind == .dock ? 22 * u : 0)
                if kind == .dock { icons(u).padding(3 * u).background(.white.opacity(0.3), in: RoundedRectangle(cornerRadius: 5 * u)).padding(.bottom, 3 * u) }
            }
            .overlay(alignment: .top) { UnevenRoundedRectangle(bottomLeadingRadius: 4 * u, bottomTrailingRadius: 4 * u).fill(.black).frame(width: 34 * u, height: 7 * u) }
        }
        .aspectRatio(1.6, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }

    // Album art, the song's two lines and its levels: what the notch holds (never windows).
    private func nowPlaying(_ u: CGFloat) -> some View {
        HStack(spacing: 4 * u) {
            RoundedRectangle(cornerRadius: 3 * u).fill(LinearGradient(colors: [.pink, .orange], startPoint: .top, endPoint: .bottom)).frame(width: 17 * u, height: 17 * u)
            VStack(alignment: .leading, spacing: 3 * u) {
                Capsule().fill(.primary.opacity(0.85)).frame(width: 34 * u, height: 3 * u)
                Capsule().fill(.primary.opacity(0.4)).frame(width: 24 * u, height: 3 * u)
            }
            HStack(alignment: .bottom, spacing: 1.5 * u) {
                ForEach([6.0, 11, 8, 13], id: \.self) { h in Capsule().fill(.green).frame(width: 2 * u, height: h * u) }
            }
            .padding(.leading, 6 * u)
        }
    }
    private func windows(_ u: CGFloat) -> some View {
        HStack(spacing: 4 * u) {
            ForEach(0..<2, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3 * u).fill(Color(white: 0.8)).frame(width: 30 * u, height: 19 * u)
                    .overlay(RoundedRectangle(cornerRadius: 3 * u).strokeBorder(i == 0 ? Color.accentColor : .black.opacity(0.15), lineWidth: i == 0 ? 1.5 * u : 0.5))
            }
        }
    }
    private func icons(_ u: CGFloat) -> some View {
        HStack(spacing: 3 * u) { ForEach(0..<4, id: \.self) { i in RoundedRectangle(cornerRadius: 2.5 * u).fill(apps[i]).frame(width: 9 * u, height: 9 * u) } }
    }
}
