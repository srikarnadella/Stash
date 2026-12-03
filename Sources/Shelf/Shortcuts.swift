// The shelf's Shortcuts mode: your chosen tools as big tiles. Built by dragging tools in from the main window
// (the shelf drops down to catch them), reordered by dragging tiles, removed with ✕, or added from the + picker.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ShelfMode { case clips, shortcuts }

// MARK: - Shortcut list (stored as ToolStore.favorites, in order)

extension ToolStore {
    func addShortcut(_ id: String, at index: Int? = nil) {
        guard tool(id) != nil else { return }
        favorites.removeAll { $0 == id }
        favorites.insert(id, at: min(index ?? favorites.count, favorites.count))
    }

    func removeShortcut(_ id: String) { favorites.removeAll { $0 == id } }

    func moveShortcut(_ id: String, before target: String) {
        guard let from = favorites.firstIndex(of: id), let to = favorites.firstIndex(of: target), from != to else { return }
        favorites.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }
}

// MARK: - Drag payload ("stash-tool:<id>" as text, so it also works between windows)

let toolDragPrefix = "stash-tool:"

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
        || (t.id == "record-audio" && AudioRecorder.shared.recording)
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
    @State private var hover = false

    var caption: String {
        if active { return "On · click to stop" }
        return tool.quick != nil ? "Runs instantly" : "Opens the tool"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: tool.symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
            Spacer(minLength: 0)
            Text(tool.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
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
        .frame(width: 150, height: 112, alignment: .topLeading)
        .background(LinearGradient(colors: [tool.category.color.opacity(hover ? 0.95 : 0.8), tool.category.color.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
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
    @State private var q = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search tools", text: $q).textFieldStyle(.roundedBorder)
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
            }
        }
        .padding(12)
        .frame(width: 300, height: 400)
    }
}

// MARK: - Drop handling

// Drop on a tile: reorder (when dragging a tile) or insert there (when dragging a tool in from the main window).
struct ShortcutDrop: DropDelegate {
    let target: String
    let m: PickerModel
    func dropEntered(info: DropInfo) {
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
    @Environment(\.ink) var ink

    var body: some View {
        let items = m.toolItems
        let editing = m.query.trimmingCharacters(in: .whitespaces).isEmpty
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, t in tile(t, index: i, editing: editing) }
                    if editing { AddTile() }
                    if editing && items.isEmpty {
                        Text("Drag tools here from the main window, or click Add tool.")
                            .font(.system(size: 12)).foregroundStyle(ink.fg.opacity(0.45)).frame(width: 260, alignment: .leading)
                    }
                }
            }
            .frame(height: 112)
            .onChange(of: m.selection) { _, s in if items.indices.contains(s) { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(items[s].id) } } }
        }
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
            .contextMenu {
                Button(t.quick == nil ? "Open" : isToolActive(t) ? "Stop" : "Run") { m.act { launch(t) } }
                Button("Open in Stash") { m.act { MainWindowController.shared.show(.tool(t.id)) } }
                Divider()
                if store.favorites.contains(t.id) { Button("Remove from Shortcuts") { store.removeShortcut(t.id) } }
                else { Button("Add to Shortcuts") { store.addShortcut(t.id); addedToast(t.id) } }
            }
    }

    func chip(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 9).frame(height: 22)
            .background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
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
