// Dock window previews: an optional extra (Settings → General, off by default). Rest the pointer on an app's Dock icon and its
// windows rise above it as cards; click one to bring it forward. The icon under the pointer is read from the Dock through
// Accessibility. The window list, pictures, full-size preview and bring-to-front are the App Switcher's (Switcher.swift).
// ponytail: an auto-hidden Dock slides away when the pointer leaves it for a card; not handled.
import AppKit
import SwiftUI

// How many cards per row, top row first. The odd one out goes on top.
func dockRows(_ n: Int) -> [Int] { n <= 0 ? [] : n <= 2 ? [n] : [n / 2, n - n / 2] }

enum DockEdge { case bottom, left, right }

// Where the cards go (AppKit screen coordinates, window order reading left to right, top row first): centred on the icon, clear of
// the Dock, shrunk together if they don't fit. `aspects` is each window's width over height.
func dockLayout(aspects: [CGFloat], item: CGRect, screen: CGRect, edge: DockEdge) -> [CGRect] {
    let height: CGFloat = 180, gap: CGFloat = 14, margin: CGFloat = 8 // height: 150 of picture and 30 of title
    let lift: CGFloat = edge == .bottom ? 56 : gap      // the Dock's name label sits about 50 pt above a bottom-Dock icon
    let widths = aspects.map { max(120, min(270, 150 * $0)) }
    var rows: [ArraySlice<CGFloat>] = [], at = 0
    for n in dockRows(widths.count) { rows.append(widths[at..<at + n]); at += n }
    guard !rows.isEmpty else { return [] }
    let rowWidth = { (r: ArraySlice<CGFloat>) in r.reduce(0, +) + gap * CGFloat(r.count - 1) }
    let size = CGSize(width: rows.map(rowWidth).max()!, height: height * CGFloat(rows.count) + gap * CGFloat(rows.count - 1))
    var room = screen.insetBy(dx: margin, dy: margin)
    switch edge {
    case .bottom: room = CGRect(x: room.minX, y: item.maxY + lift, width: room.width, height: room.maxY - item.maxY - lift)
    case .left: room = CGRect(x: item.maxX + gap, y: room.minY, width: room.maxX - item.maxX - gap, height: room.height)
    case .right: room = CGRect(x: room.minX, y: room.minY, width: item.minX - gap - room.minX, height: room.height)
    }
    let k = min(1, room.width / size.width, room.height / size.height)
    let w = size.width * k, h = size.height * k
    let x = edge == .left ? room.minX : edge == .right ? room.maxX - w : min(max(item.midX - w / 2, room.minX), room.maxX - w)
    let y = edge == .bottom ? room.minY : min(max(item.midY - h / 2, room.minY), room.maxY - h)
    return rows.enumerated().flatMap { r, row -> [CGRect] in
        var left = x + (w - rowWidth(row) * k) / 2
        let bottom = y + CGFloat(rows.count - 1 - r) * (height + gap) * k
        return row.map { width in
            defer { left += (width + gap) * k }
            return CGRect(x: left, y: bottom, width: width * k, height: height * k)
        }
    }
}

// Whether the pointer at `p` keeps the previews up: on the app's icon, or in the space from the icon's inner edge to the far side of
// the cards. Never the rest of the Dock, so resting on a neighbouring icon doesn't leave them open.
func dockKeeps(_ p: CGPoint, item: CGRect, cards: CGRect, edge: DockEdge) -> Bool {
    let area = cards.union(item).insetBy(dx: -12, dy: -12)
    let inner: CGRect
    switch edge {
    case .bottom: inner = CGRect(x: area.minX, y: item.maxY, width: area.width, height: area.maxY - item.maxY)
    case .left: inner = CGRect(x: item.maxX, y: area.minY, width: area.maxX - item.maxX, height: area.height)
    case .right: inner = CGRect(x: area.minX, y: area.minY, width: item.minX - area.minX, height: area.height)
    }
    return item.contains(p) || inner.contains(p)
}

// While previews are open: another app's icon swaps to it, the icon, the cards and the space between keep them, anywhere else drops them.
enum DockMove: Equatable { case stay, hide, show(Int) }
func dockMove(over: Int?, open: Int?, inKeep: Bool) -> DockMove {
    if let over, over != open { return .show(over) }
    return open == nil || over == open || inKeep ? .stay : .hide
}

private final class FirstMouseHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } // Stash isn't the active app when a card is clicked
}

final class DockPreview {
    static let shared = DockPreview()
    var enabled: Bool { UserDefaults.standard.bool(forKey: "dockPreview") }

    private let model = SwitcherModel()     // the hovered app's windows; `selected` is the card under the pointer, -1 for none
    private var monitors: [Any] = []
    private var panel: NSPanel?
    private var backdrop: NSPanel?          // the Full screen style
    private var open: Int?                  // the app whose windows are showing
    private var muted: Int?                 // clicked its icon: stay away until the pointer leaves it
    private var pending: (pid: Int, work: DispatchWorkItem)?
    private var tick: Timer?
    private var item = CGRect.zero
    private var frames: [CGRect] = []
    private var leftAt: Date?
    private var generation = 0

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.close() }
        }
        if enabled { install() }
    }

    // The Settings switch. Turning it on without Accessibility asks for it and leaves the switch off.
    func setEnabled(_ on: Bool) {
        if on && !AXIsProcessTrusted() {
            UserDefaults.standard.set(false, forKey: "dockPreview")
            toast("Allow Stash in Accessibility to show Dock previews", symbol: "hand.raised")
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
            return
        }
        UserDefaults.standard.set(on, forKey: "dockPreview")
        guard on else { return uninstall() }
        install()
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        AppSwitcher.shared.scheduleWarm()
    }

    private func install() {
        guard monitors.isEmpty else { return }
        let move = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.moved() }
        // Clicks on the cards are Stash's own, so these are only clicks elsewhere.
        let click = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            self.muted = self.dockItem(at: NSEvent.mouseLocation)?.pid
            self.close()
        }
        monitors = [move, click].compactMap { $0 }
    }

    private func uninstall() {
        close()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private var edge: DockEdge {
        switch UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") {
        case "left": .left
        case "right": .right
        default: .bottom
        }
    }

    private func screen(at p: NSPoint) -> NSScreen? { NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } }

    // The running app whose Dock icon is at `p`, and where the icon is.
    private func dockItem(at p: NSPoint) -> (pid: Int, frame: CGRect)? {
        guard let s = screen(at: p)?.frame else { return nil }
        let edge = edge
        guard (edge == .bottom ? p.y - s.minY : edge == .left ? p.x - s.minX : s.maxX - p.x) < 300, // nowhere near the Dock
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let ax = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.15)
        let top = NSScreen.screens.first?.frame.height ?? 0
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(ax, Float(p.x), Float(top - p.y), &hit) == .success, let hit else { return nil }
        func value(_ a: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(hit, a as CFString, &v) == .success ? v : nil
        }
        guard value(kAXSubroleAttribute) as? String == "AXApplicationDockItem", let url = value(kAXURLAttribute) as? URL,
              let app = Self.running(url) else { return nil }
        var at = CGPoint.zero, size = CGSize.zero
        if let v = value(kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &at) }
        if let v = value(kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &size) }
        return (Int(app.processIdentifier), CGRect(x: at.x, y: top - at.y - size.height, width: size.width, height: size.height))
    }

    // By bundle ID first: the Dock and the running app can name the same app by different paths (Safari does).
    private static func running(_ url: URL) -> NSRunningApplication? {
        if let id = Bundle(url: url)?.bundleIdentifier, let a = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { return a }
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path }
    }

    // Nothing is open: wait for the pointer to rest on an icon.
    private func moved() {
        guard open == nil else { return } // the timer follows the pointer while previews are up
        let over = dockItem(at: NSEvent.mouseLocation)?.pid
        if over != muted { muted = nil }
        if let over, over != muted { schedule(over, after: 0.5) } else { unschedule() }
    }

    private func schedule(_ pid: Int, after delay: Double) {
        guard pending?.pid != pid else { return }
        unschedule()
        let work = DispatchWorkItem { [weak self] in self?.pending = nil; self?.show(pid) }
        pending = (pid, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    private func unschedule() { pending?.work.cancel(); pending = nil }

    private func show(_ pid: Int) {
        // Read the icon again: it has moved if the Dock was still magnifying.
        let mouse = NSEvent.mouseLocation
        guard enabled, !CGEventSource.buttonState(.combinedSessionState, button: .left), let hit = dockItem(at: mouse), hit.pid == pid,
              let app = NSRunningApplication(processIdentifier: pid_t(pid)), let screen = screen(at: mouse) else { return }
        let windows = AppSwitcher.shared.windows(for: [pid])[pid] ?? []
        close(animated: false)
        guard !windows.isEmpty else { return }
        item = hit.frame
        let room = CGRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: screen.visibleFrame.maxY - screen.frame.minY)
        frames = dockLayout(aspects: windows.map { $0.cg.width / max($0.cg.height, 1) }, item: item, screen: room, edge: edge)
        open = pid
        model.stops = windows.map { SwitcherStop(app: app, window: $0) }
        model.selected = -1
        model.style = SwitcherPreview(rawValue: UserDefaults.standard.string(forKey: "dockPreviewStyle") ?? "") ?? .thumbnail
        model.screenFrame = screen.frame
        model.images = Dictionary(windows.compactMap { w in AppSwitcher.shared.saved(w.id).map { (w.id, $0) } }, uniquingKeysWith: { a, _ in a })
        if panel == nil {
            panel = AppSwitcher.makePanel(level: NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1))
            panel?.hasShadow = false // each card draws its own
            backdrop = AppSwitcher.makePanel(level: .popUpMenu)
            backdrop?.hasShadow = false
            backdrop?.ignoresMouseEvents = true
            backdrop?.contentView = NSHostingView(rootView: SwitcherBackdrop(model: model))
        }
        let area = frames.dropFirst().reduce(frames[0]) { $0.union($1) }.insetBy(dx: -24, dy: -24) // room for the shadows
        panel?.contentView = FirstMouseHost(rootView: DockCards(model: model, frames: frames, area: area, edge: edge) { [weak self] i in self?.pick(i) })
        panel?.setFrame(area, display: true)
        panel?.orderFrontRegardless()
        tick = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.follow() }
        slog("dock preview: \(app.localizedName ?? "?"), \(windows.count) windows")
        if CGPreflightScreenCaptureAccess() { load(windows, of: pid) }
    }

    private func load(_ windows: [PreviewWindow], of pid: Int) {
        let shown = generation
        Task { @MainActor [weak self] in
            let sc = await AppSwitcher.shareableWindows()
            for w in windows {
                let img = await AppSwitcher.shared.picture(of: w, in: sc[w.id], full: false)
                guard let self, self.generation == shown else { return }
                // Full screen style: the pointed-at window has its own, sharper picture coming.
                if let img, !(self.model.style == .full && self.model.current?.window?.id == w.id) { self.model.images[w.id] = img }
            }
        }
    }

    // Pointer tracking while open. Polled, because an app that isn't active gets no reliable hover events.
    private func follow() {
        let p = NSEvent.mouseLocation
        let card = frames.firstIndex { $0.contains(p) }
        let over = card == nil ? dockItem(at: p)?.pid : nil
        let cards = frames.dropFirst().reduce(frames[0]) { $0.union($1) }
        switch dockMove(over: over, open: open, inKeep: dockKeeps(p, item: item, cards: cards, edge: edge)) {
        case .stay:
            // Crossing the space between two cards keeps the last one, so the full-size picture doesn't flash.
            leftAt = nil; unschedule(); hover(card ?? (cards.contains(p) ? model.selected : -1))
        case .show(let pid): leftAt = nil; hover(-1); schedule(pid, after: 0.3)
        case .hide:
            unschedule(); hover(-1)
            if let t = leftAt { if Date().timeIntervalSince(t) > 0.25 { close() } } else { leftAt = Date() }
        }
    }

    private func hover(_ i: Int) {
        guard i != model.selected else { return }
        model.selected = i
        guard model.style == .full else { return }
        guard let w = model.current?.window else { backdrop?.orderOut(nil); return }
        backdrop?.setFrame(model.screenFrame, display: true)
        backdrop?.orderFrontRegardless()
        let shown = generation
        Task { @MainActor [weak self] in
            let sc = await AppSwitcher.shareableWindows()
            let img = await AppSwitcher.shared.picture(of: w, in: sc[w.id], full: true)
            if let img, self?.generation == shown { self?.model.images[w.id] = img }
        }
    }

    private func pick(_ i: Int) {
        guard model.stops.indices.contains(i), let w = model.stops[i].window else { return }
        let app = model.stops[i].app, siblings = model.stops.compactMap(\.window)
        close(animated: false)
        AppSwitcher.bringToFront(app, window: w, siblings: siblings)
    }

    func close(animated: Bool = true) {
        unschedule()
        tick?.invalidate(); tick = nil
        leftAt = nil
        backdrop?.orderOut(nil)
        guard open != nil else { if !animated { panel?.orderOut(nil) }; return }
        open = nil; frames = []; generation += 1
        guard animated else { model.up = false; panel?.orderOut(nil); return }
        let closed = generation
        model.up = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            if self?.generation == closed, self?.open == nil { self?.panel?.orderOut(nil) }
        }
    }
}

// The cards: each window's picture with its title under it; the one under the pointer is ringed. They rise from the Dock and sink back.
private struct DockCards: View {
    @ObservedObject var model: SwitcherModel
    let frames: [CGRect]
    let area: CGRect
    let edge: DockEdge
    let pick: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) var still

    var body: some View {
        let note = CGPreflightScreenCaptureAccess() ? "Switch to it once to preview" : "Allow Screen Recording for pictures"
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(zip(model.stops, frames).enumerated()), id: \.element.0.id) { i, pair in
                let (stop, f) = pair
                card(stop, f, on: i == model.selected, note: note)
                    .position(x: f.midX - area.minX, y: area.maxY - f.midY)
                    .onTapGesture { pick(i) }
            }
        }
        .scaleEffect(model.up || still ? 1 : 0.85, anchor: edge == .bottom ? .bottom : edge == .left ? .leading : .trailing)
        .offset(x: model.up || still ? 0 : edge == .left ? -20 : edge == .right ? 20 : 0, y: model.up || still || edge != .bottom ? 0 : 20)
        .opacity(model.up ? 1 : 0)
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: model.up)
        .onAppear { DispatchQueue.main.async { model.up = true } }
    }

    private func card(_ stop: SwitcherStop, _ f: CGRect, on: Bool, note: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous), k = f.height / 180
        let title = stop.window?.title ?? "", name = title.isEmpty ? stop.app.localizedName ?? "" : title
        return VStack(spacing: 6 * k) {
            WindowCard(image: model.images[stop.window?.id ?? 0], icon: stop.app.icon, iconSize: 40 * k, note: note)
                .frame(width: f.width, height: 150 * k)
                .clipShape(shape)
                .overlay(shape.strokeBorder(on ? Color.accentColor : .white.opacity(0.25), lineWidth: on ? 3 : 0.5))
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            HStack(spacing: 5) {
                Image(nsImage: stop.app.icon ?? NSImage()).resizable().frame(width: 14, height: 14)
                Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 8)
            .frame(height: 24 * k)
            .foregroundStyle(on ? Color.white : .primary)
            .background(Capsule().fill(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial)))
            .frame(width: f.width)
        }
        .frame(width: f.width, height: f.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isButton)
    }
}
