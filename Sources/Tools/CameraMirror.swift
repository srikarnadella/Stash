// Camera Mirror: a quick look at yourself before a call. A rounded, mirrored camera preview drops down from the
// notch; drag it anywhere, close it with Esc, Space, ✕ or by running the shortcut again. The camera is off whenever
// it's closed.
import AppKit
import AVFoundation
import SwiftUI

final class CameraMirror: ObservableObject {
    static let shared = CameraMirror()
    @Published private(set) var on = false
    private var panel: NSPanel?
    private var keys: Any?
    private var session: AVCaptureSession?
    private let size = CGSize(width: 360, height: 240)

    func toggle() { on ? close() : open() }

    func open() {
        guard !on, !isMock else { return }
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok else { return toast("Allow Stash to use the camera in Privacy & Security → Camera", symbol: "video.slash") }
                guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) ?? AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: dev) else { return toast("No camera found", symbol: "video.slash") }
                let s = AVCaptureSession()
                s.sessionPreset = .high
                s.addInput(input)
                self.session = s
                self.show(s)
                DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
            }
        }
    }

    func close() {
        guard on else { return }
        on = false
        let s = session
        session = nil
        DispatchQueue.global(qos: .userInitiated).async { s?.stopRunning() }
        panel?.orderOut(nil)
        panel = nil
        if let k = keys { NSEvent.removeMonitor(k) }
        keys = nil
    }

    private func show(_ s: AVCaptureSession) {
        let preview = AVCaptureVideoPreviewLayer(session: s)
        preview.videoGravity = .resizeAspectFill
        if let c = preview.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true }
        let video = NSView(frame: NSRect(origin: .zero, size: size))
        video.wantsLayer = true
        video.layer = preview
        let close = NSHostingView(rootView: MirrorChrome())
        close.frame = video.bounds
        close.autoresizingMask = [.width, .height]
        let root = NSView(frame: video.bounds)
        root.wantsLayer = true
        root.layer?.cornerRadius = 22
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        video.autoresizingMask = [.width, .height]
        root.addSubview(video)
        root.addSubview(close)

        // Hang it just under the notch on the screen the mouse is on.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness) - 10
        let p = KeyPanel(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = root
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil) // takes the keyboard without bringing Stash to the front, so Esc and Space reach it
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; p.animator().alphaValue = 1 }
        panel = p
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.window === self?.panel, [53, 49].contains(e.keyCode) else { return e } // Esc, Space
            self?.close()
            return nil
        }
        on = true
    }
}

// The ✕ in the corner, over the video.
private struct MirrorChrome: View {
    var body: some View {
        Button { CameraMirror.shared.close() } label: {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(.black.opacity(0.5), in: Circle())
        }
        .buttonStyle(.plain).help("Close the mirror (Esc or Space)")
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

struct CameraMirrorTool: View {
    @ObservedObject var mirror = CameraMirror.shared
    var body: some View {
        CardBox(padding: 28) {
            VStack(spacing: 16) {
                Button { mirror.toggle() } label: {
                    ZStack {
                        Circle().fill(mirror.on ? Color.teal.opacity(0.25) : .white.opacity(0.06)).frame(width: 140, height: 140)
                        Image(systemName: mirror.on ? "person.crop.square.filled.and.at.rectangle.fill" : "person.crop.square")
                            .font(.system(size: 52)).foregroundStyle(mirror.on ? .teal : .secondary)
                    }
                }.buttonStyle(.plain)
                Text(mirror.on ? "Mirror is open under the notch" : "Check your hair, lighting and background").font(.system(size: 20, weight: .semibold))
                Text("Add Camera Mirror to Shortcuts (\(shortcutsHotkeyLabel)) to open it in one click. The camera turns off as soon as you close it.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, minHeight: 280)
        }
    }
}

// Borderless panels can't take the keyboard unless they say so.
private final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }
