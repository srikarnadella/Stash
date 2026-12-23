// Settings: defaults, shortcut labels, the menu-bar glyph, and the Settings window.
import AppKit
import SwiftUI
import FinderSync
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import AVFoundation
import EventKit
import CoreLocation
import UniformTypeIdentifiers
import SQLite3

// MARK: - Settings

func keyName(_ k: String) -> String { k == "space" ? "Space" : k.uppercased() }
func hotkeyCode(_ k: String, fallback: Int) -> Int { k == "space" ? kVK_Space : Int(keyCode(for: k, fallback: fallback)) }
let collectionPalette = ["#FF5A5F", "#FF9F1C", "#FFD60A", "#34C759", "#2EC4B6", "#2E86DE", "#7B61FF", "#FF6FB5"]
let paletteNames = ["Red", "Orange", "Yellow", "Green", "Teal", "Blue", "Purple", "Pink"]

func registerDefaults() {
    let shots = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") ?? "~/Desktop"
    UserDefaults.standard.register(defaults: [
        "historyLimit": 500, "retentionDays": 0, "hotkeyLetter": "v", "shortcutsLetter": "b", "hotkeyMods": 0, "lightShelf": false, "notchPlayer": true, "notchHover": true, "notchHUD": true,
        "ignoredApps": "com.apple.keychainaccess\ncom.apple.Passwords",
        "screenshotsOn": false, "screenshotFolder": (shots as NSString).expandingTildeInPath,
    ])
}

var ignoredApps: [String] { (UserDefaults.standard.string(forKey: "ignoredApps") ?? "").split(separator: "\n").map(String.init) }

func appName(_ bundle: String) -> String {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return bundle }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
}

// Menu-bar glyph: a little clip card hanging from a notch. Template image, so macOS tints it for light/dark menu bars.
func menuBarGlyph() -> NSImage {
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        NSColor.black.set()
        NSBezierPath(roundedRect: NSRect(x: 5, y: 0.8, width: 8, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
        let panel = NSBezierPath(roundedRect: NSRect(x: 2.25, y: 5.75, width: 13.5, height: 11), xRadius: 3.2, yRadius: 3.2)
        panel.lineWidth = 1.5
        panel.stroke()
        for x in [4.6, 7.7, 10.8] { NSBezierPath(roundedRect: NSRect(x: x, y: 8.6, width: 2.6, height: 2.6), xRadius: 0.8, yRadius: 0.8).fill() }
        NSBezierPath(roundedRect: NSRect(x: 5.2, y: 13, width: 7.6, height: 1.4), xRadius: 0.7, yRadius: 0.7).fill()
        return true
    }
    img.isTemplate = true
    return img
}

func openAccessibilitySettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
}


// MARK: - Settings window

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, around, shelf, clipboard, keyboard, permissions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .around: "Notch, ⌘Tab & Dock"
        case .shelf: "Shelf"
        case .clipboard: "Clipboard"
        case .keyboard: "Keyboard"
        case .permissions: "Permissions"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .around: "macwindow.on.rectangle"
        case .shelf: "rectangle.topthird.inset.filled"
        case .clipboard: "doc.on.clipboard"
        case .keyboard: "keyboard"
        case .permissions: "hand.raised"
        }
    }
}

// The ⌘Tab and Dock switches, used by Settings and the Welcome Guide. Without Accessibility they ask for it and stay off.
func featureSwitch(_ value: Binding<Bool>, dock: Bool) -> Binding<Bool> {
    Binding(get: { value.wrappedValue }) { on in
        if dock { DockPreview.shared.setEnabled(on) } else { AppSwitcher.shared.setEnabled(on) }
        let now = dock ? DockPreview.shared.enabled : AppSwitcher.shared.enabled
        if now == on { value.wrappedValue = now }
        else { // refused: show the click, then take it back, or the switch can stay looking on
            value.wrappedValue = on
            DispatchQueue.main.async { value.wrappedValue = now }
        }
        if !dock && now && UserDefaults.standard.string(forKey: "switcherPreview") != "off" && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }
}

struct SettingsView: View {
    @AppStorage("historyLimit") var limit = 500
    @AppStorage("retentionDays") var days = 0
    @AppStorage("spotlightTools") var spotlightTools = true
    @AppStorage("lightShelf") var lightShelf = false
    @AppStorage("panelStyle") var panelStyle = ""
    @AppStorage("shelfStyle") var shelfStyle = ""
    @AppStorage("switcherStyle") var switcherStyle = ""
    @AppStorage("dockStyle") var dockStyle = ""
    @AppStorage("windowPictures") var pictures = ""
    @AppStorage("notchPlayer") var notchPlayer = true
    @AppStorage("notchHover") var notchHover = true
    @AppStorage("notchHUD") var notchHUD = true
    @AppStorage("autoUpdate") var autoUpdate = true
    @AppStorage("appSwitcher") var appSwitcher = false
    @AppStorage("switcherPreview") var switcherPreview = "thumbnail"
    @AppStorage("switcherNames") var switcherNames = "focused"
    @AppStorage("dockPreview") var dockPreview = false
    @AppStorage("ignoredApps") var ignored = ""
    @AppStorage("screenshotsOn") var shotsOn = false
    @AppStorage("screenshotFolder") var shotFolder = ""
    @ObservedObject var snap = WindowSnap.shared
    @State var page = SettingsPage.general
    @State var loginOn = SMAppService.mainApp.status == .enabled
    @State var confirmClear = false
    @State var tick = 0 // permissions change in System Settings; redraw now and then to show it
    var showWelcome: () -> Void = {}

    var ignoredList: [String] { ignored.split(separator: "\n").map(String.init) }
    func style(_ own: String) -> PanelStyle { .from(own: own, shared: panelStyle, lightShelf: lightShelf) }
    func stylePicker(_ title: String, _ note: String, _ own: Binding<String>) -> some View {
        Picker(selection: Binding(get: { style(own.wrappedValue) }, set: { own.wrappedValue = $0.rawValue })) {
            ForEach(PanelStyle.allCases, id: \.self) { Text($0.title).tag($0) }
        } label: { Text(title); if !note.isEmpty { Text(note) } }
        .pickerStyle(.segmented)
    }

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsPage.allCases, selection: Binding(get: { page }, set: { page = $0 ?? page })) { p in
                Label(p.title, systemImage: p.symbol).tag(p)
            }
            .listStyle(.sidebar)
            .frame(width: 200)
            Divider()
            Form { content }.formStyle(.grouped).id(page)
        }
        .frame(width: 760, height: 640)
        .confirmationDialog("Clear history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { Store.shared.clearUnpinned() }
        } message: { Text("Favorites and collections are kept. You can undo with ⌘Z in the shelf.") }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in tick += 1 }
    }

    @ViewBuilder var content: some View {
        switch page {
        case .general: general
        case .around: around
        case .shelf: ShelfOrderSection()
        case .clipboard: clipboard
        case .keyboard: keyboard
        case .permissions: PermissionsSection(tick: tick)
        }
    }

    var general: some View {
        Section {
            Toggle("Launch at login", isOn: $loginOn)
                .onChange(of: loginOn) { _, on in
                    if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                    loginOn = SMAppService.mainApp.status == .enabled
                }
            Toggle("Show tools in Spotlight", isOn: $spotlightTools)
                .onChange(of: spotlightTools) { updateSpotlight() }
                .help("Search “compress pdf” or “stay awake” with ⌘Space. Only tools are listed — never your clipboard.")
            Toggle("Check for updates automatically", isOn: $autoUpdate)
                .help("Once a day, asks GitHub whether there's a newer Stash. Installing always asks first.")
            LabeledContent {
                Button(FIFinderSyncController.isExtensionEnabled ? "Manage…" : "Turn On…") { FIFinderSyncController.showExtensionManagementInterface() }
            } label: { Text("New file from the Desktop"); Text("Right-click the Desktop for a new Markdown file or text note.") }
            LabeledContent("Welcome Guide") { Button("Show") { showWelcome() } }
        }
    }

    // The notch, ⌘Tab and Dock previews: what they share first, then each one's own switches.
    @ViewBuilder var around: some View {
        Section {
            HStack(spacing: 10) {
                ForEach([(FeatureSketch.Kind.notch, "Notch"), (.switcher, "⌘Tab"), (.dock, "Dock")], id: \.1) { kind, name in
                    VStack(spacing: 4) { FeatureSketch(kind: kind, style: style(kind == .notch ? shelfStyle : kind == .dock ? dockStyle : switcherStyle)); Text(name).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        Section("⌘Tab and Dock") {
            Picker(selection: Binding(get: { pictureStyle(stored: pictures.isEmpty ? nil : pictures, legacy: switcherPreview) }, set: { pictures = $0.rawValue })) {
                Text("Thumbnail").tag(SwitcherPreview.thumbnail); Text("Full screen").tag(SwitcherPreview.full)
            } label: { Text("Window pictures"); Text("For ⌘Tab and the Dock") }
            .pickerStyle(.segmented)
        }
        Section("Notch") {
            stylePicker("Style", "The shelf that drops from the notch", $shelfStyle)
            Toggle("Show what's playing", isOn: $notchPlayer).help("Album art and levels beside the notch while Music or Spotify plays.")
            Toggle("Open on hover", isOn: $notchHover)
                .help("Song, next meeting, timers and the file tray. It closes when the pointer leaves, unless you click into it or pin it. Drag files at the notch to park them.")
            Toggle("Show volume and charging", isOn: $notchHUD)
        }
        Section("⌘Tab") {
            stylePicker("Style", "", $switcherStyle)
            Toggle(isOn: featureSwitch($appSwitcher, dock: false)) {
                Text("Use Stash's App Switcher"); Text("⌘Tab steps through every window. ⌘Q quits, ⌘H hides, ⌘Esc cancels.")
            }
            Toggle("Show window pictures", isOn: Binding(get: { switcherPreview != "off" }, set: { on in
                if pictures.isEmpty { pictures = windowPictures.rawValue } // keep a Full screen choice through off and on
                switcherPreview = on ? "thumbnail" : "off"
                if on && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
            })).disabled(!appSwitcher)
            Picker("Names under icons", selection: $switcherNames) { Text("When focused").tag("focused"); Text("Always").tag("always") }
                .pickerStyle(.segmented).disabled(!appSwitcher)
        }
        Section("Dock") {
            stylePicker("Style", "", $dockStyle)
            Toggle(isOn: featureSwitch($dockPreview, dock: true)) {
                Text("Show window previews on hover")
                if UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") == true { Text("Your Dock hides itself, and previews don't work with that yet.") }
                else { Text("Rest the pointer on an app's Dock icon, then click a window.") }
            }
        }
        Section("Window Snap") {
            Toggle(isOn: $snap.enabled) { Text("Keyboard shortcuts"); Text("\(Shortcut.windowSnap.label) with an arrow, Return or a letter snaps the front window.") }
        }
    }

    @ViewBuilder var keyboard: some View {
        Section {
            ForEach(Shortcut.allCases.filter(\.global)) { s in LabeledContent(s.title) { ShortcutRecorder(s) } }
        } header: { Text("In any app") } footer: {
            Text("Click a shortcut, then press the keys you want. These need ⌘, ⌃ or ⌥ so they don't get in the way of typing.").foregroundStyle(.secondary)
        }
        Section {
            ForEach(Shortcut.allCases.filter { !$0.global }) { s in LabeledContent(s.title) { ShortcutRecorder(s) } }
        } header: { Text("In the shelf") } footer: {
            Text("Arrows move, Return pastes (⇧ for plain text), Esc closes, 1–9 picks, and ⌘1–9 jumps to a tab. A key without ⌘, ⌃ or ⌥ only works while the search box is empty.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder var clipboard: some View {
            Section {
                Picker("Keep up to", selection: $limit) { ForEach([100, 250, 500, 1000, 5000], id: \.self) { Text("\($0) clips").tag($0) } }
                Picker("Delete clips older than", selection: $days) {
                    Text("Never").tag(0); Text("1 day").tag(1); Text("1 week").tag(7); Text("1 month").tag(30); Text("3 months").tag(90)
                }
                Button("Clear History…", role: .destructive) { confirmClear = true }
            } header: { Text("History") } footer: {
                Text("Favorites and clips in collections are never deleted automatically.").foregroundStyle(.secondary)
            }
            .onChange(of: limit) { Store.shared.trim() }
            .onChange(of: days) { Store.shared.trim() }

            Section {
                Toggle("Also save screenshots saved as files", isOn: $shotsOn)
                HStack {
                    Text((shotFolder as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…") {
                        let p = NSOpenPanel()
                        p.canChooseDirectories = true; p.canChooseFiles = false
                        p.directoryURL = URL(fileURLWithPath: shotFolder)
                        if p.runAboveStash() == .OK, let u = p.url { shotFolder = u.path }
                    }
                }
            } header: { Text("Screenshots") } footer: {
                Text("Screenshots copied to the clipboard are always saved. This adds new image files that appear in the folder.").foregroundStyle(.secondary)
            }

            Section {
                ForEach(ignoredList, id: \.self) { b in
                    HStack {
                        if let icon = appIcon(b) { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                        Text(appName(b))
                        Spacer()
                        Button { ignored = ignoredList.filter { $0 != b }.joined(separator: "\n") } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add App…") {
                    let p = NSOpenPanel()
                    p.allowedContentTypes = [.application]
                    p.directoryURL = URL(fileURLWithPath: "/Applications")
                    if p.runAboveStash() == .OK, let u = p.url, let b = Bundle(url: u)?.bundleIdentifier, !ignoredList.contains(b) {
                        ignored = (ignoredList + [b]).joined(separator: "\n")
                    }
                }
            } header: { Text("Never save clips from") } footer: {
                Text("Password managers that mark copied secrets are always skipped.").foregroundStyle(.secondary)
            }
    }
}

// Every permission Stash can use, what for, and whether it's on. macOS only lets an app ask about some of them.
struct PermissionsSection: View {
    let tick: Int
    private struct Item { let name: String; let use: String; let on: Bool?; let pane: String }
    private var items: [Item] {
        [Item(name: "Accessibility", use: "Paste, ⌘Tab, Dock previews, Window Snap", on: AXIsProcessTrusted(), pane: "Accessibility"),
         Item(name: "Screen Recording", use: "Window pictures, screenshot and recording tools", on: CGPreflightScreenCaptureAccess(), pane: "ScreenCapture"),
         Item(name: "Calendar", use: "Your next meeting in the notch", on: EKEventStore.authorizationStatus(for: .event) == .fullAccess, pane: "Calendars"),
         Item(name: "Camera", use: "Camera Mirror, Screen + Camera", on: AVCaptureDevice.authorizationStatus(for: .video) == .authorized, pane: "Camera"),
         Item(name: "Microphone", use: "Record Audio, screen recording", on: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, pane: "Microphone"),
         Item(name: "Location", use: "Wi-Fi name for the Wi-Fi QR Code tool", on: [.authorizedAlways, .authorized].contains(CLLocationManager().authorizationStatus), pane: "LocationServices"),
         Item(name: "Automation", use: "Music, Spotify, Keynote, Finder", on: nil, pane: "Automation")]
    }
    var body: some View {
        Section {
            ForEach(items, id: \.name) { item in
                LabeledContent {
                    HStack(spacing: 8) {
                        if let on = item.on { Label(on ? "On" : "Off", systemImage: on ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(on ? .green : .orange) }
                        Button("Open Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(item.pane)")!) }
                    }
                } label: { Text(item.name); Text(item.use) }
            }
        } footer: { Text("Nothing here is required to copy things. Turn on only what you use.").foregroundStyle(.secondary) }
    }
}

// Settings → Shelf tabs: the order of Clipboard, Shortcuts and Glance in the shelf and for Tab.
struct ShelfOrderSection: View {
    @AppStorage("shelfOrder") var stored = ""
    var body: some View {
        let order = { let _ = stored; return ShelfMode.ordered }()
        Section {
            ForEach(Array(order.enumerated()), id: \.element) { i, mode in
                HStack {
                    Label(mode.title, systemImage: mode.symbol)
                    Spacer()
                    Button { move(order, i, -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).help("Move left")
                    Button { move(order, i, 1) } label: { Image(systemName: "chevron.down") }.disabled(i == order.count - 1).help("Move right")
                }
                .buttonStyle(.borderless)
            }
        } header: { Text("Shelf tabs") } footer: {
            Text("The order of the tabs in the shelf, left to right. \(Shortcut.switchMode.label) moves through them in this order.").foregroundStyle(.secondary)
        }
    }
    func move(_ order: [ShelfMode], _ i: Int, _ by: Int) {
        var o = order; o.swapAt(i, i + by); ShelfMode.saveOrder(o)
    }
}

