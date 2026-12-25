// App Switcher: an optional replacement for ⌘Tab (Settings → Notch, ⌘Tab & Dock). Off by default because it takes over a system shortcut.
// ⌘Tab / ⌘⇧Tab step through your windows, apps in most-recent order with Finder first, so an app with two windows is two stops;
// ←/→ also move; ⌘Q quits and ⌘H hides the selected app; ⌘Esc cancels; letting go of ⌘ switches. Needs Accessibility.
// Previews (Settings → Notch, ⌘Tab & Dock): a picture of the selected window, other desktops included. They need Screen Recording;
// without it the switcher still works, just without previews.
// ponytail: no tiles grouped by desktop or desktop thumbnails (macOS has no public API to list desktops); at most 4 windows per app.
// Dock window previews (DockPreview.swift) share the window list, the picture cache and the capture here.
import AppKit
import SwiftUI
import Carbon.HIToolbox
import ScreenCaptureKit

enum SwitcherPreview: String { case off, thumbnail, full }

// Debug log of what the switcher and its previews are doing: ~/Library/Logs/Stash/switcher.log. App names and window numbers only,
// never window titles or contents. Trimmed to its last ~500 KB when it passes 1 MB.
// ponytail: always on while the preview bugs are chased; gate it behind a default (or delete it) once they're settled.
private let logQueue = DispatchQueue(label: "stash.switcherlog")
private let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Stash/switcher.log")
func slog(_ msg: @autoclosure () -> String) {
    let line = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(msg())\n"
    logQueue.async {
        let fm = FileManager.default
        try? fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 1_000_000, let d = try? Data(contentsOf: logURL) { try? d.suffix(500_000).write(to: logURL) }
        if !fm.fileExists(atPath: logURL.path) { fm.createFile(atPath: logURL.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    }
}

// One place ⌘Tab can land: a window, or an app that has none.
struct Stop: Equatable { var app: Int; var window: Int? }

// The order and the selection, kept apart from the UI so the self-test can check it. Apps are process IDs, windows are window numbers.
// Finder (`pinned`) is always first; the other apps are most recent first; an app's windows stay together, front window first.
struct SwitcherList {
    var mru: [Int] = []     // apps, most recent first
    var pinned: Int?
    var wins: [Int: [Int]] = [:]   // app → its windows, front first
    var selected = 0

    var apps: [Int] { (pinned.flatMap { mru.contains($0) ? [$0] : nil } ?? []) + mru.filter { $0 != pinned } }
    var items: [Stop] {
        apps.flatMap { a -> [Stop] in
            let w = wins[a] ?? []
            return w.isEmpty ? [Stop(app: a, window: nil)] : w.map { Stop(app: a, window: $0) }
        }
    }
    mutating func activated(_ id: Int) { mru.removeAll { $0 == id }; mru.insert(id, at: 0) }
    // Drop what quit, keep the known order, put newcomers at the back.
    mutating func sync(_ live: [Int]) { mru = mru.filter(live.contains) + live.filter { !mru.contains($0) } }
    // Like the system switcher: ⌘Tab lands on the app you used before this one, ⌘⇧Tab on the least recent.
    mutating func begin(backward: Bool) {
        guard let target = backward ? mru.last : (mru.count > 1 ? mru[1] : mru.first) else { selected = 0; return }
        let all = items
        selected = (backward ? all.lastIndex { $0.app == target } : all.firstIndex { $0.app == target }) ?? 0
    }
    mutating func step(_ by: Int) { let n = items.count; if n > 0 { selected = ((selected + by) % n + n) % n } }
    mutating func remove(app id: Int) { mru.removeAll { $0 == id }; wins[id] = nil; selected = min(selected, max(items.count - 1, 0)) }
    var current: Stop? { items.indices.contains(selected) ? items[selected] : nil }
}

// What a picture capture turned out to be, from how many of 64 sample points are see-through. Blank: the window isn't on screen. Covered:
// the app isn't painting it (Chromium apps stop when something sits over them), so it's mostly empty. Only a good one may be saved.
enum Shot {
    case blank, covered, good
    init(seeThrough t: Int) { self = t >= 64 ? .blank : t > 32 ? .covered : .good }
}

// Windows fully under another one in front of them (`z` is front to back; pass on-screen windows only). Their apps may not paint them,
// so a capture would be wasted, and the picture already saved is kept.
func occludedWindows(_ ws: [PreviewWindow]) -> Set<Int> {
    Set(ws.filter { w in ws.contains { $0.z < w.z && $0.cg.contains(w.cg) } }.map(\.id))
}

// What the switcher knows about each window. A reading from macOS is evidence, not truth: an empty title, coordinates mid-animation, a
// short list and a failed capture all happen on a healthy desktop. So a window, once seen on screen, stays until the window server no
// longer lists it at all (or its app quits); the filters in cgWindows only decide whether a window gets in. AltTab's model works the
// same way: silence in one snapshot is not a verdict.
struct WindowBook {
    static let cap = 8 // per app, for Dock previews; the switcher shows the first 4
    struct Entry { var win: PreviewWindow; var pid: Int; var real: Bool }
    var entries: [Int: Entry] = [:]
    // Some apps keep a see-through window titled like their real one (Claude's overlay): the window server calls it on screen and
    // nothing ever tells it apart but its pictures, which are all blank. Twice blank and never painted: not a window to offer.
    private var blanks: [Int: Int] = [:]
    private var painted = Set<Int>()
    var hidden: Set<Int> { Set(blanks.filter { $0.value >= 2 && !painted.contains($0.key) }.keys) }
    mutating func saw(_ id: Int, _ shot: Shot) {
        if shot == .blank { blanks[id, default: 0] += 1 } else if shot == .good { painted.insert(id) }
    }
    var realIDs: Set<Int> { Set(entries.filter { $0.value.real }.keys) }

    // snapshot: windows that passed the filters, by app, front first. rawIDs: every window the server lists, unfiltered.
    // livePIDs: running apps. Returns the windows to show per app, and the ids that are gone for good.
    mutating func update(snapshot: [Int: [PreviewWindow]], rawIDs: Set<Int>, livePIDs: Set<Int>, screens: [CGRect]) -> (windows: [Int: [PreviewWindow]], gone: Set<Int>) {
        var merged: [Int: [PreviewWindow]] = [:], seen = Set<Int>()
        for (pid, ws) in snapshot {
            for var w in ws {
                let old = entries[w.id]
                if let o = old {
                    // Mid desktop-switch a window slides through coordinates outside every screen: keep where it was. Same for a title that goes empty.
                    if !screens.contains(where: { $0.intersects(w.at) }) { w = PreviewWindow(id: w.id, title: w.title, at: o.win.at, cg: o.win.cg, onScreen: w.onScreen, z: w.z) }
                    if w.title.isEmpty && !o.win.title.isEmpty { w = PreviewWindow(id: w.id, title: o.win.title, at: w.at, cg: w.cg, onScreen: w.onScreen, z: w.z) }
                }
                entries[w.id] = Entry(win: w, pid: pid, real: (old?.real ?? false) || w.onScreen)
                seen.insert(w.id)
                merged[pid, default: []].append(w)
            }
        }
        var gone = Set<Int>()
        for (id, e) in entries where !seen.contains(id) {
            if e.real && rawIDs.contains(id) && livePIDs.contains(e.pid) {
                // Still listed, just not passing the filters right now: keep it. It can't be said to be on screen.
                let w = PreviewWindow(id: id, title: e.win.title, at: e.win.at, cg: e.win.cg, onScreen: false, z: e.win.z)
                entries[id]?.win = w
                merged[e.pid, default: []].append(w)
            } else { entries[id] = nil; gone.insert(id) }
        }
        blanks = blanks.filter { rawIDs.contains($0.key) }; painted.formIntersection(rawIDs)
        let hidden = hidden
        for (pid, ws) in merged { merged[pid] = Array(ws.filter { !hidden.contains($0.id) }.prefix(Self.cap)) }
        return (merged, gone)
    }
}

struct PreviewWindow: Identifiable {
    let id: Int          // the window server's window number
    let title: String
    let at: CGRect       // where it sits, in AppKit screen coordinates
    let cg: CGRect       // the same in the Accessibility API's coordinates, to find it again when switching
    let onScreen: Bool
    var z = 0            // place in the window server's front-to-back order
}

struct SwitcherStop: Identifiable {
    let app: NSRunningApplication
    let window: PreviewWindow?
    var id: String { "\(app.processIdentifier)-\(window?.id ?? 0)" }
}

// Whether a Dock item's status label is its red badge. The Handoff tile's label is the sending device's type (com.apple.iphone-…),
// and it's titled after the browser, so it would land on that app's icon.
func isDockBadge(_ label: String, subrole: String?) -> Bool { !label.isEmpty && !label.hasPrefix("com.apple.") && subrole != "AXHandoffDockItem" }

final class SwitcherModel: ObservableObject {
    @Published var stops: [SwitcherStop] = []
    @Published var selected = 0
    @Published var images: [Int: CGImage] = [:]            // by window number
    @Published var style = SwitcherPreview.off
    @Published var tile: CGFloat = 100
    @Published var badges: [String: String] = [:]          // the Dock's red badges, by app name
    @Published var names = false                           // a name under every tile, not just the selected one
    @Published var tileFrame = CGRect.zero                 // the switcher panel
    @Published var screenFrame = CGRect.zero
    @Published var up = false                              // Dock previews: the cards have risen
    @Published var panel = PanelStyle.black

    var current: SwitcherStop? { stops.indices.contains(selected) ? stops[selected] : nil }
    // One icon per app (its first stop), however many windows it has; `index` is that stop's place in `stops`.
    var rows: [(index: Int, stop: SwitcherStop)] {
        stops.enumerated().filter { i, s in i == 0 || stops[i - 1].app.processIdentifier != s.app.processIdentifier }.map { (index: $0.offset, stop: $0.element) }
    }
    var selectedRow: Int { rows.lastIndex { $0.stop.app.processIdentifier == current?.app.processIdentifier } ?? 0 }
    var selectedWindows: [PreviewWindow] { stops.filter { $0.app.processIdentifier == current?.app.processIdentifier }.compactMap(\.window) }
}

final class AppSwitcher {
    static let shared = AppSwitcher()
    private var list = SwitcherList()
    private let model = SwitcherModel()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var panel: NSPanel?
    private var backdrop: NSPanel?            // draws the previews
    private var previewTask: Task<Void, Never>?
    private var windowTable: [Int: PreviewWindow] = [:]   // by window number, for the stops on show
    private var scWindows: [Int: SCWindow] = [:]
    private var requested = Set<Int>()                    // window numbers already being captured
    private var fullPreview = false
    // macOS can't draw a window that's on another desktop (or minimized), so the picture taken the last time it was on screen is kept.
    private var book = WindowBook()
    private var cache: [Int: CGImage] = [:]
    private var active = false                // ⌘ is down and a selection is in progress
    private var shown = false
    private var swallowed = Set<Int>()        // keys whose press we ate, so their release is eaten too
    private var timer: Timer?

    var enabled: Bool { UserDefaults.standard.bool(forKey: "appSwitcher") }
    var running: Bool { tap != nil }

    private var ticks = 0
    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.activationPolicy == .regular, app != .current {
                self?.list.activated(Int(app.processIdentifier))
            }
            slog("activated \((n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.localizedName ?? "?")")
            self?.scheduleWarm()
        }
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in slog("desktop changed"); self?.scheduleWarm(after: 0.6) } // let the switch settle: captures during it fail
        list.sync(liveApps().map { Int($0.processIdentifier) })
        if let front = NSWorkspace.shared.frontmostApplication, front.activationPolicy == .regular, front != .current { list.activated(Int(front.processIdentifier)) }
        // macOS switches a tap off if it's ever too slow; and it can't exist before Accessibility is granted. Both heal here.
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.enabled { if self.tap != nil { self.uninstall() } }
            else if self.tap == nil { _ = self.install() }
            else if let t = self.tap, !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true) }
            // What you're looking at changes (a new message, say), so the picture the switcher will show later is retaken now and then.
            if self.wantsPictures { self.ticks += 1; if self.ticks % 4 == 0 { self.warm(frontOnly: true) } }
        }
        if enabled { _ = install() }
        // The pictures live in memory, so after a launch every window on screen is photographed once, ready for when you leave them.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.scheduleWarm() }
    }

    // The Settings switch. Turning it on without Accessibility asks for it and leaves the switch off.
    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "appSwitcher")
        guard on else { return uninstall() }
        if !install() {
            UserDefaults.standard.set(false, forKey: "appSwitcher")
            toast("Allow Stash in Accessibility to use the App Switcher", symbol: "hand.raised")
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
    }

    private func install() -> Bool {
        if tap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue))
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: switcherTap, userInfo: nil) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    private func uninstall() {
        cancel()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
    }

    // Called for every key event, on the main thread. Returns true to swallow the event. Keep it quick.
    func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .flagsChanged:
            if active && !e.flags.contains(.maskCommand) { commit() }
            return false
        case .keyUp:
            return swallowed.remove(Int(e.getIntegerValueField(.keyboardEventKeycode))) != nil
        case .keyDown:
            let key = Int(e.getIntegerValueField(.keyboardEventKeycode))
            let cmd = e.flags.contains(.maskCommand)
            if active && !cmd { commit(); return false } // missed the ⌘ release (the tap was off): don't stay stuck
            guard cmd, e.flags.intersection([.maskControl, .maskAlternate]).isEmpty else { return false }
            if key == kVK_Tab { swallowed.insert(key); advance(backward: e.flags.contains(.maskShift)); return true }
            guard active, [kVK_LeftArrow, kVK_RightArrow, kVK_Escape, kVK_ANSI_Q, kVK_ANSI_H].contains(key) else { return false }
            swallowed.insert(key)
            switch key {
            case kVK_LeftArrow: step(-1)
            case kVK_RightArrow: step(1)
            case kVK_Escape: cancel()
            case kVK_ANSI_Q: if shown { quitSelected() }
            default: if shown { hideSelected() }
            }
            return true
        default: return false
        }
    }

    private func liveApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current && !$0.isTerminated }
    }
    private func app(_ id: Int) -> NSRunningApplication? { NSRunningApplication(processIdentifier: pid_t(id)) }

    private func advance(backward: Bool) {
        if active { return step(backward ? -1 : 1) }
        list.pinned = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first.map { Int($0.processIdentifier) }
        list.sync(liveApps().map { Int($0.processIdentifier) })
        loadWindows()
        refreshBadges()
        guard list.items.count > 1 else { return }
        list.begin(backward: backward)
        active = true
        // A quick ⌘Tab-and-release switches without the panel ever flashing up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in if self?.active == true { self?.show() } }
    }

    private func loadWindows() {
        let apps = list.apps, found = windows(for: apps)
        windowTable = [:]
        list.wins = [:]
        for a in apps {
            let ws = Array((found[a] ?? []).prefix(4))
            list.wins[a] = ws.map(\.id)
            for w in ws { windowTable[w.id] = w }
        }
    }

    // The windows of these apps, front first. Listed by the window server (cheap, and the same call sees other desktops and minimized windows).
    func windows(for apps: [Int]) -> [Int: [PreviewWindow]] {
        let info = Self.windowInfo(), screens = NSScreen.screens.map(\.frame)
        let table = Self.cgWindows(info: info)
        let live = Set(NSWorkspace.shared.runningApplications.map { Int($0.processIdentifier) })
        let (merged, gone) = book.update(snapshot: table, rawIDs: Set(info.compactMap { $0[kCGWindowNumber as String] as? Int }), livePIDs: live, screens: screens)
        for id in gone { cache[id] = nil } // a picture goes only with its window
        let snap = table.values.reduce(0) { $0 + $1.count }, shown = merged.values.reduce(0) { $0 + $1.count }
        slog("window list: \(snap) passed the filters, \(shown - snap) more kept (still listed), \(gone.count) gone for good\(gone.isEmpty ? "" : " " + gone.sorted().map { "#\($0)" }.joined(separator: " "))")
        let real = book.realIDs
        var ordered = [[PreviewWindow]](repeating: [], count: apps.count)
        let lock = NSLock()
        // Each app is asked separately, all at once, so one that's slow to answer costs 0.15 s in total, not 0.15 s each.
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let r = Self.frontFirst(merged[apps[i]] ?? [], pid: apps[i], screens: screens, known: real)
            lock.lock(); ordered[i] = r; lock.unlock()
        }
        return Dictionary(zip(apps, ordered), uniquingKeysWith: { a, _ in a })
    }

    // The window server doesn't order windows on other desktops by recency, but the app itself does (its Accessibility window list runs
    // front to back), so an app with several windows is put in that order, matching by title. Untitled ones keep their place at the back.
    private static func frontFirst(_ ws: [PreviewWindow], pid: Int, screens: [CGRect], known: Set<Int>) -> [PreviewWindow] {
        guard ws.count > 1 || ws.contains(where: { !$0.onScreen }) else { return ws }
        let ax = AXUIElementCreateApplication(pid_t(pid))
        AXUIElementSetMessagingTimeout(ax, 0.15)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success, let axw = v as? [AXUIElement] else { return ws }
        // A window the app keeps hidden (a closed Settings window, say) is in the window server's list but not the app's: drop it.
        let frames = axw.map { w -> CGRect in
            var p = CGPoint.zero, s = CGSize.zero, x: CFTypeRef?
            if AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &x) == .success, let x { AXValueGetValue(x as! AXValue, .cgPoint, &p) }
            if AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &x) == .success, let x { AXValueGetValue(x as! AXValue, .cgSize, &s) }
            return CGRect(origin: p, size: s)
        }
        // (A full-screen app's window, on its own desktop, isn't in the app's list either, so one as wide as a screen stays.)
        // (The app's list only covers the current desktop, so a window we've already photographed on screen is real too.)
        let ws = ws.filter { w in w.onScreen || known.contains(w.id) || screens.contains { abs($0.width - w.cg.width) < 2 } || frames.contains { abs($0.minX - w.cg.minX) < 2 && abs($0.width - w.cg.width) < 2 && abs($0.height - w.cg.height) < 2 } }
        var titles: [String] = axw.map { w in
            var t: CFTypeRef?
            return AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t) == .success ? (t as? String ?? "") : ""
        }
        let rank = ws.map { w -> Int in
            guard let i = titles.firstIndex(of: w.title), !w.title.isEmpty else { return Int.max }
            titles[i] = "\u{0}used"
            return i
        }
        return ws.indices.sorted { rank[$0] != rank[$1] ? rank[$0] < rank[$1] : $0 < $1 }.map { ws[$0] }
    }

    // Real windows only: not menu-bar copies, helpers or popovers. One that isn't on screen must have a title (which needs Screen Recording).
    static func windowInfo(onScreenOnly: Bool = false) -> [[String: Any]] {
        CGWindowListCopyWindowInfo(onScreenOnly ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    // These filters only decide whether a window gets in; once in, WindowBook keeps it (see there).
    static func cgWindows(onScreenOnly: Bool = false, info: [[String: Any]]? = nil) -> [Int: [PreviewWindow]] {
        let info = info ?? windowInfo(onScreenOnly: onScreenOnly)
        let screens = NSScreen.screens.map(\.frame), mainHeight = screens.first?.height ?? 0
        let me = Int(ProcessInfo.processInfo.processIdentifier)
        var out: [Int: [PreviewWindow]] = [:], seen = Set<String>()
        for (z, w) in info.enumerated() {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? Int, pid != me,
                  let id = w[kCGWindowNumber as String] as? Int, let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let f = CGRect(dictionaryRepresentation: bounds as CFDictionary), f.width > 80, f.height > 60,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { continue }
            let on = (w[kCGWindowIsOnscreen as String] as? Bool) == true
            let title = w[kCGWindowName as String] as? String ?? ""
            let at = CGRect(x: f.minX, y: mainHeight - f.maxY, width: f.width, height: f.height)
            guard on || !title.isEmpty, screens.contains(where: { $0.intersects(at) }),
                  seen.insert("\(pid)|\(f)|\(title)").inserted, (out[pid]?.count ?? 0) < WindowBook.cap else { continue }
            out[pid, default: []].append(PreviewWindow(id: id, title: title, at: at, cg: f, onScreen: on, z: z))
        }
        return out
    }

    private func step(_ by: Int) { list.step(by); model.selected = list.selected; captureSelected() }

    private func commit() {
        guard active else { return }
        let stop = list.current
        let target = stop.flatMap { app($0.app) }
        let win = stop?.window.flatMap { windowTable[$0] }
        close()
        if let target { Self.bringToFront(target, window: win) }
    }

    private func cancel() { if active { close() } }

    private func close() {
        active = false; shown = false
        previewTask?.cancel()
        panel?.orderOut(nil)
        backdrop?.orderOut(nil)
        model.images = [:]
        scWindows = [:]; requested = []
    }

    private func quitSelected() {
        guard let s = list.current else { return }
        app(s.app)?.terminate()
        list.remove(app: s.app)
        refresh()
    }

    private func hideSelected() {
        if let s = list.current { app(s.app)?.hide() }
        model.objectWillChange.send()
    }

    private func refresh() {
        model.stops = list.items.compactMap { st in app(st.app).map { SwitcherStop(app: $0, window: st.window.flatMap { windowTable[$0] }) } }
        model.selected = list.selected
        if model.stops.isEmpty { return cancel() }
        resize()
    }

    private func show() {
        DockPreview.shared.close()
        if panel == nil {
            panel = Self.makePanel(level: NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1))
            panel?.contentView = NSHostingView(rootView: SwitcherView(model: model) { [weak self] i in
                self?.list.selected = i; self?.model.selected = i; self?.commit()
            })
            // Draws the previews: a card above the switcher, or the window itself where it sits on screen.
            backdrop = Self.makePanel(level: .popUpMenu)
            backdrop?.hasShadow = false
            backdrop?.ignoresMouseEvents = true
            backdrop?.contentView = NSHostingView(rootView: SwitcherBackdrop(model: model))
        }
        var style = switcherPictures(preview: UserDefaults.standard.string(forKey: "switcherPreview"), style: windowPictures)
        model.panel = PanelStyle.of(.switcher)
        if style != .off && !CGPreflightScreenCaptureAccess() { style = .off }
        model.style = style
        model.names = UserDefaults.standard.string(forKey: "switcherNames") == "always"
        model.badges = badgeCache
        shown = true
        refresh()
        if style != .off, let screen { backdrop?.setFrame(screen.frame, display: true); backdrop?.orderFrontRegardless() }
        panel?.orderFrontRegardless() // never makes Stash the active app, so the app underneath keeps its place
        fullPreview = style == .full
        slog("show style=\(style.rawValue), \(model.stops.count) stops, cache \(cache.count): " + model.stops.map { st in
            "\(st.app.localizedName ?? "?")" + (st.window.map { "#\($0.id)\($0.onScreen ? "" : " off-screen")\(cache[$0.id] != nil ? " cached" : "")" } ?? " (no window)")
        }.joined(separator: ", "))
        if style != .off { loadPreviews() }
    }

    static func makePanel(level: NSWindow.Level) -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = level
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isReleasedWhenClosed = false
        return p
    }

    private var screen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func resize() {
        guard let panel, let screen else { return }
        model.tile = SwitcherView.tile(count: model.rows.count, screenWidth: screen.frame.width)
        let size = SwitcherView.size(count: model.rows.count, tile: model.tile, names: model.names)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        model.tileFrame = frame
        model.screenFrame = screen.frame
    }

    private var badgeCache: [String: String] = [:]
    // Read off the main thread, so opening the switcher never waits for the Dock; the last reading is shown, and the new one lands a moment later.
    private func refreshBadges() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let b = self?.dockBadges() ?? [:]
            DispatchQueue.main.async { self?.badgeCache = b; self?.model.badges = b }
        }
    }

    // The red badges on the Dock's icons, read through Accessibility (the Dock exposes each as a status label).
    private func dockBadges() -> [String: String] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
        let ax = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        func kids(_ e: AXUIElement) -> [AXUIElement] {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success ? (v as? [AXUIElement] ?? []) : []
        }
        func text(_ e: AXUIElement, _ a: String) -> String? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v as? String : nil
        }
        var out: [String: String] = [:]
        for list in kids(ax) { for item in kids(list) { if let t = text(item, kAXTitleAttribute), let b = text(item, "AXStatusLabel"), isDockBadge(b, subrole: text(item, kAXSubroleAttribute)) { out[t] = b } } }
        return out
    }

    // MARK: previews

    // Windows on other desktops can't be photographed, so every time you change app or desktop the windows on screen are photographed
    // after a moment (a debounce), and that picture is what the switcher shows once they're out of sight.
    private var wantsPictures: Bool {
        ((running && (UserDefaults.standard.string(forKey: "switcherPreview") ?? "thumbnail") != "off") || DockPreview.shared.enabled) && CGPreflightScreenCaptureAccess()
    }

    func saved(_ id: Int) -> CGImage? { cache[id] }

    static func shareableWindows() async -> [Int: SCWindow] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return [:] }
        return Dictionary(content.windows.map { (Int($0.windowID), $0) }, uniquingKeysWith: { a, _ in a })
    }

    // A fresh picture if the window can be photographed now, else the saved one. Full-size ones aren't saved.
    @MainActor func picture(of w: PreviewWindow, in sc: SCWindow?, full: Bool) async -> CGImage? {
        if w.onScreen, let sc, let img = await Self.grab(sc, scale: full ? 2 : min(2, 700 / max(sc.frame.width, sc.frame.height))), !Self.covered(img) {
            if !full { cache[w.id] = img }
            book.saw(w.id, .good)
            return img
        }
        return cache[w.id]
    }

    private var warmWork: DispatchWorkItem?
    func scheduleWarm(after delay: Double = 0.2) {
        guard wantsPictures else { return }
        warmWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.warm() }
        warmWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private var warming = false
    private func warm(frontOnly: Bool = false) {
        guard !active, !warming else { return }
        // The timer's refresh pauses when you've been away from the keyboard for a couple of minutes.
        if frontOnly, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 120 { return }
        let front = NSWorkspace.shared.frontmostApplication.map { Int($0.processIdentifier) }
        let regular = Set(liveApps().map { Int($0.processIdentifier) }), onScreen = Self.cgWindows(onScreenOnly: true)
        // Windows under another one aren't photographed (a covered Chromium app would only give an empty frame); apps like the Dock aren't either.
        let real = Set(onScreen.filter { regular.contains($0.key) && (!frontOnly || $0.key == front) }.values.flatMap { $0.map(\.id) }).subtracting(occludedWindows(onScreen.values.flatMap { $0 }.filter { !book.hidden.contains($0.id) })) // a see-through one covers nothing
        guard !real.isEmpty else { return }
        warming = true
        Task { [weak self] in
            var fresh: [Int: CGImage] = [:], blank: [Int] = []
            if let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) {
                for sw in content.windows.filter({ real.contains(Int($0.windowID)) }).prefix(24) {
                    if let img = await Self.grab(sw, scale: min(2, 700 / max(sw.frame.width, sw.frame.height)), onBlank: { blank.append(Int(sw.windowID)) }), !Self.covered(img) { fresh[Int(sw.windowID)] = img }
                }
            }
            slog("warm\(frontOnly ? "(front)" : ""): photographed \(fresh.count) of \(real.count) on-screen windows")
            await MainActor.run { [weak self, fresh, blank] in
                // A window that left the screen mid-capture (a desktop switch) is blank too, so only one still there counts.
                let still = Set(Self.windowInfo(onScreenOnly: true).compactMap { $0[kCGWindowNumber as String] as? Int })
                for id in blank where still.contains(id) { self?.book.saw(id, .blank) }
                for (id, img) in fresh { self?.cache[id] = img; self?.book.saw(id, .good) }
                self?.warming = false
            }
        }
    }

    // Takes the picture of every window (other desktops included) in the background, the selected one first.
    private func loadPreviews() {
        previewTask?.cancel()
        previewTask = Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { slog("loadPreviews: SCShareableContent FAILED"); return }
            var sc: [Int: SCWindow] = [:]
            for w in content.windows { sc[Int(w.windowID)] = w }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.scWindows = sc
                let missing = self.model.stops.compactMap(\.window).filter { sc[$0.id] == nil }.map { "#\($0.id)" }
                slog("loadPreviews: SCK lists \(sc.count) windows; stops it lacks: \(missing.isEmpty ? "none" : missing.joined(separator: " "))")
                self.captureSelected()
                // The app you're leaving is photographed whatever the mode, so it has a picture next time it's off screen.
                if let front = self.list.mru.first { for st in self.model.stops where Int(st.app.processIdentifier) == front { self.capture(st.window) } }
                // Thumbnails are small and cheap, so the others are ready before you get to them. Full-size ones wait their turn.
                if !self.fullPreview { for st in self.model.stops { self.capture(st.window) } }
            }
        }
    }

    private func captureSelected() { capture(model.current?.window) }

    private func capture(_ w: PreviewWindow?) {
        guard let w, !requested.contains(w.id) else { return }
        let model = model, full = fullPreview
        guard w.onScreen, let sw = scWindows[w.id] else {
            // Not marked as requested when the window list hasn't loaded yet (fast tabbing): loadPreviews asks again once it has.
            slog("capture #\(w.id): not grabbed (onScreen \(w.onScreen), SCK has it \(scWindows[w.id] != nil)); cache \(cache[w.id] != nil ? "HIT, shown" : "MISS, no picture")")
            if let c = cache[w.id] { model.images[w.id] = c; if !w.onScreen { requested.insert(w.id) } }
            return
        }
        requested.insert(w.id)
        // Not tied to the switcher closing: a quick ⌘Tab-and-release still refreshes the picture of the window you left.
        Task { [weak self] in
            guard let img = await Self.grab(sw, scale: full ? 2 : min(2, 700 / max(sw.frame.width, sw.frame.height))) else {
                slog("capture #\(w.id): grab failed, will retry on next visit")
                await MainActor.run {
                    _ = self?.requested.remove(w.id) // failed: let the next visit try again
                    if self?.scWindows[w.id] != nil, let c = self?.cache[w.id] { model.images[w.id] = c } // meanwhile, the saved picture
                }
                return
            }
            await MainActor.run {
                // A covered Chromium app (Claude, Dia, Chrome...) stops painting, so the capture is mostly empty: keep the last good
                // picture instead, or none, which shows the "switch to it once" card rather than a blank one.
                if Self.covered(img) {
                    slog("capture #\(w.id): covered/empty, \(self?.cache[w.id] != nil ? "using the saved picture" : "no saved picture")")
                    if self?.scWindows[w.id] != nil, let c = self?.cache[w.id] { model.images[w.id] = c }
                    return
                }
                if !full { self?.cache[w.id] = img } // full-size ones are for this showing only
                self?.book.saw(w.id, .good)
                if self?.scWindows[w.id] != nil { model.images[w.id] = img }
            }
        }
    }

    private static func grab(_ sw: SCWindow, scale k: CGFloat, onBlank: () -> Void = {}) async -> CGImage? {
        let cfg = SCStreamConfiguration()
        cfg.width = max(Int(sw.frame.width * k), 1); cfg.height = max(Int(sw.frame.height * k), 1)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        let who = "\(sw.owningApplication?.applicationName ?? "?")#\(sw.windowID) \(cfg.width)x\(cfg.height)"
        do {
            let img = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: sw), configuration: cfg)
            let t = transparency(img)
            slog("grab \(who): ok, \(t)/64 see-through (\(Shot(seeThrough: t)))")
            if Shot(seeThrough: t) == .blank { onBlank(); return nil }
            return img
        } catch {
            slog("grab \(who): ERROR \(error.localizedDescription)")
            return nil
        }
    }

    // How many of 64 sample points are see-through. 64 is a window that's no longer on screen: fully transparent, and that mustn't
    // replace a good picture. (A translucent window is mostly see-through but not blank: it's backed with a solid colour where it's drawn.)
    // Mostly see-through: a window whose app isn't painting it (covered Chromium apps), not a real picture of it.
    static func covered(_ img: CGImage) -> Bool { Shot(seeThrough: transparency(img)) != .good }

    private static func transparency(_ img: CGImage) -> Int {
        var px = [UInt8](repeating: 0, count: 8 * 8 * 4)
        guard let ctx = CGContext(data: &px, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        return stride(from: 3, to: px.count, by: 4).filter { px[$0] < 12 }.count
    }

    // Front, un-hidden, un-minimized (the system ⌘Tab won't restore a minimized window; this does).
    static func bringToFront(_ app: NSRunningApplication, window: PreviewWindow? = nil) {
        let began = Date(), took = { Int(Date().timeIntervalSince(began) * 1000) }
        if app.isHidden { app.unhide() }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        var v: CFTypeRef?
        let wins = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success ? v as? [AXUIElement] ?? [] : []
        // Found by window number: two windows of an app (VS Code's, say) often sit at exactly the same spot.
        let picked = window.flatMap { want in wins.first { WindowServer.number($0) == want.id } }
        // The app's list only covers the current desktop. A window that isn't in it is fronted by the window server, then raised through a
        // handle of its own: the first alone changes nothing when the app is already in front, and macOS only switches desktop on the raise.
        var away: AXUIElement?
        if let want = window, picked == nil {
            let fronted = WindowServer.raise(window: want.id, pid: app.processIdentifier)
            away = WindowServer.element(window: want.id, pid: app.processIdentifier)
            slog("front #\(want.id): on another desktop, window server \(fronted ? "ok" : "FAILED"), handle \(away != nil ? "found" : "NOT found"), \(took()) ms")
        }
        // Activating as well would pull back to this desktop's window of the same app.
        if away == nil { app.activate(options: [.activateAllWindows]) }
        // macOS can ignore activation from a background app, so also raise the window itself.
        let minimized = { (w: AXUIElement) -> Bool in
            var m: CFTypeRef?
            return AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &m) == .success && (m as? Bool) == true
        }
        guard let target = picked ?? away ?? wins.first(where: { !minimized($0) }) ?? wins.first else { return }
        if minimized(target) { AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementPerformAction(target, kAXRaiseAction as CFString)
        slog("front: \(app.localizedName ?? "?") done in \(took()) ms")
    }
}

// The window server calls macOS has no public version of (the same ones AltTab and yabai use), looked up at run time so a
// macOS that drops them costs only switching across desktops.
enum WindowServer {
    private typealias NumberOf = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias ProcessOf = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> Int32
    private typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> Int32
    private typealias PostEvent = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> Int32

    private static func find<T>(_ name: String, _ type: T.Type) -> T? {
        _ = skyLight
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) } // -2: search everything loaded
    }
    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let numberOf = find("_AXUIElementGetWindow", NumberOf.self)
    private static let processOf = find("GetProcessForPID", ProcessOf.self)
    private static let setFront = find("_SLPSSetFrontProcessWithOptions", SetFront.self)
    private static let postEvent = find("SLPSPostEventRecordTo", PostEvent.self)

    private typealias FromToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let fromToken = find("_AXUIElementCreateWithRemoteToken", FromToken.self)

    static var available: Bool { numberOf != nil && processOf != nil && setFront != nil && postEvent != nil && fromToken != nil }

    static func token(pid: pid_t, element: UInt64) -> Data {
        var d = Data()
        for part in [withUnsafeBytes(of: pid) { Data($0) }, withUnsafeBytes(of: Int32(0)) { Data($0) }, withUnsafeBytes(of: Int32(0x636f636f)) { Data($0) }, withUnsafeBytes(of: element) { Data($0) }] { d.append(part) }
        return d
    }

    // The Accessibility handle of a window on any desktop. There's no list of them, so element numbers are tried in turn (they're
    // small; this app's windows were in the 40s), giving up after a quarter of a second.
    static func element(window: Int, pid: pid_t) -> AXUIElement? {
        guard let fromToken else { return nil }
        let start = Date()
        for n in UInt64(0)..<20_000 {
            if n % 100 == 0 && Date().timeIntervalSince(start) > 0.25 { return nil }
            guard let e = fromToken(token(pid: pid, element: n) as CFData)?.takeRetainedValue(), number(e) == window else { continue }
            var role: CFTypeRef? // a window's buttons report its number too, so it must be the window itself
            if AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role) == .success, role as? String == kAXWindowRole { return e }
        }
        return nil
    }

    static func number(_ window: AXUIElement) -> Int? {
        var id: UInt32 = 0
        return numberOf?(window, &id) == 0 ? Int(id) : nil
    }

    // Brings one window of a process to the front, switching desktop if it's on another, and makes it the one that takes typing.
    static func raise(window: Int, pid: pid_t) -> Bool {
        var psn = ProcessSerialNumber()
        guard let processOf, let setFront, let postEvent, processOf(pid, &psn) == 0, setFront(&psn, UInt32(window), 0x200) == 0 else { return false }
        var event = [UInt8](repeating: 0, count: 0xf8)
        event[0x04] = 0xf8
        event[0x3a] = 0x10
        withUnsafeBytes(of: UInt32(window)) { event.replaceSubrange(0x3c..<0x40, with: $0) }
        event.replaceSubrange(0x20..<0x30, with: repeatElement(0xff, count: 0x10))
        for phase: UInt8 in [1, 2] { event[0x08] = phase; _ = postEvent(&psn, &event) }
        return true
    }
}

// Must be a plain function: an event tap callback can't capture anything.
private func switcherTap(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    AppSwitcher.shared.handle(type, event) ? nil : Unmanaged.passUnretained(event)
}

// Drawn to the measurements of macOS's own switcher: a big rounded pill, icons on a 133 pt pitch (103 pt wide), a soft frosted square behind
// the selected one, its name beneath, and the Dock's red badge on top. Liquid Glass on macOS 26, frosted material before that.
// An app with several windows gets a tile for each.
struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    let pick: (Int) -> Void

    static let sidePad: CGFloat = 20, labelH: CGFloat = 27
    // `tile` is the pitch. It shrinks to keep a long list inside the screen.
    static func tile(count: Int, screenWidth: CGFloat) -> CGFloat { max(56, min(133, (screenWidth * 0.92 - 2 * sidePad) / CGFloat(max(count, 1)))) }
    static func highlight(_ tile: CGFloat) -> CGFloat { tile * 0.887 }
    static func topPad(_ tile: CGFloat) -> CGFloat { tile * 0.21 }
    static func size(count: Int, tile: CGFloat, names: Bool) -> NSSize {
        NSSize(width: max(tile * CGFloat(count) + 2 * sidePad, 260), height: topPad(tile) + highlight(tile) + (names ? 30 : labelH))
    }

    // The app's name, and the window's title too when the app has more than one window.
    var name: String {
        guard let s = model.current else { return "" }
        let n = s.app.localizedName ?? ""
        let title = s.window?.title ?? ""
        let several = model.selectedWindows.count > 1
        return several && !title.isEmpty ? n + " — " + (title.count > 40 ? title.prefix(40) + "…" : title) : n
    }

    var body: some View {
        let tile = model.tile, hi = Self.highlight(tile), icon = tile * 0.775 // the icon itself; its image has about 20% empty margin, hence the 1.24
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(model.rows.enumerated()), id: \.element.stop.id) { r, row in
                    let a = row.stop.app, i = r, sel = model.selectedRow
                    ZStack {
                        RoundedRectangle(cornerRadius: tile * 0.2, style: .continuous)
                            .fill(.primary.opacity(i == sel ? 0.18 : 0))
                            .overlay(RoundedRectangle(cornerRadius: tile * 0.2, style: .continuous).strokeBorder(.primary.opacity(i == sel ? 0.3 : 0), lineWidth: 1.5))
                            .frame(width: hi, height: hi)
                        Image(nsImage: a.icon ?? NSImage()).resizable().scaledToFit().frame(width: icon * 1.24, height: icon * 1.24)
                            .opacity(a.isHidden ? 0.45 : 1)
                        if let badge = model.badges[a.localizedName ?? ""] {
                            Text(badge).font(.system(size: tile * 0.19, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                                .padding(.horizontal, tile * 0.08).frame(minWidth: tile * 0.37, minHeight: tile * 0.37)
                                .background(Capsule().fill(Color(red: 0.89, green: 0.29, blue: 0.24)))
                                .offset(x: icon / 2 - tile * 0.15, y: -icon / 2 + tile * 0.087)
                        }
                    }
                    .frame(width: tile, height: hi)
                    .overlay(alignment: .bottom) {
                        if model.names { Text(a.localizedName ?? "").font(.system(size: 11)).lineLimit(1).frame(width: tile - 4).offset(y: 16) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { pick(row.index) }
                }
            }
            .padding(.top, Self.topPad(tile))
            if !model.names {
                // The name sits under the selected icon, kept inside the panel.
                GeometryReader { g in
                    let half = CGFloat(name.count) * 3.7 + 8
                    let x = (g.size.width - tile * CGFloat(model.rows.count)) / 2 + (CGFloat(model.selectedRow) + 0.5) * tile
                    Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).lineLimit(1).fixedSize()
                        .position(x: min(max(x, half), g.size.width - half), y: Self.labelH / 2 + 1)
                }
                .frame(height: Self.labelH)
            }
        }
        .padding(.horizontal, Self.sidePad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .stylePanel(model.panel, RoundedRectangle(cornerRadius: min(50, (Self.topPad(tile) + hi + Self.labelH) / 2), style: .continuous))
        .styleScheme(model.panel)
    }
}

extension View {
    @ViewBuilder func glassPanel(_ corner: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(SwitcherMaterial().clipShape(shape)).overlay(shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        }
    }
}

struct SwitcherMaterial: NSViewRepresentable {
    @Environment(\.colorScheme) var scheme
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = scheme == .dark ? .hudWindow : .menu }
}

// The previews. Thumbnail: a card for the selected window, floating above the switcher. Full screen: the selected window at its real
// size, where it sits, over a veil that washes out the rest of the screen.
struct SwitcherBackdrop: View {
    @ObservedObject var model: SwitcherModel
    @Environment(\.colorScheme) var scheme

    var body: some View {
        let sf = model.screenFrame
        ZStack(alignment: .topLeading) {
            if model.style == .full {
                (scheme == .dark ? Color.black : Color.white).opacity(0.45)
                if let w = model.current?.window, let img = model.images[w.id] {
                    Image(decorative: img, scale: 1).resizable()
                        .background(Color(white: scheme == .dark ? 0.12 : 0.95))
                        .frame(width: w.at.width, height: w.at.height)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 22, y: 8)
                        .position(x: w.at.midX - sf.minX, y: sf.maxY - w.at.midY)
                }
            } else if model.style == .thumbnail {
                card(sf)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // A card for each window of the selected app, side by side above the switcher; the current one is ringed.
    @ViewBuilder func card(_ sf: CGRect) -> some View {
        if let cur = model.current, cur.window != nil {
            let ws = model.selectedWindows
            let gap: CGFloat = 12, pad: CGFloat = 12, maxH: CGFloat = 170
            let widths = ws.map { w -> CGFloat in max(110, model.images[w.id].map { maxH * CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 190) }
            let k = min(1, (sf.width * 0.9 - 2 * pad) / max(widths.reduce(0, +) + gap * CGFloat(ws.count - 1), 1)) // shrink together to fit the screen
            let panelHeight = (maxH + 30) * k + 2 * pad
            HStack(spacing: gap * k) {
                ForEach(Array(ws.enumerated()), id: \.element.id) { i, w in
                    TitledWindowCard(image: model.images[w.id], icon: cur.app.icon, name: w.title.isEmpty ? cur.app.localizedName ?? "" : w.title,
                                     on: w.id == cur.window?.id, width: widths[i] * k, height: maxH * k, k: k)
                }
            }
            .padding(pad)
            // The shadow is the panel's alone; on the whole stack every card and title would cast one.
            .background { Color.clear.stylePanel(model.panel, RoundedRectangle(cornerRadius: 22, style: .continuous)).shadow(color: .black.opacity(0.3), radius: 14, y: 5) }
            .styleScheme(model.panel)
            .position(x: model.tileFrame.midX - sf.minX, y: sf.maxY - (model.tileFrame.maxY + 10) - panelHeight / 2)
        }
    }
}

// A window's picture, or its app's icon and why there's no picture.
struct WindowCard: View {
    let image: CGImage?
    let icon: NSImage?
    let iconSize: CGFloat
    var note = "Switch to it once to preview"
    @Environment(\.colorScheme) var scheme

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1).resizable().scaledToFill().background(Color(white: scheme == .dark ? 0.12 : 0.95))
        } else {
            VStack(spacing: 6) {
                Image(nsImage: icon ?? NSImage()).resizable().scaledToFit().frame(width: iconSize, height: iconSize)
                Text(note).font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 6)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).glassPanel(12)
        }
    }
}
