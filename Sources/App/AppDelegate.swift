// App lifecycle: menu bar item, app menus, hotkeys, showing/hiding the shelf, windows, and sample-data mode.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import SQLite3

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model = PickerModel()
    let onboarding = Onboarding()
    var panel: Panel!
    var settingsWindow: NSWindow?
    var onboardingWindow: NSWindow?
    var statusItem: NSStatusItem!
    var openItem: NSMenuItem!
    var pauseItem: NSMenuItem!
    var ignoreItem: NSMenuItem!
    var stopRecordingItem: NSMenuItem!
    var stayAwakeItem: NSMenuItem!
    var shelfHotkey: EventHotKeyRef?
    var registeredHotkey = ""
    var sampler: NSColorSampler?
    var dropSession = false
    var dropWatch: Timer?
    var shortcutsHotkey: EventHotKeyRef?
    var glanceHotkey: EventHotKeyRef?
    var glanceItem: NSMenuItem!
    var recentHotkeys: [EventHotKeyRef?] = []
    var mockBackdrop: NSWindow?
    var shortcutsItem: NSMenuItem!
    var bag: Set<AnyCancellable> = []
    let quickActions = QuickActions()

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = makeMainMenu()
        NSApp.servicesProvider = quickActions // Finder Quick Actions (NSServices in build.sh)
        if isMock { return runMock() }
        setupPanel()
        Notch.shared.start()
        WindowSnap.shared.start()
        AppSwitcher.shared.start()
        DockPreview.shared.start()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = menuBarGlyph()
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.toolTip = "Stash"
        let menu = NSMenu()
        menu.delegate = self
        stopRecordingItem = menu.addItem(withTitle: "Stop Screen Recording", action: #selector(stopRecording), keyEquivalent: "")
        stopRecordingItem.target = self
        openItem = menu.addItem(withTitle: "Open Shelf", action: #selector(show as () -> Void), keyEquivalent: "")
        openItem.target = self
        shortcutsItem = menu.addItem(withTitle: "Open Shortcuts", action: #selector(openShortcuts), keyEquivalent: "")
        shortcutsItem.target = self
        glanceItem = menu.addItem(withTitle: "Open Glance", action: #selector(openGlance), keyEquivalent: "")
        glanceItem.target = self
        menu.addItem(withTitle: "Open File Tray", action: #selector(openTray), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Stash", action: #selector(openMain), keyEquivalent: "o").target = self
        menu.addItem(withTitle: "Pick Color from Screen", action: #selector(pickColor), keyEquivalent: "").target = self
        stayAwakeItem = menu.addItem(withTitle: "Stay Awake", action: #selector(toggleStayAwake), keyEquivalent: "")
        stayAwakeItem.target = self
        pauseItem = menu.addItem(withTitle: "Pause Capture", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        ignoreItem = menu.addItem(withTitle: "Never Save from This App", action: #selector(ignoreFrontApp), keyEquivalent: "")
        ignoreItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Welcome Guide", action: #selector(showOnboarding), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Switcher Tour", action: #selector(showSwitcherTour), keyEquivalent: "").target = self
        NotificationCenter.default.addObserver(self, selector: #selector(showSwitcherTour), name: .showSwitcherTour, object: nil)
        menu.addItem(withTitle: "About Stash", action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        // Menu-bar badge: recording, then paste-queue count.
        Publishers.CombineLatest4(PasteQueue.shared.$active, PasteQueue.shared.$items, ScreenRecorder.shared.$recording, CameraScreenRecorder.shared.$recording)
            .sink { [weak self] active, items, screenRec, camRec in
                let rec = screenRec || camRec
                self?.statusItem.button?.title = rec ? " ● REC" : active ? " \(items.count)" : ""
                self?.statusItem.button?.contentTintColor = rec ? .systemRed : nil
            }
            .store(in: &bag)

        installHotkeyHandler()
        registerShelfHotkey()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.registerShelfHotkey() }

        Store.shared.trim()
        watcher.start()
        // Opening Stash again (Finder, Spotlight, Dock) shows the main window. Menu-bar apps don't get the usual
        // "reopen" callback, so listen for the request directly.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleReopen(_:withReply:)),
                                                     forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
        if !UserDefaults.standard.bool(forKey: "onboarded") { showOnboarding() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { updateSpotlight() }
        fixLoginItemLocation()
        Updater.shared.start()
    }

    @MainActor @objc func checkForUpdates() { Updater.shared.check(manual: true) }

    func applicationWillTerminate(_ n: Notification) {
        Store.shared.purgeTrash()
        Caffeine.shared.stop()
    }

    // Clicking the Dock icon (shown while the main window is open) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainWindowController.shared.show() }
        return true
    }

    // Standard Mac menus for Stash's windows: ⌘W closes a window (Stash keeps running in the menu bar),
    // ⌘Q quits, and ⌘C/⌘V/⌘A/⌘Z work in text fields. Shown while a Stash window is in front.
    func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem()
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            holder.submenu = m
            main.addItem(holder)
        }
        func item(_ title: String, _ action: Selector?, _ key: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }
        submenu("Stash", [
            item("About Stash", #selector(showAbout), "", target: self),
            item("Check for Updates…", #selector(checkForUpdates), "", target: self),
            .separator(),
            item("Settings…", #selector(openSettings), ",", target: self),
            .separator(),
            item("Hide Stash", #selector(NSApplication.hide(_:)), "h"),
            item("Quit Stash", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("File", [
            item("Open Shortcuts", #selector(openShortcuts), "", target: self),
            .separator(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:)), ""),
        ])
        return main
    }

    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool { handleSpotlight(userActivity) }

    // If "open at login" was registered from another copy of the app (an old build, or the old Clipshelf name),
    // register it again from this one so macOS launches the right app at login. Runs once per location.
    func fixLoginItemLocation() {
        let path = Bundle.main.bundlePath, d = UserDefaults.standard
        guard path.hasPrefix("/Applications/"), SMAppService.mainApp.status == .enabled, d.string(forKey: "loginItemPath") != path else { return }
        try? SMAppService.mainApp.unregister()
        try? SMAppService.mainApp.register()
        d.set(path, forKey: "loginItemPath")
    }

    @objc func openMain() { MainWindowController.shared.show() }
    @objc func handleReopen(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) { MainWindowController.shared.show() }
    @objc func openShortcuts() { show(mode: .shortcuts) }
    @objc func openGlance() { show(mode: .glance) }
    @objc func openTray() { Notch.shared.openPinned() }
    @objc func stopRecording() {
        Task {
            if ScreenRecorder.shared.recording { await ScreenRecorder.shared.stop() }
            if CameraScreenRecorder.shared.recording { await CameraScreenRecorder.shared.stop() }
        }
    }
    @objc func toggleStayAwake() { Caffeine.shared.toggle() }

    // Open Clipboard (⌃⌘V), Open Shortcuts (⌃⌘B), Open Glance (⌃⌘G) and paste-a-recent-clip (⌃⌘1…0), as set in Settings.
    // Pressing a shelf shortcut again closes the shelf; pressing the other one switches mode.
    func registerShelfHotkey() {
        let clip = Shortcut.openClipboard.combo, short = Shortcut.openShortcuts.combo, recent = Shortcut.pasteRecent.combo, glance = Shortcut.openGlance.combo
        let signature = clip.stored + short.stored + glance.stored + recent.stored
        guard signature != registeredHotkey else { return }
        registeredHotkey = signature
        ([shelfHotkey, shortcutsHotkey, glanceHotkey] + recentHotkeys).compactMap { $0 }.forEach { UnregisterEventHotKey($0) }
        shelfHotkey = registerHotkey(clip.key, mods: clip.carbonMods) { [weak self] in self?.toggleShelf(.clips) }
        shortcutsHotkey = clip == short ? nil : registerHotkey(short.key, mods: short.carbonMods) { [weak self] in self?.toggleShelf(.shortcuts) }
        glanceHotkey = glance == clip || glance == short ? nil : registerHotkey(glance.key, mods: glance.carbonMods) { [weak self] in self?.toggleShelf(.glance) }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0]
        recentHotkeys = digits.enumerated().map { i, key in
            registerHotkey(key, mods: recent.carbonMods) { if Store.shared.clips.indices.contains(i) { paste(Store.shared.clips[i]) } }
        }
        openItem?.title = "Open Clipboard (\(hotkeyLabel))"
        shortcutsItem?.title = "Open Shortcuts (\(shortcutsHotkeyLabel))"
        glanceItem?.title = "Open Glance (\(glanceHotkeyLabel))"
    }

    func toggleShelf(_ mode: ShelfMode) {
        if panel.isVisible && model.shown && model.mode == mode { close() } else if panel.isVisible && model.shown { model.mode = mode } else { show(mode: mode) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        // Clicking the menu-bar icon doesn't activate us, so the frontmost app is still the one the user was in.
        let front = NSWorkspace.shared.frontmostApplication
        ignoreItem.isHidden = front?.bundleIdentifier == nil || ignoredApps.contains(front?.bundleIdentifier ?? "")
        ignoreItem.title = "Never Save from \(front?.localizedName ?? "This App")"
        ignoreItem.representedObject = front?.bundleIdentifier
        stopRecordingItem.isHidden = !(ScreenRecorder.shared.recording || CameraScreenRecorder.shared.recording)
        stayAwakeItem.state = Caffeine.shared.active ? .on : .off
    }

    @objc func ignoreFrontApp() {
        guard let b = ignoreItem.representedObject as? String else { return }
        UserDefaults.standard.set((ignoredApps + [b]).joined(separator: "\n"), forKey: "ignoredApps")
    }

    func setupPanel() {
        panel = Panel(contentRect: NSRect(origin: .zero, size: shelfSize),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar // sits over the menu bar, hanging from the notch
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let host = NSHostingView(rootView: PickerView(m: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        host.sizingOptions = [] // we size the panel ourselves (it grows downward for the preview)
        panel.contentView = host
        model.onPick = { [weak self] clip, plain in self?.hide(); paste(clip, plain: plain); self?.reshowIfPinned() }
        model.act = { [weak self] work in self?.hide(); DispatchQueue.main.async { work(); self?.reshowIfPinned() } }
        model.onSettings = { [weak self] in self?.openSettings() }
        model.onPickColor = { [weak self] in self?.pickColor() }
        model.$previewing.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.resize() }.store(in: &bag)
        model.$mode.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.resize() }.store(in: &bag)

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.panel.isKeyWindow else { return e }
            return self.handleKey(e) ? nil : e
        }
    }

    // Shelf keyboard handling. Returns true when the key was used.
    func handleKey(_ e: NSEvent) -> Bool {
        let m = model, store = Store.shared
        if m.naming != nil {
            if e.keyCode == 53 { m.naming = nil; return true }
            return false
        }
        let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        let chars = e.charactersIgnoringModifiers?.lowercased() ?? ""
        // A shortcut set to a plain key (Space, a letter) only counts while the search box is empty.
        let pressed = { (s: Shortcut) in s.combo.matches(e) && (!s.combo.typesText || m.query.isEmpty) }
        if pressed(.switchMode) { let o = ShelfMode.ordered; m.mode = o[(o.firstIndex(of: m.mode)! + 1) % o.count]; return true }
        if m.mode != .clips { return handleShortcutKey(e, cmd: cmd, chars: chars) } // Glance: typing searches apps
        let items = m.results
        if pressed(.nextTab) { m.stepTab(1); return true }
        if pressed(.previousTab) { m.stepTab(-1); return true }
        if pressed(.preview) || pressed(.previewWhileSearching) { m.previewing.toggle(); return true }
        if pressed(.undoDelete) { store.undoDelete(); return true }
        if pressed(.favorite) { if let sel = m.selected { store.togglePin(sel.id) }; return true }
        if pressed(.nameClip) { if let sel = m.selected { m.startNaming(.clipTitle(sel.id), initial: sel.title ?? "") }; return true }
        if pressed(.deleteClip) {
            store.deleteByUser(m.picked.isEmpty ? (m.selected.map { [$0] } ?? []) : m.pickedClips)
            m.picked = []
            return true
        }

        if let n = Int(chars), (1...9).contains(n), !e.modifierFlags.contains(.control) {
            if cmd { m.selectTab(n - 1); return true }
            if m.query.isEmpty {
                if items.indices.contains(n - 1) { m.onPick(items[n - 1], shift) }
                return true
            }
        }
        switch e.keyCode {
        case 124 where m.query.isEmpty, 125: m.selection = min(m.selection + 1, max(items.count - 1, 0)); return true
        case 123 where m.query.isEmpty, 126: m.selection = max(m.selection - 1, 0); return true
        case 36 where cmd, 76 where cmd:
            let q = m.query.trimmingCharacters(in: .whitespaces)
            if q.count >= 2, let t = allTools.first(where: { $0.matches(q) }) { m.act { launch(t) } }
            return true
        case 36, 76:
            if !m.picked.isEmpty { let c = m.pickedClips; m.picked = []; m.act { pasteMany(c) } }
            else if let sel = m.selected { m.onPick(sel, shift) }
            return true
        case 53:
            if m.previewing { m.previewing = false } else if !m.picked.isEmpty { m.picked = [] } else { close() }
            return true
        default: break
        }
        if cmd, chars == "," { openSettings(); return true }
        return false
    }

    func handleShortcutKey(_ e: NSEvent, cmd: Bool, chars: String) -> Bool {
        let m = model, items = m.toolItems, apps = m.appItems
        // Apps come first while searching, then tools.
        let app = apps.indices.contains(m.selection) ? apps[m.selection] : nil
        let sel = items.indices.contains(m.selection - apps.count) ? items[m.selection - apps.count] : nil
        if let n = Int(chars), (1...9).contains(n), !cmd, m.query.isEmpty, m.mode == .shortcuts {
            if items.indices.contains(n - 1) { m.act { launch(items[n - 1]) } }
            return true
        }
        switch e.keyCode {
        case 124 where m.query.isEmpty, 125: m.selection = min(m.selection + 1, max(items.count + apps.count - 1, 0)); return true
        case 123 where m.query.isEmpty, 126: m.selection = max(m.selection - 1, 0); return true
        case 36, 76:
            if let a = m.glanceAnswer?.copied {
                // Straight to the pasteboard (not copyText), so the answer also lands in clip history.
                m.act { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a, forType: .string) }
            } else if m.mode == .glance && (m.glanceAnswer != nil || calcLooksLikeMath(m.query) && sel == nil && app == nil) {
                withAnimation(.linear(duration: 0.3)) { m.shakes += 1 }
            } else if let sel { m.act { launch(sel) } } else if let app { m.act { openApp(app) } }
            return true
        case 53: if !m.query.isEmpty { m.query = "" } else { close() }; return true
        case 51 where cmd && m.query.isEmpty: if let sel { ToolStore.shared.removeShortcut(sel.id) }; return true
        default: break
        }
        if cmd, chars == "," { openSettings(); return true }
        return false
    }

    func resize() {
        guard panel != nil else { return }
        var f = panel.frame
        let h = model.shelfHeight
        f.origin.y = f.maxY - h
        f.size.height = h
        panel.setFrame(f, display: true)
        // The field editor keeps its old spot when the window changes height (Glance is taller): re-seat it.
        if let tv = panel.firstResponder as? NSTextView, let tf = tv.delegate as? NSTextField {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.panel.makeFirstResponder(nil); self.panel.makeFirstResponder(tf); tf.currentEditor()?.selectedRange = NSRange(location: tf.stringValue.count, length: 0) }
        }
    }

    @objc func show() { show(mode: .clips) }

    func show(mode: ShelfMode) { show(mode: mode, key: true) }

    // Hovering the notch: the shelf drops down on Glance without taking the keyboard, and goes away when the
    // pointer leaves it. Clicking into it or pinning it makes it a normal shelf.
    var hoverSession = false
    func showFromHover() {
        guard !(panel.isVisible && model.shown) else { return }
        show(mode: .glance, key: false)
        hoverSession = true
    }

    func hoverMoved(_ p: NSPoint) {
        guard hoverSession, model.shown else { return }
        if panel.isKeyWindow || model.pinned { hoverSession = false; return }
        if NSEvent.pressedMouseButtons == 0 && !panel.frame.insetBy(dx: -12, dy: -12).contains(p) { hoverSession = false; hide() }
    }

    func show(mode: ShelfMode, key: Bool) {
        hoverSession = false
        dropSession = false
        model.mode = mode
        model.query = ""
        model.selection = 0
        model.previewing = false
        model.naming = nil
        model.picked = []
        model.dragging = nil
        model.trusted = AXIsProcessTrusted()
        InstalledApps.shared.refresh()
        onboarding.triedShortcut = true
        panel.hasShadow = UserDefaults.standard.bool(forKey: "lightShelf")
        placeAtTop()
        if key { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        model.shown = true
    }

    // A tool is being dragged in the main window: drop the shelf down (without taking focus) as a drop target,
    // and put it away again shortly after the mouse is released.
    func showForDrop() {
        guard !(panel.isVisible && model.shown) || model.mode != .shortcuts else { return }
        model.mode = .shortcuts
        model.query = ""
        model.selection = 0
        model.previewing = false
        dropSession = true
        placeAtTop()
        panel.orderFrontRegardless()
        model.shown = true
        dropWatch?.invalidate()
        dropWatch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] t in
            guard NSEvent.pressedMouseButtons == 0 else { return }
            t.invalidate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                guard let self, self.dropSession, !self.panel.isKeyWindow else { return }
                self.dropSession = false
                self.hide()
            }
        }
    }

    func placeAtTop() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let f = screen.frame
        model.notchGap = screen.auxiliaryTopLeftArea.flatMap { l in screen.auxiliaryTopRightArea.map { $0.minX - l.maxX } } ?? 0
        let h = model.shelfHeight
        panel.setFrame(NSRect(x: f.midX - shelfSize.width / 2, y: f.maxY - h, width: shelfSize.width, height: h), display: true)
    }

    // Esc, the shortcut again, or Close: hides it and lets go of the pin. Pastes use hide() then reshowIfPinned().
    func close() { model.pinned = false; hide() }

    func hide() {
        model.shown = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if !self.model.shown { self.model.previewing = false; self.panel.orderOut(nil) } }
    }

    // Pinned: after a paste or tool goes to the app underneath, the shelf comes back without taking the keyboard.
    func reshowIfPinned() {
        guard model.pinned else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard self.model.pinned, !self.model.shown else { return }
            self.model.shown = true
            self.panel.orderFrontRegardless()
        }
    }

    func windowDidResignKey(_ n: Notification) {
        guard !isMock, !model.pinned, (n.object as? NSWindow) === panel else { return }
        // Clicking into one of the shelf's popovers (Add tool, Customize Tile) moves focus there; keep the shelf open.
        DispatchQueue.main.async { if NSApp.keyWindow?.parent !== self.panel && NSApp.keyWindow !== self.panel { self.hide() } }
    }

    func windowWillClose(_ n: Notification) {
        if (n.object as? NSWindow) === onboardingWindow { UserDefaults.standard.set(true, forKey: "onboarded") }
    }

    @objc func pickColor() {
        if panel?.isVisible == true { hide() }
        let s = NSColorSampler()
        sampler = s
        toast("Click anywhere to pick a color · Esc cancels", symbol: "eyedropper")
        s.show { [weak self] picked in
            self?.sampler = nil
            guard let c = picked?.usingColorSpace(.sRGB) else { return toast("Color picker closed", symbol: "eyedropper") }
            let v: RGB = (Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
            Store.shared.add(Clip(kind: .color, text: hex(v), app: "Color Picker", bundle: "com.apple.DigitalColorMeter"))
            if let clip = Store.shared.clips.first { write(clip, plain: false) } // ready to ⌘V
            toast("Copied \(hex(v)) — ⌘V to paste", symbol: "eyedropper.full")
        }
    }

    @objc func openSettings() {
        if panel?.isVisible == true { hide() }
        if settingsWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Stash Settings"
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: SettingsView(showWelcome: { [weak self] in self?.showOnboarding() }))
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showOnboarding() {
        onboarding.step = 0
        onboarding.triedShortcut = false
        if onboardingWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 500), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: OnboardingView(o: onboarding))
            w.center()
            onboardingWindow = w
            onboarding.finish = { [weak w] in w?.close() }
        }
        NSApp.activate()
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    var tourWindow: NSWindow?
    let tour = SwitcherTour()
    @objc func showSwitcherTour() {
        tour.step = 0
        if tourWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 500), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: SwitcherTourView(t: tour))
            w.center()
            tourWindow = w
            tour.finish = { [weak w] in w?.close() }
        }
        NSApp.activate()
        tourWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func togglePause() {
        Store.shared.paused.toggle()
        pauseItem.state = Store.shared.paused ? .on : .off
        statusItem.button?.appearsDisabled = Store.shared.paused // dimmed icon = not recording
    }

    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: "Clipboard history, Shortcuts and \(allTools.count) tools.\nNo accounts — everything stays on your Mac.",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]),
        ])
    }

    // --mock: shows the shelf filled with sample clips (nothing is saved), prints a window id for screencapture.
    // Env: MOCK_QUERY, MOCK_FILTER (kind), MOCK_COLLECTION, MOCK_FAVS=1, MOCK_SEL, MOCK_PREVIEW=1, MOCK_PICKED=1, MOCK_HOVER=i,
    //      MOCK_QUEUE=1, MOCK_UNDO=1, MOCK_UNTRUSTED=1, MOCK_SETTINGS=1, MOCK_ABOUT=1, MOCK_ONBOARD=step, MOCK_SPACE=1, MOCK_NAMING=1, MOCK_MAIN=home|category:<name>|tool:<id>. Light shelf: -lightShelf YES.
    func runMock() {
        let env = ProcessInfo.processInfo.environment
        let s = Store.shared
        let img = NSImage(size: NSSize(width: 400, height: 260), flipped: false) { r in
            NSGradient(colors: [.systemTeal, .systemBlue])!.draw(in: r, angle: 90)
            NSColor.systemGreen.setFill()
            NSBezierPath(ovalIn: NSRect(x: -100, y: -180, width: 600, height: 300)).fill()
            ("INVOICE #2041" as NSString).draw(at: NSPoint(x: 30, y: 170), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 36), .foregroundColor: NSColor.white])
            ("Acme Corp · Total due $1,240.00" as NSString).draw(at: NSPoint(x: 30, y: 135), withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white])
            return true
        }
        let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try? png.write(to: s.imagesDir.appendingPathComponent("mock.png"))
        let ago = { (m: Double) in Date().addingTimeInterval(-m * 60) }
        let cwd = FileManager.default.currentDirectoryPath
        s.collections = ["Prompts", "Brand"]
        s.collectionColors = ["Prompts": "#7B61FF", "Brand": "#FF9F1C"]
        s.clips = [
            Clip(date: ago(0.2), kind: .text, text: "Thanks for reaching out! I'll get back to you by Friday with the updated proposal.", app: "Mail", bundle: "com.apple.mail", rich: "x.rtf"),
            Clip(date: ago(3), kind: .link, text: "https://developer.apple.com/documentation/vision", app: "Safari", bundle: "com.apple.Safari"),
            Clip(date: ago(8), kind: .color, text: "#FF5A5F", app: "Freeform", bundle: "com.apple.freeform", pinned: true, collection: "Brand", pinOrder: 1, title: "Primary"),
            Clip(date: ago(15), kind: .image, image: "mock.png", app: "Preview", bundle: "com.apple.Preview", ocr: "INVOICE #2041 Acme Corp total due $1,240.00"),
            Clip(date: ago(22), kind: .text, text: "{\"user\":{\"id\":42,\"name\":\"Ada\",\"roles\":[\"admin\",\"editor\"]},\"active\":true}", app: "Terminal", bundle: "com.apple.Terminal", pinned: true, pinOrder: 0, title: "Test user JSON"),
            Clip(date: ago(40), kind: .file, text: "\(cwd)/main.swift\n\(cwd)/build.sh", app: "Finder", bundle: "com.apple.finder"),
            Clip(date: ago(65), kind: .text, text: "You are a senior editor. Rewrite the following text to be clear and concise, keeping the author's voice:", app: "Notes", bundle: "com.apple.Notes", pinned: true, collection: "Prompts", pinOrder: 2, title: "Editor prompt"),
            Clip(date: ago(90), kind: .text, text: "Summarize this meeting transcript into decisions, owners and deadlines as a bulleted list.", app: "Notes", bundle: "com.apple.Notes", collection: "Prompts"),
            Clip(date: ago(180), kind: .color, text: "#2E86DE", app: "Freeform", bundle: "com.apple.freeform", collection: "Brand"),
            Clip(date: ago(1500), kind: .link, text: "https://github.com/apple/swift", app: "Safari", bundle: "com.apple.Safari"),
        ]
        if let r = env["MOCK_MAIN"] {
            let parts = r.split(separator: ":").map(String.init)
            let route: Route = parts[0] == "category" ? .category(ToolCategory.allCases.first { $0.rawValue.lowercased() == parts[1] } ?? .docs)
                : parts[0] == "tool" ? .tool(parts[1]) : .home
            MainWindowController.shared.show(route)
            if let q = env["MOCK_MAIN_SEARCH"] { MainModel.shared.search = q }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { print(MainWindowController.shared.window!.windowNumber); fflush(stdout) }
            return
        }
        if let step = env["MOCK_ONBOARD"].flatMap(Int.init) {
            showOnboarding()
            onboarding.step = step
            onboarding.triedShortcut = env["MOCK_TRIED"] != nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { print(self.onboardingWindow!.windowNumber); fflush(stdout) }
            return
        }
        if env["MOCK_ABOUT"] != nil {
            showAbout()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { print(NSApp.windows.first { $0.isVisible }!.windowNumber); fflush(stdout) }
            return
        }
        if env["MOCK_SETTINGS"] != nil {
            openSettings()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { print(self.settingsWindow!.windowNumber); fflush(stdout) }
            return
        }
        if env["MOCK_PLAYER"] != nil { mockSong() }
        if let mode = env["MOCK_NOTCH"] { // song (default), open, timer, volume
            let n = NotchModel.shared
            n.pomodoro = env["MOCK_POMODORO"].flatMap(Int.init)
            Notch.shared.start()
            if mode == "timer" { n.timerEnd = Date().addingTimeInterval(12 * 60 + 34) }
            if mode == "volume" { n.hud = .init(symbol: "speaker.wave.2.fill", level: 0.6) }
            if mode == "open" {
                n.tray = ["README.md", "build.sh", "Design/icon.swift"].map { URL(fileURLWithPath: cwd + "/" + $0) }
                n.timerEnd = Date().addingTimeInterval(12 * 60 + 34)
                n.calendarAccess = true
                n.nextEvent = NextEvent(title: "Design review", start: Date().addingTimeInterval(18 * 60 + 30), end: Date().addingTimeInterval(3600), color: .blue)
                NowPlaying.shared.position = 83; NowPlaying.shared.duration = 214; NowPlaying.shared.fetched = Date()
                n.expanded = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { print(Notch.shared.panel.windowNumber); fflush(stdout) }
            return
        }
        setupPanel()
        model.query = env["MOCK_QUERY"] ?? ""
        model.filter = env["MOCK_FILTER"].flatMap(Kind.init(rawValue:))
        model.collection = env["MOCK_COLLECTION"]
        model.pinnedOnly = env["MOCK_FAVS"] != nil
        model.selection = Int(env["MOCK_SEL"] ?? "0") ?? 0
        model.trusted = env["MOCK_UNTRUSTED"] == nil
        model.forceHover = env["MOCK_HOVER"].flatMap(Int.init)
        if env["MOCK_PICKED"] != nil { model.picked = [s.clips[0].id, s.clips[4].id, s.clips[1].id] }
        if env["MOCK_QUEUE"] != nil { PasteQueue.shared.items = Array(s.clips.prefix(3)); PasteQueue.shared.active = true }
        if env["MOCK_UNDO"] != nil { s.undoAvailable = true }
        if env["MOCK_NAMING"] != nil { model.startNaming(.newCollection(nil)) }
        if env["MOCK_MODE"] == "glance" { model.mode = .glance; model.query = env["MOCK_QUERY"] ?? ""; InstalledApps.shared.refresh(); mockSong() }
        if env["MOCK_MODE"] == "shortcuts" { model.mode = .shortcuts; model.query = env["MOCK_QUERY"] ?? ""; InstalledApps.shared.refresh() }
        if env["MOCK_WHITE"] != nil { // a plain white page behind the shelf
            let w = NSWindow(contentRect: NSScreen.main!.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.backgroundColor = .white
            w.orderFrontRegardless()
            mockBackdrop = w
        }
        placeAtTop()
        panel.hasShadow = UserDefaults.standard.bool(forKey: "lightShelf")
        panel.makeKeyAndOrderFront(nil)
        model.shown = true
        model.previewing = env["MOCK_PREVIEW"] != nil
        // MOCK_SPACE: press Space after the shelf is already on screen, like a real user.
        if env["MOCK_SPACE"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.model.previewing.toggle() } }
        if env["MOCK_ADDTOOL"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.model.addingTool = true } }
        NSApp.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { print(self.panel.windowNumber); fflush(stdout) }
    }

    // A made-up song with drawn cover art, for screenshots of the player (pick a view with `-playerStyle vinyl`).
    func mockSong() {
        let np = NowPlaying.shared
        let art = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { r in
            NSGradient(colors: [.systemPink, .systemOrange, .systemYellow])!.draw(in: r, angle: 60)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 95, dy: 95).offsetBy(dx: 40, dy: 50)).fill()
            ("SUNROOM" as NSString).draw(at: NSPoint(x: 22, y: 24), withAttributes: [.font: NSFont.systemFont(ofSize: 34, weight: .black), .foregroundColor: NSColor.white])
            return true
        }
        np.player = "Music"; np.title = "Golden Hour Drive"; np.artist = "The Sunroom Collective"
        np.art = art; np.tint = vividAverage(art); np.playing = true
    }
}
