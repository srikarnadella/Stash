// The shelf: notch-shaped panel with search, filters, clip cards, preview, and the Clipboard/Shortcuts modes.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import SQLite3

// MARK: - Theme

struct Ink { var fg: Color; var bg: Color; var card: Color; var light: Bool }
let darkInk = Ink(fg: .white, bg: .black, card: Color(white: 0.09), light: false) // the notch panel's colors
let lightInk = Ink(fg: .black, bg: Color(white: 0.96), card: .white, light: true)
private struct InkKey: EnvironmentKey { static let defaultValue = darkInk }
extension EnvironmentValues { var ink: Ink { get { self[InkKey.self] } set { self[InkKey.self] = newValue } } }

// Black and Light are solid; Glass is darkened so the shelf's white text reads over any window. The dark is its own
// layer: as a glass tint, macOS draws it lighter until the shelf has keyboard focus, so it darkened on every click.
struct ShelfBackground: View {
    let style: PanelStyle
    let color: Color
    var body: some View {
        if style != .glass { NotchShape().fill(color) }
        else if #available(macOS 26.0, *) { ZStack { Color.clear.glassEffect(.regular, in: NotchShape()); NotchShape().fill(.black.opacity(0.45)) } }
        else { SwitcherMaterial().overlay(Color.black.opacity(0.45)).clipShape(NotchShape()).environment(\.colorScheme, .dark) }
    }
}

// MARK: - Shelf UI (notch shelf, pill filters, horizontal cards)

let shelfSize = CGSize(width: 820, height: 232)
let previewHeight: CGFloat = 300

enum Naming: Equatable { case newCollection(UUID?), renameCollection(String), clipTitle(UUID) }

final class PickerModel: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { selection = 0 } } }
    @Published var filter: Kind? = nil { didSet { if filter != oldValue { selection = 0 } } }
    @Published var collection: String? = nil { didSet { if collection != oldValue { selection = 0 } } }
    @Published var pinnedOnly = false { didSet { if pinnedOnly != oldValue { selection = 0 } } }
    @Published var selection = 0
    @Published var notchGap: CGFloat = 0 // the notch's width on the shelf's screen; the search row keeps text out of it
    var shelfHeight: CGFloat { shelfSize.height + (previewing && mode == .clips ? previewHeight : 0) + (mode == .glance ? glanceExtra : 0) }
    @Published var shown = false
    @Published var pinned = false // stays open when you click into another app
    @Published var previewing = false
    @Published var trusted = true
    @Published var picked: [UUID] = []   // multi-select, in pick order
    @Published var naming: Naming? = nil // inline text field in the pill row
    @Published var newName = ""
    @Published var mode: ShelfMode = .clips { didSet { if mode != oldValue { selection = 0; query = "" } } }
    @Published var dropTargeted = false
    @Published var addingTool = false // the Add tool popover
    @Published var shakes = 0 // bumped to shake the search box (Return on math with no answer)
    // The calculator, Glance only: Shortcuts and Clipboard use plain 1–9 to pick, so math can't start with a digit there (Calc.swift).
    var glanceAnswer: CalcAnswer? { mode == .glance ? calcAnswer(query) : nil }
    var calcBadParens: Bool { mode == .glance && calcLooksLikeMath(query) && parenBalance(query) != 0 }
    var draggingTool: String?
    var dragging: UUID?
    var forceHover: Int?                 // mock screenshots only
    var onPick: (Clip, Bool) -> Void = { _, _ in }
    var act: (@escaping () -> Void) -> Void = { $0() } // hide the shelf, then run (pastes go to the app underneath)
    var onSettings: () -> Void = {}
    var onPickColor: () -> Void = {}

    var results: [Clip] {
        let q = Query(query)
        let r = Store.shared.clips.filter { c in
            (filter == nil || c.kind == filter) && (collection == nil || c.collection == collection) && (!pinnedOnly || c.pinned) && q.matches(c)
        }
        return pinnedOnly ? r.sorted(by: favOrder) : r
    }

    var selected: Clip? { let r = results; return r.indices.contains(selection) ? r[selection] : nil }

    // Shortcuts mode: your tiles, or every matching tool while searching.
    var toolItems: [Tool] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if mode == .glance { return [] }
        return q.isEmpty ? ToolStore.shared.favorites.compactMap(tool) : allTools.filter { $0.matches(q) }
    }
    var appItems: [URL] { mode == .clips ? [] : InstalledApps.shared.matching(query) } // apps come first while searching
    var pickedClips: [Clip] { picked.compactMap { id in Store.shared.clips.first { $0.id == id } } }
    var isHistoryTab: Bool { filter == nil && collection == nil && !pinnedOnly }

    var visibleKinds: [Kind] { Kind.allCases.filter { k in k == filter || Store.shared.clips.contains { $0.kind == k } } }

    // ⌘1 History, ⌘2… the visible type pills, then collections.
    func selectTab(_ n: Int) {
        let tabs: [(Kind?, String?)] = [(nil, nil)] + visibleKinds.map { ($0, nil) } + Store.shared.collections.map { (nil, $0) }
        guard tabs.indices.contains(n) else { return }
        pinnedOnly = false; filter = tabs[n].0; collection = tabs[n].1
    }

    // ⌘→ / ⌘← (or as set in Settings): through the pills in order — Favorites, History, types, collections.
    func stepTab(_ by: Int) {
        let tabs: [(Bool, Kind?, String?)] = [(true, nil, nil), (false, nil, nil)] + visibleKinds.map { (false, $0, nil) } + Store.shared.collections.map { (false, nil, $0) }
        let now = tabs.firstIndex { $0.0 == pinnedOnly && $0.1 == filter && $0.2 == collection } ?? 1
        let t = tabs[(now + by + tabs.count) % tabs.count]
        pinnedOnly = t.0; filter = t.1; collection = t.2
    }

    func togglePick(_ id: UUID) { if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) } }

    func startNaming(_ n: Naming, initial: String = "") { newName = initial; naming = n }

    func commitName() {
        guard let n = naming else { return }
        naming = nil
        let s = Store.shared
        switch n {
        case .newCollection(let clip):
            guard let name = s.addCollection(newName) else { return }
            if let clip { s.update(clip) { $0.collection = name } } else { filter = nil; collection = name }
        case .renameCollection(let old):
            s.renameCollection(old, to: newName)
            if collection == old, s.collections.contains(newName.trimmingCharacters(in: .whitespaces)) { collection = newName.trimmingCharacters(in: .whitespaces) }
        case .clipTitle(let id):
            let t = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            s.update(id) { $0.title = t.isEmpty ? nil : t }
        }
    }
}

let iconCache = NSCache<NSString, NSImage>()
func appIcon(_ bundle: String?) -> NSImage? {
    guard let bundle else { return nil }
    if let i = iconCache.object(forKey: bundle as NSString) { return i }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
    let icon = NSWorkspace.shared.icon(forFile: url.path)
    iconCache.setObject(icon, forKey: bundle as NSString)
    return icon
}

// Flat top flush with the screen edge, concave "ears" into the top corners, rounded bottom — like the notch.
struct NotchShape: Shape {
    var ear: CGFloat = 14, corner: CGFloat = 28
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + ear, y: r.minY + ear), control: CGPoint(x: r.minX + ear, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + ear, y: r.maxY - corner))
        p.addQuadCurve(to: CGPoint(x: r.minX + ear + corner, y: r.maxY), control: CGPoint(x: r.minX + ear, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - ear - corner, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - ear, y: r.maxY - corner), control: CGPoint(x: r.maxX - ear, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - ear, y: r.minY + ear))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - ear, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct Pill: View {
    let title: String, count: Int?, selected: Bool
    var symbol: String? = nil
    var dot: Color? = nil
    let action: () -> Void
    @Environment(\.ink) var ink
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                Text(title)
                if let count { Text("\(count)").foregroundStyle((selected ? ink.bg : ink.fg).opacity(0.4)) }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(pillText(selected, ink))
            .padding(.horizontal, 12).frame(height: 30)
            .background(pillFill(selected, ink), in: Capsule())
        }.buttonStyle(.plain)
    }
}

struct IconPill: View {
    let symbol: String, selected: Bool, action: () -> Void
    @Environment(\.ink) var ink
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(pillText(selected, ink))
                .frame(width: 30, height: 30)
                .background(pillFill(selected, ink), in: Circle())
        }.buttonStyle(.plain)
    }
}

// Dark shelf: the notch panel's look, a translucent white chip for the selection. Light shelf: solid, as before.
func pillFill(_ selected: Bool, _ ink: Ink) -> Color { ink.light ? (selected ? ink.fg : ink.fg.opacity(0.1)) : ink.fg.opacity(selected ? 0.18 : 0.07) }
func pillText(_ selected: Bool, _ ink: Ink) -> Color { ink.light ? (selected ? ink.bg : ink.fg.opacity(0.85)) : ink.fg.opacity(selected ? 1 : 0.6) }

// A shelf tab: just its icon; the name slides out while the pointer is on it.
struct ModePill: View {
    let title: String, symbol: String, selected: Bool, action: () -> Void
    @State private var hovering = false
    @Environment(\.ink) var ink
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                if hovering {
                    Text(title).font(.system(size: 13, weight: .medium)).fixedSize()
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .foregroundStyle(pillText(selected, ink))
            .padding(.horizontal, hovering ? 12 : 0).frame(minWidth: 34).frame(height: 30)
            .background(pillFill(selected, ink), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { hovering = h } }
        .accessibilityLabel(title)
    }
}

struct CardActions { var favorite: () -> Void; var preview: () -> Void; var delete: () -> Void }

struct Card: View {
    let clip: Clip, selected: Bool, badge: String?, picked: Int?, actions: CardActions
    var forceHover = false
    @State private var hovering = false
    @Environment(\.ink) var ink
    var onColor: Bool { clip.kind == .image || clip.kind == .color } // text sits on a photo/swatch: always white
    var fg: Color { onColor ? .white : ink.fg }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            background.frame(width: 150, height: 112).clipped()
            LinearGradient(colors: [.black.opacity(clip.kind == .image && clip.title != nil ? 0.45 : 0), .clear, .black.opacity(clip.kind == .image ? 0.65 : 0)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                if let t = clip.title { Text(t).font(.system(size: 12.5, weight: .bold)).foregroundStyle(fg).lineLimit(1) }
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                footer
            }
            .padding(9)
        }
        .frame(width: 150, height: 112)
        .overlay(alignment: .topTrailing) { if hovering || forceHover { hoverBar } }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(selected || picked != nil ? Color.accentColor : ink.fg.opacity(0.08), lineWidth: selected || picked != nil ? 2.5 : 1))
        .shadow(color: .black.opacity(ink.light ? 0.08 : 0), radius: 3, y: 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    var hoverBar: some View {
        HStack(spacing: 4) {
            hoverButton(clip.pinned ? "star.fill" : "star", tint: clip.pinned ? .yellow : .white, help: clip.pinned ? "Remove from Favorites" : "Add to Favorites", actions.favorite)
            hoverButton("eye", help: "Quick Look", actions.preview)
            hoverButton("trash", help: "Delete (⌘Z to undo)", actions.delete)
        }.padding(6)
    }

    func hoverButton(_ symbol: String, tint: Color = .white, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 22, height: 22).background(.black.opacity(0.6), in: Circle())
        }.buttonStyle(.plain).help(help)
    }

    @ViewBuilder var background: some View {
        switch clip.kind {
        case .image:
            if let n = clip.image, let img = Store.shared.thumbnail(n) { Image(nsImage: img).resizable().scaledToFill() } else { ink.fg.opacity(0.1) }
        case .color: parseColor(clip.text) ?? ink.fg.opacity(0.1)
        default: ink.card
        }
    }


    @ViewBuilder var content: some View {
        switch clip.kind {
        case .image: EmptyView()
        case .color: Text(clip.text.uppercased()).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(maxHeight: .infinity, alignment: .bottomLeading)
        case .link:
            VStack(alignment: .leading, spacing: 3) {
                if clip.title == nil { Image(systemName: "link").font(.system(size: 11, weight: .bold)).foregroundStyle(fg.opacity(0.5)) }
                Text(URL(string: clip.text)?.host ?? clip.text).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(URL(string: clip.text)?.path ?? "").font(.system(size: 11)).foregroundStyle(fg.opacity(0.55)).lineLimit(2)
            }.foregroundStyle(fg)
        case .file:
            let paths = clip.text.split(separator: "\n").map(String.init)
            HStack(spacing: -14) { ForEach(paths.prefix(3), id: \.self) { Image(nsImage: NSWorkspace.shared.icon(forFile: $0)).resizable().frame(width: 36, height: 36) } }
            Text(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(fg.opacity(0.8)).lineLimit(2)
        case .text:
            Text(clip.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12, design: looksLikeCode(clip) ? .monospaced : .default)).foregroundStyle(fg.opacity(0.9))
                .lineLimit(clip.title == nil ? 4 : 3)
        }
    }

    var footer: some View {
        HStack(spacing: 5) {
            if let icon = appIcon(clip.bundle) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
            Text(ago(clip.date))
                .font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.65)).lineLimit(1)
            Spacer(minLength: 0)
            if let c = clip.collection {
                Circle().fill(Store.shared.color(of: c)).frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(.white.opacity(onColor ? 0.8 : 0), lineWidth: 1.5)).help(c)
            }
            if clip.pinned { Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.yellow) }
            if let picked {
                Text("\(picked)").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 19, height: 19).background(Color.accentColor, in: Circle())
            } else if let badge {
                Text(badge).font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(badge.hasSuffix("1") && badge.count <= 3 ? Color.green.opacity(0.35) : (onColor ? Color.black.opacity(0.35) : ink.fg.opacity(0.08)), in: Capsule())
                    .foregroundStyle(fg.opacity(0.85))
            }
        }
    }
}

func ago(_ d: Date, now: Date = Date()) -> String {
    let s = Int(now.timeIntervalSince(d))
    switch s {
    case ..<60: return "now"
    case ..<3600: return "\(s / 60)m"
    case ..<86400: return "\(s / 3600)h"
    default: return "\(s / 86400)d"
    }
}

func looksLikeCode(_ c: Clip) -> Bool { c.text.contains("{") && c.text.contains("\n") }

// Larger view of the selected clip (Space / ⌘Y / hover 👁).
struct PreviewPane: View {
    let clip: Clip
    let act: (@escaping () -> Void) -> Void
    @Environment(\.ink) var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let t = clip.title { Text(t).font(.system(size: 15, weight: .bold)).foregroundStyle(ink.fg) }
            Group {
                switch clip.kind {
                case .image:
                    if let n = clip.image, let img = NSImage(contentsOf: Store.shared.imagesDir.appendingPathComponent(n)) {
                        Image(nsImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8)).frame(maxWidth: .infinity)
                    }
                case .color: colorPane
                case .file:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(clip.text.split(separator: "\n").map(String.init), id: \.self) { p in
                                HStack { Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable().frame(width: 32, height: 32); Text(p).textSelection(.enabled) }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                default:
                    ScrollView {
                        Text(clip.text).font(.system(size: 13, design: looksLikeCode(clip) ? .monospaced : .default))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(ink.fg)

            Text(details).font(.system(size: 11)).foregroundStyle(ink.fg.opacity(0.45)).lineLimit(1)
        }
        .padding(12)
        .background(ink.fg.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    // Color: big swatch, every format (selectable), and a clickable strip of tints → shades.
    @ViewBuilder var colorPane: some View {
        if let v = rgb(clip.text) {
            let h = hsl(v)
            HStack(alignment: .top, spacing: 18) {
                RoundedRectangle(cornerRadius: 14).fill(parseColor(clip.text) ?? .gray).frame(width: 170)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(colorFormats(v), id: \.result) { Text($0.result).font(.system(size: 14, design: .monospaced)).textSelection(.enabled) }
                    Spacer(minLength: 4)
                    Text("Tints & shades — click to paste").font(.system(size: 11)).foregroundStyle(ink.fg.opacity(0.5))
                    HStack(spacing: 6) {
                        ForEach([92.0, 80, 68, 56, 44, 32, 20], id: \.self) { l in
                            let c = rgbFromHSL(h.h, h.s, l)
                            Button { act { pasteText(hex(c)) } } label: {
                                RoundedRectangle(cornerRadius: 7).fill(parseColor(hex(c)) ?? .gray).frame(width: 40, height: 40)
                                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(ink.fg.opacity(abs(l - h.l) < 6 ? 0.9 : 0.1), lineWidth: 2))
                            }.buttonStyle(.plain).help(hex(c))
                        }
                    }
                }
                Spacer()
            }
        }
    }

    var details: String {
        var parts = [clip.app ?? "Unknown app", clip.date.formatted(date: .abbreviated, time: .shortened)]
        if clip.kind == .text || clip.kind == .link { parts.append("\(clip.text.count) characters") }
        if clip.rich != nil { parts.append("formatted") }
        if clip.kind == .image, let s = pixelSize(clip) { parts.append("\(Int(s.width))×\(Int(s.height))") }
        if clip.kind == .image, let o = clip.ocr { parts.append("Text: \(o)") }
        return parts.joined(separator: "  ·  ")
    }
}

// Lets Favorites be reordered by dragging one card onto another.
struct ReorderDrop: DropDelegate {
    let target: Clip, m: PickerModel
    func validateDrop(info: DropInfo) -> Bool { m.pinnedOnly && m.dragging != nil }
    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info), let d = m.dragging, d != target.id else { return }
        withAnimation(.easeOut(duration: 0.15)) { Store.shared.movePinned(d, to: target.id) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { m.dragging = nil; return true }
}

struct PickerView: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var queue = PasteQueue.shared
    @ObservedObject var tools = ToolStore.shared
    @ObservedObject var recorder = ScreenRecorder.shared
    @ObservedObject var caffeine = Caffeine.shared
    @ObservedObject var m: PickerModel
    @ObservedObject var notch = NotchModel.shared
    @AppStorage("shelfOrder") var shelfOrder = ""
    @ObservedObject var apps = InstalledApps.shared // the ↩ hint names the selected app once the list has loaded
    @AppStorage("lightShelf") var lightShelf = false
    @AppStorage("panelStyle") var panelStyle = ""
    @AppStorage("shelfStyle") var shelfStyle = ""
    var style: PanelStyle { .from(own: shelfStyle, shared: panelStyle, lightShelf: lightShelf) }
    @FocusState var focused: Bool
    @FocusState var nameFocused: Bool

    var ink: Ink { style == .light ? lightInk : darkInk }
    func count(_ k: Kind) -> Int { store.clips.lazy.filter { $0.kind == k }.count }

    var body: some View {
        let items = m.results
        VStack(alignment: .leading, spacing: 12) {
            searchRow.frame(height: 36) // same height on every tab, never squeezed by a taller body (Glance)
            pillRow
            if m.mode == .shortcuts {
                ShortcutsRow(m: m)
            } else if m.mode == .glance && !m.query.isEmpty {
                glanceApps
            } else if m.mode == .glance {
                // The notch panel, on a faint card in the shelf's own style. Files dropped here go in the tray.
                NotchPanel(top: -6)
                    .frame(maxWidth: .infinity).frame(height: 112 + glanceExtra)
                    .background(ink.fg.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .onDrop(of: [.fileURL], isTargeted: $notch.dropTargeted) { notch.addFiles($0); return true }
                    .onAppear { notch.loadNextEvent() }
            } else if items.isEmpty {
                Text(emptyText).font(.system(size: 13)).foregroundStyle(ink.fg.opacity(0.4))
                    .frame(maxWidth: .infinity).frame(height: 112)
            } else {
                cards(items)
            }
            if m.previewing, m.mode == .clips, let sel = m.selected { PreviewPane(clip: sel, act: m.act) }
        }
        .padding(.horizontal, 18 + 14).padding(.top, 14).padding(.bottom, 16)
        .frame(width: shelfSize.width, height: m.shelfHeight, alignment: .top)
        .background { ShelfBackground(style: style, color: ink.bg) }
        .scaleEffect(x: m.shown ? 1 : 0.6, y: m.shown ? 1 : 0.1, anchor: .top)
        .opacity(m.shown ? 1 : 0)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: m.shown)
        .environment(\.ink, ink)
        .environment(\.colorScheme, style == .light ? .light : .dark)
        .onChange(of: m.shown) { _, s in if s { focused = true } }
        .onChange(of: m.naming) { _, n in if n != nil { nameFocused = true } else { focused = true } }
        .onAppear { focused = true }
    }

    // Glance while typing: matching apps, Return opens the selected one.
    @ViewBuilder var glanceApps: some View {
        let apps = m.appItems
        if let a = m.glanceAnswer {
            Text(a.shown).font(.system(size: 44, weight: .semibold, design: .rounded)).foregroundStyle(ink.fg)
                .textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity).frame(height: 112 + glanceExtra)
        } else if apps.isEmpty {
            Text("No apps match “\(m.query)”").font(.system(size: 13)).foregroundStyle(ink.fg.opacity(0.4))
                .frame(maxWidth: .infinity).frame(height: 112 + glanceExtra)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(apps.enumerated()), id: \.element) { j, app in
                            AppTile(url: app, selected: j == m.selection).id(app.path).onTapGesture { m.act { openApp(app) } }
                        }
                    }
                }
                .onChange(of: m.selection) { _, s in if apps.indices.contains(s) { withAnimation { proxy.scrollTo(apps[s].path) } } }
            }
            .frame(height: 112 + glanceExtra, alignment: .top)
        }
    }

    var emptyText: String {
        if store.clips.isEmpty { return "Copy something to get started" }
        if m.pinnedOnly && m.query.isEmpty { return "No favorites yet — press ⌘P or hover a card and click ★" }
        return "No matches"
    }

    @ViewBuilder var searchRow: some View {
        if let n = m.naming { nameRow(n) } else { queryRow }
    }

    func nameRow(_ n: Naming) -> some View {
        HStack(spacing: 8) {
            Image(systemName: { if case .clipTitle = n { return "character.cursor.ibeam" } else { return "folder.badge.plus" } }())
                .foregroundStyle(Color.accentColor)
            TextField("", text: $m.newName, prompt: Text(namePrompt(n)).foregroundStyle(ink.fg.opacity(0.4)))
                .textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).foregroundStyle(ink.fg)
                .focused($nameFocused).onSubmit { m.commitName() }
            chip("↩ save · esc cancel", symbol: "keyboard", color: .accentColor)
        }
    }

    // On a notched screen the row splits around the notch: search on the left, status and buttons on the right.
    var queryRow: some View {
        let notched = m.notchGap > 0
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(ink.fg.opacity(0.5))
                TextField("", text: $m.query, prompt: Text(m.mode == .shortcuts ? "Search tools and apps…" : m.mode == .glance ? "Open an app…" : notched ? "Search…" : "Search…  (try app:safari, type:image, today)").foregroundStyle(ink.fg.opacity(0.35)))
                    .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(ink.fg).focused($focused)
                if store.paused { Text("Paused").font(.caption).foregroundStyle(.orange) }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.red, lineWidth: 1.5).padding(-4).opacity(m.calcBadParens ? 1 : 0))
            .modifier(Shake(n: CGFloat(m.shakes)))
            .frame(maxWidth: notched ? .infinity : nil)
            if notched { Color.clear.frame(width: m.notchGap + 16) }
            HStack(spacing: 8) {
            if notched { Spacer(minLength: 0) }
            status.lineLimit(1)
            Button { m.pinned.toggle() } label: {
                Image(systemName: m.pinned ? "pin.fill" : "pin").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(m.pinned ? Color.orange : ink.fg.opacity(0.55)).frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).help(m.pinned ? "Unpin: close when you click elsewhere" : "Pin: keep the shelf open while you work in other apps")
            toolButton("folder.badge.plus", help: "New collection") { m.startNaming(.newCollection(nil)) }
            toolButton("square.grid.2x2", help: "Open all tools") { m.act { MainWindowController.shared.show(.home) } }
            toolButton("gearshape", help: "Settings (⌘,)") { m.onSettings() }
            }
            .frame(maxWidth: notched ? .infinity : nil)
        }
    }

    // Right side of the search row: the most relevant thing right now.
    @ViewBuilder var status: some View {
        if let a = m.glanceAnswer {
            chip(a.copied == nil ? a.shown : "\(a.shown)  ↩ copy", symbol: "equal.circle.fill", color: a.copied == nil ? .secondary : .accentColor)
        } else if m.calcBadParens {
            chip(parenBalance(m.query) > 0 ? "missing )" : "extra )", symbol: "exclamationmark.triangle.fill", color: .red)
        } else if m.mode == .glance {
            if m.appItems.indices.contains(m.selection) {
                chip("↩ open \(appDisplayName(m.appItems[m.selection]))", symbol: "app", color: .accentColor)
            }
        } else if m.mode == .shortcuts {
            if m.query.isEmpty {
                if m.notchGap == 0 { Text("1–9 run  ↩ open  drag to reorder  \(Shortcut.switchMode.label) next shelf").font(.system(size: 10.5)).foregroundStyle(ink.fg.opacity(0.3)) }
            } else if m.appItems.indices.contains(m.selection) {
                chip("↩ open \(appDisplayName(m.appItems[m.selection]))", symbol: "app", color: .accentColor)
            } else if let t = m.toolItems.indices.contains(m.selection - m.appItems.count) ? m.toolItems[m.selection - m.appItems.count] : nil {
                chip("↩ \(t.name)", symbol: t.symbol, color: t.category.color)
            }
        } else if !m.trusted {
            Button { openAccessibilitySettings() } label: { chip("Grant permission to auto-paste", symbol: "exclamationmark.triangle.fill", color: .orange) }
                .buttonStyle(.plain).help("Without Accessibility permission, picking a clip only copies it.")
        } else if store.undoAvailable {
            Button { store.undoDelete() } label: { chip("Deleted · ⌘Z to undo", symbol: "arrow.uturn.backward", color: .accentColor) }.buttonStyle(.plain)
        } else if !m.picked.isEmpty {
            chip("\(m.picked.count) selected · ↩ paste together · esc clear", symbol: "checkmark.circle.fill", color: .accentColor)
        } else if let t = matchingTools.first {
            chip("⌘↩ \(t.name)", symbol: t.symbol, color: t.category.color)
        } else if queue.active {
            chip(queue.items.isEmpty ? "Queue on · copy things to add them" : "Queue · \(queue.items.count) left · ⌘V pastes the next", symbol: "square.stack.3d.down.right.fill", color: .green)
        } else if m.notchGap == 0 {
            Text("↩ paste  ⌘-click multi  1–9 quick  space preview").font(.system(size: 10.5)).foregroundStyle(ink.fg.opacity(0.3))
        }
    }

    func toolButton(_ symbol: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink.fg.opacity(0.55))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help)
    }

    func chip(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 11, weight: .medium)).padding(.horizontal, 9).frame(height: 22)
            .background(color.opacity(0.2), in: Capsule()).foregroundStyle(color)
    }

    var matchingTools: [Tool] {
        m.query.trimmingCharacters(in: .whitespaces).count < 2 ? [] : Array(allTools.filter { $0.matches(m.query) }.prefix(8))
    }

    var modeSwitch: some View {
        HStack(spacing: 6) {
            let _ = shelfOrder // redraw when the order changes in Settings
            ForEach(ShelfMode.ordered) { mode in
                let pill = ModePill(title: mode.title, symbol: mode.symbol, selected: m.mode == mode) { m.mode = mode }
                switch mode {
                case .clips: pill.help("\(Shortcut.switchMode.label) moves to the next shelf tab · \(Shortcut.previousTab.label) \(Shortcut.nextTab.label) change clipboard tabs")
                case .shortcuts:
                    pill.help("Your tools — \(shortcutsHotkeyLabel) opens the shelf here. Drag tools in from the main window.")
                        .onDrop(of: [.text], isTargeted: nil) { providers in
                            loadToolID(providers) { id in
                                if !tools.favorites.contains(id) { tools.addShortcut(id); addedToast(id) }
                                m.mode = .shortcuts
                            }
                            return true
                        }
                case .glance: pill.help("What's playing, your next meeting, timers and the file tray — the same as hovering the notch. Type to open an app.")
                }
            }
            Rectangle().fill(ink.fg.opacity(0.15)).frame(width: 1, height: 20).padding(.horizontal, 2)
        }
        .fixedSize() // the hint text beside it gives way, never the tab names
    }

    @ViewBuilder var pillRow: some View {
        if m.mode == .glance {
            HStack(spacing: 6) {
                modeSwitch
                Text("Type to open an app · drop files here to park them").font(.system(size: 12)).foregroundStyle(ink.fg.opacity(0.45)).lineLimit(1)
                Spacer()
            }
            .frame(height: 30)
        } else if m.mode == .shortcuts {
            HStack(spacing: 6) {
                modeSwitch
                Text(m.query.isEmpty ? "Type to search tools and apps, or drag tools in from the main window" : "Tools and apps matching “\(m.query)” — hover a tool to add it")
                    .font(.system(size: 12)).foregroundStyle(ink.fg.opacity(0.45)).lineLimit(1)
                Spacer()
                Button { m.addingTool = true } label: {
                    Label("Add", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 26).background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain).help("Add a tool to your Shortcuts")
                .popover(isPresented: $m.addingTool, arrowEdge: .bottom) { ToolPicker() }
                Button { m.act { MainWindowController.shared.show(.home) } } label: {
                    Label("Browse Tools", systemImage: "square.grid.2x2").font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 26).background(ink.fg.opacity(0.1), in: Capsule()).foregroundStyle(ink.fg.opacity(0.85))
                }.buttonStyle(.plain)
            }
            .frame(height: 30)
        } else if matchingTools.isEmpty {
            filterRow
        } else {
            toolResultsRow
        }
    }

    var toolResultsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                modeSwitch
                Text("Tools").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.fg.opacity(0.45)).padding(.trailing, 2)
                ForEach(matchingTools, id: \.id) { t in
                    Pill(title: t.name, count: nil, selected: false, symbol: t.symbol) { m.act { launch(t) } }
                        .help(t.quick == nil ? "Open \(t.name)" : "Run \(t.name)")
                }
            }
        }
    }

    var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                modeSwitch
                IconPill(symbol: "star.fill", selected: m.pinnedOnly) { m.pinnedOnly.toggle() }
                    .help("Favorites — drop a card here to favorite it")
                    .onDrop(of: [UTType.item], isTargeted: nil) { _ in dropOn { id in if store.clips.first(where: { $0.id == id })?.pinned == false { store.togglePin(id) } } }
                Pill(title: "Queue", count: queue.active ? queue.items.count : nil, selected: queue.active, symbol: "square.stack.3d.down.right") { toggleQueue() }
                    .help(queue.active ? "Stop the paste queue" : "Paste queue: copy several things, then each ⌘V pastes the next. Picks (⌘-click) start the queue.")
                Pill(title: "History", count: store.clips.count, selected: m.isHistoryTab) { m.filter = nil; m.collection = nil; m.pinnedOnly = false }
                ForEach(m.visibleKinds, id: \.self) { k in
                    Pill(title: k.rawValue.capitalized + "s", count: count(k), selected: m.filter == k) { m.collection = nil; m.filter = k }
                }
                ForEach(store.collections, id: \.self) { collectionPill($0) }
            }
        }
    }

    func dropOn(_ f: (UUID) -> Void) -> Bool {
        guard let id = m.dragging else { return false }
        f(id)
        m.dragging = nil
        return true
    }

    func toggleQueue() {
        if queue.active { queue.stop(); return }
        let picks = m.pickedClips
        m.picked = []
        m.act { queue.start(with: picks) }
    }

    func collectionPill(_ name: String) -> some View {
        Pill(title: name, count: store.clips.lazy.filter { $0.collection == name }.count, selected: m.collection == name, dot: store.color(of: name)) {
            m.filter = nil; m.collection = name
        }
        .onDrop(of: [UTType.item], isTargeted: nil) { _ in dropOn { id in store.update(id) { $0.collection = name } } }
        .contextMenu {
            Button("Rename…") { m.startNaming(.renameCollection(name), initial: name) }
            Menu("Color") {
                ForEach(collectionPalette.indices, id: \.self) { i in
                    Button(paletteNames[i]) { store.collectionColors[name] = collectionPalette[i] }
                }
            }
            Button("Move Left") { store.moveCollection(name, by: -1) }.disabled(store.collections.first == name)
            Button("Move Right") { store.moveCollection(name, by: 1) }.disabled(store.collections.last == name)
            Divider()
            Button("Delete Collection", role: .destructive) { if m.collection == name { m.collection = nil }; store.deleteCollection(name) }
        }
    }

    func namePrompt(_ n: Naming) -> String {
        switch n {
        case .newCollection: return "Name the new collection…"
        case .renameCollection(let old): return "Rename “\(old)” to…"
        case .clipTitle: return "Title for this clip (leave empty to remove)…"
        }
    }

    func cards(_ items: [Clip]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, clip in card(clip, index: i) }
                }
            }
            .frame(height: 112)
            .onChange(of: m.selection) { _, s in if items.indices.contains(s) { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(items[s].id) } } }
        }
    }

    func badge(_ i: Int) -> String? {
        guard m.query.isEmpty else { return nil }
        if m.isHistoryTab { return i < 10 ? Shortcut.pasteRecent.label + "\((i + 1) % 10)" : nil }
        return i < 9 ? "\(i + 1)" : nil
    }

    func card(_ clip: Clip, index i: Int) -> some View {
        let drag: () -> NSItemProvider = { m.dragging = clip.id; return clipProvider(clip) }
        let drop = ReorderDrop(target: clip, m: m)
        let pickIndex = m.picked.firstIndex(of: clip.id).map { $0 + 1 }
        let actions = CardActions(
            favorite: { store.togglePin(clip.id) },
            preview: { m.selection = i; m.previewing = true },
            delete: { store.deleteByUser([clip]) })
        return Card(clip: clip, selected: i == m.selection && m.picked.isEmpty, badge: badge(i), picked: pickIndex, actions: actions, forceHover: m.forceHover == i)
            .id(clip.id)
            .onTapGesture {
                let flags = NSEvent.modifierFlags
                if flags.contains(.command) || !m.picked.isEmpty { m.togglePick(clip.id) } else { m.onPick(clip, flags.contains(.shift)) }
            }
            .onDrag(drag)
            .onDrop(of: [UTType.item], delegate: drop)
            .contextMenu { menu(clip, index: i) }
    }

    @ViewBuilder func menu(_ clip: Clip, index: Int) -> some View {
        Button("Paste") { m.onPick(clip, false) }
        Button("Paste as Plain Text") { m.onPick(clip, true) }
        if !m.picked.isEmpty { Button("Paste \(m.picked.count) Selected Together") { let c = m.pickedClips; m.picked = []; m.act { pasteMany(c) } } }
        Button(m.picked.contains(clip.id) ? "Deselect" : "Select for Multi-Paste") { m.togglePick(clip.id) }
        let actions = transforms(clip)
        if !actions.isEmpty {
            Menu(clip.kind == .color ? "Color Tools" : "Transform & Paste") {
                ForEach(actions, id: \.title) { a in Button("\(a.title)    \(String(a.result.prefix(28)))") { m.act { pasteText(a.result) } } }
            }
        }
        if clip.kind == .image { imageMenu(clip) }
        Button("Copy") { write(clip, plain: false); store.bump(clip.id) }
        if clip.kind == .file, case let files = clip.text.split(separator: "\n").map({ URL(fileURLWithPath: String($0)) }), files.contains(where: canConvertToMarkdown) {
            Button("Copy as Markdown") { m.act { copyAsMarkdown(files) } }
        }
        Button("Quick Look") { m.selection = index; m.previewing = true }
        Divider()
        Button(clip.title == nil ? "Add Title…" : "Rename…") { m.startNaming(.clipTitle(clip.id), initial: clip.title ?? "") }
        Button(clip.pinned ? "Remove from Favorites" : "Add to Favorites") { store.togglePin(clip.id) }
        Menu("Collection") {
            ForEach(store.collections, id: \.self) { name in
                Button { store.update(clip.id) { $0.collection = clip.collection == name ? nil : name } } label: {
                    if clip.collection == name { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
            if !store.collections.isEmpty { Divider() }
            Button("New Collection…") { m.startNaming(.newCollection(clip.id)) }
            if let c = clip.collection { Button("Remove from “\(c)”") { store.update(clip.id) { $0.collection = nil } } }
        }
        Divider()
        Button("Delete", role: .destructive) { store.deleteByUser(m.picked.contains(clip.id) ? m.pickedClips : [clip]); m.picked = [] }
    }

    @ViewBuilder func imageMenu(_ clip: Clip) -> some View {
        Menu("Image Tools") {
            if let o = clip.ocr { Button("Copy Text in Image") { copyText(o) } }
            if let s = pixelSize(clip) {
                Button("Paste at 50%  (\(Int(s.width / 2))×\(Int(s.height / 2)))") { m.act { pasteImage(clip, factor: 0.5) } }
                Button("Paste at 25%  (\(Int(s.width / 4))×\(Int(s.height / 4)))") { m.act { pasteImage(clip, factor: 0.25) } }
            }
            Divider()
            Button("Paste as PNG File") { m.act { pasteImageFile(clip, jpeg: false) } }
            Button("Paste as JPEG File") { m.act { pasteImageFile(clip, jpeg: true) } }
            Button("Copy as Base64 Data URL") { if let d = imageData(clip) { copyText("data:image/png;base64," + d.base64EncodedString()) } }
            Divider()
            Button("Save Image As…") { m.act { saveImageAs(clip) } }
        }
    }
}

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// One quick left-right wobble each time n goes up (animate the change to see it).
struct Shake: GeometryEffect {
    var n: CGFloat
    var animatableData: CGFloat { get { n } set { n = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: sin(n * .pi * 4) * 6, y: 0)) }
}
