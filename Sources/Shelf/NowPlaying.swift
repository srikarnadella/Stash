// Now playing: a two-slot tile in the middle of the Shortcuts row (album art, vinyl or waves), and a small live
// view that wraps the notch while music plays.
// ponytail: Music and Spotify only, read over AppleScript. macOS 15.4+ blocks the system Now Playing API (MediaRemote)
// for third-party apps, so browser audio isn't seen; bundle mediaremote-adapter if that's ever needed.
import AppKit
import SwiftUI
import CoreImage

final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    @Published var player = "" // the app name AppleScript talks to: "Spotify" or "Music"
    @Published var title = ""
    @Published var artist = ""
    @Published var playing = false
    @Published var position = 0.0 // seconds, as of `fetched`
    @Published var duration = 0.0
    @Published var fetched = Date()
    @Published var art: NSImage?
    @Published var tint = Color.white
    private var artKey = ""
    private let players = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music")]

    private init() {
        if isMock { return } // runMock fills in a sample song
        // Both apps announce every play/pause/track change, so there's nothing to poll.
        for n in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(n), object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        Task { @MainActor in
            var found: (app: String, lines: [String])?
            for (app, bundle) in players where !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty {
                // Checking "is running" first means asking never launches the app.
                let out = await appleScript("""
                    if application "\(app)" is running then tell application "\(app)"
                      try
                        if player state is not stopped then return (player state as text) & linefeed & name of current track & linefeed & artist of current track & linefeed & (player position as text) & linefeed & (duration of current track as text)
                      end try
                    end tell
                    """).out
                let lines = out.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
                guard lines.count >= 3 else { continue }
                if found == nil || lines[0] == "playing" { found = (app, lines) } // prefer the app that's actually playing
                if lines[0] == "playing" { break }
            }
            guard let f = found else { player = ""; title = ""; artist = ""; playing = false; art = nil; artKey = ""; return }
            player = f.app; playing = f.lines[0] == "playing"; title = f.lines[1]; artist = f.lines[2]
            let num = { (i: Int) in f.lines.count > i ? Double(f.lines[i].replacingOccurrences(of: ",", with: ".")) ?? 0 : 0 }
            position = num(3); duration = num(4) / (f.app == "Spotify" ? 1000 : 1); fetched = Date() // Spotify gives ms
            let key = f.app + title + artist
            if key != artKey { artKey = key; await loadArt(f.app, key: key) }
        }
    }

    @MainActor private func loadArt(_ app: String, key: String) async {
        var img: NSImage?
        if app == "Spotify" {
            let url = await appleScript("tell application \"Spotify\" to return artwork url of current track").out.trimmingCharacters(in: .whitespacesAndNewlines)
            if let u = URL(string: url), u.scheme == "https", let (data, _) = try? await URLSession.shared.data(from: u) { img = NSImage(data: data) }
        } else {
            let path = NSTemporaryDirectory() + "stash-nowplaying-art"
            _ = await appleScript("""
                try
                  tell application "Music" to set d to raw data of artwork 1 of current track
                  set f to open for access (POSIX file "\(path)") with write permission
                  set eof f to 0
                  write d to f
                  close access f
                end try
                """)
            img = NSImage(contentsOfFile: path)
            try? FileManager.default.removeItem(atPath: path)
        }
        guard key == artKey else { return } // the song changed while we were fetching
        art = img
        tint = img.map(vividAverage) ?? .white
    }

    func elapsed(at now: Date) -> Double { min(position + (playing ? now.timeIntervalSince(fetched) : 0), duration) }

    func openApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player == "Spotify" ? "com.spotify.client" : "com.apple.Music") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func send(_ command: String) {
        guard !player.isEmpty else { return }
        Task { _ = await appleScript("tell application \"\(player)\" to \(command)") }
    }
}

// The album's average colour, pushed bright enough to read on black.
func vividAverage(_ img: NSImage) -> Color {
    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .white }
    let ci = CIImage(cgImage: cg)
    guard let out = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)])?.outputImage else { return .white }
    var px = [UInt8](repeating: 0, count: 4)
    CIContext().render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    let c = NSColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
    return Color(nsColor: NSColor(hue: c.hueComponent, saturation: min(c.saturationComponent * 1.5, 0.9), brightness: max(c.brightnessComponent, 0.9), alpha: 1))
}

// MARK: - Pieces

enum PlayerStyle: String, CaseIterable {
    case art, vinyl, waves
    var symbol: String { switch self { case .art: "photo"; case .vinyl: "record.circle"; case .waves: "waveform" } }
}

struct ArtView: View {
    let art: NSImage?
    var body: some View {
        if let art { Image(nsImage: art).resizable().aspectRatio(contentMode: .fill) }
        else { ZStack { Color.gray.opacity(0.18); Image(systemName: "music.note").foregroundStyle(Color.gray) } } // grey reads on any style
    }
}

// A visualizer look. ponytail: animated, not real levels (that needs a system-audio tap and its permission).
struct Bars: View {
    let playing: Bool
    var count = 4
    var color: Color = .white
    var height: CGFloat = 14
    var width: CGFloat = 3
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: width * 0.8) {
                ForEach(0..<count, id: \.self) { i in
                    let d = Double(i)
                    let level = playing ? 0.25 + 0.75 * abs(sin(t * (3.1 + d.truncatingRemainder(dividingBy: 3) * 1.3) + d * 1.7) * cos(t * 1.1 + d)) : 0.18
                    Capsule().fill(color).frame(width: width, height: max(width, height * level))
                }
            }
            .frame(height: height)
        }
    }
}

struct Vinyl: View {
    let art: NSImage?
    let playing: Bool
    var body: some View {
        TimelineView(.animation(paused: !playing)) { tl in
            let angle = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8 * 360 // 33⅓ rpm
            ZStack {
                Circle().fill(RadialGradient(colors: [Color(white: 0.16), Color(white: 0.03)], center: .center, startRadius: 0, endRadius: 50))
                ForEach(1..<6) { i in Circle().stroke(.white.opacity(0.05), lineWidth: 0.7).padding(CGFloat(i) * 3.5) }
                ArtView(art: art).clipShape(Circle()).padding(26)
                Circle().fill(.black).frame(width: 5, height: 5)
                Circle().trim(from: 0.05, to: 0.15).stroke(.white.opacity(0.12), lineWidth: 6).padding(6) // the sheen
                    .rotationEffect(.degrees(-angle))
            }
            .rotationEffect(.degrees(angle))
        }
    }
}

// MARK: - Shelf tile (two slots wide)

struct NowPlayingTile: View {
    var wide = true
    @ObservedObject var np = NowPlaying.shared
    @AppStorage("playerStyle") var style = PlayerStyle.art
    @State private var hover = false

    var body: some View {
        Group { if wide { wideLayout } else { narrowLayout } }
        .padding(12)
        .frame(width: wide ? 310 : 150, height: 112, alignment: .leading)
        .background {
            ZStack {
                Color.black
                ArtView(art: np.art).blur(radius: 28).opacity(0.6).scaleEffect(1.4)
                LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.45)], startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .overlay(alignment: .topTrailing) { if hover && wide { stylePicker } }
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
        .animation(.easeInOut(duration: 0.25), value: style)
    }

    // One slot: the visual and title on top, controls underneath.
    var narrowLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                visual.frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(np.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(2)
                    Text(np.artist).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                control("backward.fill", "previous track", size: 12); Spacer()
                control(np.playing ? "pause.fill" : "play.fill", "playpause", size: 16); Spacer()
                control("forward.fill", "next track", size: 12)
            }
        }
        .foregroundStyle(.white)
    }

    var wideLayout: some View {
        HStack(spacing: 14) {
            visual.frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 2) {
                Text(np.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
                Text(np.artist).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 18) {
                    control("backward.fill", "previous track")
                    control(np.playing ? "pause.fill" : "play.fill", "playpause", size: 18)
                    control("forward.fill", "next track")
                    Spacer(minLength: 0)
                    if np.playing && style != .waves { Bars(playing: true, count: 4, color: np.tint, height: 12, width: 2.5) }
                }
            }
            .foregroundStyle(.white)
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder var visual: some View {
        switch style {
        case .art: ArtView(art: np.art).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).shadow(color: .black.opacity(0.4), radius: 6, y: 3)
        case .vinyl: Vinyl(art: np.art, playing: np.playing).shadow(color: .black.opacity(0.5), radius: 6, y: 3)
        case .waves: Bars(playing: np.playing, count: 11, color: np.tint, height: 64, width: 4)
        }
    }

    // Small segmented switch: album art / vinyl / waves.
    var stylePicker: some View {
        HStack(spacing: 2) {
            ForEach(PlayerStyle.allCases, id: \.self) { s in
                Button { style = s } label: {
                    Image(systemName: s.symbol).font(.system(size: 9.5, weight: .semibold)).frame(width: 20, height: 18)
                        .background(style == s ? .white.opacity(0.25) : .clear, in: Capsule())
                }.buttonStyle(.plain).help(s.rawValue.capitalized)
            }
        }
        .foregroundStyle(.white).padding(2).background(.black.opacity(0.5), in: Capsule()).padding(7)
    }

    func control(_ symbol: String, _ command: String, size: CGFloat = 14) -> some View {
        Button { np.send(command) } label: { Image(systemName: symbol).font(.system(size: size)).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain)
    }
}
