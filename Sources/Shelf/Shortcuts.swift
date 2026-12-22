// The shelf's Shortcuts mode: your chosen tools as big tiles. Built by dragging tools in from the main window
// (the shelf drops down to catch them), reordered by dragging tiles, removed with ✕, or added from the + picker.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ShelfMode: String, CaseIterable, Identifiable { // glance: the notch panel (song, next meeting, timers, tray)
    case clips, shortcuts, glance
    var id: String { rawValue }
    var title: String { switch self { case .clips: "Clipboard"; case .shortcuts: "Shortcuts"; case .glance: "Glance" } }
    var symbol: String { switch self { case .clips: "doc.on.clipboard"; case .shortcuts: "square.grid.2x2.fill"; case .glance: "rectangle.topthird.inset.filled" } }
    // The order of the tabs in the shelf and for Tab, set in Settings as "glance,clips,shortcuts".
    static var ordered: [ShelfMode] {
        let saved = (UserDefaults.standard.string(forKey: "shelfOrder") ?? "").split(separator: ",").compactMap { ShelfMode(rawValue: String($0)) }
        var seen = Set<ShelfMode>()
        return (saved + allCases).filter { seen.insert($0).inserted }
    }
    static func saveOrder(_ o: [ShelfMode]) { UserDefaults.standard.set(o.map(\.rawValue).joined(separator: ","), forKey: "shelfOrder") }
}
let glanceExtra: CGFloat = 34 // the shelf is this much taller on the Glance tab

// MARK: - Shortcut list (stored as ToolStore.favorites, in order)

extension ToolStore {
    func addShortcut(_ id: String, at index: Int? = nil) {
        guard tool(id) != nil else { return }
        favorites.removeAll { $0 == id }
        favorites.insert(id, at: min(index ?? favorites.count, favorites.count))
    }

    func removeShortcut(_ id: String) { favorites.removeAll { $0 == id } }

    func look(_ id: String, _ key: String) -> String? { looks[id]?[key].flatMap { $0.isEmpty ? nil : $0 } }
    func setLook(_ id: String, _ key: String, _ value: String?) {
        var l = looks[id] ?? [:]
        l[key] = value?.isEmpty == true ? nil : value
        looks[id] = l.isEmpty ? nil : l
    }
    func color(_ t: Tool) -> Color { look(t.id, "color").flatMap(parseColor) ?? t.category.color }
    func symbol(_ t: Tool) -> String { look(t.id, "symbol") ?? t.symbol }
    func name(_ t: Tool) -> String { look(t.id, "name") ?? t.name }
    func wide(_ id: String) -> Bool { (look(id, "size") ?? (id == playerID ? "wide" : "normal")) == "wide" }

    func moveShortcut(_ id: String, before target: String) {
        guard let from = favorites.firstIndex(of: id), let to = favorites.firstIndex(of: target), from != to else { return }
        favorites.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }
}

// MARK: - Drag payload ("stash-tool:<id>" as text, so it also works between windows)

let toolDragPrefix = "stash-tool:"
let playerID = "now-playing" // the music player's id when dragging it around and in ToolStore.looks

func toolItemProvider(_ id: String) -> NSItemProvider { NSItemProvider(object: (toolDragPrefix + id) as NSString) }

func loadToolID(_ providers: [NSItemProvider], _ done: @escaping (String) -> Void) {
    guard let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
    _ = p.loadObject(ofClass: NSString.self) { obj, _ in
        guard let s = obj as? String, s.hasPrefix(toolDragPrefix) else { return }
        let id = String(s.dropFirst(toolDragPrefix.count))
        DispatchQueue.main.async { done(id) }
    }
}

// Dragging a tool in the main window drops the shelf down in Shortcuts mode so there's somewhere to drop it.
func beginToolDrag() { DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.showForDrop() } }

func addedToast(_ id: String) { if let t = tool(id) { toast("Added \(t.name) to Shortcuts", symbol: "square.grid.2x2.fill") } }

func isToolActive(_ t: Tool) -> Bool {
    (t.id == "record-screen" && ScreenRecorder.shared.recording) || (t.id == "screen-camera" && CameraScreenRecorder.shared.recording) || (t.id == "stay-awake" && Caffeine.shared.active)
        || (t.id == "record-audio" && AudioRecorder.shared.recording) || (t.id == "camera-mirror" && CameraMirror.shared.on)
}

// MARK: - Tiles

struct ShortcutTile: View {
    let tool: Tool
    let selected: Bool
    let badge: String?
    let active: Bool
    let inShortcuts: Bool
    let editable: Bool
    let remove: () -> Void
    let add: () -> Void
    @ObservedObject var store = ToolStore.shared
    @State private var hover = false

    var caption: String {
        if active { return "On · click to stop" }
        return tool.quick != nil ? "Runs instantly" : "Opens the tool"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: store.symbol(tool)).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
            Spacer(minLength: 0)
            Text(store.name(tool)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
            HStack(spacing: 4) {
                if tool.quick != nil { Image(systemName: active ? "circle.fill" : "bolt.fill").font(.system(size: 8)).foregroundStyle(active ? .red : .yellow) }
                Text(caption).font(.system(size: 10)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 0)
                if let badge {
                    Text(badge).font(.system(size: 10, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.3), in: Capsule()).foregroundStyle(.white.opacity(0.9))
                }
            }
        }
        .padding(10)
        .frame(width: store.wide(tool.id) ? 310 : 150, height: 112, alignment: .topLeading)
        .background(LinearGradient(colors: [store.color(tool).opacity(hover ? 0.95 : 0.8), store.color(tool).opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : active ? .red.opacity(0.8) : .white.opacity(0.1), lineWidth: selected || active ? 2.5 : 1))
        .overlay(alignment: .topTrailing) {
            if hover && editable && inShortcuts {
                cornerButton("xmark", help: "Remove from Shortcuts", remove)
            } else if hover && !inShortcuts {
                cornerButton("plus", help: "Add to Shortcuts", add)
            } else if inShortcuts && !editable {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white.opacity(0.8)).padding(8)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }

    func cornerButton(_ symbol: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(.black.opacity(0.55), in: Circle())
        }.buttonStyle(.plain).help(help).padding(6)
    }
}

struct AddTile: View {
    @Environment(\.ink) var ink
    @State private var picking = false
    var body: some View {
        Button { picking = true } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 22, weight: .semibold))
                Text("Add tool").font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(ink.fg.opacity(0.6))
            .frame(width: 150, height: 112)
            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).foregroundStyle(ink.fg.opacity(0.25)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $picking, arrowEdge: .bottom) { ToolPicker() }
    }
}

// Searchable list of every tool; click to add or remove.
struct ToolPicker: View {
    @ObservedObject var store = ToolStore.shared
    @AppStorage("playerHidden") var playerHidden = false
    @State private var q = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search tools", text: $q).textFieldStyle(.roundedBorder)
            Toggle(isOn: Binding(get: { !playerHidden }, set: { playerHidden = !$0 })) {
                Label("Music player tile (while something plays)", systemImage: "music.note").font(.system(size: 12.5))
            }.toggleStyle(.checkbox)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ToolCategory.allCases) { cat in
                        let ts = allTools.filter { $0.category == cat && (q.isEmpty || $0.matches(q)) }
                        if !ts.isEmpty {
                            Text(cat.rawValue).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8)
                            ForEach(ts, id: \.id) { t in
                                let added = store.favorites.contains(t.id)
                                Button { added ? store.removeShortcut(t.id) : store.addShortcut(t.id) } label: {
                                    HStack(spacing: 8) {
                                        ToolIcon(symbol: t.symbol, color: t.category.color, size: 22)
                                        Text(t.name).font(.system(size: 12.5))
                                        Spacer()
                                        Image(systemName: added ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(added ? Color.accentColor : .secondary)
                                    }
                                    .padding(.vertical, 3).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.trailing, 14) // room for the scroll bar, which would otherwise sit on the + buttons
            }
        }
        .padding(12)
        .frame(width: 300, height: 400)
        .matchesShelf()
    }
}

// Popovers get their own window. Without this its glass follows the Mac's appearance while the text follows the
// shelf's, so a dark shelf over a white page gave white text on light glass.
struct ShelfScheme: ViewModifier {
    @AppStorage("lightShelf") var lightShelf = false
    @AppStorage("panelStyle") var panelStyle = ""
    @AppStorage("shelfStyle") var shelfStyle = ""
    func body(content: Content) -> some View {
        let scheme: ColorScheme = PanelStyle.from(own: shelfStyle, shared: panelStyle, lightShelf: lightShelf) == .light ? .light : .dark
        return content.environment(\.colorScheme, scheme).preferredColorScheme(scheme)
    }
}
extension View { func matchesShelf() -> some View { modifier(ShelfScheme()) } }

// MARK: - Drop handling

// Drop on a tile: reorder (when dragging a tile) or insert there (when dragging a tool in from the main window).
struct ShortcutDrop: DropDelegate {
    let target: String
    let m: PickerModel
    func dropEntered(info: DropInfo) {
        if m.draggingTool == playerID, let i = ToolStore.shared.favorites.firstIndex(of: target) {
            withAnimation(.easeOut(duration: 0.15)) { UserDefaults.standard.set(i, forKey: "playerSlot") }
            return
        }
        guard let d = m.draggingTool, d != target, ToolStore.shared.favorites.contains(d), ToolStore.shared.favorites.contains(target) else { return }
        withAnimation(.easeOut(duration: 0.15)) { ToolStore.shared.moveShortcut(d, before: target) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        if m.draggingTool == nil || !ToolStore.shared.favorites.contains(m.draggingTool!) {
            loadToolID(info.itemProviders(for: [.text])) { id in
                let isNew = !ToolStore.shared.favorites.contains(id)
                ToolStore.shared.addShortcut(id, at: ToolStore.shared.favorites.firstIndex(of: target))
                if isNew { addedToast(id) }
            }
        }
        m.draggingTool = nil
        return true
    }
}

// MARK: - The shelf's Shortcuts row

struct ShortcutsRow: View {
    @ObservedObject var m: PickerModel
    @ObservedObject var store = ToolStore.shared
    @ObservedObject var recorder = ScreenRecorder.shared
    @ObservedObject var caffeine = Caffeine.shared
    @ObservedObject var np = NowPlaying.shared
    @ObservedObject var mirror = CameraMirror.shared // so its tile shows "On" while open
    @ObservedObject var apps = InstalledApps.shared   // redraw once the app list has loaded
    @AppStorage("playerSlot") var playerSlot = -1 // -1: the middle of the row
    @AppStorage("playerHidden") var playerHidden = false
    @AppStorage("playerStyle") var playerStyle = PlayerStyle.art
    @State private var customizing: String?
    @State private var rowWidth: CGFloat = 0
    @State private var addShown = false
    @Environment(\.ink) var ink

    var body: some View {
        let items = m.toolItems
        let editing = m.query.trimmingCharacters(in: .whitespaces).isEmpty
        let media = editing && !np.title.isEmpty && !playerHidden
        let slot = playerSlot < 0 ? items.count / 2 : min(playerSlot, items.count)
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    // The tiles fill at least the visible width, so Add tool always starts just past the right edge
                    // and only comes into view (fading in) when you scroll right.
                    HStack(spacing: 10) {
                        // While searching, matching apps come first, so typing a name and pressing Return opens it.
                        let apps = m.appItems
                        ForEach(Array(apps.enumerated()), id: \.element) { j, app in
                            AppTile(url: app, selected: j == m.selection).id(app.path)
                                .onTapGesture { m.act { openApp(app) } }
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
                            if media && i == slot { player(slot, count: items.count) }
                            tile(t, index: apps.count + i, editing: editing)
                        }
                        if media && slot == items.count { player(slot, count: items.count) }
                        if editing && items.isEmpty {
                            AddTile()
                            Text("Drag tools here from the main window, or click Add tool.")
                                .font(.system(size: 12)).foregroundStyle(ink.fg.opacity(0.45)).frame(width: 260, alignment: .leading)
                        }
                    }
                    .frame(minWidth: rowWidth, alignment: .leading)
                    if editing && !items.isEmpty {
                        AddTile().opacity(addShown ? 1 : 0).scaleEffect(addShown ? 1 : 0.9).animation(.easeOut(duration: 0.2), value: addShown)
                    }
                }
            }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.containerSize.width }) { _, w in rowWidth = w }
            .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.x + $0.containerSize.width > $0.contentSize.width - 150 }) { _, end in addShown = end }
            .frame(height: 112)
            .onChange(of: m.selection) { _, s in
                let ids = m.appItems.map(\.path) + items.map(\.id)
                if ids.indices.contains(s) { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(ids[s]) } }
            }
        }
        .onAppear { if isMock, let id = ProcessInfo.processInfo.environment["MOCK_EDIT"] { customizing = id } } // screenshot of the editor
        // Dropping in empty space adds to the end.
        .onDrop(of: [.text], isTargeted: $m.dropTargeted) { providers in
            loadToolID(providers) { id in
                let isNew = !store.favorites.contains(id)
                store.addShortcut(id)
                if isNew { addedToast(id) }
            }
            m.draggingTool = nil
            return true
        }
        .overlay {
            if m.dropTargeted && m.draggingTool == nil {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .overlay(alignment: .trailing) { chip("Drop to add", symbol: "plus.circle.fill").padding(10) }
                    .allowsHitTesting(false)
            }
        }
    }

    func tile(_ t: Tool, index i: Int, editing: Bool) -> some View {
        let drag: () -> NSItemProvider = { m.draggingTool = t.id; return toolItemProvider(t.id) }
        return ShortcutTile(tool: t, selected: i == m.selection, badge: editing && i < 9 ? "\(i + 1)" : nil, active: isToolActive(t),
                            inShortcuts: store.favorites.contains(t.id), editable: editing,
                            remove: { store.removeShortcut(t.id) }, add: { store.addShortcut(t.id); addedToast(t.id) })
            .id(t.id)
            .onTapGesture { m.act { launch(t) } }
            .onDrag(drag)
            .onDrop(of: [.text], delegate: ShortcutDrop(target: t.id, m: m))
            .popover(isPresented: editorBinding(t.id), arrowEdge: .bottom) { TileEditor(id: t.id, tool: t) }
            .contextMenu {
                Button(t.quick == nil ? "Open" : isToolActive(t) ? "Stop" : "Run") { m.act { launch(t) } }
                Button("Open in Stash") { m.act { MainWindowController.shared.show(.tool(t.id)) } }
                Button("Customize Tile…") { customizing = t.id }
                Divider()
                if store.favorites.contains(t.id) { Button("Remove from Shortcuts") { store.removeShortcut(t.id) } }
                else { Button("Add to Shortcuts") { store.addShortcut(t.id); addedToast(t.id) } }
            }
    }

    func editorBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { customizing == id }, set: { if !$0 { customizing = nil } })
    }

    func player(_ slot: Int, count: Int) -> some View {
        NowPlayingTile(wide: store.wide(playerID))
            .id(playerID)
            .onDrag { m.draggingTool = playerID; return toolItemProvider(playerID) }
            .popover(isPresented: editorBinding(playerID), arrowEdge: .bottom) { TileEditor(id: playerID, tool: nil) }
            .contextMenu {
                Picker("View", selection: $playerStyle) { ForEach(PlayerStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                Button("Open \(np.player)") { np.openApp() }
                Button("Customize Tile…") { customizing = playerID }
                Button("Move Left") { playerSlot = max(slot - 1, 0) }.disabled(slot == 0)
                Button("Move Right") { playerSlot = min(slot + 1, count) }.disabled(slot >= count)
                Divider()
                Button("Hide Music Player") { playerHidden = true }
            }
    }

    func chip(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 9).frame(height: 22)
            .background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
    }
}

// MARK: - Customizing a tile: size, name, colour and icon

struct TileEditor: View {
    let id: String
    let tool: Tool? // nil for the music player, which only changes size
    @ObservedObject var store = ToolStore.shared
    static let colors = collectionPalette + ["#8E8E93", "#3A3A3C"]
    static let symbols = ["bolt.fill", "star.fill", "heart.fill", "flame.fill", "sparkles", "wand.and.stars", "paintbrush.fill",
                          "camera.fill", "video.fill", "mic.fill", "music.note", "doc.fill", "folder.fill", "link", "lock.fill",
                          "key.fill", "terminal.fill", "hammer.fill", "gearshape.fill", "cup.and.saucer.fill", "moon.fill", "sun.max.fill", "leaf.fill",
                          "globe", "paperplane.fill", "tray.fill", "scissors", "qrcode", "timer", "gamecontroller.fill", "cart.fill"]

    func binding(_ key: String, default value: String = "") -> Binding<String> {
        Binding(get: { store.look(id, key) ?? value }, set: { store.setLook(id, key, $0 == value ? nil : $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Size", selection: binding("size", default: id == playerID ? "wide" : "normal")) {
                Text("Normal").tag("normal"); Text("Wide").tag("wide")
            }.pickerStyle(.segmented)
            if let tool {
                TextField(tool.name, text: binding("name")).textFieldStyle(.roundedBorder)
                Text("Colour").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    swatch(nil, tool.category.color)
                    ForEach(Self.colors, id: \.self) { swatch($0, parseColor($0) ?? .gray) }
                }
                Text("Icon").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 4), count: 8), spacing: 4) {
                    ForEach([tool.symbol] + Self.symbols, id: \.self) { s in
                        Button { store.setLook(id, "symbol", s == tool.symbol ? nil : s) } label: {
                            Image(systemName: s).font(.system(size: 13)).frame(width: 28, height: 28)
                                .background(store.symbol(tool) == s ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }
                TextField("Or any SF Symbol name", text: binding("symbol")).textFieldStyle(.roundedBorder).font(.system(size: 11))
            }
            Button("Reset Tile") { store.looks[id] = nil }.disabled(store.looks[id] == nil)
        }
        .padding(14)
        .frame(width: 300)
        .matchesShelf()
    }

    func swatch(_ hex: String?, _ color: Color) -> some View {
        let on = store.look(id, "color") == hex
        return Button { store.setLook(id, "color", hex) } label: {
            Circle().fill(color).frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.white, lineWidth: on ? 2 : 0)).overlay(Circle().strokeBorder(.black.opacity(0.2)))
        }.buttonStyle(.plain).help(hex ?? "Category colour")
    }
}

// MARK: - Main window: the Shortcuts card on Home (drop tools here too, drag to reorder)

private var mainDragging: String?

struct ShortcutsCard: View {
    @ObservedObject var store = ToolStore.shared
    @State private var targeted = false

    var body: some View {
        CardBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Shortcuts").font(.system(size: 15, weight: .semibold))
                    Text("\(store.favorites.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button { (NSApp.delegate as? AppDelegate)?.show(mode: .shortcuts) } label: { Image(systemName: "rectangle.topthird.inset.filled") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Open Shortcuts in the shelf")
                }
                Text("In the shelf with \(shortcutsHotkeyLabel). Drag tools here or onto the shelf.").font(.system(size: 11)).foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(store.favorites.compactMap(tool), id: \.id) { t in row(t) }
                    }
                }
                if store.favorites.isEmpty {
                    Text("Drag any tool card here.").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5])).opacity(targeted ? 1 : 0))
        .onDrop(of: [.text], isTargeted: $targeted) { providers in
            loadToolID(providers) { id in
                if !store.favorites.contains(id) { store.addShortcut(id); addedToast(id) }
            }
            mainDragging = nil
            return true
        }
    }

    func row(_ t: Tool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(.tertiary)
            ToolIcon(symbol: t.symbol, color: t.category.color, size: 22)
            Button { MainModel.shared.go(.tool(t.id)) } label: { Text(t.name).font(.system(size: 12.5)) }.buttonStyle(.plain)
            Spacer()
            Button { store.removeShortcut(t.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove from Shortcuts")
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onDrag { mainDragging = t.id; return toolItemProvider(t.id) }
        .onDrop(of: [.text], delegate: CardRowDrop(target: t.id))
    }
}

struct CardRowDrop: DropDelegate {
    let target: String
    func dropEntered(info: DropInfo) {
        guard let d = mainDragging, d != target else { return }
        withAnimation(.easeOut(duration: 0.15)) { ToolStore.shared.moveShortcut(d, before: target) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        if mainDragging == nil {
            loadToolID(info.itemProviders(for: [.text])) { id in
                let isNew = !ToolStore.shared.favorites.contains(id)
                ToolStore.shared.addShortcut(id, at: ToolStore.shared.favorites.firstIndex(of: target))
                if isNew { addedToast(id) }
            }
        }
        mainDragging = nil
        return true
    }
}

// MARK: - Apps in the Shortcuts search

// Apps in the Applications folders (and one folder down, for suites), re-read each time the shelf opens.
final class InstalledApps: ObservableObject {
    static let shared = InstalledApps()
    @Published var all: [URL] = []
    var bundleIDs: [URL: String] = [:] // lowercased, so "vscode" finds Visual Studio Code (com.microsoft.VSCode)

    func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let roots = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                         fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
            var seen = Set<String>(), apps: [URL] = []
            for root in roots {
                for name in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
                    let u = URL(fileURLWithPath: root).appendingPathComponent(name)
                    let found = u.pathExtension == "app" ? [u]
                        : ((try? fm.contentsOfDirectory(atPath: u.path)) ?? []).filter { $0.hasSuffix(".app") }.map { u.appendingPathComponent($0) }
                    // Background-only helpers (URL handlers, agents) have no window to open.
                    for a in found where !isBackgroundOnly(a) && seen.insert(appDisplayName(a)).inserted { apps.append(a) }
                }
            }
            let ids = Dictionary(apps.compactMap { a in Bundle(url: a)?.bundleIdentifier.map { (a, $0.lowercased()) } }) { x, _ in x }
            DispatchQueue.main.async { self.bundleIDs = ids; self.all = apps }
        }
    }

    // Names that start with the search first, then names that contain it, then apps found by their bundle ID.
    func matching(_ query: String) -> [URL] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let ranked: [(URL, Int, String)] = all.compactMap { a in
            let name = appDisplayName(a).lowercased()
            let rank = name.hasPrefix(q) ? 0 : name.contains(q) ? 1 : bundleIDs[a]?.contains(q) == true ? 2 : nil
            return rank.map { (a, $0, name) }
        }
        return Array(ranked.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.prefix(12).map(\.0))
    }
}

func isBackgroundOnly(_ app: URL) -> Bool {
    let v = Bundle(url: app)?.object(forInfoDictionaryKey: "LSBackgroundOnly")
    return (v as? Bool) == true || (v as? String) == "1" || (v as? String)?.lowercased() == "true"
}

func appDisplayName(_ u: URL) -> String { FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "") }
func openApp(_ u: URL) { NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration()) }

struct AppTile: View {
    let url: URL
    let selected: Bool
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 34, height: 34)
            Spacer(minLength: 0)
            Text(appDisplayName(url)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
            Text("Opens the app").font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(10)
        .frame(width: 150, height: 112, alignment: .topLeading)
        .background(Color.white.opacity(hover ? 0.16 : 0.1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Color.accentColor : .white.opacity(0.1), lineWidth: selected ? 2.5 : 1))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}
