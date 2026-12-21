// Walkthrough for the App Switcher's window previews. Opens once when the switcher is first turned on, then from
// Settings → "Switcher Tour" or the menu bar.
import AppKit
import SwiftUI
import CoreGraphics

extension Notification.Name { static let showSwitcherTour = Notification.Name("StashShowSwitcherTour") }

final class SwitcherTour: ObservableObject {
    @Published var step = 0
    var finish: () -> Void = {}
}

// A small keyboard key.
private struct Key: View {
    let label: String
    var down = false
    var wide = false
    var body: some View {
        Text(label).font(.system(size: 22, weight: .semibold, design: .rounded))
            .foregroundStyle(Color(red: 0.3, green: 0.2, blue: 0.8))
            .frame(width: wide ? 96 : 58, height: 58)
            .background(.white, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 0, y: down ? 1 : 4)
            .shadow(color: .black.opacity(down ? 0.05 : 0.2), radius: 10, y: down ? 2 : 8)
            .offset(y: down ? 3 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: down)
    }
}

private struct MockApp { let name: String; let icon: String; let color: Color }
private let mockApps = [
    MockApp(name: "Safari", icon: "safari.fill", color: .blue),
    MockApp(name: "Messages", icon: "message.fill", color: .green),
    MockApp(name: "Terminal", icon: "terminal.fill", color: Color(white: 0.25)),
    MockApp(name: "Music", icon: "music.note", color: .pink),
]

// A drawn stand-in for a window, tinted per app.
private struct FakeWindow: View {
    let app: MockApp
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.9)).frame(width: 7, height: 7) }
                Spacer()
            }
            .padding(.horizontal, 9).frame(height: 18).background(Color(white: 0.16))
            ZStack {
                Color(white: 0.1)
                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: 4).fill(app.color.opacity(0.85)).frame(width: 90, height: 12)
                    ForEach([1.0, 0.85, 0.95, 0.6], id: \.self) { w in
                        RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.13)).frame(maxWidth: .infinity).frame(height: 7)
                            .scaleEffect(x: w, anchor: .leading)
                    }
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 6).fill(app.color.opacity(0.35)).frame(height: 30)
                }
                .padding(12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 1))
    }
}

// The switcher itself, cycling by itself. style: thumbnail, full or off.
private struct MockSwitcher: View {
    var style = "thumbnail"
    @State private var idx = 1
    var body: some View {
        ZStack {
            if style == "full" {
                FakeWindow(app: mockApps[idx]).id(idx)
                    .frame(width: 330, height: 200).opacity(0.55).blur(radius: 0.5)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
            VStack(spacing: 14) {
                if style == "thumbnail" {
                    FakeWindow(app: mockApps[idx]).id(idx)
                        .frame(width: 190, height: 118)
                        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }
                HStack(spacing: 10) {
                    ForEach(mockApps.indices, id: \.self) { i in
                        Image(systemName: mockApps[i].icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(mockApps[i].color.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(5)
                            .background(.white.opacity(i == idx ? 0.28 : 0), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .scaleEffect(i == idx ? 1.08 : 1)
                    }
                }
                .padding(8)
                .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.2)))
            }
            .offset(y: style == "full" ? 70 : 0)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: idx)
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in idx = (idx + 1) % mockApps.count }
    }
}

struct SwitcherTourView: View {
    @ObservedObject var t: SwitcherTour
    @AppStorage("switcherPreview") var style = "thumbnail"
    @State var enabled = AppSwitcher.shared.enabled
    @State var access = CGPreflightScreenCaptureAccess()
    @State var down = false
    let pages = 5

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.33, green: 0.55, blue: 1), Color(red: 0.40, green: 0.25, blue: 0.98), Color(red: 0.55, green: 0.18, blue: 0.85)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                ZStack {
                    page.id(t.step)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                HStack {
                    Button("Back") { go(-1) }.buttonStyle(GlassButton(primary: false)).opacity(t.step == 0 ? 0 : 1).disabled(t.step == 0)
                    Spacer()
                    HStack(spacing: 7) {
                        ForEach(0..<pages, id: \.self) { i in
                            Capsule().fill(.white.opacity(i == t.step ? 1 : 0.35)).frame(width: i == t.step ? 22 : 7, height: 7)
                        }
                    }
                    Spacer()
                    Button(t.step == pages - 1 ? "Done" : "Continue") { t.step == pages - 1 ? t.finish() : go(1) }
                        .buttonStyle(GlassButton(primary: true)).keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 28).padding(.bottom, 26)
            }
        }
        .foregroundStyle(.white)
        .frame(width: 640, height: 500)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: t.step)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            access = CGPreflightScreenCaptureAccess(); enabled = AppSwitcher.shared.enabled
        }
    }

    func go(_ d: Int) { t.step = max(0, min(pages - 1, t.step + d)) }

    @ViewBuilder var page: some View {
        switch t.step {
        case 0: intro
        case 1: keys
        case 2: styles
        case 3: setup
        default: tips
        }
    }

    func header(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 30, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
            Text(subtitle).font(.system(size: 15)).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center).frame(maxWidth: 480)
        }
    }

    var intro: some View {
        VStack(spacing: 26) {
            MockSwitcher().frame(height: 200)
            header("See before you switch", "Stash's ⌘Tab now shows a live picture of the window you're about to land on, so you never guess which one is which.")
        }
    }

    var keys: some View {
        VStack(spacing: 24) {
            header("Hold ⌘, tap ⇥", "Keep ⌘ down and tap Tab to step through your windows. Let go to switch.")
            HStack(spacing: 14) {
                Key(label: "⌘", wide: true)
                Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                Key(label: "⇥", down: down)
            }
            .onReceive(Timer.publish(every: 0.9, on: .main, in: .common).autoconnect()) { _ in down.toggle() }
            VStack(alignment: .leading, spacing: 9) {
                row("⇧ ⇥", "Step backwards")
                row("← →", "Move one at a time")
                row("⌘ Q  /  ⌘ H", "Quit or hide the selected app")
                row("⌘ Esc", "Cancel and stay where you are")
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    func row(_ k: String, _ what: String) -> some View {
        HStack(spacing: 14) {
            Text(k).font(.system(size: 13, weight: .semibold, design: .rounded)).frame(width: 110, alignment: .trailing)
            Text(what).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
        }
    }

    var styles: some View {
        VStack(spacing: 18) {
            header("Pick your style", "Click one. You can change it any time in Settings.")
            HStack(spacing: 14) {
                choice("thumbnail", "Thumbnail", "A card above the switcher")
                choice("full", "Full screen", "The window itself, at full size")
                choice("off", "Off", "Just icons and names")
            }
        }
    }

    func choice(_ tag: String, _ title: String, _ sub: String) -> some View {
        let on = style == tag
        return Button { style = tag } label: {
            VStack(spacing: 8) {
                MockSwitcher(style: tag).scaleEffect(0.5).frame(width: 170, height: 150).clipped()
                Text(title).font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(sub).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
            }
            .padding(.vertical, 12).frame(width: 182)
            .background(.white.opacity(on ? 0.26 : 0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(on ? 0.95 : 0), lineWidth: 2))
            .scaleEffect(on ? 1.03 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: on)
        }
        .buttonStyle(.plain)
    }

    var setup: some View {
        VStack(spacing: 22) {
            header("Two quick switches", "Previews need the switcher turned on and permission to see your windows.")
            VStack(spacing: 12) {
                setupRow(done: enabled, icon: "command", title: "Use Stash for ⌘Tab", sub: "Needs Accessibility to catch the shortcut", action: enabled ? nil : "Turn On") {
                    AppSwitcher.shared.setEnabled(true); enabled = AppSwitcher.shared.enabled
                }
                setupRow(done: access, icon: "rectangle.on.rectangle", title: "Allow Screen Recording", sub: "Lets Stash take the window pictures", action: access ? nil : "Allow") {
                    CGRequestScreenCaptureAccess()
                }
            }
            .frame(maxWidth: 470)
            Label("Pictures stay on your Mac and are never saved to disk.", systemImage: "lock.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
        }
    }

    func setupRow(done: Bool, icon: String, title: String, sub: String, action: String?, run: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: done ? "checkmark.circle.fill" : icon).font(.system(size: 24, weight: .semibold)).frame(width: 34)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(sub).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            if let action { Button(action, action: run).buttonStyle(GlassButton(primary: true)) }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(.white.opacity(done ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    var tips: some View {
        VStack(spacing: 20) {
            header("Good to know", "A few things that might look odd at first.")
            VStack(alignment: .leading, spacing: 14) {
                tip("sparkles.rectangle.stack", "Other desktops", "A window on another desktop shows “Switch to it once to preview”. After you've visited it, it has a picture.")
                tip("record.circle", "The purple dot", "macOS shows its Screen Recording indicator while Stash takes pictures. It's just the previews.")
                tip("macwindow.on.rectangle", "Several windows", "An app with more than one window gets a stop for each, up to four.")
            }
            .frame(maxWidth: 480)
        }
    }

    func tip(_ icon: String, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold)).frame(width: 36, height: 36)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(body).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
