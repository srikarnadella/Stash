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
    @Published var step = 0
    @Published var triedShortcut = false
    var finish: () -> Void = {}
}

struct GlassButton: ButtonStyle {
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 20).frame(height: 38)
            .foregroundStyle(primary ? Color(red: 0.33, green: 0.2, blue: 0.85) : .white)
            .background(primary ? Color.white : Color.white.opacity(0.18), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Keycap: View {
    let label: String
    var body: some View {
        Text(label).font(.system(size: 30, weight: .semibold, design: .rounded))
            .foregroundStyle(Color(red: 0.3, green: 0.2, blue: 0.8))
            .frame(width: 70, height: 70)
            .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 4)
            .shadow(color: .black.opacity(0.2), radius: 12, y: 8)
    }
}

struct OnboardingView: View {
    @ObservedObject var o: Onboarding
    @State var trusted = AXIsProcessTrusted()
    @State var loginOn = SMAppService.mainApp.status == .enabled
    @State var floating = false
    @State var pulse = false
    @AppStorage("lightShelf") var light = false
    @AppStorage("screenshotsOn") var shotsOn = false
    let pages = 5

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.33, green: 0.55, blue: 1), Color(red: 0.40, green: 0.25, blue: 0.98), Color(red: 0.55, green: 0.18, blue: 0.85)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                ZStack {
                    page
                        .id(o.step)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                HStack {
                    Button("Back") { go(-1) }.buttonStyle(GlassButton(primary: false)).opacity(o.step == 0 ? 0 : 1).disabled(o.step == 0)
                    Spacer()
                    HStack(spacing: 7) {
                        ForEach(0..<pages, id: \.self) { i in
                            Capsule().fill(.white.opacity(i == o.step ? 1 : 0.35)).frame(width: i == o.step ? 22 : 7, height: 7)
                        }
                    }
                    Spacer()
                    Button(o.step == pages - 1 ? "Start Using Stash" : "Continue") { o.step == pages - 1 ? o.finish() : go(1) }
                        .buttonStyle(GlassButton(primary: true)).keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 28).padding(.bottom, 26)
            }
        }
        .foregroundStyle(.white)
        .frame(width: 640, height: 500)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: o.step)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in trusted = AXIsProcessTrusted() }
    }

    func go(_ d: Int) { o.step = max(0, min(pages - 1, o.step + d)) }

    @ViewBuilder var page: some View {
        switch o.step {
        case 0: welcome
        case 1: shortcut
        case 2: permission
        case 3: preferences
        default: tips
        }
    }

    func header(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 30, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
            Text(subtitle).font(.system(size: 15)).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center).frame(maxWidth: 460)
        }
    }

    var welcome: some View {
        VStack(spacing: 26) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 150, height: 150)
                .shadow(color: .black.opacity(0.3), radius: 24, y: 14)
                .offset(y: floating ? -8 : 6)
                .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: floating)
                .onAppear { floating = true }
            header("Welcome to Stash", "Everything you copy, saved and one keystroke away.\nPrivate by design — nothing ever leaves your Mac.")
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
            Text("Tip: \(Shortcut.pasteRecent.label)1 … \(Shortcut.pasteRecent.label)9 paste your recent clips without opening anything.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        }
    }

    var permission: some View {
        VStack(spacing: 26) {
            ZStack {
                Circle().fill(.white.opacity(0.15)).frame(width: 120, height: 120)
                Image(systemName: trusted ? "checkmark.shield.fill" : "hand.raised.fill").font(.system(size: 52, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
            }
            header("Let Stash paste for you",
                   "Pick a clip and it lands right where your cursor is. macOS asks you to allow this under Accessibility. Stash uses it only to press ⌘V for you.")
            if trusted {
                Label("Auto-paste is on", systemImage: "checkmark.circle.fill").font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 16).frame(height: 36).background(.green.opacity(0.35), in: Capsule())
                    .transition(.scale.combined(with: .opacity))
            } else {
                VStack(spacing: 10) {
                    Button("Grant Access…") {
                        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
                        openAccessibilitySettings()
                    }.buttonStyle(GlassButton(primary: true))
                    Text("Switch on Stash in the list — this page updates by itself.\nYou can skip this: clips are still copied and you press ⌘V yourself.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                }
            }
        }
        .animation(.spring(), value: trusted)
    }

    var preferences: some View {
        VStack(spacing: 24) {
            header("Make it yours", "You can change all of this later in Settings.")
            HStack(spacing: 18) {
                styleChoice(light: false)
                styleChoice(light: true)
            }
            VStack(spacing: 0) {
                HStack { Text("Open Stash when you log in"); Spacer(); Toggle("", isOn: $loginOn).labelsHidden() }
                    .onChange(of: loginOn) { _, on in
                        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                        loginOn = SMAppService.mainApp.status == .enabled
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                Divider().overlay(.white.opacity(0.2))
                HStack { Text("Also save screenshots saved as files"); Spacer(); Toggle("", isOn: $shotsOn).labelsHidden() }
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .toggleStyle(.switch).tint(.white.opacity(0.9))
            .font(.system(size: 14, weight: .medium))
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .frame(width: 420)
        }
    }

    func styleChoice(light l: Bool) -> some View {
        Button { light = l } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.15)).frame(width: 170, height: 96)
                    NotchShape(ear: 6, corner: 12).fill(l ? Color(white: 0.96) : .black).frame(width: 130, height: 56)
                        .overlay(alignment: .top) {
                            HStack(spacing: 5) {
                                ForEach(["#FF5A5F", "#2EC4B6", "#FFFFFF"], id: \.self) { c in
                                    RoundedRectangle(cornerRadius: 4).fill(parseColor(c)!).frame(width: 26, height: 22)
                                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.1)))
                                }
                            }.padding(.top, 22)
                        }
                }
                Text(l ? "Light" : "Dark").font(.system(size: 13, weight: .semibold))
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.white, lineWidth: light == l ? 2.5 : 0))
        }.buttonStyle(.plain)
    }

    var tips: some View {
        VStack(spacing: 22) {
            header("A few tricks", "Open the shelf with \(hotkeyLabel) and try these.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                tip("space", "Space", "Quick Look the selected clip")
                tip("command", "⌘-click", "Pick several, paste them together")
                tip("square.stack.3d.down.right", "Queue", "Copy many, ⌘V pastes them in order")
                tip("line.3.horizontal.decrease", "app:safari today", "Filter right in the search box")
                tip("cursorarrow.click.2", "Right-click", "Transform text, image & color tools")
                tip("square.grid.2x2.fill", shortcutsHotkeyLabel, "Your Shortcuts — drag tools in from the main app")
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
