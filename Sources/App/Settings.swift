// Settings: defaults, shortcut labels, the menu-bar glyph, and the Settings window.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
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

struct SettingsView: View {
    @AppStorage("historyLimit") var limit = 500
    @AppStorage("retentionDays") var days = 0
    @AppStorage("spotlightTools") var spotlightTools = true
    @AppStorage("lightShelf") var light = false
    @AppStorage("notchPlayer") var notchPlayer = true
    @AppStorage("notchHover") var notchHover = true
    @AppStorage("notchHUD") var notchHUD = true
    @AppStorage("autoUpdate") var autoUpdate = true
    @AppStorage("appSwitcher") var appSwitcher = false
    @AppStorage("switcherPreview") var switcherPreview = "thumbnail"
    @AppStorage("switcherNames") var switcherNames = "focused"
    @AppStorage("dockPreview") var dockPreview = false
    @AppStorage("dockPreviewStyle") var dockPreviewStyle = "thumbnail"
    @AppStorage("ignoredApps") var ignored = ""
    @AppStorage("screenshotsOn") var shotsOn = false
    @AppStorage("screenshotFolder") var shotFolder = ""
    @State var loginOn = SMAppService.mainApp.status == .enabled
    @State var trusted = AXIsProcessTrusted()
    @State var confirmClear = false
    var showWelcome: () -> Void = {}

    var ignoredList: [String] { ignored.split(separator: "\n").map(String.init) }

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: $loginOn)
                    .onChange(of: loginOn) { _, on in
                        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                        loginOn = SMAppService.mainApp.status == .enabled
                    }
                Picker("Shelf style", selection: $light) { Text("Dark").tag(false); Text("Light").tag(true) }.pickerStyle(.segmented)
                Toggle("Show what's playing around the notch", isOn: $notchPlayer)
                    .help("Album art and levels beside the notch while Music or Spotify plays.")
                Toggle("Open the shelf on Glance when you hover the notch", isOn: $notchHover)
                    .help("Song, next meeting, timers and the file tray, with search and the other tabs. It closes when the pointer leaves, unless you click into it or pin it. Drag files at the notch to park them.")
                Toggle("Show volume and charging in the notch", isOn: $notchHUD)
                Toggle("Show tools in Spotlight", isOn: $spotlightTools)
                    .onChange(of: spotlightTools) { updateSpotlight() }
                    .help("Search “compress pdf” or “stay awake” with ⌘Space. Only tools are listed — never your clipboard.")
                Toggle("Use Stash's App Switcher for ⌘Tab", isOn: $appSwitcher)
                    .onChange(of: appSwitcher) { _, on in
                        AppSwitcher.shared.setEnabled(on)
                        appSwitcher = AppSwitcher.shared.enabled // stays off if Accessibility isn't allowed yet
                        // The first time it's on, walk through the previews.
                        if appSwitcher && !UserDefaults.standard.bool(forKey: "switcherTourSeen") {
                            UserDefaults.standard.set(true, forKey: "switcherTourSeen")
                            NotificationCenter.default.post(name: .showSwitcherTour, object: nil)
                        }
                    }
                    .help("Replaces the system ⌘Tab. ⌘Tab / ⌘⇧Tab step through apps, ←/→ move, ⌘Q quits and ⌘H hides the selected app, ⌘Esc cancels. Needs Accessibility.")
                VStack(alignment: .leading, spacing: 8) {
                    Text("Switcher previews")
                    PreviewStylePicker(selection: $switcherPreview)
                        .onChange(of: switcherPreview) { _, v in if v != "off" && !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() } }
                }
                .disabled(!appSwitcher)
                .help("Needs Screen Recording; without it the switcher works but shows no previews.")
                Button("Switcher Tour") { NotificationCenter.default.post(name: .showSwitcherTour, object: nil) }
                Picker("Switcher tile names", selection: $switcherNames) { Text("When focused").tag("focused"); Text("Always").tag("always") }
                    .pickerStyle(.segmented).disabled(!appSwitcher)
                Toggle("Show window previews when you hover the Dock", isOn: $dockPreview)
                    .onChange(of: dockPreview) { _, on in
                        DockPreview.shared.setEnabled(on)
                        dockPreview = DockPreview.shared.enabled // stays off if Accessibility isn't allowed yet
                    }
                    .help("Rest the pointer on an app's Dock icon to see its windows, then click one. Needs Accessibility and Screen Recording.")
                VStack(alignment: .leading, spacing: 8) {
                    Text("Dock preview style")
                    PreviewStylePicker(selection: $dockPreviewStyle, dock: true)
                    if UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") == true {
                        Text("Your Dock hides itself, and previews don't work with that yet.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!dockPreview)
                Toggle("Check for updates automatically", isOn: $autoUpdate)
                    .help("Once a day, asks GitHub whether there's a newer Stash. Installing always asks first.")
                Button("Show Welcome Guide") { showWelcome() }
            }

            ShelfOrderSection()

            Section {
                ForEach(Shortcut.allCases.filter(\.global)) { s in LabeledContent(s.title) { ShortcutRecorder(s) } }
            } header: { Text("Keyboard shortcuts · in any app") } footer: {
                Text("Click a shortcut, then press the keys you want. These need ⌘, ⌃ or ⌥ so they don't get in the way of typing.").foregroundStyle(.secondary)
            }

            Section {
                ForEach(Shortcut.allCases.filter { !$0.global }) { s in LabeledContent(s.title) { ShortcutRecorder(s) } }
            } header: { Text("Keyboard shortcuts · in the shelf") } footer: {
                Text("Arrows move, Return pastes (⇧ for plain text), Esc closes, 1–9 picks, and ⌘1–9 jumps to a tab. A key without ⌘, ⌃ or ⌥ only works while the search box is empty.").foregroundStyle(.secondary)
            }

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

            Section("Permissions") {
                HStack {
                    Image(systemName: trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(trusted ? .green : .orange)
                    Text(trusted ? "Auto-paste is on" : "Auto-paste needs Accessibility permission")
                    Spacer()
                    if !trusted { Button("Open Settings") { openAccessibilitySettings() } }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 760)
        .confirmationDialog("Clear history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { Store.shared.clearUnpinned() }
        } message: { Text("Favorites and collections are kept. You can undo with ⌘Z in the shelf.") }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in trusted = AXIsProcessTrusted() }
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

// Settings → the three ways the switcher can preview a window, each drawn as a tiny screen.
struct PreviewStylePicker: View {
    @Binding var selection: String
    var dock = false // Dock previews have no "No preview": that's the switch above
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if !dock { card("off", "No preview", "Just the switcher") }
            card("thumbnail", "Thumbnail", "A small picture of each window, above the \(dock ? "Dock icon" : "switcher")")
            card("full", "Full screen", "The window shown full size, right where it is")
        }
    }

    func card(_ id: String, _ title: String, _ caption: String) -> some View {
        let on = selection == id
        return Button { selection = id } label: {
            VStack(alignment: .leading, spacing: 6) {
                MiniScreen(kind: id).frame(height: 58)
                Label(title, systemImage: on ? "largecircle.fill.circle" : "circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? Color.accentColor : .primary)
                Text(caption).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quaternary.opacity(0.4)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

struct MiniScreen: View {
    let kind: String
    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(LinearGradient(colors: [.blue.opacity(0.75), .cyan.opacity(0.45)], startPoint: .bottomLeading, endPoint: .topTrailing))
            if kind == "full" { RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.92)).frame(width: 62, height: 32).offset(y: -12) }
            if kind == "thumbnail" { HStack(spacing: 3) { RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.92)).frame(width: 24, height: 16); RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.7)).frame(width: 14, height: 16) }.offset(y: -28) }
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(0.45)).frame(width: 58, height: 14)
                .overlay(HStack(spacing: 4) { ForEach(0..<3, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(i == 1 ? Color.blue.opacity(0.9) : .white.opacity(0.9)).frame(width: 9, height: 9) } })
                .offset(y: -6)
        }
    }
}
