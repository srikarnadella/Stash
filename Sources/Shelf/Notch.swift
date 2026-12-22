// The live notch. Collapsed, it hides inside the camera housing and grows "wings" for one thing at a time:
// a volume/charging HUD for a moment, then a running timer, then the playing song.
// Hover it (or drag files at it) and it drops down: the song with progress and controls, your next meeting,
// quick timers, and a file tray you can drag things in and out of or AirDrop from.
import AppKit
import SwiftUI
import EventKit
import CoreAudio
import AudioToolbox
import IOKit.ps
import UniformTypeIdentifiers
import AVFoundation

// 25 minutes of focus on even phases, a 5-minute break on odd ones, and 15 after the fourth focus (phase 7).
func pomodoroMinutes(_ phase: Int) -> Double { phase % 2 == 0 ? 25 : phase == 7 ? 15 : 5 }

struct NextEvent { var title: String; var start: Date; var end: Date; var color: Color }

final class NotchModel: ObservableObject {
    static let shared = NotchModel()
    struct HUD: Equatable { var symbol: String; var level: Double? = nil; var text: String? = nil }

    @Published var expanded = false
    @Published var dropTargeted = false
    @Published var hud: HUD?
    @Published var timerEnd: Date?
    @Published var nextEvent: NextEvent?
    @Published var calendarAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    // Files parked in the tray (references, not copies), kept between launches.
    @Published var tray: [URL] = (UserDefaults.standard.stringArray(forKey: "notchTray") ?? []).map { URL(fileURLWithPath: $0) }
        .filter { FileManager.default.fileExists(atPath: $0.path) } {
        didSet { if !isMock { UserDefaults.standard.set(tray.map(\.path), forKey: "notchTray") } }
    }

    private var hudHide: DispatchWorkItem?
    private var timerDone: DispatchWorkItem?
    private let events = EKEventStore()
    private var lastOnAC: Bool?

    func flash(_ h: HUD, for seconds: Double = 1.6) {
        hud = h
        hudHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hud = nil }
        hudHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    // MARK: Timer

    // Pomodoro: phases 0…7, even = 25 min focus, odd = break (5 min, 15 after the fourth focus). Nil for a plain timer.
    @Published var pomodoro: Int?
    var onBreak: Bool { (pomodoro ?? 0) % 2 == 1 }

    func startPomodoro(_ phase: Int = 0) {
        startTimer(minutes: pomodoroMinutes(phase), phase: phase)
    }

    func startTimer(minutes: Double, phase: Int? = nil) {
        let end = Date().addingTimeInterval(minutes * 60)
        timerEnd = end
        pomodoro = phase
        timerDone?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.timerEnd = nil
            NSSound(named: "Glass")?.play()
            guard let p = phase else { return self.flash(HUD(symbol: "bell.fill", text: "Done"), for: 5) }
            // The next phase starts by itself: focus → break → focus…, a long break after the fourth focus.
            let next = (p + 1) % 8
            self.flash(next % 2 == 0 ? HUD(symbol: "brain.head.profile", text: "Focus") : HUD(symbol: "cup.and.saucer.fill", text: "Break"), for: 4)
            self.startPomodoro(next)
        }
        timerDone = w
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + minutes * 60, execute: w) // wall clock, so sleep doesn't stretch it
    }

    func cancelTimer() { timerDone?.cancel(); timerEnd = nil; pomodoro = nil }

    // MARK: Tray

    func addFiles(_ providers: [NSItemProvider]) {
        for p in providers where p.canLoadObject(ofClass: URL.self) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                DispatchQueue.main.async { if !self.tray.contains(url) { self.tray.append(url) } }
            }
        }
    }

    // A Finder window to pick files (several at once) for the tray. Files stay where they are on disk.
    func chooseFiles() {
        DispatchQueue.main.async { // after the click that asked for it has finished
            let p = NSOpenPanel()
            p.allowsMultipleSelection = true
            p.canChooseFiles = true
            p.canChooseDirectories = true
            p.prompt = "Add to Tray"
            p.message = "Pick files to keep in reach. ⌘-click or Shift-click to choose several."
            NSApp.activate()
            guard p.runAboveStash() == .OK else { return }
            for u in p.urls where !self.tray.contains(u) { self.tray.append(u) }
            toast("\(p.urls.count) file\(p.urls.count == 1 ? "" : "s") in the tray", symbol: "tray.and.arrow.down.fill")
        }
    }

    func airDrop() {
        NSApp.activate()
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: tray)
    }

    // Runs a batch job on the tray files it applies to. Results go to Downloads and take their inputs' places in the tray.
    @Published var trayBusy: String?
    func run(_ job: TrayJob) {
        let files = tray.filter(job.accepts)
        guard trayBusy == nil, files.count >= job.minimum else { return }
        trayBusy = job.title(files.count)
        Task { @MainActor in
            defer { trayBusy = nil }
            var outs: [URL] = [], failure: Error?
            if job.combine {
                do { outs = [try await job.run(files)] } catch { failure = error }
            } else {
                for f in files { do { outs.append(try await job.run([f])) } catch { failure = error } }
            }
            guard !outs.isEmpty else { return toast(failure?.localizedDescription ?? "Nothing to do", symbol: "exclamationmark.triangle.fill") }
            let at = tray.firstIndex(of: files[0]) ?? tray.count
            var t = tray.filter { !files.contains($0) }
            t.insert(contentsOf: outs.filter { !t.contains($0) }, at: min(at, t.count))
            tray = t
            let failed = job.combine ? 0 : files.count - outs.count
            toast("\(job.done) · saved to Downloads" + (failed > 0 ? " · \(failed) failed" : ""), symbol: failed > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
        }
    }

    // MARK: Calendar

    func requestCalendar() {
        events.requestFullAccessToEvents { ok, _ in DispatchQueue.main.async { self.calendarAccess = ok; self.loadNextEvent() } }
    }

    func loadNextEvent() {
        guard calendarAccess, !isMock else { return }
        let now = Date()
        let p = events.predicateForEvents(withStart: now, end: now.addingTimeInterval(86400), calendars: nil)
        nextEvent = events.events(matching: p).filter { !$0.isAllDay && $0.endDate > now }.min { $0.startDate < $1.startDate }
            .map { NextEvent(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate, color: Color(nsColor: $0.calendar.color)) }
    }

    // MARK: System HUDs (volume, charging)

    func startWatching() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events, queue: .main) { [weak self] _ in self?.loadNextEvent() }
        var def = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &def, .main) { [weak self] _, _ in self?.watchOutputDevice() }
        watchOutputDevice()
        let src = IOPSNotificationCreateRunLoopSource({ _ in NotchModel.shared.powerChanged() }, nil).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        powerChanged()
    }

    private func outputDevice() -> AudioObjectID {
        var dev = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev)
        return dev
    }

    private func outputAddress(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    // ponytail: listeners on a previous output device are never removed; they only fire if that device's volume changes.
    private func watchOutputDevice() {
        let dev = outputDevice()
        for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var a = outputAddress(sel)
            AudioObjectAddPropertyListenerBlock(dev, &a, .main) { [weak self] _, _ in self?.volumeChanged(dev) }
        }
    }

    private func volumeChanged(_ dev: AudioObjectID) {
        guard UserDefaults.standard.bool(forKey: "notchHUD") else { return }
        var vol = Float32(0), mute = UInt32(0), size = UInt32(4)
        var a = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &vol)
        size = 4
        var b = outputAddress(kAudioDevicePropertyMute)
        AudioObjectGetPropertyData(dev, &b, 0, nil, &size, &mute)
        let v = mute != 0 ? 0 : Double(vol)
        flash(HUD(symbol: v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill", level: v))
    }

    func powerChanged() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let onAC = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let pct = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            if let last = lastOnAC, last != onAC, UserDefaults.standard.bool(forKey: "notchHUD") {
                flash(HUD(symbol: onAC ? "battery.100percent.bolt" : "battery.75percent", text: "\(pct)%"), for: 2.5)
            }
            lastOnAC = onAC
        }
    }
}

// MARK: - The window around the notch

final class Notch {
    static let shared = Notch()
    private(set) var panel: NSPanel!
    private var hot = CGRect.zero  // where hovering opens it (screen coordinates)
    private var notchWidth: CGFloat = 190, barHeight: CGFloat = 32
    private var pressedInside = false
    private var pendingOpen: DispatchWorkItem?
    private var pinned = false // opened by the File Tray tool or the menu: stays until you've visited it and left, or click elsewhere
    static let openWidth: CGFloat = 680
    static func openHeight(_ bar: CGFloat) -> CGFloat { bar + 150 }

    func start() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        place()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.place() }
        panel.orderFrontRegardless()
        guard !isMock else { return }
        NotchModel.shared.startWatching()
        NotchModel.shared.loadNextEvent()
        NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]) { [weak self] e in self?.track(e) }
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]) { [weak self] e in self?.track(e); return e }
    }

    private func place() {
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        notchWidth = 190; barHeight = NSStatusBar.system.thickness // no notch: a pill of the usual size at the top
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea { notchWidth = r.minX - l.maxX; barHeight = s.safeAreaInsets.top }
        let w = Notch.openWidth, h = Notch.openHeight(barHeight)
        panel.setFrame(NSRect(x: s.frame.midX - w / 2, y: s.frame.maxY - h, width: w, height: h), display: true)
        hot = NSRect(x: s.frame.midX - notchWidth / 2 - 20, y: s.frame.maxY - barHeight, width: notchWidth + 40, height: barHeight + 2) // + 2: the top edge itself is y == maxY
        panel.contentView = NSHostingView(rootView: NotchView(notch: notchWidth, height: barHeight))
    }

    private func track(_ e: NSEvent) {
        let m = NotchModel.shared, p = NSEvent.mouseLocation
        if e.type == .leftMouseDown { pressedInside = e.window === panel }
        if e.type == .leftMouseUp { pressedInside = false }
        let app = NSApp.delegate as? AppDelegate
        let shelfOpen = app?.model.shown == true
        if shelfOpen { app?.hoverMoved(p) }
        if pinned && m.expanded {
            let inside = panel.frame.contains(p)
            if inside && e.type == .mouseMoved { pinned = false } // from here on it behaves like a hover
            else if !inside && e.type == .leftMouseDown { pinned = false; setOpen(false) }
            return
        }
        guard UserDefaults.standard.bool(forKey: "notchHover"), !shelfOpen else { return setOpen(false) }
        if m.expanded {
            // Stay open while dragging something out of the tray.
            if !panel.frame.insetBy(dx: -8, dy: -8).contains(p) && !pressedInside { setOpen(false) }
            return
        }
        let dragging = NSEvent.pressedMouseButtons & 1 != 0
        let fileDrag = dragging && NSPasteboard(name: .drag).types?.contains(.fileURL) == true
        if hot.contains(p) && (!dragging || fileDrag) {
            guard pendingOpen == nil else { return }
            // A short dwell, so passing the mouse over the notch on the way to the menu bar doesn't open it.
            let w = DispatchWorkItem { [weak self] in
                self?.pendingOpen = nil
                // Hovering opens the full shelf on its Glance tab (the same panel, plus search and tabs).
                if let self, self.hot.contains(NSEvent.mouseLocation) { self.setOpen(false); app?.showFromHover() }
            }
            pendingOpen = w
            DispatchQueue.main.asyncAfter(deadline: .now() + (fileDrag ? 0 : 0.12), execute: w)
        } else {
            pendingOpen?.cancel(); pendingOpen = nil
        }
    }

    // Open from a click (File Tray tool, menu bar) rather than a hover. Closes by itself if you never go to it.
    func openPinned() {
        pinned = true
        setOpen(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.pinned else { return }
            self.pinned = false
            self.setOpen(false)
        }
    }

    func setOpen(_ open: Bool) {
        let m = NotchModel.shared
        guard m.expanded != open else { return }
        if open { m.loadNextEvent() }
        m.expanded = open
        panel.ignoresMouseEvents = !open // collapsed, every click goes to the menu bar underneath
    }
}

// MARK: - Views

struct NotchView: View {
    let notch: CGFloat, height: CGFloat
    @ObservedObject var m = NotchModel.shared
    @ObservedObject var np = NowPlaying.shared
    @AppStorage("notchPlayer") var showSong = true

    enum Wing: Equatable { case none, hud, timer, song }
    var wing: Wing { m.hud != nil ? .hud : m.timerEnd != nil ? .timer : showSong && np.playing ? .song : .none }
    var wingWidth: CGFloat { height + 22 }

    var body: some View {
        let open = m.expanded
        let size = open ? CGSize(width: Notch.openWidth, height: Notch.openHeight(height))
            : CGSize(width: wing == .none ? notch : notch + 2 * wingWidth, height: height)
        ZStack(alignment: .top) {
            if open { NotchPanel(top: height).transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top))) }
            else { compact.transition(.opacity) }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(.black, in: NotchShape(ear: open ? 10 : 6, corner: open ? 26 : 10))
        .opacity(open || wing != .none ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: open)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: wing)
        .onDrop(of: [.fileURL], isTargeted: $m.dropTargeted) { m.addFiles($0); return true }
        .environment(\.colorScheme, .dark)
    }

    var compact: some View {
        HStack(spacing: 0) {
            leftWing.frame(width: wingWidth - 14, alignment: .leading)
            Spacer(minLength: notch)
            rightWing.frame(width: wingWidth - 14, alignment: .trailing)
        }
        .frame(height: height)
        .padding(.horizontal, 14)
        .foregroundStyle(.white)
    }

    @ViewBuilder var leftWing: some View {
        switch wing {
        case .hud: if let h = m.hud { Image(systemName: h.symbol).font(.system(size: 13, weight: .semibold)).contentTransition(.symbolEffect(.replace)) }
        case .timer: Image(systemName: m.pomodoro == nil ? "timer" : m.onBreak ? "cup.and.saucer.fill" : "brain.head.profile").font(.system(size: 13, weight: .semibold)).foregroundStyle(m.onBreak ? .green : .orange)
        case .song: ArtView(art: np.art).frame(width: height - 10, height: height - 10).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .none: EmptyView()
        }
    }

    @ViewBuilder var rightWing: some View {
        switch wing {
        case .hud:
            if let level = m.hud?.level { LevelBar(fraction: level, color: .white).frame(width: 34, height: 5) }
            else if let t = m.hud?.text { Text(t).font(.system(size: 12, weight: .semibold)).monospacedDigit() }
        case .timer:
            if let end = m.timerEnd {
                TimelineView(.periodic(from: .now, by: 1)) { tl in
                    Text(clock(max(end.timeIntervalSince(tl.date), 0))).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(m.onBreak ? .green : .orange)
                }
            }
        case .song: Bars(playing: np.playing, count: 4, color: np.tint, height: height * 0.42, width: 3)
        case .none: EmptyView()
        }
    }
}

// The dropped-down panel: song | next meeting + timer | file tray.
struct NotchPanel: View {
    let top: CGFloat
    @ObservedObject var m = NotchModel.shared
    @ObservedObject var np = NowPlaying.shared

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            media.frame(width: 250)
            divider
            agenda.frame(width: 140, alignment: .leading)
            divider
            trayView.frame(maxWidth: .infinity)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 30).padding(.top, top + 10).padding(.bottom, 18)
    }

    // The cover's colour; without a cover, the text colour (white would vanish on the Light shelf).
    var tint: Color { np.art == nil ? .primary : np.tint }

    var divider: some View { Rectangle().fill(.primary.opacity(0.1)).frame(width: 1).padding(.vertical, 4) }

    func heading(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.primary.opacity(0.45))
    }

    @ViewBuilder var media: some View {
        if np.title.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "music.note").font(.system(size: 20))
                Text("Nothing playing").font(.system(size: 12, weight: .medium))
                Text("Play something in Music or Spotify").font(.system(size: 10)).opacity(0.6)
            }
            .opacity(0.55).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    ArtView(art: np.art).frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .onTapGesture { np.openApp() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(np.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(np.artist).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.6)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Bars(playing: np.playing, count: 4, color: tint, height: 14)
                }
                TimelineView(.periodic(from: .now, by: 1)) { tl in
                    let e = np.elapsed(at: tl.date)
                    VStack(spacing: 3) {
                        LevelBar(fraction: np.duration > 0 ? e / np.duration : 0, color: tint).frame(height: 4)
                        HStack { Text(clock(e)); Spacer(); Text("-" + clock(max(np.duration - e, 0))) }
                            .font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.primary.opacity(0.45))
                    }
                }
                HStack(spacing: 30) {
                    playerButton("backward.fill", "previous track", size: 15)
                    playerButton(np.playing ? "pause.fill" : "play.fill", "playpause", size: 20)
                    playerButton("forward.fill", "next track", size: 15)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    var agenda: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                heading("Next", "calendar")
                if let e = m.nextEvent {
                    HStack(spacing: 5) {
                        Capsule().fill(e.color).frame(width: 3, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            TimelineView(.periodic(from: .now, by: 30)) { tl in
                                Text(when(e, now: tl.date)).font(.system(size: 10.5)).foregroundStyle(e.color)
                            }
                        }
                    }
                } else if !m.calendarAccess {
                    Button("Show my calendar") { m.requestCalendar() }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Color.accentColor)
                } else {
                    Text("Nothing else today").font(.system(size: 11.5)).foregroundStyle(.primary.opacity(0.6))
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                if let p = m.pomodoro { heading(p % 2 == 0 ? "Focus · \(p / 2 + 1) of 4" : "Break", m.onBreak ? "cup.and.saucer" : "brain.head.profile") }
                else { heading("Timer", "timer") }
                if let end = m.timerEnd {
                    HStack {
                        TimelineView(.periodic(from: .now, by: 1)) { tl in
                            Text(clock(max(end.timeIntervalSince(tl.date), 0))).font(.system(size: 20, weight: .semibold)).monospacedDigit().foregroundStyle(m.onBreak ? .green : .orange)
                        }
                        Spacer(minLength: 0)
                        Button { m.cancelTimer() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)) }
                            .buttonStyle(.plain).foregroundStyle(.primary.opacity(0.5)).help("Cancel timer")
                    }
                } else {
                    HStack(spacing: 5) {
                        ForEach([5, 15], id: \.self) { n in
                            Button { m.startTimer(minutes: Double(n)) } label: {
                                Text("\(n)m").font(.system(size: 11, weight: .semibold)).frame(width: 38, height: 22)
                                    .background(.primary.opacity(0.12), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                        Button { m.startPomodoro() } label: {
                            Text("Focus").font(.system(size: 11, weight: .semibold)).frame(width: 50, height: 22)
                                .background(.orange.opacity(0.3), in: Capsule())
                        }.buttonStyle(.plain).help("Pomodoro: 25 minutes of focus, 5 of break, four rounds, then a 15-minute break")
                    }
                }
            }
        }
    }

    var trayView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                heading("Tray", "tray.full")
                Spacer()
                Button { m.chooseFiles() } label: { Image(systemName: "plus.circle") }.buttonStyle(.plain).help("Add files… (or double-click the tray)")
                if !m.tray.isEmpty {
                    TrayJobsMenu { Image(systemName: m.trayBusy == nil ? "wand.and.stars" : "hourglass") }.help(m.trayBusy ?? "Batch: compress, convert, merge or zip the tray")
                    Button { m.airDrop() } label: { Image(systemName: "dot.radiowaves.up.forward") }.buttonStyle(.plain).help("AirDrop everything")
                    Button { m.tray = [] } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).help("Empty the tray (files stay where they are)")
                }
            }
            .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
            if m.tray.isEmpty {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.primary.opacity(m.dropTargeted ? 0.8 : 0.22))
                    .overlay {
                        VStack(spacing: 4) {
                            Image(systemName: "tray.and.arrow.down").font(.system(size: 18))
                            Text("Drop files, or double-click").font(.system(size: 11))
                        }.foregroundStyle(.primary.opacity(0.5))
                    }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(m.tray, id: \.self) { TrayItem(url: $0) } }
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(m.dropTargeted ? 0.1 : 0)))
            }
        }
        // Double-clicking a file opens it; double-clicking anywhere else in the tray adds files.
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { m.chooseFiles() }
    }

    func when(_ e: NextEvent, now: Date) -> String {
        if e.start <= now { return "Now · until \(e.end.formatted(date: .omitted, time: .shortened))" }
        let mins = Int(e.start.timeIntervalSince(now) / 60)
        return mins < 60 ? "in \(max(mins, 1)) min" : "at \(e.start.formatted(date: .omitted, time: .shortened))"
    }
}

struct TrayItem: View {
    let url: URL
    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 40, height: 40)
            Text(url.lastPathComponent).font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle).frame(width: 62)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help(url.path)
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            if canConvertToMarkdown(url) { Button("Copy as Markdown") { copyAsMarkdown([url]) } }
            Button("AirDrop") { NSApp.activate(); NSSharingService(named: .sendViaAirDrop)?.perform(withItems: [url]) }
            Divider()
            Button("Remove from Tray") { NotchModel.shared.tray.removeAll { $0 == url } }
        }
    }
}

struct LevelBar: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.18))
                Capsule().fill(color).frame(width: max(g.size.height, g.size.width * min(max(fraction, 0), 1)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: fraction)
    }
}

func playerButton(_ symbol: String, _ command: String, size: CGFloat) -> some View {
    Button { NowPlaying.shared.send(command) } label: {
        Image(systemName: symbol).font(.system(size: size)).frame(width: size + 10, height: size + 10).contentShape(Rectangle())
    }.buttonStyle(.plain)
}

func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded(.down))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

// The File Tray's page in the main window: the same files as the notch, with a drop area of its own.
struct FileTrayTool: View {
    @ObservedObject var m = NotchModel.shared
    @State private var targeted = false
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel(text: m.tray.isEmpty ? "The tray is empty" : "\(m.tray.count) file\(m.tray.count == 1 ? "" : "s") in the tray")
                    if m.tray.isEmpty {
                        Text("Drag files here or onto the notch, or double-click here or click Add Files… to pick several. They stay where they are on disk; the tray just keeps them in reach until you drag them somewhere or AirDrop them.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 10) { ForEach(m.tray, id: \.self) { TrayItem(url: $0) } }
                            .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5])).opacity(targeted ? 1 : 0))
            .onDrop(of: [.fileURL], isTargeted: $targeted) { m.addFiles($0); return true }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { m.chooseFiles() }
            VStack(alignment: .leading, spacing: 12) {
                PrimaryButton(title: "Add Files…", symbol: "plus") { m.chooseFiles() }
                SecondaryButton(title: "Open in the Notch", symbol: "rectangle.topthird.inset.filled") { Notch.shared.openPinned() }
                if !m.tray.isEmpty {
                    TrayJobsMenu { Label(m.trayBusy.map { "\($0)…" } ?? "Batch Actions", systemImage: "wand.and.stars") }
                        .controlSize(.large)
                    SecondaryButton(title: "AirDrop All", symbol: "dot.radiowaves.up.forward") { m.airDrop() }
                    SecondaryButton(title: "Empty the Tray", symbol: "xmark.circle") { m.tray = [] }
                }
                Text("Hover the notch any time to see the tray. Removing files from it never deletes them.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }.frame(width: 240)
        }
    }
}

// MARK: - Tray batch jobs

func isType(_ u: URL, _ t: UTType) -> Bool { UTType(filenameExtension: u.pathExtension)?.conforms(to: t) == true }
func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

struct TrayJob {
    let title: (Int) -> String   // menu title for this many matching files
    let done: String
    var minimum = 1
    var combine = false          // all files into one result, or one result per file
    let accepts: (URL) -> Bool
    let run: ([URL]) async throws -> URL
}

let trayJobs: [TrayJob] = [
    TrayJob(title: { "Compress \(plural($0, "Image"))" }, done: "Compressed", accepts: { isType($0, .image) }, run: { f in
        let src = imageType(f[0])
        return try await offMain { try reencode(f[0], as: [.jpeg, .heic, .png].contains(src) ? src : .jpeg, quality: 0.72, name: "\(baseName(f[0])) (compressed)") }
    }),
    TrayJob(title: { "Convert \(plural($0, "Image")) to JPEG" }, done: "Converted", accepts: { isType($0, .image) && !isType($0, .jpeg) },
            run: { f in try await offMain { try reencode(f[0], as: .jpeg, name: baseName(f[0])) } }),
    TrayJob(title: { "Remove Metadata from \(plural($0, "Image"))" }, done: "Metadata removed", accepts: { isType($0, .image) },
            run: { f in try await offMain { try stripMetadata(f[0]) } }),
    TrayJob(title: { "Compress \(plural($0, "PDF"))" }, done: "Compressed", accepts: { isType($0, .pdf) },
            run: { f in try await offMain { try compressPDF(f[0]) } }),
    TrayJob(title: { "Merge \($0) Files into One PDF" }, done: "Merged", minimum: 2, combine: true,
            accepts: { isType($0, .pdf) || isType($0, .image) }, run: { f in try await offMain { try mergeToPDF(f) } }),
    TrayJob(title: { "Compress \(plural($0, "Video"))" }, done: "Compressed", accepts: { isType($0, .movie) },
            run: { f in try await exportAsset(f[0], preset: AVAssetExportPresetHEVC1920x1080, name: "\(baseName(f[0])) (compressed)", type: .mp4, ext: "mp4") }),
    TrayJob(title: { "Convert \(plural($0, "File")) to Markdown" }, done: "Converted", accepts: canConvertToMarkdown, run: { f in try await convertToMarkdown(f[0]) }),
    TrayJob(title: { "Zip \($0 == 1 ? "It" : "All \($0)")" }, done: "Zipped", combine: true, accepts: { _ in true }, run: { f in try await zipItems(f) }),
]

// The jobs that apply to what's in the tray now, as a menu. Shared by the notch panel and the File Tray tool.
struct TrayJobsMenu<L: View>: View {
    @ObservedObject var m = NotchModel.shared
    @ViewBuilder let label: () -> L
    var body: some View {
        Menu {
            ForEach(trayJobs.indices, id: \.self) { i in
                let j = trayJobs[i], n = m.tray.filter(j.accepts).count
                if n >= j.minimum { Button(j.title(n)) { m.run(j) } }
            }
        } label: { label() }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(m.trayBusy != nil)
    }
}
