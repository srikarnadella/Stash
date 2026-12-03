// The main app window (Toolbox-style): category bar + search in the title bar, a bento home, category grids and tool pages.
// Also: the small confirmation HUD ("toast") that quick actions from the shelf use.
import AppKit
import SwiftUI

// MARK: - Window

final class MainWindowController: NSObject, NSWindowDelegate {
    static let shared = MainWindowController()
    var window: NSWindow?

    func show(_ route: Route? = nil) {
        if let route { MainModel.shared.go(route) }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = "Stash"
            w.isMovableByWindowBackground = false
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(windowBG)
            w.minSize = NSSize(width: 980, height: 640)
            // Open on whatever Space you're on, including next to a full-screen app.
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            w.toolbar = NSToolbar()
            w.toolbarStyle = .unified
            w.delegate = self
            w.contentView = NSHostingView(rootView: MainView())
            // On top of the whole title bar area (so nothing intercepts its clicks), starting right of the window buttons.
            if let container = w.standardWindowButton(.closeButton)?.superview?.superview {
                let bar = NSHostingView(rootView: TopBar().environment(\.colorScheme, .dark))
                bar.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(bar, positioned: .above, relativeTo: nil)
                NSLayoutConstraint.activate([
                    bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 80), bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    bar.topAnchor.constraint(equalTo: container.topAnchor), bar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                ])
            }
            w.center()
            w.setFrameAutosaveName("StashMain")
            window = w
        }
        // Stash stays a menu-bar app (no Dock icon): switching app modes on the fly makes macOS take focus away
        // and refuse to give it back, so the window wouldn't come forward.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

}

// From the shelf hot bar: one-click tools run right away, the rest open in the main window.
func launch(_ t: Tool) {
    if let quick = t.quick {
        ToolStore.shared.touch(t.id)
        quick()
    } else {
        MainWindowController.shared.show(.tool(t.id))
    }
}

// MARK: - Toast (confirmation for quick actions)

private var toastPanel: NSPanel?
private var toastWork: DispatchWorkItem?

func toast(_ text: String, symbol: String = "checkmark.circle.fill") {
    DispatchQueue.main.async {
        let view = HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
            Text(text).font(.system(size: 13, weight: .semibold))
        }
        .padding(.horizontal, 16).frame(height: 38)
        .background(.black.opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .foregroundStyle(.white)
        .fixedSize()

        let panel = toastPanel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .statusBar
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            toastPanel = p
            return p
        }()
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        panel.contentView = host
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 14, width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        toastWork?.cancel()
        let work = DispatchWorkItem { NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; panel.animator().alphaValue = 0 }) { panel.orderOut(nil) } }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }
}

// MARK: - Root view

struct MainView: View {
    @ObservedObject var m = MainModel.shared

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(.white.opacity(0.04))
            Group {
                if !m.search.isEmpty {
                    SearchResults(query: m.search)
                } else {
                    switch m.route {
                    case .home: HomeView()
                    case .category(let c): CategoryView(category: c)
                    case .tool(let id):
                        if let t = tool(id) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 18) { ToolHeader(tool: t); t.view() }
                                    .padding(.horizontal, 28).padding(.vertical, 22)
                            }
                            .id(id) // fresh state per tool
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(windowBG)
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 980, minHeight: 640)
    }
}

// Behind the top bar's controls: dragging moves the window, double-clicking zooms it (like a normal title bar).
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with e: NSEvent) {
            if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) }
        }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct TopBar: View {
    @ObservedObject var m = MainModel.shared

    var selectedCategory: ToolCategory? {
        switch m.route {
        case .category(let c): return c
        case .tool(let id): return tool(id)?.category
        case .home: return nil
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { m.goBack() } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).frame(width: 26, height: 26) }
                .buttonStyle(.plain).foregroundStyle(m.back.isEmpty ? .tertiary : .secondary).disabled(m.back.isEmpty)
                .keyboardShortcut("[", modifiers: .command)
            Spacer()
            HStack(spacing: 2) {
                tab("All", selected: m.route == .home) { m.go(.home) }
                ForEach(ToolCategory.allCases) { c in tab(c.rawValue, selected: selectedCategory == c) { m.go(.category(c)) } }
            }
            .padding(3)
            .background(.white.opacity(0.06), in: Capsule())
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search tools", text: $m.search).textFieldStyle(.plain)
                if !m.search.isEmpty { Button { m.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10).frame(width: 210, height: 30)
            .background(.white.opacity(0.06), in: Capsule())
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .background(WindowDragArea())
    }

    func tab(_ title: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium))
                .padding(.horizontal, 13).frame(height: 26)
                .background(selected ? Color.white.opacity(0.16) : .clear, in: Capsule())
                .foregroundStyle(selected ? .primary : .secondary)
        }.buttonStyle(.plain)
    }
}

// MARK: - Home (bento)

struct HomeView: View {
    @ObservedObject var store = ToolStore.shared
    @ObservedObject var clips = Store.shared
    @State private var featured = 0

    var suggestions: [Tool] { allTools.filter { store.uses[$0.id] == nil && $0.quick == nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(allTools.count) tools").font(.system(size: 12)).foregroundStyle(.secondary)
                        Text("Every tool, \(Text("right on your Mac.").foregroundStyle(.secondary))").font(.system(size: 32, weight: .bold))
                    }
                    Spacer()
                    if !store.recent.isEmpty {
                        HStack(spacing: 6) {
                            Text("Recent").font(.system(size: 12)).foregroundStyle(.secondary)
                            ForEach(store.recent.prefix(4).compactMap(tool), id: \.id) { t in
                                Button { MainModel.shared.go(.tool(t.id)) } label: {
                                    Label(t.name, systemImage: t.symbol).font(.system(size: 12, weight: .medium))
                                        .padding(.horizontal, 10).frame(height: 26).background(.white.opacity(0.08), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }

                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        featuredCard.gridCellColumns(2)
                        savedCard
                        ShortcutsCard()
                    }
                    .frame(height: 290)
                    GridRow {
                        CategoryCard(category: .docs, columns: 2).gridCellColumns(2)
                        CategoryCard(category: .images, columns: 2).gridCellColumns(2)
                    }
                    GridRow {
                        CategoryCard(category: .video, columns: 2).gridCellColumns(2)
                        clipboardCard
                        CategoryCard(category: .audio, columns: 1)
                    }
                    GridRow {
                        CategoryCard(category: .mac, columns: 2).gridCellColumns(2)
                        CategoryCard(category: .files, columns: 1)
                        CategoryCard(category: .developer, columns: 1)
                    }
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
        }
    }

    @ViewBuilder var featuredCard: some View {
        let list = suggestions.isEmpty ? allTools : suggestions
        let t = list[featured % list.count]
        CardBox(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(suggestions.isEmpty ? "Try this" : "Try this · New to you").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button { featured = (featured + list.count - 1) % list.count } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain)
                    Button { featured += 1 } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain)
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(t.name).font(.system(size: 28, weight: .bold))
                        Text(t.summary).font(.system(size: 13)).foregroundStyle(.secondary)
                        Spacer()
                        HStack {
                            Label(t.category.rawValue, systemImage: t.category.symbol).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
                            Spacer()
                            PrimaryButton(title: "Open \(t.name)") { MainModel.shared.go(.tool(t.id)) }.frame(width: 220)
                        }
                    }
                    ZStack {
                        RoundedRectangle(cornerRadius: 22).fill(LinearGradient(colors: [t.category.color.opacity(0.5), t.category.color.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: t.symbol).font(.system(size: 64, weight: .light)).foregroundStyle(.white.opacity(0.9))
                    }
                    .frame(width: 200)
                }
            }
        }
    }

    var savedCard: some View {
        let week = store.week, total = Int64(week.reduce(0, +))
        let (v, u) = total > 0 ? bytesParts(total) : ("0", "MB")
        let peak = max(week.max() ?? 0, 1)
        let days = (0..<7).reversed().map { Calendar.current.date(byAdding: .day, value: -$0, to: Date())! }
        return CardBox {
            VStack(alignment: .leading, spacing: 6) {
                Label("This week", systemImage: "bolt.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(.green)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(v).font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text(u).font(.system(size: 14)).foregroundStyle(.secondary)
                }
                Text("saved by compressing files").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(0..<7, id: \.self) { i in
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3).fill(week[i] > 0 ? Color.green : .white.opacity(0.12))
                                .frame(width: 12, height: max(4, 60 * week[i] / peak))
                            Text(days[i].formatted(.dateTime.weekday(.narrow))).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    var clipboardCard: some View {
        CardBox {
            VStack(alignment: .leading, spacing: 8) {
                Label("Clipboard", systemImage: "doc.on.clipboard").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(clips.clips.count)").font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text("clips").foregroundStyle(.secondary)
                }
                Text("Open the shelf anywhere with \(hotkeyLabel)").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                SecondaryButton(title: "Open Shelf", symbol: "rectangle.topthird.inset.filled") { (NSApp.delegate as? AppDelegate)?.show() }
            }
        }
    }
}

struct CategoryCard: View {
    let category: ToolCategory
    var columns = 2

    var body: some View {
        let tools = allTools.filter { $0.category == category }
        CardBox {
            VStack(alignment: .leading, spacing: 10) {
                Button { MainModel.shared.go(.category(category)) } label: {
                    HStack(alignment: .top) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(category.rawValue).font(.system(size: 16, weight: .semibold))
                            Text("\(tools.count) tools").font(.system(size: 11)).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        ToolIcon(symbol: category.symbol, color: category.color, size: 30)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show all \(category.rawValue) tools")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns), alignment: .leading, spacing: 6) {
                    ForEach(tools.prefix(columns == 2 ? 12 : 7), id: \.id) { t in
                        Button { MainModel.shared.go(.tool(t.id)) } label: {
                            Text(t.name).font(.system(size: 12.5)).foregroundStyle(.primary.opacity(0.85)).lineLimit(1)
                        }.buttonStyle(.plain)
                        .onDrag { beginToolDrag(); return toolItemProvider(t.id) }
                    }
                }
                if tools.count > (columns == 2 ? 12 : 7) {
                    Button("\(tools.count - (columns == 2 ? 12 : 7)) more") { MainModel.shared.go(.category(category)) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Category grid + search

struct ToolCard: View {
    let tool: Tool
    @ObservedObject var store = ToolStore.shared
    @State private var hover = false

    var body: some View {
        Button { MainModel.shared.go(.tool(tool.id)) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: [tool.category.color.opacity(hover ? 0.5 : 0.38), tool.category.color.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 118)
                        .overlay(Image(systemName: tool.symbol).font(.system(size: 40, weight: .light)).foregroundStyle(.white.opacity(0.92)))
                    if let n = store.uses[tool.id] {
                        Text("\(n)× used").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.black.opacity(0.35), in: Capsule()).padding(8)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(tool.name).font(.system(size: 14, weight: .semibold))
                        if store.favorites.contains(tool.id) { Image(systemName: "square.grid.2x2.fill").font(.system(size: 10)).foregroundStyle(Color.accentColor).help("In Shortcuts") }
                    }
                    Text(tool.summary).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                }
                .padding(.horizontal, 4)
            }
            .padding(8)
            .background(cardBG, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(hover ? 0.14 : 0.06)))
            .scaleEffect(hover ? 1.01 : 1)
            .animation(.easeOut(duration: 0.12), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .onDrag { beginToolDrag(); return toolItemProvider(tool.id) }
        .contextMenu {
            Button(store.favorites.contains(tool.id) ? "Remove from Shortcuts" : "Add to Shortcuts") { store.toggleFavorite(tool.id) }
        }
    }
}

struct CategoryView: View {
    let category: ToolCategory
    var body: some View {
        let tools = allTools.filter { $0.category == category }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(tools.count) tools · \(category.blurb)").font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(category.rawValue).font(.system(size: 32, weight: .bold))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    ForEach(tools, id: \.id) { ToolCard(tool: $0) }
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
        }
    }
}

struct SearchResults: View {
    let query: String
    var body: some View {
        let found = allTools.filter { $0.matches(query) }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(found.isEmpty ? "No tools match “\(query)”" : "\(found.count) tool\(found.count == 1 ? "" : "s") for “\(query)”")
                    .font(.system(size: 22, weight: .bold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    ForEach(found, id: \.id) { ToolCard(tool: $0) }
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
        }
    }
}
