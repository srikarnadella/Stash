// Finder Quick Actions: right-click a file → Quick Actions → Convert to PDF, Compress PDF, Make GIF…
// They're macOS Services, listed in build.sh's Info.plist (NSServices): each entry calls quickAction(_:userData:error:)
// with its NSUserData, one of the keys below. Results are saved next to the original (Downloads if that folder is read-only).
import AppKit
import AVFoundation

var quickActionDir: URL? // set only while a Quick Action runs; outputDir follows it

let finderActions: [String: TrayJob] = [
    "pdf": TrayJob(title: { _ in "Convert to PDF" }, done: "Converted", accepts: { _ in true }, run: { f in
        switch f[0].pathExtension.lowercased() {
        case "pptx", "ppt", "key":
            guard hasKeynote else { throw ToolError("PowerPoint to PDF needs Keynote (free on the Mac App Store)") }
            return try await slidesToPDF(f[0])
        case "md", "markdown": return try await markdownFileToPDF(f[0])
        default: return try await wordToPDF(f[0])
        }
    }),
    "word": TrayJob(title: { _ in "Convert to Word" }, done: "Converted", accepts: { _ in true }, run: { f in try await offMain { try pdfToWord(f[0]) } }),
    "markdown": TrayJob(title: { _ in "Convert to Markdown" }, done: "Converted", accepts: { _ in true }, run: { f in try await convertToMarkdown(f[0]) }),
    "compress-pdf": TrayJob(title: { _ in "Compress PDF" }, done: "Compressed", accepts: { _ in true }, run: { f in try await offMain { try compressPDF(f[0]) } }),
    "merge": TrayJob(title: { _ in "Merge into PDF" }, done: "Merged", combine: true, accepts: { _ in true }, run: { f in try await offMain { try mergeToPDF(f) } }),
    "pdf-images": TrayJob(title: { _ in "PDF to Images" }, done: "Exported", accepts: { _ in true }, run: { f in try await offMain { try pdfToImages(f[0]) } }),
    "png": TrayJob(title: { _ in "Convert to PNG" }, done: "Converted", accepts: { _ in true }, run: { f in try await offMain { try reencode(f[0], as: .png, name: baseName(f[0])) } }),
    "jpeg": TrayJob(title: { _ in "Convert to JPEG" }, done: "Converted", accepts: { _ in true }, run: { f in try await offMain { try reencode(f[0], as: .jpeg, name: baseName(f[0])) } }),
    "compress-image": TrayJob(title: { _ in "Compress Image" }, done: "Compressed", accepts: { _ in true }, run: { f in try await offMain { try compressImage(f[0]) } }),
    "metadata": TrayJob(title: { _ in "Remove Metadata" }, done: "Metadata removed", accepts: { _ in true }, run: { f in try await offMain { try stripMetadata(f[0]) } }),
    "compress-video": TrayJob(title: { _ in "Compress Video" }, done: "Compressed", accepts: { _ in true }, run: { f in
        try await exportAsset(f[0], preset: AVAssetExportPresetHEVC1920x1080, name: "\(baseName(f[0])) (compressed)", type: .mp4, ext: "mp4")
    }),
    "audio": TrayJob(title: { _ in "Extract Audio" }, done: "Extracted", accepts: { _ in true }, run: { f in
        try await exportAsset(f[0], preset: AVAssetExportPresetAppleM4A, name: baseName(f[0]), type: .m4a, ext: "m4a")
    }),
    "gif": TrayJob(title: { _ in "Make GIF" }, done: "Made GIF", accepts: { _ in true }, run: { f in try await videoToGIF(f[0], fps: 12, width: 480, maxSeconds: 10) }),
]

final class QuickActions: NSObject {
    private var last: Task<Void, Never>?

    // ponytail: quickActionDir is one global, so a main-window tool finishing during a Quick Action also saves next to the Finder file. Pass a folder through the tools if that ever bites.
    @objc func quickAction(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>?) {
        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard let job = finderActions[userData ?? ""], !files.isEmpty else { return }
        let previous = last
        last = Task { @MainActor in
            await previous?.value // one at a time, so quickActionDir stays put
            toast("\(job.title(files.count))…", symbol: "hourglass")
            func into(_ f: URL) {
                let dir = f.deletingLastPathComponent()
                quickActionDir = FileManager.default.isWritableFile(atPath: dir.path) ? dir : nil
            }
            defer { quickActionDir = nil }
            var outs: [URL] = [], failure: Error?
            for group in job.combine ? [files] : files.map({ [$0] }) {
                into(group[0])
                do { outs.append(try await job.run(group)) } catch { failure = error }
            }
            let new = outs.filter { !files.contains($0) } // Compress PDF hands back the original when it can't shrink it
            guard !new.isEmpty else {
                return toast(failure?.localizedDescription ?? "Already as small as it gets", symbol: failure == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            }
            let failed = job.combine ? 0 : files.count - outs.count
            toast(job.done + (new.count == 1 ? " · \(new[0].lastPathComponent)" : " · \(new.count) files") + (failed > 0 ? " · \(failed) failed" : ""),
                  symbol: failed > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            if new.contains(where: { $0.deletingLastPathComponent().standardizedFileURL != files[0].deletingLastPathComponent().standardizedFileURL }) { reveal(new) }
        }
    }
}
