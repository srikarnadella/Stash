// First-run welcome guide.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import SQLite3

// MARK: - Onboarding

final class Onboarding: ObservableObject {
    // Remembered, so macOS's "Quit & Reopen" after allowing Screen Recording doesn't start the guide over.
    @Published var step = 0 { didSet { UserDefaults.standard.set(step, forKey: "guideStep") } }
    @Published var triedShortcut = false
    var finish: () -> Void = {}
}

struct GuideButton: ButtonStyle {
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 20).frame(height: 36)
            .foregroundStyle(.white)
            .background(primary ? Color.accentColor : .white.opacity(0.14), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Keycap: View {
    let label: String
    var body: some View {
        Text(label).font(.system(size: 30, weight: .semibold, design: .rounded))
            .frame(width: 70, height: 70)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.2)))
    }
}

// The one walkthrough: the shelf, then the notch, ⌘Tab and the Dock (each with its switch), permissions, and a few choices.
struct OnboardingView: View {
    @ObservedObject var o: Onboarding
    @State var trusted = AXIsProcessTrusted()
    @State var screen = CGPreflightScreenCaptureAccess()
    @State var loginOn = SMAppService.mainApp.status == .enabled
    @State var pulse = false
    @AppStorage("lightShelf") var lightShelf = false
    @AppStorage("panelStyle") var panelStyle = ""
    @AppStorage("shelfStyle") var shelfStyle = ""
    @AppStorage("switcherStyle") var switcherStyle = ""
    @AppStorage("dockStyle") var dockStyle = ""
    @AppStorage("notchHover") var notchHover = true
    @AppStorage("appSwitcher") var appSwitcher = false
    @AppStorage("dockPreview") var dockPreview = false
    @AppStorage("screenshotsOn") var shotsOn = false
    let pages = 8

    func style(_ kind: FeatureSketch.Kind) -> PanelStyle {
        .from(own: kind == .notch ? shelfStyle : kind == .dock ? dockStyle : switcherStyle, shared: panelStyle, lightShelf: lightShelf)
    }

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.07, blue: 0.08)
            VStack(spacing: 0) {
                ZStack {
                    page
                        .id(o.step)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                HStack {
                    Button("Back") { go(-1) }.buttonStyle(GuideButton(primary: false)).opacity(o.step == 0 ? 0 : 1).disabled(o.step == 0)
                    Spacer()
                    HStack(spacing: 7) {
                        ForEach(0..<pages, id: \.self) { i in
                            Capsule().fill(.white.opacity(i == o.step ? 1 : 0.3)).frame(width: i == o.step ? 22 : 7, height: 7)
                        }
                    }
                    Spacer()
                    Button(o.step == pages - 1 ? "Start Using Stash" : "Continue") { o.step == pages - 1 ? o.finish() : go(1) }
                        .buttonStyle(GuideButton(primary: true)).keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 28).padding(.bottom, 26)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(width: 640, height: 560)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: o.step)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            trusted = AXIsProcessTrusted(); screen = CGPreflightScreenCaptureAccess()
        }
    }

    func go(_ d: Int) { o.step = max(0, min(pages - 1, o.step + d)) }

    @ViewBuilder var page: some View {
        switch o.step {
        case 0: welcome
        case 1: shortcut
        case 2: permission // before the features: their switches need it
        case 3: feature(.notch, "The notch", "Hover it for your music, next meeting, timers and a file tray.", "Open on hover", $notchHover)
        case 4: feature(.switcher, "⌘Tab, window by window", "Hold ⌘ and tap Tab to step through every window. Let go to switch.", "Use Stash's App Switcher", featureSwitch($appSwitcher, dock: false))
        case 5: feature(.dock, "Peek from the Dock", "Rest the pointer on an app's icon to see its windows, then click one.", "Show window previews on hover", featureSwitch($dockPreview, dock: true))
        case 6: preferences
        default: tips
        }
    }

    func header(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 28, weight: .bold)).multilineTextAlignment(.center)
            Text(subtitle).font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).frame(maxWidth: 460)
        }
    }

    func switchRow(_ title: String, _ value: Binding<Bool>) -> some View {
        HStack { Text(title); Spacer(); Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch) }
            .font(.system(size: 14, weight: .medium)).padding(.horizontal, 16).padding(.vertical, 12)
    }
    func box<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0, content: content).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).frame(width: 420)
    }

    func feature(_ kind: FeatureSketch.Kind, _ title: String, _ text: String, _ label: String, _ value: Binding<Bool>) -> some View {
        VStack(spacing: 22) {
            header(title, text)
            FeatureSketch(kind: kind, style: style(kind)).frame(width: 380)
            box { switchRow(label, value) }
        }
    }

    var welcome: some View {
        VStack(spacing: 26) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 140, height: 140)
                .shadow(color: .black.opacity(0.3), radius: 24, y: 14)
            header("Welcome to Stash", "Your clipboard and tools, plus three faster ways around your Mac: the notch, ⌘Tab and the Dock.\nNothing ever leaves your Mac.")
        }
    }

    var shortcut: some View {
        VStack(spacing: 28) {
            header("Your shelf, from anywhere", "Press the shortcut in any app. The shelf drops down from the top of your screen.")
            HStack(spacing: 14) {
                ForEach(Array(hotkeyParts.enumerated()), id: \.offset) { i, k in
                    Keycap(label: k)
                        .scaleEffect(pulse ? 1 : 0.92)
                        .animation(.easeInOut(duration: 0.9).repeatForever().delay(Double(i) * 0.15), value: pulse)
                }
            }
            .onAppear { pulse = true }
            Group {
                if o.triedShortcut {
                    Label("Nice — that's your shelf. Press Esc to close it.", systemImage: "checkmark.circle.fill").foregroundStyle(.white)
                } else {
                    Label("Try it now", systemImage: "hand.point.up.left.fill").foregroundStyle(.white.opacity(0.8))
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 16).frame(height: 36)
            .background(.white.opacity(o.triedShortcut ? 0.25 : 0.12), in: Capsule())
            .animation(.spring(), value: o.triedShortcut)
            Text("\(Shortcut.pasteRecent.label)1 … \(Shortcut.pasteRecent.label)9 paste your recent clips without opening anything.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        }
    }

    var permission: some View {
        VStack(spacing: 24) {
            header("Two permissions", "Asked once, and shared by everything that needs them. You can skip both.")
            box {
                permissionRow("Accessibility", "To paste for you and switch windows", trusted) {
                    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
                    openAccessibilitySettings()
                }
                Divider()
                permissionRow("Screen Recording", "To show window pictures. They're never saved.", screen) { CGRequestScreenCaptureAccess() }
            }
            Text("macOS shows its Screen Recording indicator while Stash takes a picture.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
        }
    }

    func permissionRow(_ name: String, _ why: String, _ on: Bool, _ allow: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .semibold))
                Text(why).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
            if on { Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else { Button("Allow…", action: allow).buttonStyle(GuideButton(primary: true)) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    var preferences: some View {
        VStack(spacing: 22) {
            header("Make it yours", "One style for now. Settings can give the notch, ⌘Tab and Dock their own.")
            FeatureSketch(kind: .switcher, style: style(.switcher)).frame(width: 260)
            Picker("Panel style", selection: Binding(get: { style(.switcher) }, set: { shelfStyle = $0.rawValue; switcherStyle = $0.rawValue; dockStyle = $0.rawValue })) {
                ForEach(PanelStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            box {
                switchRow("Open Stash when you log in", $loginOn)
                    .onChange(of: loginOn) { _, on in
                        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                        loginOn = SMAppService.mainApp.status == .enabled
                    }
                Divider()
                switchRow("Also save screenshots saved as files", $shotsOn)
            }
        }
    }

    var tips: some View {
        VStack(spacing: 22) {
            header("A few tricks", "Open the shelf with \(hotkeyLabel) and try these.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                tip("space", "Space", "Quick Look the selected clip")
                tip("command", "⌘-click", "Pick several, paste them together")
                tip("square.stack.3d.down.right", "Queue", "Copy many, ⌘V pastes them in order")
                tip("cursorarrow.click.2", "Right-click", "Transform text, image & color tools")
                tip("square.grid.2x2.fill", shortcutsHotkeyLabel, "Your tools, as tiles")
                tip("macwindow.on.rectangle", "Other desktops", "A window shows its picture once you've visited it")
            }
            .frame(width: 540)
        }
    }

    func tip(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).frame(width: 36, height: 36)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .bold))
                Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}
