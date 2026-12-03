// Screen + Camera: records the screen with your camera composited in (corner bubble or side by side), like a Zoom
// screen share. ScreenCaptureKit gives screen frames, AVCaptureSession gives camera + mic, Core Image combines them,
// AVAssetWriter saves the video. The layout can be changed while recording.
import AppKit
import SwiftUI
import AVFoundation
import ScreenCaptureKit
import CoreImage

// MARK: - Layout (pure, so it's testable)

struct CamLayout: Equatable {
    enum Style: String { case corner, side }
    var style: Style = .corner
    var circle = true
    var size: CGFloat = 0.22            // corner: bubble width as a fraction of the video width
    var center = CGPoint(x: 0.86, y: 0.80) // corner: bubble center, 0…1 from the top-left
    var split: CGFloat = 0.32           // side by side: camera column width as a fraction
    var cameraLeft = false
    var mirror = true

    // The camera's rectangle in a top-left-origin canvas of the given size.
    func cameraRect(in canvas: CGSize) -> CGRect {
        switch style {
        case .corner:
            let w = canvas.width * size, h = circle ? w : w * 0.75
            let x = min(max(center.x * canvas.width - w / 2, 0), canvas.width - w)
            let y = min(max(center.y * canvas.height - h / 2, 0), canvas.height - h)
            return CGRect(x: x, y: y, width: w, height: h)
        case .side:
            let pad = canvas.width * 0.012, w = canvas.width * split
            return CGRect(x: cameraLeft ? pad : canvas.width - w + pad, y: pad, width: w - pad * 2, height: canvas.height - pad * 2)
        }
    }

    // Where the screen goes (side by side squeezes it into the remaining column).
    func screenRect(in canvas: CGSize, screenAspect: CGFloat) -> CGRect {
        guard style == .side else { return CGRect(origin: .zero, size: canvas) }
        let w = canvas.width * (1 - split), h = canvas.height
        var r = CGRect(x: cameraLeft ? canvas.width - w : 0, y: 0, width: w, height: h)
        let fitW = min(w, h * screenAspect), fitH = fitW / screenAspect
        r = CGRect(x: r.midX - fitW / 2, y: r.midY - fitH / 2, width: fitW, height: fitH)
        return r
    }

    var cornerRadius: CGFloat { style == .side ? 0.04 : (circle ? 0.5 : 0.12) } // fraction of the rect's shorter side
}

// Scales an image to fill a rectangle (cropping the overflow), in Core Image's bottom-left coordinates.
private func fill(_ img: CIImage, _ r: CGRect) -> CIImage {
    let s = max(r.width / img.extent.width, r.height / img.extent.height)
    let scaled = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
    let dx = r.midX - scaled.extent.midX, dy = r.midY - scaled.extent.midY
    return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: r)
}

private func fit(_ img: CIImage, _ r: CGRect) -> CIImage {
    let s = min(r.width / img.extent.width, r.height / img.extent.height)
    let scaled = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
    return scaled.transformed(by: CGAffineTransform(translationX: r.midX - scaled.extent.midX, y: r.midY - scaled.extent.midY))
}

private func roundedMask(_ r: CGRect, radius: CGFloat, color: CIColor = .white) -> CIImage {
    let f = CIFilter(name: "CIRoundedRectangleGenerator")!
    f.setValue(CIVector(cgRect: r), forKey: "inputExtent")
    f.setValue(radius, forKey: "inputRadius")
    f.setValue(color, forKey: "inputColor")
    return f.outputImage!
}

// One output frame: screen + camera per the layout. Canvas size in pixels; rects flipped to Core Image's coordinates.
func compositeFrame(screen: CIImage?, camera: CIImage?, layout: CamLayout, canvas: CGSize) -> CIImage {
    let bounds = CGRect(origin: .zero, size: canvas)
    func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: canvas.height - r.maxY, width: r.width, height: r.height) }
    var out = CIImage(color: CIColor(red: 0.07, green: 0.07, blue: 0.09)).cropped(to: bounds)
    if let screen {
        let aspect = screen.extent.width / max(screen.extent.height, 1)
        let r = flip(layout.screenRect(in: canvas, screenAspect: aspect))
        out = (layout.style == .side ? fit(screen, r) : fill(screen, r)).composited(over: out)
    }
    guard var cam = camera else { return out }
    if layout.mirror { cam = cam.oriented(.upMirrored) }
    let r = flip(layout.cameraRect(in: canvas))
    let radius = min(r.width, r.height) * layout.cornerRadius
    let border = max(2, canvas.width * 0.003)
    let ring = roundedMask(r.insetBy(dx: -border, dy: -border), radius: radius + border, color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.9))
    let face = fill(cam, r).applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: roundedMask(r, radius: radius)])
    return face.composited(over: ring.composited(over: out)).cropped(to: bounds)
}

// MARK: - Recorder

final class CameraScreenRecorder: NSObject, ObservableObject, SCStreamOutput, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let shared = CameraScreenRecorder()

    @Published var layout = CamLayout() { didSet { queue.async { [layout] in self.liveLayout = layout } } }
    @Published var recording = false
    @Published var started: Date?
    @Published var preview: NSImage?      // camera preview for the layout editor
    @Published var screenPreview: NSImage?
    @Published var lastFile: URL?
    @Published var error: String?
    @Published var cameras: [AVCaptureDevice] = []
    @Published var cameraID: String?
    @Published var microphone = true

    private let queue = DispatchQueue(label: "stash.screencam")
    private let ci = CIContext()
    private var session: AVCaptureSession?
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var liveLayout = CamLayout()
    private var latestScreen: CIImage?
    private var canvas = CGSize(width: 1920, height: 1200)
    private var sessionStarted = false
    private var lastPreview = Date.distantPast
    private var file: URL?

    func refreshCameras() {
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
        if cameraID == nil || !cameras.contains(where: { $0.uniqueID == cameraID }) { cameraID = cameras.first?.uniqueID }
    }

    // Camera (and mic) running — for the preview, and while recording.
    func startCamera() {
        guard session == nil, !isMock else { return } // sample-data screenshots never touch the camera
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok else { self.error = "Allow Stash to use the camera in System Settings → Privacy & Security → Camera."; return }
                self.refreshCameras()
                guard let dev = self.cameras.first(where: { $0.uniqueID == self.cameraID }) ?? self.cameras.first,
                      let input = try? AVCaptureDeviceInput(device: dev) else { self.error = "No camera found."; return }
                let s = AVCaptureSession()
                s.sessionPreset = .high
                s.addInput(input)
                let out = AVCaptureVideoDataOutput()
                out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                out.alwaysDiscardsLateVideoFrames = true
                out.setSampleBufferDelegate(self, queue: self.queue)
                s.addOutput(out)
                if self.microphone, AVCaptureDevice.authorizationStatus(for: .audio) != .denied, let mic = AVCaptureDevice.default(for: .audio),
                   let micIn = try? AVCaptureDeviceInput(device: mic) {
                    s.addInput(micIn)
                    let a = AVCaptureAudioDataOutput()
                    a.setSampleBufferDelegate(self, queue: self.queue)
                    s.addOutput(a)
                }
                self.session = s
                self.error = nil
                self.queue.async { s.startRunning() }
            }
        }
    }

    func stopCamera() {
        guard !recording, let s = session else { return }
        session = nil
        queue.async { s.stopRunning() }
        preview = nil
    }

    func restartCamera() { let was = session != nil; if !recording { stopCamera(); if was { startCamera() } } }

    func toggle() { Task { recording ? await stop() : await start() } }

    func start() async {
        await MainActor.run { startCamera() }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            let screenID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            guard let display = content.displays.first(where: { $0.displayID == screenID }) ?? content.displays.first else { throw ToolError("No display found") }
            let ours = content.windows.filter { $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier }
            // Even-numbered size, capped at 1920 wide, keeping the screen's shape.
            let aspect = CGFloat(display.width) / CGFloat(display.height)
            let w = min(1920, display.width * 2), h = Int((CGFloat(w) / aspect).rounded() / 2) * 2
            let cfg = SCStreamConfiguration()
            cfg.width = w; cfg.height = h
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            cfg.showsCursor = true
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            let url = uniqueURL("Screen + Camera \(stamp())", "mov")
            let wr = try AVAssetWriter(outputURL: url, fileType: .mov)
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
            v.expectsMediaDataInRealTime = true
            let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
            wr.add(v)
            var a: AVAssetWriterInput?
            if microphone {
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000, AVEncoderBitRateKey: 128_000])
                ai.expectsMediaDataInRealTime = true
                if wr.canAdd(ai) { wr.add(ai); a = ai }
            }
            let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: ours), configuration: cfg, delegate: nil)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            queue.sync {
                self.writer = wr; self.videoIn = v; self.audioIn = a; self.adaptor = ad
                self.canvas = CGSize(width: w, height: h); self.sessionStarted = false; self.latestScreen = nil
            }
            try await s.startCapture()
            stream = s; file = url
            await MainActor.run { recording = true; started = Date(); error = nil }
            toast("Recording screen + camera", symbol: "record.circle")
        } catch {
            await MainActor.run { self.error = "Couldn't start: \(error.localizedDescription). Check Screen Recording and Camera permissions in System Settings → Privacy & Security." }
        }
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
        let wr: AVAssetWriter? = queue.sync {
            let w = writer
            videoIn?.markAsFinished(); audioIn?.markAsFinished()
            writer = nil; videoIn = nil; audioIn = nil; adaptor = nil
            return w
        }
        if let wr, wr.status == .writing { await wr.finishWriting() }
        await MainActor.run { recording = false; started = nil; lastFile = file }
        toast("Saved to Downloads", symbol: "film")
    }

    // MARK: frames (all on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pb = CMSampleBufferGetImageBuffer(sb) else { return } // idle frames carry no image
        latestScreen = CIImage(cvPixelBuffer: pb)
    }

    // Camera frames drive the output (steady ~30 fps even while the screen is still).
    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput {
            guard sessionStarted, let a = audioIn, a.isReadyForMoreMediaData else { return }
            a.append(sb)
            return
        }
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        let cam = CIImage(cvPixelBuffer: pb)
        let now = Date()
        if now.timeIntervalSince(lastPreview) > 1 / 15 { // ~15 fps preview for the editor
            lastPreview = now
            let small = cam.transformed(by: CGAffineTransform(scaleX: 320 / cam.extent.width, y: 320 / cam.extent.width))
            if let cg = ci.createCGImage(liveLayout.mirror ? small.oriented(.upMirrored) : small, from: small.extent) {
                let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                var scr: NSImage?
                if let s = latestScreen, let sc = ci.createCGImage(s.transformed(by: CGAffineTransform(scaleX: 480 / s.extent.width, y: 480 / s.extent.width)),
                                                                  from: CGRect(x: 0, y: 0, width: 480, height: 480 * s.extent.height / s.extent.width)) {
                    scr = NSImage(cgImage: sc, size: NSSize(width: sc.width, height: sc.height))
                }
                DispatchQueue.main.async { self.preview = img; if scr != nil { self.screenPreview = scr } }
            }
        }
        guard let wr = writer, let v = videoIn, let ad = adaptor, latestScreen != nil else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        if !sessionStarted {
            guard wr.startWriting() else { return }
            wr.startSession(atSourceTime: pts)
            sessionStarted = true
        }
        guard v.isReadyForMoreMediaData, let pool = ad.pixelBufferPool else { return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return }
        ci.render(compositeFrame(screen: latestScreen, camera: cam, layout: liveLayout, canvas: canvas), to: out)
        ad.append(out, withPresentationTime: pts)
    }
}

// MARK: - Tool page

struct ScreenCameraTool: View {
    @ObservedObject var rec = CameraScreenRecorder.shared
    @State private var now = Date()

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 12) {
                LayoutEditor(rec: rec)
                HStack(spacing: 14) {
                    Button { rec.toggle() } label: {
                        HStack(spacing: 8) {
                            if rec.recording { RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 12, height: 12) } else { Circle().fill(.white).frame(width: 14, height: 14) }
                            Text(rec.recording ? "Stop · \(duration(now.timeIntervalSince(rec.started ?? now)))" : "Start Recording").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        }
                        .padding(.horizontal, 20).frame(height: 38).background(Color.red, in: Capsule()).foregroundStyle(.white)
                    }.buttonStyle(.plain)
                    if let f = rec.lastFile, !rec.recording { SecondaryButton(title: "Show \(f.lastPathComponent)", symbol: "folder") { reveal([f]) } }
                    Spacer()
                }
                if let e = rec.error { Text(e).font(.system(size: 12)).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading) }
                Text("Records the screen your pointer is on, with your camera on top. Stash's own windows are left out. You can change the layout while recording.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            options.frame(width: 280)
        }
        .onAppear { rec.startCamera() }
        .onDisappear { rec.stopCamera() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    var options: some View {
        CardBox {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(text: "Layout")
                Segmented(options: [(CamLayout.Style.corner, "Corner"), (.side, "Side by side")], selection: $rec.layout.style)
                if rec.layout.style == .corner {
                    OptionRow(label: "Shape") { Segmented(options: [(true, "Circle"), (false, "Rounded")], selection: $rec.layout.circle) }
                    OptionRow(label: "Size: \(Int(rec.layout.size * 100))%") { Slider(value: $rec.layout.size, in: 0.1...0.45) }
                    OptionRow(label: "Snap to corner") {
                        HStack(spacing: 6) {
                            ForEach([("arrow.up.left", 0.14, 0.2), ("arrow.up.right", 0.86, 0.2), ("arrow.down.left", 0.14, 0.8), ("arrow.down.right", 0.86, 0.8)], id: \.0) { sym, x, y in
                                SecondaryButton(title: "", symbol: sym) { rec.layout.center = CGPoint(x: x, y: y) }
                            }
                        }
                    }
                    Text("Or drag the camera in the preview.").font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    OptionRow(label: "Camera side") { Segmented(options: [(true, "Left"), (false, "Right")], selection: $rec.layout.cameraLeft) }
                    OptionRow(label: "Camera width: \(Int(rec.layout.split * 100))%") { Slider(value: $rec.layout.split, in: 0.2...0.5) }
                }
                Toggle("Mirror camera", isOn: $rec.layout.mirror)
                Divider()
                OptionRow(label: "Camera") {
                    Picker("", selection: Binding(get: { rec.cameraID ?? "" }, set: { rec.cameraID = $0; rec.restartCamera() })) {
                        ForEach(rec.cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                    }.labelsHidden().disabled(rec.recording)
                }
                Toggle("Record microphone", isOn: $rec.microphone).disabled(rec.recording).onChange(of: rec.microphone) { rec.restartCamera() }
            }
        }
    }
}

// A to-scale preview of the video: screen area plus the camera where it'll appear. Drag the camera to move it (Corner).
struct LayoutEditor: View {
    @ObservedObject var rec: CameraScreenRecorder
    var body: some View {
        GeometryReader { g in
            let canvas = g.size
            let layout = rec.layout
            let camRect = layout.cameraRect(in: canvas)
            let scrRect = layout.screenRect(in: canvas, screenAspect: 16 / 10)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.07, green: 0.07, blue: 0.09))
                Group {
                    if let s = rec.screenPreview { Image(nsImage: s).resizable().scaledToFill() }
                    else {
                        LinearGradient(colors: [Color(red: 0.2, green: 0.3, blue: 0.55), Color(red: 0.35, green: 0.2, blue: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .overlay(Label("Your screen", systemImage: "display").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7)))
                    }
                }
                .frame(width: scrRect.width, height: scrRect.height).clipped().offset(x: scrRect.minX, y: scrRect.minY)
                let radius = min(camRect.width, camRect.height) * layout.cornerRadius
                Group {
                    if let p = rec.preview { Image(nsImage: p).resizable().scaledToFill() }
                    else { Color.black.overlay(Image(systemName: "video.slash").foregroundStyle(.white.opacity(0.5))) }
                }
                .frame(width: camRect.width, height: camRect.height)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.9), lineWidth: 2))
                .shadow(radius: 6)
                .offset(x: camRect.minX, y: camRect.minY)
                .gesture(DragGesture(coordinateSpace: .named("canvas")).onChanged { v in
                    guard layout.style == .corner else { return }
                    rec.layout.center = CGPoint(x: min(max(v.location.x / canvas.width, 0), 1), y: min(max(v.location.y / canvas.height, 0), 1))
                }, including: layout.style == .corner ? .all : .none)
            }
            .coordinateSpace(name: "canvas")
        }
        .aspectRatio(16 / 10, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08)))
        .animation(.easeOut(duration: 0.15), value: rec.layout)
    }
}
