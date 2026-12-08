// `Stash --toolcheck`: runs the real file pipelines on generated samples in a temp folder and checks the results.
// Not part of every build (it takes a few seconds); run it after changing a tool.
import AppKit
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

private func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ✓ \(what)" : "  ✗ \(what)")
    if !ok { exit(1) }
}

private func wait<T>(_ work: @escaping () async throws -> T) throws -> T {
    var result: Result<T, Error>!
    let sem = DispatchSemaphore(value: 0)
    Task.detached { do { result = .success(try await work()) } catch { result = .failure(error) }; sem.signal() }
    sem.wait()
    return try result.get()
}

private func pixels(_ u: URL) -> (Int, Int) {
    guard let rep = NSBitmapImageRep(data: (try? Data(contentsOf: u)) ?? Data()) else { return (0, 0) }
    return (rep.pixelsWide, rep.pixelsHigh)
}

private func makeVideo(_ url: URL) throws {
    let w = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
    w.add(input)
    w.startWriting()
    w.startSession(atSourceTime: .zero)
    for i in 0..<45 {
        while !input.isReadyForMoreMediaData { usleep(1000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        memset(CVPixelBufferGetBaseAddress(pb!), Int32(i * 5), CVPixelBufferGetDataSize(pb!))
        CVPixelBufferUnlockBaseAddress(pb!, [])
        adaptor.append(pb!, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
    }
    input.markAsFinished()
    let sem = DispatchSemaphore(value: 0)
    w.finishWriting { sem.signal() }
    sem.wait()
}

func runToolCheck() {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("stash-toolcheck-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    setenv("STASH_OUT", tmp.path, 1)
    defer { try? FileManager.default.removeItem(at: tmp) }
    do {
        print("Images")
        let src = tmp.appendingPathComponent("in.png")
        let img = NSImage(size: NSSize(width: 400, height: 200), flipped: false) { r in
            NSColor.systemTeal.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 20, dy: 20)).fill(); return true // transparent corners
        }
        try NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: src)
        let jpg = try reencode(src, as: .jpeg, name: "a")
        check(pixels(jpg) == (400, 200) || pixels(jpg) == (800, 400), "PNG → JPEG")
        check(FileManager.default.fileExists(atPath: try reencode(src, as: .heic, name: "b").path), "PNG → HEIC")
        let small = try reencode(src, as: .jpeg, quality: 0.5, maxPixel: 100, name: "c")
        check(max(pixels(small).0, pixels(small).1) == 100, "compress to 100 px")
        let (w0, h0) = pixels(src), (w1, h1) = pixels(try reencode(src, as: .png, name: "r") { transformed($0, 1) })
        check(w1 == h0 && h1 == w0, "rotate 90°")
        check(FileManager.default.fileExists(atPath: try stripMetadata(jpg).path), "remove metadata")

        print("Docs")
        let pdf = tmp.appendingPathComponent("doc.pdf")
        try MainActor.assumeIsolated { try renderPDF(NSAttributedString(string: String(repeating: "Hello from Stash. ", count: 600)), to: pdf) }
        check((PDFDocument(url: pdf)?.pageCount ?? 0) >= 2, "text → PDF (\(PDFDocument(url: pdf)?.pageCount ?? 0) pages)")
        let docx = try pdfToWord(pdf)
        check((try NSAttributedString(url: docx, options: [:], documentAttributes: nil)).string.contains("Hello from Stash"), "PDF → Word")
        let html = markdownToHTML("# Title\n\nSome **bold** text.\n\n- a\n- b")
        let mdPDF = tmp.appendingPathComponent("md.pdf")
        try MainActor.assumeIsolated {
            let t = try NSAttributedString(data: Data(html.utf8), options: [.documentType: NSAttributedString.DocumentType.html,
                                                                             .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
            try renderPDF(t, to: mdPDF)
        }
        check(PDFDocument(url: mdPDF)?.string?.contains("Title") == true, "Markdown → PDF")
        let md = { (u: URL) in try String(contentsOf: try wait { try await convertToMarkdown(u) }, encoding: .utf8) }
        let back = try md(mdPDF)
        check(back.contains("# Title") && back.contains("- a\n- b") && back.contains("Some bold text."), "PDF → Markdown (round trip: \(back.debugDescription.prefix(80)))")
        let doc = tmp.appendingPathComponent("note.doc")
        try MainActor.assumeIsolated {
            let t = NSMutableAttributedString(string: "Plain and ", attributes: [.font: NSFont.systemFont(ofSize: 12)])
            t.append(NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)]))
            try t.data(from: NSRange(location: 0, length: t.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.docFormat]).write(to: doc)
        }
        let docMD = try md(doc)
        check(docMD.contains("Plain and **bold**"), "Word (.doc) → Markdown (\(docMD.debugDescription.prefix(60)))")
        let sheet = tmp.appendingPathComponent("data.csv")
        try "name,qty\n".write(to: sheet, atomically: true, encoding: .utf8)
        let refused = (try? md(sheet)) == nil
        check(refused, "other file types are refused")
        let compressed = try save(try loadPDF(pdf), as: "small", options: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true])
        check(PDFDocument(url: compressed) != nil, "compress PDF")

        print("Audio")
        let wav = tmp.appendingPathComponent("tone.wav")
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        try autoreleasepool {
            let f = try AVAudioFile(forWriting: wav, settings: fmt.settings)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100)!
            buf.frameLength = 44100
            for i in 0..<44100 { buf.floatChannelData![0][i] = sin(Float(i) * 2 * .pi * 440 / 44100) * 0.3 }
            try f.write(from: buf)
            f.close()
        }
        for (target, name) in [(AudioFormat.aac, "AAC"), (.alac, "Apple Lossless"), (.wav, "WAV"), (.aiff, "AIFF")] {
            let out = try convertAudio(wav, to: target)
            let d = try AVAudioFile(forReading: out)
            check(abs(Double(d.length) / d.fileFormat.sampleRate - 1) < 0.1, "WAV → \(name)")
        }

        print("Video")
        let mov = tmp.appendingPathComponent("clip.mov")
        try makeVideo(mov)
        let gif = try wait { try await videoToGIF(mov, fps: 10, width: 160, maxSeconds: 5) }
        let frames = CGImageSourceGetCount(CGImageSourceCreateWithURL(gif as CFURL, nil)!)
        check(frames >= 14, "video → GIF (\(frames) frames)")
        let mp4 = try wait { try await exportAsset(mov, preset: AVAssetExportPreset960x540, name: "clip (compressed)", type: .mp4, ext: "mp4") }
        check(fileSize(mp4) > 0, "compress video")

        print("Screen + Camera")
        let red = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))   // "screen"
        let blue = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))    // "camera"
        let ctx = CIContext()
        func pixel(_ img: CIImage, _ x: Int, _ y: Int, _ h: Int) -> (Int, Int, Int) { // x/y from the top-left
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: h - 1 - y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (Int(px[0]), Int(px[1]), Int(px[2]))
        }
        var lay = CamLayout(); lay.center = CGPoint(x: 0.85, y: 0.8); lay.circle = false
        let size = CGSize(width: 1920, height: 1200)
        var frame = compositeFrame(screen: red, camera: blue, layout: lay, canvas: size)
        let cr = lay.cameraRect(in: size)
        check(pixel(frame, Int(cr.midX), Int(cr.midY), 1200).2 > 200 && pixel(frame, 100, 100, 1200).0 > 200, "corner: camera where placed, screen elsewhere")
        lay.style = .side; lay.split = 0.3; lay.cameraLeft = false
        frame = compositeFrame(screen: red, camera: blue, layout: lay, canvas: size)
        check(pixel(frame, 1800, 600, 1200).2 > 200 && pixel(frame, 600, 600, 1200).0 > 200, "side by side: camera right, screen left")

        print("Files")
        let zip = tmp.appendingPathComponent("a.zip")
        let z = try wait { await shell("/usr/bin/ditto", ["-c", "-k", "--keepParent", pdf.path, zip.path]) }
        check(z.code == 0 && fileSize(zip) > 0, "zip")
        print("Tray batch jobs")
        for job in trayJobs {
            let files = [jpg, pdf, docx, mov].filter(job.accepts)
            guard files.count >= job.minimum else { continue }
            // Like the tray: a file that fails (the sample PDF has no text for Markdown) is skipped, the rest still run.
            let outs = (job.combine ? [files] : files.map { [$0] }).compactMap { f in try? wait { try await job.run(f) } }
            check(!outs.isEmpty && outs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) && fileSize($0) > 0 }, job.title(files.count))
        }
        let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        check(outputDir.standardizedFileURL.path == tmp.standardizedFileURL.path && outputDir.path != dl.path, "check wrote only to its temp folder")
        print("toolcheck ok")
        exit(0)
    } catch {
        print("  ✗ \(error.localizedDescription)")
        exit(1)
    }
}
