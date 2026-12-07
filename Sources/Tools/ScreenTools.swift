// Screen tools: Text from Screen (drag over anything, get its text), Window Snap (⌃⌥, or as set, + arrows and letters
// move the front window to halves, thirds, quarters), and Scrolling Screenshot (pick an area; Stash scrolls it and
// stitches one tall image).
import AppKit
import SwiftUI
import Vision
import ScreenCaptureKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

let screenTools: [Tool] = [
    Tool(id: "screen-text", name: "Text from Screen", category: .images, symbol: "text.viewfinder", summary: "Copy the text in any part of the screen",
         keywords: "ocr recognize copy text image video pdf extract", quick: { Task { await copyTextFromScreen() } }, view: { AnyView(ScreenTextTool()) }),
    Tool(id: "scrolling-screenshot", name: "Scrolling Screenshot", category: .images, symbol: "arrow.down.doc",
         summary: "Capture a whole web page or chat as one tall image", keywords: "long full page scroll capture stitch",
         quick: { ScrollCapture.shared.start() }, view: { AnyView(ScrollCaptureTool()) }),
    Tool(id: "window-snap", name: "Window Snap", category: .mac, symbol: "rectangle.split.2x1",
         summary: "Snap windows to halves, thirds and corners from the keyboard", keywords: "window manager tile resize rectangle magnet split arrange",
         view: { AnyView(WindowSnapTool()) }),
]

// MARK: - Text from Screen

final class ScreenText: ObservableObject {
    static let shared = ScreenText()
    @Published var last = ""
}

func recognizeText(_ url: URL) -> String { recognizeText(VNImageRequestHandler(url: url)) }
func recognizeText(_ image: CGImage) -> String { recognizeText(VNImageRequestHandler(cgImage: image)) }

private func recognizeText(_ handler: VNImageRequestHandler) -> String {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = true
    try? handler.perform([req])
    return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") // one line per line on screen
}

// macOS's own area picker (Space switches to picking a window), then on-device OCR; nothing is saved but the text.
func copyTextFromScreen() async {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("stash-screen-text.png")
    try? FileManager.default.removeItem(at: file)
    await shell("/usr/sbin/screencapture", ["-i", "-x", file.path])
    guard FileManager.default.fileExists(atPath: file.path) else { return } // cancelled with Esc
    let text = (try? await offMain { recognizeText(file) }) ?? ""
    try? FileManager.default.removeItem(at: file)
    await MainActor.run {
        guard !text.isEmpty else { return toast("No text found there", symbol: "text.viewfinder") }
        ScreenText.shared.last = text
        copyToClipboard(text)
        let words = text.split(whereSeparator: \.isWhitespace).count
        toast("Copied \(words) word\(words == 1 ? "" : "s")", symbol: "text.viewfinder")
    }
}

struct ScreenTextTool: View {
    @ObservedObject var st = ScreenText.shared
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel(text: "Last text")
                    if st.last.isEmpty {
                        Text("Drag over anything on screen (a photo, a video frame, a locked PDF, an error dialog) and its text lands on your clipboard.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                    } else {
                        TextEditor(text: $st.last).font(.system(size: 13)).frame(minHeight: 200).scrollContentBackground(.hidden)
                        SecondaryButton(title: "Copy", symbol: "doc.on.doc") { copyToClipboard(st.last) }
                    }
                }
            }
            VStack(spacing: 12) {
                PrimaryButton(title: "Select Area", symbol: "text.viewfinder") {
                    MainWindowController.shared.window?.orderOut(nil)
                    Task { try? await Task.sleep(nanoseconds: 250_000_000); await copyTextFromScreen(); MainWindowController.shared.show(.tool("screen-text")) }
                }
                Text("Press Space while selecting to pick a whole window. Recognition runs on your Mac.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }.frame(width: 240)
        }
    }
}

// MARK: - Window Snap

struct Snap: Identifiable {
    let id: String, name: String, key: Int, keyLabel: String
    let frac: CGRect // of the screen's visible area, origin at the bottom left (AppKit coordinates)
}

let snaps: [Snap] = [
    Snap(id: "left", name: "Left Half", key: kVK_LeftArrow, keyLabel: "←", frac: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
    Snap(id: "right", name: "Right Half", key: kVK_RightArrow, keyLabel: "→", frac: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
    Snap(id: "top", name: "Top Half", key: kVK_UpArrow, keyLabel: "↑", frac: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)),
    Snap(id: "bottom", name: "Bottom Half", key: kVK_DownArrow, keyLabel: "↓", frac: CGRect(x: 0, y: 0, width: 1, height: 0.5)),
    Snap(id: "max", name: "Maximize", key: kVK_Return, keyLabel: "↩", frac: CGRect(x: 0, y: 0, width: 1, height: 1)),
    Snap(id: "center", name: "Center", key: kVK_ANSI_C, keyLabel: "C", frac: CGRect(x: 1.0 / 6, y: 0.1, width: 2.0 / 3, height: 0.8)),
    Snap(id: "tl", name: "Top Left", key: kVK_ANSI_U, keyLabel: "U", frac: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)),
    Snap(id: "tr", name: "Top Right", key: kVK_ANSI_I, keyLabel: "I", frac: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
    Snap(id: "bl", name: "Bottom Left", key: kVK_ANSI_J, keyLabel: "J", frac: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)),
    Snap(id: "br", name: "Bottom Right", key: kVK_ANSI_K, keyLabel: "K", frac: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)),
    Snap(id: "third1", name: "Left Third", key: kVK_ANSI_D, keyLabel: "D", frac: CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)),
    Snap(id: "third2", name: "Middle Third", key: kVK_ANSI_F, keyLabel: "F", frac: CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)),
    Snap(id: "third3", name: "Right Third", key: kVK_ANSI_G, keyLabel: "G", frac: CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)),
    Snap(id: "twothirds1", name: "Left Two Thirds", key: kVK_ANSI_E, keyLabel: "E", frac: CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1)),
    Snap(id: "twothirds2", name: "Right Two Thirds", key: kVK_ANSI_T, keyLabel: "T", frac: CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)),
]

// A fraction of `visible` (AppKit, bottom-left origin) as an Accessibility frame (top-left origin of the main screen).
func snapFrame(_ frac: CGRect, visible v: CGRect, mainHeight: CGFloat) -> CGRect {
    let r = CGRect(x: v.minX + v.width * frac.minX, y: v.minY + v.height * frac.minY, width: v.width * frac.width, height: v.height * frac.height).integral
    return CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
}

final class WindowSnap: ObservableObject {
    static let shared = WindowSnap()
    @Published var enabled = UserDefaults.standard.object(forKey: "windowSnapKeys") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "windowSnapKeys"); register() }
    }
    private var refs: [EventHotKeyRef] = []
    private var registeredMods = -1
    private var lastApp: NSRunningApplication? // the app to snap when you click a position in Stash's own window

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app != .current { self?.lastApp = app }
        }
        lastApp = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        register()
        // The modifiers are set in Settings.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.registeredMods != Shortcut.windowSnap.combo.carbonMods { self?.register() }
        }
    }

    private func register() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        let mods = Shortcut.windowSnap.combo.carbonMods
        registeredMods = mods
        guard enabled else { return }
        for s in snaps { if let r = registerHotkey(s.key, mods: mods, { [weak self] in self?.snap(s) }) { refs.append(r) } }
    }

    func snap(_ s: Snap) {
        guard AXIsProcessTrusted() else {
            toast("Allow Stash in Accessibility to move windows", symbol: "hand.raised")
            return openAccessibilitySettings()
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard let app = front == .current ? lastApp : front else { return }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &value) == .success, let value else {
            return toast("No window to snap", symbol: "macwindow")
        }
        let win = value as! AXUIElement
        let mainHeight = NSScreen.screens[0].frame.height
        // Snap within the screen the window is mostly on.
        let cur = axFrame(win)
        let center = CGPoint(x: cur.midX, y: mainHeight - cur.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main!
        let f = snapFrame(s.frac, visible: screen.visibleFrame, mainHeight: mainHeight)
        // Size, move, size again: some apps clamp the size to the screen they're on before the move.
        setAX(win, kAXSizeAttribute, f.size)
        setAX(win, kAXPositionAttribute, f.origin)
        setAX(win, kAXSizeAttribute, f.size)
    }

    private func axFrame(_ w: AXUIElement) -> CGRect {
        var p = CGPoint.zero, s = CGSize.zero, v: CFTypeRef?
        if AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &v) == .success, let v { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
        if AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &v) == .success, let v { AXValueGetValue(v as! AXValue, .cgSize, &s) }
        return CGRect(origin: p, size: s)
    }

    private func setAX(_ w: AXUIElement, _ attr: String, _ point: CGPoint) {
        var p = point
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(w, attr as CFString, v) }
    }

    private func setAX(_ w: AXUIElement, _ attr: String, _ size: CGSize) {
        var s = size
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(w, attr as CFString, v) }
    }
}

struct WindowSnapTool: View {
    @ObservedObject var ws = WindowSnap.shared
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel(text: "Click to snap the window you were just in")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                        ForEach(snaps) { s in
                            Button { ws.snap(s) } label: {
                                VStack(spacing: 6) {
                                    SnapDiagram(frac: s.frac).frame(width: 54, height: 34)
                                    Text(s.name).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                                    Text(Shortcut.windowSnap.label + s.keyLabel).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 10)
                                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Keyboard shortcuts", isOn: $ws.enabled)
                        Text("\(Shortcut.windowSnap.label) with an arrow, Return or a letter snaps the front window, on whichever screen it's on. Change the modifier keys in Settings.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                if !AXIsProcessTrusted() {
                    SecondaryButton(title: "Allow Accessibility", symbol: "hand.raised") { openAccessibilitySettings() }
                }
            }.frame(width: 240)
        }
    }
}

struct SnapDiagram: View {
    let frac: CGRect
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.5), lineWidth: 1)
                RoundedRectangle(cornerRadius: 3).fill(Color.accentColor)
                    .frame(width: g.size.width * frac.width - 4, height: g.size.height * frac.height - 4)
                    .offset(x: g.size.width * frac.minX + 2, y: g.size.height * (1 - frac.maxY) + 2)
            }
        }
    }
}

// MARK: - Scrolling Screenshot

// How far `next` scrolled past `prev`, from per-row hashes (0 marks a blank row, which matches anything and so proves
// nothing). Rows in the bottom `footer` stay put (a fixed bar) and are ignored. nil: no convincing scroll.
func scrollOffset(prev: [Int], next: [Int], footer: Int) -> Int? {
    let h = min(prev.count, next.count) - footer
    guard h > 8 else { return nil }
    var best = 0, bestScore = 0
    for d in 1..<h {
        var score = 0
        for r in 0..<(h - d) where next[r] != 0 && next[r] == prev[r + d] { score += 1 }
        if score > bestScore { best = d; bestScore = score }
    }
    // Enough distinct rows must line up, and better than "didn't move at all".
    var still = 0
    for r in 0..<h where next[r] != 0 && next[r] == prev[r] { still += 1 }
    return bestScore >= 8 && bestScore > still ? best : nil
}

// Rows that are identical, top to bottom, at the very bottom of both frames: a fixed footer or toolbar.
func fixedFooter(prev: [Int], next: [Int]) -> Int {
    var f = 0
    while f < prev.count / 4, prev[prev.count - 1 - f] == next[next.count - 1 - f] { f += 1 }
    return f
}

private struct Frame {
    let pixels: [UInt8], width: Int, height: Int
    var rowBytes: Int { width * 4 }
    var rowHashes: [Int] {
        pixels.withUnsafeBytes { buf in
            (0..<height).map { r in
                let row = UnsafeRawBufferPointer(rebasing: buf[(r * rowBytes)..<((r + 1) * rowBytes)])
                if memcmp(row.baseAddress!, row.baseAddress! + 4, rowBytes - 4) == 0 { return 0 } // one colour
                var h = Hasher()
                h.combine(bytes: row)
                return h.finalize() | 1
            }
        }
    }

    init?(_ img: CGImage) {
        width = img.width; height = img.height
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        guard let ctx = CGContext(data: &px, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        pixels = px
    }
}

final class ScrollCapture: ObservableObject {
    static let shared = ScrollCapture()
    @Published var running = false
    @Published var frames = 0
    @Published var last: URL?
    private var stopRequested = false
    private var border: NSPanel?
    private var controls: NSPanel?

    func start() {
        guard !running else { return }
        Task { @MainActor in
            guard let rect = await selectScreenRect(prompt: "Drag over the part that scrolls · Esc to cancel") else { return }
            await run(rect)
        }
    }

    func stop() { stopRequested = true }

    @MainActor private func run(_ rect: CGRect) async {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) else { return }
        let auto = AXIsProcessTrusted() // posting scroll events needs Accessibility; without it, you scroll and Stash watches
        running = true; stopRequested = false; frames = 0
        showChrome(rect, auto: auto)
        defer { running = false; border?.orderOut(nil); controls?.orderOut(nil); border = nil; controls = nil }

        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { return toast("Allow Stash in Screen Recording to capture the screen", symbol: "rectangle.dashed") }
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard let display = content.displays.first(where: { $0.displayID == id }) else { return }
        let mine = content.windows.filter { $0.owningApplication?.processID == getpid() } // our border and buttons stay out
        let filter = SCContentFilter(display: display, excludingWindows: mine)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        cfg.width = Int(rect.width * screen.backingScaleFactor)
        cfg.height = Int(rect.height * screen.backingScaleFactor)
        cfg.showsCursor = false
        func grab() async -> Frame? { (try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)).flatMap(Frame.init) }

        guard var prev = await grab() else { return }
        var out = prev.pixels, outRows = prev.height
        var prevHashes = prev.rowHashes
        var footer: Int?, stalls = 0
        let center = CGPoint(x: rect.midX, y: NSScreen.screens[0].frame.height - rect.midY) // event coordinates: top-left origin
        frames = 1
        while !stopRequested, outRows < 40_000 {
            if auto {
                CGWarpMouseCursorPosition(center)
                let step = Int32(rect.height * 0.6)
                let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -step, wheel2: 0, wheel3: 0)
                ev?.location = center
                ev?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(nanoseconds: auto ? 450_000_000 : 300_000_000)
            guard let next = await grab() else { break }
            let hashes = next.rowHashes
            let foot = footer ?? fixedFooter(prev: prevHashes, next: hashes)
            guard let d = scrollOffset(prev: prevHashes, next: hashes, footer: foot) else {
                stalls += 1
                if auto && stalls >= 2 { break } // reached the bottom
                continue
            }
            footer = foot; stalls = 0
            // Keep everything above the old footer, then the newly revealed rows, then the footer.
            let keep = outRows - foot
            out.removeSubrange((keep * prev.rowBytes)...)
            out += next.pixels[((next.height - foot - d) * next.rowBytes)..<(next.height * next.rowBytes)]
            outRows = keep + d + foot
            prev = next; prevHashes = hashes; frames += 1
        }
        guard frames > 1 else { return toast("Nothing scrolled. Try a smaller area inside the page", symbol: "arrow.down.doc") }
        save(out, width: prev.width, height: outRows)
    }

    @MainActor private func save(_ px: [UInt8], width: Int, height: Int) {
        let data = Data(px) as CFData
        guard let provider = CGDataProvider(data: data),
              let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        let url = uniqueURL("Scrolling Screenshot \(stamp())", "png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { return toast("Couldn't save the screenshot", symbol: "exclamationmark.triangle") }
        last = url
        fillPasteboard { $0.writeObjects([NSImage(contentsOf: url) ?? NSImage()]) }
        toast("Saved and copied (\(frames) screens)", symbol: "arrow.down.doc")
    }

    // A border around the area (clicks pass through) and a Done button just under it.
    @MainActor private func showChrome(_ rect: CGRect, auto: Bool) {
        func panel(_ r: CGRect) -> NSPanel {
            let p = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar; p.hasShadow = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }
        let b = panel(rect.insetBy(dx: -3, dy: -3))
        b.ignoresMouseEvents = true
        b.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 2))
        b.orderFrontRegardless()
        let c = panel(CGRect(x: rect.midX - 150, y: max(rect.minY - 52, 8), width: 300, height: 40))
        c.contentView = NSHostingView(rootView: ScrollCaptureHUD(auto: auto))
        c.orderFrontRegardless()
        border = b; controls = c
    }
}

private struct ScrollCaptureHUD: View {
    let auto: Bool
    @ObservedObject var sc = ScrollCapture.shared
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(auto ? "Scrolling… \(sc.frames) screens" : "Scroll now… \(sc.frames) screens").font(.system(size: 12, weight: .medium)).monospacedDigit()
            Spacer()
            Button("Done") { sc.stop() }.buttonStyle(.borderedProminent).controlSize(.small)
        }
        .padding(.horizontal, 12).frame(height: 40)
        .background(.regularMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }
}

struct ScrollCaptureTool: View {
    @ObservedObject var sc = ScrollCapture.shared
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    if let url = sc.last, let img = NSImage(contentsOf: url) {
                        ScrollView { Image(nsImage: img).resizable().scaledToFit() }.frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 8))
                        SecondaryButton(title: "Show in Finder", symbol: "folder") { reveal([url]) }
                    } else {
                        Text("Drag over the scrolling part of a window (a web page, a chat, a long document). Stash scrolls it to the end and stitches one tall image. It's saved to your output folder and copied.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                PrimaryButton(title: "Select Area", symbol: "arrow.down.doc") {
                    MainWindowController.shared.window?.orderOut(nil)
                    sc.start()
                }
                Text(AXIsProcessTrusted() ? "Click Done to stop early. Fixed headers and toolbars only appear once."
                     : "Without Accessibility access you scroll yourself and Stash stitches as you go.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }.frame(width: 240)
        }
    }
}

// MARK: - Area picker (dims the screen under the mouse; drag a rectangle; Esc cancels)

@MainActor func selectScreenRect(prompt: String) async -> CGRect? {
    let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
    return await withCheckedContinuation { cont in
        let w = KeyWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.level = .screenSaver
        let view = AreaPicker(frame: CGRect(origin: .zero, size: screen.frame.size), prompt: prompt) { local in
            w.orderOut(nil)
            cont.resume(returning: local.map { $0.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) })
        }
        w.contentView = view
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view)
    }
}

private final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true } }

private final class AreaPicker: NSView {
    let prompt: String, done: (CGRect?) -> Void
    var start: CGPoint?, current: CGPoint?
    var finished = false
    init(frame: CGRect, prompt: String, done: @escaping (CGRect?) -> Void) {
        self.prompt = prompt; self.done = done
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    var selection: CGRect? {
        guard let s = start, let c = current else { return nil }
        return CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(s.x - c.x), height: abs(s.y - c.y))
    }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with e: NSEvent) { start = convert(e.locationInWindow, from: nil); current = start; needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { current = convert(e.locationInWindow, from: nil); needsDisplay = true }
    override func mouseUp(with e: NSEvent) {
        guard let r = selection, r.width > 40, r.height > 40 else { start = nil; needsDisplay = true; return }
        finish(r)
    }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { finish(nil) } }
    func finish(_ r: CGRect?) { guard !finished else { return }; finished = true; done(r) }

    override func draw(_ dirty: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        if let r = selection {
            NSColor.clear.setFill(); r.fill(using: .copy)
            NSColor.controlAccentColor.setStroke()
            let p = NSBezierPath(rect: r.insetBy(dx: -1, dy: -1)); p.lineWidth = 2; p.stroke()
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]
        let size = (prompt as NSString).size(withAttributes: attrs)
        let pill = CGRect(x: bounds.midX - size.width / 2 - 16, y: bounds.maxY - 120, width: size.width + 32, height: size.height + 16)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        (prompt as NSString).draw(at: CGPoint(x: pill.minX + 16, y: pill.minY + 8), withAttributes: attrs)
    }
}
