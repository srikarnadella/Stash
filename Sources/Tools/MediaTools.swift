// Video, audio and image tools. Built on ScreenCaptureKit, AVFoundation and ImageIO — no external installs
// (Download Video additionally uses yt-dlp when it's installed, for sites like YouTube).
import AppKit
import SwiftUI
import AVFoundation
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers

func stamp(_ d: Date = Date()) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
    return f.string(from: d)
}

func duration(_ s: TimeInterval) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

let videoTypes: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie]

// MARK: - Registry

let videoTools: [Tool] = [
    Tool(id: "download-video", name: "Download Video", category: .video, symbol: "arrow.down.circle", summary: "Save a video from a link",
         keywords: "youtube download url link save", view: { AnyView(DownloadVideoTool()) }),
    Tool(id: "record-screen", name: "Record Screen", category: .video, symbol: "record.circle", summary: "Record your screen to a video file",
         keywords: "capture screencast recording", quick: { ScreenRecorder.shared.toggle() }, view: { AnyView(RecordScreenTool()) }),
    Tool(id: "screen-camera", name: "Screen + Camera", category: .video, symbol: "rectangle.inset.bottomright.filled",
         summary: "Record your screen with your camera in a corner or side by side", keywords: "zoom webcam facecam loom picture in picture presentation",
         quick: { CameraScreenRecorder.shared.toggle() }, view: { AnyView(ScreenCameraTool()) }),
    Tool(id: "camera-mirror", name: "Camera Mirror", category: .video, symbol: "person.crop.square", summary: "Check yourself on camera before a call",
         keywords: "webcam mirror selfie facetime zoom meeting look camera preview", quick: { CameraMirror.shared.toggle() }, view: { AnyView(CameraMirrorTool()) }),
    Tool(id: "video-gif", name: "Video to GIF", category: .video, symbol: "photo.stack", summary: "Turn a clip into an animated GIF",
         keywords: "gif animation convert", view: { AnyView(VideoToGIFTool()) }),
    Tool(id: "compress-video", name: "Compress Video", category: .video, symbol: "arrow.down.right.and.arrow.up.left", summary: "Shrink videos while keeping them looking good",
         keywords: "smaller size reduce mp4 hevc", view: { AnyView(CompressVideoTool()) }),
]

let audioTools: [Tool] = [
    Tool(id: "record-audio", name: "Record Audio", category: .audio, symbol: "mic.fill", summary: "Record from your microphone",
         keywords: "voice memo microphone", view: { AnyView(RecordAudioTool()) }),
    Tool(id: "extract-audio", name: "Extract Audio", category: .audio, symbol: "waveform.badge.plus", summary: "Pull the sound out of a video",
         keywords: "audio from video m4a", view: { AnyView(ExtractAudioTool()) }),
    Tool(id: "convert-audio", name: "Convert Audio", category: .audio, symbol: "arrow.triangle.2.circlepath", summary: "M4A, WAV, AIFF and Apple Lossless",
         keywords: "wav m4a aiff alac mp3 format", view: { AnyView(ConvertAudioTool()) }),
]

let imageTools: [Tool] = [
    Tool(id: "screenshot", name: "Screenshot", category: .images, symbol: "camera.viewfinder", summary: "Capture an area, a window or the whole screen",
         keywords: "capture screen grab", quick: { Task { await quickScreenshot() } }, view: { AnyView(ScreenshotTool()) }),
    Tool(id: "convert-images", name: "Convert Images", category: .images, symbol: "photo.on.rectangle", summary: "PNG, JPEG, HEIC, TIFF, GIF and BMP",
         keywords: "heic jpg png format change", view: { AnyView(ConvertImagesTool()) }),
    Tool(id: "compress-images", name: "Compress Images", category: .images, symbol: "rectangle.compress.vertical", summary: "Make photos smaller for sharing",
         keywords: "shrink reduce size optimize resize", view: { AnyView(CompressImagesTool()) }),
    Tool(id: "rotate-images", name: "Rotate & Flip", category: .images, symbol: "rotate.right", summary: "Turn or mirror images in bulk",
         keywords: "rotate flip mirror turn", view: { AnyView(RotateImagesTool()) }),
    Tool(id: "remove-metadata", name: "Remove Metadata", category: .images, symbol: "location.slash", summary: "Strip location, camera and date info",
         keywords: "exif gps privacy location strip", view: { AnyView(RemoveMetadataTool()) }),
    Tool(id: "color-picker", name: "Color Picker", category: .images, symbol: "eyedropper", summary: "Pick any color on screen",
         keywords: "hex rgb eyedropper", quick: { (NSApp.delegate as? AppDelegate)?.pickColor() }, view: { AnyView(ColorPickerTool()) }),
]

// MARK: - Download Video

let ytdlpPath = ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"].first { FileManager.default.isExecutableFile(atPath: $0) }

struct DownloadVideoTool: View {
    @State private var link = ""
    @State private var running = false
    @State private var status = ""
    @State private var saved: URL?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                CardBox(padding: 14) {
                    HStack {
                        Image(systemName: "link").foregroundStyle(.secondary)
                        TextField("Paste a video link", text: $link).textFieldStyle(.plain).font(.system(size: 15)).onSubmit(start)
                        SecondaryButton(title: "Paste", symbol: "doc.on.clipboard") { link = NSPasteboard.general.string(forType: .string) ?? link }
                    }
                }
                if !status.isEmpty { Text(status).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled) }
                if let saved {
                    CardBox {
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: saved.path)).resizable().frame(width: 32, height: 32)
                            Text(saved.lastPathComponent).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            SecondaryButton(title: "Show in Finder", symbol: "folder") { reveal([saved]) }
                        }
                    }
                }
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(text: "Works with")
                        if ytdlpPath != nil {
                            Label("YouTube, Vimeo, X, Instagram and 1,000+ sites (yt-dlp)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Direct links to video files (.mp4, .mov…)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            Text("For YouTube and similar sites, install yt-dlp:").foregroundStyle(.secondary)
                            ValueRow(label: "Terminal", value: "brew install yt-dlp")
                        }
                    }.font(.system(size: 12))
                }
                PrimaryButton(title: running ? "Downloading…" : "Download", symbol: "arrow.down", disabled: running || link.isEmpty, action: start)
                if running { ProgressView().controlSize(.small) }
            }
            .frame(width: 290)
        }
    }

    func start() {
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: url), u.scheme?.hasPrefix("http") == true else { status = "That doesn't look like a link."; return }
        running = true; saved = nil; status = "Starting…"
        Task {
            do {
                saved = try await (ytdlpPath != nil ? downloadWithYTDLP(url) : downloadDirect(u))
                status = "Saved to Downloads."
            } catch { status = error.localizedDescription }
            running = false
        }
    }

    func downloadWithYTDLP(_ url: String) async throws -> URL {
        var args = ["-f", "bv*+ba/b", "--merge-output-format", "mp4", "--no-playlist", "-o", outputDir.path + "/%(title).120B.%(ext)s",
                    "--print", "after_move:filepath", "--no-simulate", "--quiet", "--no-warnings"]
        if FileManager.default.fileExists(atPath: "/opt/homebrew/bin/ffmpeg") { args += ["--ffmpeg-location", "/opt/homebrew/bin"] }
        status = "Downloading with yt-dlp…"
        let r = await shell(ytdlpPath!, args + [url])
        let path = r.out.split(separator: "\n").last.map(String.init) ?? ""
        guard r.code == 0, FileManager.default.fileExists(atPath: path) else { throw ToolError("Download failed: \(r.out.suffix(300))") }
        return URL(fileURLWithPath: path)
    }

    func downloadDirect(_ u: URL) async throws -> URL {
        status = "Downloading…"
        let (tmp, response) = try await URLSession.shared.download(from: u)
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        guard type.hasPrefix("video/") || type.hasPrefix("application/octet-stream") || videoTypes.contains(where: { UTType(filenameExtension: u.pathExtension)?.conforms(to: $0) == true }) else {
            try? FileManager.default.removeItem(at: tmp)
            throw ToolError("That link is a web page, not a video file. Install yt-dlp (brew install yt-dlp) to download from sites like YouTube.")
        }
        let name = response.suggestedFilename ?? u.lastPathComponent
        let out = uniqueURL((name as NSString).deletingPathExtension, (name as NSString).pathExtension.isEmpty ? "mp4" : (name as NSString).pathExtension)
        try FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}

// MARK: - Record Screen (ScreenCaptureKit writes straight to a file)

final class ScreenRecorder: NSObject, ObservableObject, SCRecordingOutputDelegate {
    static let shared = ScreenRecorder()
    @Published var recording = false
    @Published var started: Date?
    @Published var lastFile: URL?
    @Published var error: String?
    @Published var systemAudio = true
    @Published var microphone = false
    private var stream: SCStream?
    private var file: URL?

    func toggle() { Task { recording ? await stop() : await start() } }

    func start() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            let screenID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            guard let display = content.displays.first(where: { $0.displayID == screenID }) ?? content.displays.first else { throw ToolError("No display found") }
            let ours = content.windows.filter { $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier }
            let cfg = SCStreamConfiguration()
            let scale = Int(screen?.backingScaleFactor ?? 2)
            cfg.width = display.width * scale
            cfg.height = display.height * scale
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            cfg.showsCursor = true
            cfg.capturesAudio = systemAudio
            cfg.captureMicrophone = microphone
            let url = uniqueURL("Screen Recording \(stamp())", "mov")
            let rc = SCRecordingOutputConfiguration()
            rc.outputURL = url
            rc.outputFileType = .mov
            rc.videoCodecType = .hevc
            let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: ours), configuration: cfg, delegate: nil)
            try s.addRecordingOutput(SCRecordingOutput(configuration: rc, delegate: self))
            try await s.startCapture()
            stream = s; file = url
            await MainActor.run { recording = true; started = Date(); error = nil }
            toast("Recording — open the shelf or menu bar to stop", symbol: "record.circle")
        } catch {
            await MainActor.run { self.error = "Couldn't start recording: \(error.localizedDescription). Allow Stash under System Settings → Privacy & Security → Screen & System Audio Recording." }
            toast("Screen recording needs permission", symbol: "exclamationmark.triangle")
        }
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
        await MainActor.run { recording = false; started = nil; lastFile = file }
        toast("Recording saved to Downloads", symbol: "film")
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { self.error = error.localizedDescription; self.recording = false }
    }
}

struct RecordScreenTool: View {
    @ObservedObject var rec = ScreenRecorder.shared
    @State private var now = Date()

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 28) {
                VStack(spacing: 18) {
                    Button { rec.toggle() } label: {
                        ZStack {
                            Circle().fill(.white.opacity(0.08)).frame(width: 120, height: 120)
                            if rec.recording {
                                RoundedRectangle(cornerRadius: 8).fill(.red).frame(width: 42, height: 42)
                            } else {
                                Circle().fill(.red).frame(width: 64, height: 64)
                            }
                        }
                    }.buttonStyle(.plain)
                    Text(rec.recording ? duration(now.timeIntervalSince(rec.started ?? now)) : "Ready")
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(rec.recording ? "Recording the screen your pointer is on. Click to stop." : "Records the screen your pointer is on. Stash's own windows are left out.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let e = rec.error { Text(e).font(.system(size: 12)).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    if let f = rec.lastFile, !rec.recording {
                        SecondaryButton(title: "Show \(f.lastPathComponent)", symbol: "folder") { reveal([f]) }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 320)
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "Options")
                        Toggle("Record system audio", isOn: $rec.systemAudio)
                        Toggle("Record microphone", isOn: $rec.microphone)
                    }.disabled(rec.recording)
                }
                CardBox {
                    Text("Tip: add Record Screen to Shortcuts (\(shortcutsHotkeyLabel)) to start and stop with one click.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 270)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }
}

// MARK: - Video to GIF

func videoToGIF(_ url: URL, fps: Double, width: CGFloat, maxSeconds: Double) async throws -> URL {
    let asset = AVURLAsset(url: url)
    let length = min(try await asset.load(.duration).seconds, maxSeconds)
    guard length > 0 else { throw ToolError("\(url.lastPathComponent) has no video") }
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: width, height: width * 4)
    let tol = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)
    gen.requestedTimeToleranceBefore = tol
    gen.requestedTimeToleranceAfter = tol
    let times = stride(from: 0.0, to: length, by: 1 / fps).map { CMTime(seconds: $0, preferredTimescale: 600) }
    let out = uniqueURL(baseName(url), "gif")
    guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, times.count, nil) else { throw ToolError("Couldn't create GIF") }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
    for await result in gen.images(for: times) {
        if let img = try? result.image { CGImageDestinationAddImage(dest, img, frame) }
    }
    guard CGImageDestinationFinalize(dest) else { throw ToolError("Couldn't write GIF") }
    return out
}

struct VideoToGIFTool: View {
    @State private var fps = 12.0
    @State private var width: CGFloat = 480
    @State private var seconds = 10.0
    var body: some View {
        FileTool(types: videoTypes, action: "Make GIF", prompt: "Drop a video", options: {
            OptionRow(label: "Width") { Segmented(options: [(CGFloat(320), "320"), (480, "480"), (640, "640"), (800, "800")], selection: $width) }
            OptionRow(label: "Frames per second: \(Int(fps))") { Slider(value: $fps, in: 5...24, step: 1) }
            OptionRow(label: "Use the first \(Int(seconds)) seconds") { Slider(value: $seconds, in: 2...30, step: 1) }
            Text("GIFs get big fast — smaller width and fewer frames keep them shareable.").font(.system(size: 11)).foregroundStyle(.secondary)
        }, each: { try await videoToGIF($0, fps: fps, width: width, maxSeconds: seconds) })
    }
}

// MARK: - Compress Video

func exportAsset(_ url: URL, preset: String, name: String, type: AVFileType, ext: String) async throws -> URL {
    let asset = AVURLAsset(url: url)
    guard let s = AVAssetExportSession(asset: asset, presetName: preset) else { throw ToolError("Can't process \(url.lastPathComponent)") }
    s.shouldOptimizeForNetworkUse = true
    let out = uniqueURL(name, ext)
    try await s.export(to: out, as: type)
    return out
}

struct CompressVideoTool: View {
    @State private var preset = AVAssetExportPresetHEVC1920x1080
    var body: some View {
        FileTool(types: videoTypes, action: "Compress", prompt: "Drop videos", savings: true, options: {
            OptionRow(label: "Size") {
                Segmented(options: [(AVAssetExportPresetHEVC1920x1080, "1080p"), (AVAssetExportPreset1280x720, "720p"), (AVAssetExportPreset960x540, "540p")], selection: $preset)
            }
            Text(preset == AVAssetExportPresetHEVC1920x1080 ? "Full HD in HEVC — usually less than half the size with no visible difference."
                 : "Smaller frame size in H.264, which plays everywhere.").font(.system(size: 11)).foregroundStyle(.secondary)
        }, each: { try await exportAsset($0, preset: preset, name: "\(baseName($0)) (compressed)", type: .mp4, ext: "mp4") })
    }
}

// MARK: - Record Audio

final class AudioRecorder: NSObject, ObservableObject {
    static let shared = AudioRecorder()
    @Published var recording = false
    @Published var level: Float = 0
    @Published var started: Date?
    @Published var files: [URL] = []
    @Published var error: String?
    private var rec: AVAudioRecorder?
    private var meter: Timer?

    func toggle() { recording ? stop() : start() }

    func start() {
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                guard ok else { self.error = "Allow Stash to use the microphone in System Settings → Privacy & Security → Microphone."; return }
                let url = uniqueURL("Recording \(stamp())", "m4a")
                let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                                               AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
                do {
                    let r = try AVAudioRecorder(url: url, settings: settings)
                    r.isMeteringEnabled = true
                    r.record()
                    self.rec = r; self.recording = true; self.started = Date(); self.error = nil
                    self.meter = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                        r.updateMeters()
                        self.level = max(0, (r.averagePower(forChannel: 0) + 50) / 50)
                    }
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    func stop() {
        rec?.stop()
        meter?.invalidate()
        if let u = rec?.url { files.insert(u, at: 0) }
        rec = nil; recording = false; level = 0; started = nil
    }
}

struct RecordAudioTool: View {
    @ObservedObject var rec = AudioRecorder.shared
    @State private var now = Date()
    @State private var playing: NSSound?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 28) {
                VStack(spacing: 18) {
                    Button { rec.toggle() } label: {
                        ZStack {
                            Circle().fill(Color.pink.opacity(0.15 + Double(rec.level) * 0.5)).frame(width: 130, height: 130)
                                .animation(.easeOut(duration: 0.08), value: rec.level)
                            Image(systemName: rec.recording ? "stop.fill" : "mic.fill").font(.system(size: 40)).foregroundStyle(.pink)
                        }
                    }.buttonStyle(.plain)
                    Text(rec.recording ? duration(now.timeIntervalSince(rec.started ?? now)) : "Ready")
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    if let e = rec.error { Text(e).font(.system(size: 12)).foregroundStyle(.orange) }
                }
                .frame(maxWidth: .infinity, minHeight: 300)
            }
            CardBox {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Recordings")
                    if rec.files.isEmpty { Text("Saved to Downloads as .m4a").font(.system(size: 12)).foregroundStyle(.secondary) }
                    ForEach(rec.files, id: \.self) { f in
                        HStack {
                            Button {
                                playing?.stop()
                                playing = NSSound(contentsOf: f, byReference: true)
                                playing?.play()
                            } label: { Image(systemName: "play.circle.fill").font(.system(size: 18)) }.buttonStyle(.plain)
                            Text(f.lastPathComponent).font(.system(size: 12)).lineLimit(1)
                            Spacer()
                            Button { reveal([f]) } label: { Image(systemName: "folder") }.buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(width: 300)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }
}

// MARK: - Extract / Convert Audio

struct ExtractAudioTool: View {
    var body: some View {
        FileTool(types: videoTypes, action: "Extract Audio", prompt: "Drop videos",
                 each: { try await exportAsset($0, preset: AVAssetExportPresetAppleM4A, name: baseName($0), type: .m4a, ext: "m4a") })
    }
}

enum AudioFormat: Int { case aac, alac, wav, aiff }

func convertAudio(_ url: URL, to fmt: AudioFormat) throws -> URL {
    let input = try AVAudioFile(forReading: url)
    let pf = input.processingFormat
    var settings: [String: Any] = [AVSampleRateKey: pf.sampleRate, AVNumberOfChannelsKey: pf.channelCount]
    let ext: String
    switch fmt {
    case .aac: settings[AVFormatIDKey] = kAudioFormatMPEG4AAC; settings[AVEncoderBitRateKey] = 256_000; ext = "m4a"
    case .alac: settings[AVFormatIDKey] = kAudioFormatAppleLossless; settings[AVEncoderBitDepthHintKey] = 16; ext = "m4a"
    case .wav, .aiff:
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        settings[AVLinearPCMBitDepthKey] = 16
        settings[AVLinearPCMIsFloatKey] = false
        settings[AVLinearPCMIsBigEndianKey] = fmt == .aiff
        ext = fmt == .wav ? "wav" : "aiff"
    }
    let out = uniqueURL(baseName(url), ext)
    // The encoder only finishes the file when it's closed, so close it before handing the file back.
    try autoreleasepool {
        let output = try AVAudioFile(forWriting: out, settings: settings, commonFormat: pf.commonFormat, interleaved: pf.isInterleaved)
        guard let buf = AVAudioPCMBuffer(pcmFormat: pf, frameCapacity: 1 << 16) else { throw ToolError("Out of memory") }
        while input.framePosition < input.length {
            try input.read(into: buf)
            if buf.frameLength == 0 { break }
            try output.write(from: buf)
        }
        if #available(macOS 15.0, *) { output.close() }
    }
    return out
}

struct ConvertAudioTool: View {
    @State private var fmt = AudioFormat.aac
    var body: some View {
        FileTool(types: [.audio], action: "Convert", prompt: "Drop audio files", options: {
            OptionRow(label: "Convert to") {
                Segmented(options: [(AudioFormat.aac, "M4A"), (.alac, "Lossless"), (.wav, "WAV"), (.aiff, "AIFF")], selection: $fmt)
            }
            Text(["M4A (AAC 256 kbps) — small, plays everywhere.", "Apple Lossless — exact copy of the original, about half the size of WAV.",
                  "WAV — uncompressed, for editing apps.", "AIFF — uncompressed, Apple's classic format."][fmt.rawValue])
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }, each: { url in try await offMain { try convertAudio(url, to: fmt) } })
    }
}

// MARK: - Screenshot

// From Shortcuts: pick an area, then say whether it landed on the clipboard (Esc cancels quietly).
func quickScreenshot() async {
    let before = NSPasteboard.general.changeCount
    _ = await takeScreenshot(mode: 0, toClipboard: true, delay: 0)
    if NSPasteboard.general.changeCount != before { toast("Screenshot copied — ⌘V to paste", symbol: "camera.viewfinder") }
}

func takeScreenshot(mode: Int, toClipboard: Bool, delay: Int) async -> URL? {
    var args = [mode == 0 ? "-i" : mode == 1 ? "-iW" : "-m"]
    if delay > 0 { args += ["-T", String(delay)] }
    let file = uniqueURL("Screenshot \(stamp())", "png")
    args.append(toClipboard ? "-c" : file.path)
    await shell("/usr/sbin/screencapture", args)
    return toClipboard || !FileManager.default.fileExists(atPath: file.path) ? nil : file
}

struct ScreenshotTool: View {
    @State private var mode = 0
    @State private var clipboard = true
    @State private var delay = 0
    @State private var last: URL?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 24) {
                VStack(spacing: 18) {
                    HStack(spacing: 14) {
                        ForEach([(0, "rectangle.dashed", "Area"), (1, "macwindow", "Window"), (2, "display", "Screen")], id: \.0) { m, sym, label in
                            Button { mode = m } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: sym).font(.system(size: 30, weight: .light))
                                    Text(label).font(.system(size: 12, weight: .medium))
                                }
                                .frame(maxWidth: .infinity, minHeight: 110)
                                .background(mode == m ? Color.accentColor.opacity(0.25) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(mode == m ? Color.accentColor : .clear, lineWidth: 2))
                            }.buttonStyle(.plain)
                        }
                    }
                    if let last {
                        HStack {
                            if let img = NSImage(contentsOf: last) { Image(nsImage: img).resizable().scaledToFit().frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 8)) }
                            SecondaryButton(title: "Show in Finder", symbol: "folder") { reveal([last]) }
                        }
                    }
                    Text("Screenshots copied to the clipboard also land in your Stash history.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionLabel(text: "Options")
                        OptionRow(label: "Save to") { Segmented(options: [(true, "Clipboard"), (false, "Downloads")], selection: $clipboard) }
                        OptionRow(label: "Delay") { Segmented(options: [(0, "None"), (3, "3 s"), (5, "5 s"), (10, "10 s")], selection: $delay) }
                    }
                }
                PrimaryButton(title: "Take Screenshot", symbol: "camera") {
                    MainWindowController.shared.window?.orderOut(nil)
                    Task {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        last = await takeScreenshot(mode: mode, toClipboard: clipboard, delay: delay)
                        MainWindowController.shared.show()
                    }
                }
            }
            .frame(width: 270)
        }
    }
}

// MARK: - Image conversion helpers (ImageIO)

let imageInputTypes: [UTType] = [.image]

// Draws onto white so transparent areas don't turn black in JPEG.
func flattened(_ img: CGImage) -> CGImage? {
    guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(.white)
    ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    return ctx.makeImage()
}

// Re-encodes an image: optional downscale and pixel transform. Orientation is baked in; other metadata is kept.
func reencode(_ url: URL, as type: UTType, quality: Double = 0.9, maxPixel: Int? = nil, name: String,
              map: ((CGImage) -> CGImage?)? = nil) throws -> URL {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { throw ToolError("Can't read \(url.lastPathComponent)") }
    let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                 kCGImageSourceThumbnailMaxPixelSize: min(maxPixel ?? .max, max(w, h))]
    guard var img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { throw ToolError("Can't read \(url.lastPathComponent)") }
    if let map, let m = map(img) { img = m }
    if type == .jpeg || type == .bmp, img.alphaInfo != .none, img.alphaInfo != .noneSkipLast, img.alphaInfo != .noneSkipFirst, let f = flattened(img) { img = f }
    let out = uniqueURL(name, type.preferredFilenameExtension ?? "img")
    guard let dest = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else {
        throw ToolError("This Mac can't write \(type.preferredFilenameExtension?.uppercased() ?? "that format")")
    }
    var p = props
    p[kCGImagePropertyOrientation] = 1
    if var tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] { tiff[kCGImagePropertyTIFFOrientation] = 1; p[kCGImagePropertyTIFFDictionary] = tiff }
    p[kCGImagePropertyPixelWidth] = nil; p[kCGImagePropertyPixelHeight] = nil
    p[kCGImageDestinationLossyCompressionQuality] = quality
    CGImageDestinationAddImage(dest, img, p as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw ToolError("Couldn't write \(out.lastPathComponent)") }
    return out
}

func imageType(_ url: URL) -> UTType { UTType(filenameExtension: url.pathExtension) ?? .png }

let imageFormats: [(UTType, String)] = [(.png, "PNG"), (.jpeg, "JPEG"), (.heic, "HEIC"), (.tiff, "TIFF"), (.gif, "GIF"), (.bmp, "BMP")]

struct ConvertImagesTool: View {
    @State private var format = UTType.jpeg
    @State private var quality = 0.9
    var body: some View {
        FileTool(types: imageInputTypes, action: "Convert", prompt: "Drop images", options: {
            OptionRow(label: "Convert to") {
                VStack(spacing: 6) {
                    Segmented(options: Array(imageFormats.prefix(3)), selection: $format)
                    Segmented(options: Array(imageFormats.suffix(3)), selection: $format)
                }
            }
            if format == .jpeg || format == .heic { OptionRow(label: "Quality: \(Int(quality * 100))%") { Slider(value: $quality, in: 0.4...1) } }
        }, each: { url in try await offMain { try reencode(url, as: format, quality: quality, name: baseName(url)) } })
    }
}

struct CompressImagesTool: View {
    @State private var quality = 0.72
    @State private var maxSide = 0
    @State private var format = "same"
    var body: some View {
        FileTool(types: imageInputTypes, action: "Compress", prompt: "Drop images", savings: true, options: {
            OptionRow(label: "Quality: \(Int(quality * 100))%") { Slider(value: $quality, in: 0.4...0.95) }
            OptionRow(label: "Longest side") { Segmented(options: [(0, "Original"), (2560, "2560"), (1920, "1920"), (1280, "1280")], selection: $maxSide) }
            OptionRow(label: "Save as") { Segmented(options: [("same", "Same"), ("jpeg", "JPEG"), ("heic", "HEIC")], selection: $format) }
            Text("PNGs only get smaller by resizing or saving as JPEG/HEIC.").font(.system(size: 11)).foregroundStyle(.secondary)
        }, each: { url in try await offMain { [quality, maxSide, format] in try compressImage(url, quality: quality, maxSide: maxSide, format: format) } })
    }
}

func compressImage(_ url: URL, quality: Double = 0.72, maxSide: Int = 0, format: String = "same") throws -> URL {
    let src = imageType(url)
    let type: UTType = format == "jpeg" ? .jpeg : format == "heic" ? .heic : ([.jpeg, .heic, .png].contains(src) ? src : .jpeg)
    return try reencode(url, as: type, quality: quality, maxPixel: maxSide == 0 ? nil : maxSide, name: "\(baseName(url)) (compressed)")
}

// 0 = left, 1 = right, 2 = 180°, 3 = flip horizontal, 4 = flip vertical
func transformed(_ img: CGImage, _ op: Int) -> CGImage? {
    let w = CGFloat(img.width), h = CGFloat(img.height), swap = op < 2
    guard let ctx = CGContext(data: nil, width: swap ? img.height : img.width, height: swap ? img.width : img.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    switch op {
    case 0: ctx.translateBy(x: h, y: 0); ctx.rotate(by: .pi / 2)
    case 1: ctx.translateBy(x: 0, y: w); ctx.rotate(by: -.pi / 2)
    case 2: ctx.translateBy(x: w, y: h); ctx.rotate(by: .pi)
    case 3: ctx.translateBy(x: w, y: 0); ctx.scaleBy(x: -1, y: 1)
    default: ctx.translateBy(x: 0, y: h); ctx.scaleBy(x: 1, y: -1)
    }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()
}

struct RotateImagesTool: View {
    @State private var op = 1
    var body: some View {
        FileTool(types: imageInputTypes, action: "Apply", prompt: "Drop images", options: {
            OptionRow(label: "Turn") { Segmented(options: [(0, "↺ 90°"), (1, "↻ 90°"), (2, "180°")], selection: $op) }
            OptionRow(label: "Mirror") { Segmented(options: [(3, "⇋ Horizontal"), (4, "⇵ Vertical")], selection: $op) }
        }, each: { url in try await offMain { try reencode(url, as: imageType(url), quality: 0.95, name: "\(baseName(url)) (rotated)") { transformed($0, op) } } })
    }
}

// Lossless for JPEG/HEIC/PNG: copies the image data and writes only the orientation tag.
func stripMetadata(_ url: URL) throws -> URL {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(src) else { throw ToolError("Can't read \(url.lastPathComponent)") }
    let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
    let out = uniqueURL("\(baseName(url)) (clean)", url.pathExtension.isEmpty ? "jpg" : url.pathExtension)
    guard let dest = CGImageDestinationCreateWithURL(out as CFURL, type, 1, nil) else { throw ToolError("Can't write \(out.lastPathComponent)") }
    let meta = CGImageMetadataCreateMutable()
    if let o = props[kCGImagePropertyOrientation] as? NSNumber {
        CGImageMetadataSetValueMatchingImageProperty(meta, kCGImagePropertyTIFFDictionary, kCGImagePropertyOrientation, o)
    }
    let opts: [CFString: Any] = [kCGImageDestinationMetadata: meta, kCGImageDestinationMergeMetadata: false,
                                 kCGImageMetadataShouldExcludeXMP: true, kCGImageMetadataShouldExcludeGPS: true]
    var err: Unmanaged<CFError>?
    guard CGImageDestinationCopyImageSource(dest, src, opts as CFDictionary, &err) else { throw ToolError("Couldn't clean \(url.lastPathComponent)") }
    return out
}

// What's hiding in an image's metadata, in plain words.
func metadataSummary(_ url: URL) -> [String] {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return [] }
    var found: [String] = []
    if p[kCGImagePropertyGPSDictionary] != nil { found.append("location") }
    if let t = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any], t[kCGImagePropertyTIFFModel] != nil { found.append("camera") }
    if let e = p[kCGImagePropertyExifDictionary] as? [CFString: Any], e[kCGImagePropertyExifDateTimeOriginal] != nil { found.append("date taken") }
    return found
}

struct RemoveMetadataTool: View {
    var body: some View {
        FileTool(types: imageInputTypes, action: "Remove Metadata", prompt: "Drop photos", options: {
            Text("Removes location, camera model, dates and editing history. The picture itself isn't re-compressed, so quality stays the same.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }, each: { url in try await offMain { try stripMetadata(url) } })
    }
}

// MARK: - Color Picker

struct ColorPickerTool: View {
    @ObservedObject var store = Store.shared
    @State private var selected: String?

    var colors: [String] { Array(NSOrderedSet(array: store.clips.filter { $0.kind == .color }.map { $0.text.uppercased() }).array as! [String]).prefix(40).map { $0 } }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                CardBox {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel(text: "Recent colors")
                        if colors.isEmpty { Text("Colors you pick or copy show up here.").font(.system(size: 12)).foregroundStyle(.secondary) }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 8) {
                            ForEach(colors, id: \.self) { c in
                                Button { selected = c } label: {
                                    RoundedRectangle(cornerRadius: 10).fill(parseColor(c) ?? .gray).frame(height: 46)
                                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white, lineWidth: selected == c ? 2.5 : 0))
                                }.buttonStyle(.plain).help(c)
                            }
                        }
                    }
                }
                if let s = selected ?? colors.first, let v = rgb(s) {
                    CardBox {
                        HStack(alignment: .top, spacing: 16) {
                            RoundedRectangle(cornerRadius: 14).fill(parseColor(s) ?? .gray).frame(width: 120, height: 120)
                            VStack(alignment: .leading, spacing: 0) { ForEach(colorFormats(v), id: \.title) { ValueRow(label: $0.title.replacingOccurrences(of: "Convert to ", with: ""), value: $0.result) } }
                        }
                    }
                }
            }
            VStack(spacing: 12) {
                PrimaryButton(title: "Pick a Color", symbol: "eyedropper") { (NSApp.delegate as? AppDelegate)?.pickColor() }
                Text("Click anywhere on screen to grab a color. It's copied as hex and saved to your clipboard history.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 270)
        }
    }
}
