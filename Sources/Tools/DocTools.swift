// PDF and document tools, built on PDFKit and AppKit's own .docx/.rtf/HTML support. PowerPoint goes through Keynote.
import AppKit
import SwiftUI
import PDFKit
import UniformTypeIdentifiers

let docTools: [Tool] = [
    Tool(id: "pdf-word", name: "PDF to Word", category: .docs, symbol: "doc.text", summary: "Turn a PDF into an editable Word document",
         keywords: "docx convert edit", view: { AnyView(PDFToWordTool()) }),
    Tool(id: "pdf-markdown", name: "Convert to Markdown", category: .docs, symbol: "text.page", summary: "PDF, Word or PowerPoint → .md",
         keywords: "md markdown convert text notes obsidian llm pdf docx doc pptx slides ocr markitdown", view: { AnyView(ToMarkdownTool()) }),
    Tool(id: "word-pdf", name: "Word to PDF", category: .docs, symbol: "doc.richtext", summary: "Word, RTF, ODT or HTML → PDF",
         keywords: "docx doc rtf convert print", view: { AnyView(WordToPDFTool()) }),
    Tool(id: "merge-pdfs", name: "Merge PDFs", category: .docs, symbol: "doc.on.doc", summary: "Combine PDFs and images into one document",
         keywords: "combine join append", view: { AnyView(MergePDFTool()) }),
    Tool(id: "organize-pdf", name: "Organize PDF", category: .docs, symbol: "square.grid.3x3", summary: "Reorder, rotate and remove pages",
         keywords: "reorder rotate pages arrange", view: { AnyView(PageGridTool(mode: .organize)) }),
    Tool(id: "extract-pages", name: "Extract Pages", category: .docs, symbol: "doc.badge.arrow.up", summary: "Save chosen pages as a new PDF",
         keywords: "pages select save", view: { AnyView(PageGridTool(mode: .extract)) }),
    Tool(id: "delete-pages", name: "Delete Pages", category: .docs, symbol: "doc.badge.ellipsis", summary: "Remove pages from a PDF",
         keywords: "remove pages", view: { AnyView(PageGridTool(mode: .delete)) }),
    Tool(id: "split-pdf", name: "Split PDF", category: .docs, symbol: "scissors", summary: "Break a PDF into pages or page ranges",
         keywords: "separate split pages", view: { AnyView(SplitPDFTool()) }),
    Tool(id: "pdf-images", name: "PDF to Images", category: .docs, symbol: "photo.on.rectangle", summary: "Save every page as PNG or JPEG",
         keywords: "png jpg export pages", view: { AnyView(PDFToImagesTool()) }),
    Tool(id: "markdown-pdf", name: "Markdown to PDF", category: .docs, symbol: "text.document", summary: "Nicely typeset PDFs from .md files",
         keywords: "md readme notes", view: { AnyView(MarkdownToPDFTool()) }),
    Tool(id: "pptx-pdf", name: "PowerPoint to PDF", category: .docs, symbol: "rectangle.on.rectangle.angled", summary: "PPTX and Keynote slides → PDF",
         keywords: "pptx ppt keynote slides presentation", view: { AnyView(PPTXToPDFTool()) }),
    Tool(id: "sign-pdf", name: "Sign PDF", category: .docs, symbol: "signature", summary: "Draw or type your signature and place it",
         keywords: "signature sign contract", view: { AnyView(SignPDFTool()) }),
    Tool(id: "compress-pdf", name: "Compress PDF", category: .docs, symbol: "arrow.down.doc", summary: "Shrink PDFs for email and upload",
         keywords: "smaller reduce size", view: { AnyView(CompressPDFTool()) }),
]

// MARK: - Helpers

func loadPDF(_ url: URL) throws -> PDFDocument {
    guard let d = PDFDocument(url: url) else { throw ToolError("Can't open \(url.lastPathComponent) as a PDF") }
    if d.isLocked { throw ToolError("\(url.lastPathComponent) is password-protected") }
    return d
}

func save(_ doc: PDFDocument, as name: String, in dir: URL = outputDir, options: [PDFDocumentWriteOption: Any] = [:]) throws -> URL {
    let out = uniqueURL(name, "pdf", in: dir)
    guard doc.write(to: out, withOptions: options) else { throw ToolError("Couldn't save \(out.lastPathComponent)") }
    return out
}

func newFolder(_ name: String) throws -> URL {
    let dir = uniqueURL(name, "")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

// "1-3, 6, 9-" → zero-based page indices, in order, no repeats.
func parseRanges(_ s: String, pageCount: Int) -> [Int] {
    var out: [Int] = []
    for part in s.split(whereSeparator: { $0 == "," || $0 == " " }) {
        let bits = part.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard let lo = bits[0] ?? (part.hasPrefix("-") ? 1 : nil) else { continue } // "x" isn't a page; "-3" means 1-3
        let hi = bits.count > 1 ? (bits[1] ?? pageCount) : lo
        guard lo >= 1, lo <= hi else { continue }
        for p in lo...min(hi, pageCount) where !out.contains(p - 1) { out.append(p - 1) }
    }
    return out
}

// Lays out rich text on Letter pages and saves it as a PDF (AppKit's print system, no dialogs).
@MainActor
func renderPDF(_ text: NSAttributedString, to url: URL) throws {
    let info = NSPrintInfo()
    info.paperSize = NSSize(width: 612, height: 792)
    for m in [\NSPrintInfo.topMargin, \.bottomMargin, \.leftMargin, \.rightMargin] { info[keyPath: m] = 54 }
    info.horizontalPagination = .fit
    info.verticalPagination = .automatic
    info.isVerticallyCentered = false
    info.jobDisposition = .save
    info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 612 - 108, height: 10))
    tv.appearance = NSAppearance(named: .aqua) // black text even when the Mac is in dark mode
    tv.textStorage?.setAttributedString(text)
    tv.sizeToFit()
    let op = NSPrintOperation(view: tv, printInfo: info)
    op.showsPrintPanel = false
    op.showsProgressPanel = false
    guard op.run(), FileManager.default.fileExists(atPath: url.path) else { throw ToolError("Couldn't create the PDF") }
}

// MARK: - PDF ↔ Word

func pdfToWord(_ url: URL) throws -> URL {
    let doc = try loadPDF(url)
    let all = NSMutableAttributedString()
    for i in 0..<doc.pageCount {
        if let a = doc.page(at: i)?.attributedString { all.append(a); all.append(NSAttributedString(string: "\n\n")) }
    }
    guard all.string.trimmingCharacters(in: .whitespacesAndNewlines).count > 0 else {
        throw ToolError("\(url.lastPathComponent) has no selectable text — it's probably a scan.")
    }
    let data = try all.data(from: NSRange(location: 0, length: all.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    let out = uniqueURL(baseName(url), "docx")
    try data.write(to: out)
    return out
}

struct PDFToWordTool: View {
    var body: some View {
        FileTool(types: [.pdf], action: "Convert to Word", prompt: "Drop PDFs", options: {
            Text("Keeps text, fonts, sizes and colors. Pictures and complex layouts aren't carried over. Scanned PDFs need text first.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }, each: { url in try await offMain { try pdfToWord(url) } })
    }
}

let wordTypes: [UTType] = ["docx", "doc", "rtf", "rtfd", "odt", "html", "txt"].compactMap { UTType(filenameExtension: $0) }

struct WordToPDFTool: View {
    var body: some View {
        FileTool(types: wordTypes, action: "Convert to PDF", prompt: "Drop Word documents", options: {
            Text("Works with .docx, .doc, .rtf, .odt and HTML. Pages come out Letter size.").font(.system(size: 12)).foregroundStyle(.secondary)
        }, each: { url in
            try await MainActor.run {
                let text = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
                let out = uniqueURL(baseName(url), "pdf")
                try renderPDF(text, to: out)
                return out
            }
        })
    }
}

// MARK: - Merge

struct MergePDFTool: View {
    var body: some View {
        FileTool(types: [.pdf, .image], action: "Merge", prompt: "Drop PDFs and images in order",
                 ready: { $0.count >= 2 }, options: {
            Text("Files are joined top to bottom. Use the ↑ arrows to change the order. Images become full pages.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }, batch: { files in
            try await offMain {
                let out = PDFDocument()
                for f in files {
                    if UTType(filenameExtension: f.pathExtension)?.conforms(to: .pdf) == true {
                        let d = try loadPDF(f)
                        for i in 0..<d.pageCount { if let p = d.page(at: i)?.copy() as? PDFPage { out.insert(p, at: out.pageCount) } }
                    } else if let img = NSImage(contentsOf: f), let p = PDFPage(image: img) {
                        out.insert(p, at: out.pageCount)
                    }
                }
                return [try save(out, as: "Merged PDF")]
            }
        })
    }
}

// MARK: - Page grid (organize / extract / delete)

enum PageMode { case organize, extract, delete }

struct PageReorder: DropDelegate {
    let target: Int
    @Binding var order: [Int]
    @Binding var dragging: Int?
    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target, let from = order.firstIndex(of: d), let to = order.firstIndex(of: target) else { return }
        withAnimation(.easeOut(duration: 0.15)) { order.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

struct PageGridTool: View {
    let mode: PageMode
    @State private var files: [URL] = []
    @State private var doc: PDFDocument?
    @State private var thumbs: [NSImage] = []
    @State private var order: [Int] = []          // page indices in display order
    @State private var rotation: [Int: Int] = [:] // extra rotation per page
    @State private var selected: Set<Int> = []
    @State private var dragging: Int?
    @State private var ranges = ""
    @State private var saved: URL?
    @State private var error: String?

    var body: some View {
        Group {
            if doc == nil {
                FileDrop(files: $files, types: [.pdf], multiple: false, prompt: "Drop a PDF")
            } else {
                HStack(alignment: .top, spacing: 16) {
                    CardBox(padding: 12) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 12)], spacing: 14) {
                            ForEach(order, id: \.self) { i in pageCell(i) }
                        }
                    }
                    sidebar.frame(width: 270)
                }
            }
        }
        .onChange(of: files) { load() }
    }

    func pageCell(_ i: Int) -> some View {
        let isSel = selected.contains(i)
        let dimmed = mode == .delete && isSel
        return VStack(spacing: 6) {
            Image(nsImage: thumbs[i]).resizable().scaledToFit().frame(height: 150)
                .rotationEffect(.degrees(Double(rotation[i] ?? 0)))
                .opacity(dimmed ? 0.3 : 1)
                .overlay(alignment: .topTrailing) {
                    if isSel {
                        Image(systemName: mode == .delete ? "minus.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 18)).foregroundStyle(mode == .delete ? .red : .accentColor).background(Circle().fill(.white)).padding(4)
                    }
                }
            Text("\(i + 1)").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .padding(6)
        .background(isSel ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture { if isSel { selected.remove(i) } else { selected.insert(i) } }
        .onDrag { dragging = i; return NSItemProvider(object: "\(i)" as NSString) }
        .onDrop(of: [.text], delegate: PageReorder(target: i, order: $order, dragging: $dragging))
    }

    @ViewBuilder var sidebar: some View {
        VStack(spacing: 12) {
            StatCard(label: files.first?.lastPathComponent ?? "", value: "\(order.count)", unit: "pages",
                     caption: mode == .organize ? "Drag pages to reorder. Click to select." : "\(selected.count) selected")
            CardBox {
                VStack(alignment: .leading, spacing: 10) {
                    switch mode {
                    case .organize:
                        HStack {
                            SecondaryButton(title: "Rotate ↺") { rotate(-90) }
                            SecondaryButton(title: "Rotate ↻") { rotate(90) }
                        }
                        SecondaryButton(title: "Remove Selected", symbol: "trash") { order.removeAll { selected.contains($0) }; selected = [] }
                    case .extract, .delete:
                        OptionRow(label: "Or type pages, e.g. 1-3, 6") {
                            TextField("1-3, 6", text: $ranges).textFieldStyle(.roundedBorder)
                                .onSubmit { selected = Set(parseRanges(ranges, pageCount: order.count)) }
                        }
                    }
                    HStack {
                        SecondaryButton(title: "Select All") { selected = Set(order) }
                        SecondaryButton(title: "None") { selected = [] }
                    }
                }
            }
            PrimaryButton(title: mode == .organize ? "Save PDF" : mode == .extract ? "Save \(selected.count) Pages" : "Delete \(selected.count) Pages",
                          disabled: mode != .organize && selected.isEmpty) { saveDoc() }
            if let saved { SecondaryButton(title: "Show \(saved.lastPathComponent)", symbol: "folder") { reveal([saved]) } }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
            SecondaryButton(title: "Choose Another PDF") { files = []; doc = nil }
        }
    }

    func rotate(_ deg: Int) { for i in selected { rotation[i] = ((rotation[i] ?? 0) + deg + 360) % 360 } }

    func load() {
        guard let f = files.first, let d = try? loadPDF(f) else { doc = nil; return }
        doc = d
        thumbs = (0..<d.pageCount).map { d.page(at: $0)?.thumbnail(of: NSSize(width: 240, height: 320), for: .mediaBox) ?? NSImage() }
        order = Array(0..<d.pageCount)
        rotation = [:]; selected = []; saved = nil; error = nil
    }

    func saveDoc() {
        guard let doc, let src = files.first else { return }
        let keep: [Int]
        switch mode {
        case .organize: keep = order
        case .extract: keep = order.filter { selected.contains($0) }
        case .delete: keep = order.filter { !selected.contains($0) }
        }
        let out = PDFDocument()
        for i in keep {
            guard let p = doc.page(at: i)?.copy() as? PDFPage else { continue }
            p.rotation = (p.rotation + (rotation[i] ?? 0) + 360) % 360
            out.insert(p, at: out.pageCount)
        }
        let suffix = mode == .organize ? "organized" : mode == .extract ? "pages" : "edited"
        do { saved = try save(out, as: "\(baseName(src)) (\(suffix))"); error = nil } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Split

struct SplitPDFTool: View {
    @State private var mode = 0
    @State private var every = 2.0
    @State private var ranges = "1-3, 4-"
    var body: some View {
        FileTool(types: [.pdf], action: "Split", prompt: "Drop PDFs", options: {
            Segmented(options: [(0, "Every page"), (1, "Every N"), (2, "Ranges")], selection: $mode)
            if mode == 1 { OptionRow(label: "Pages per file: \(Int(every))") { Slider(value: $every, in: 2...20, step: 1) } }
            if mode == 2 {
                OptionRow(label: "One file per range") { TextField("1-3, 4-", text: $ranges).textFieldStyle(.roundedBorder) }
                Text("“4-” means page 4 to the end.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }, each: { url in
            try await offMain {
                let doc = try loadPDF(url)
                let n = doc.pageCount
                var groups: [[Int]]
                switch mode {
                case 0: groups = (0..<n).map { [$0] }
                case 1: groups = stride(from: 0, to: n, by: Int(every)).map { Array($0..<min($0 + Int(every), n)) }
                default: groups = ranges.split(separator: ",").map { parseRanges(String($0), pageCount: n) }.filter { !$0.isEmpty }
                }
                let dir = try newFolder("\(baseName(url)) split")
                for (k, g) in groups.enumerated() {
                    let part = PDFDocument()
                    for i in g { if let p = doc.page(at: i)?.copy() as? PDFPage { part.insert(p, at: part.pageCount) } }
                    let label = g.count == 1 ? "page \(g[0] + 1)" : "pages \(g[0] + 1)-\(g.last! + 1)"
                    _ = try save(part, as: "\(baseName(url)) \(String(format: "%02d", k + 1)) (\(label))", in: dir)
                }
                return dir
            }
        })
    }
}

// MARK: - PDF → images

struct PDFToImagesTool: View {
    @State private var jpeg = false
    @State private var dpi = 150.0
    var body: some View {
        FileTool(types: [.pdf], action: "Export Pages", prompt: "Drop PDFs", options: {
            OptionRow(label: "Format") { Segmented(options: [(false, "PNG"), (true, "JPEG")], selection: $jpeg) }
            OptionRow(label: "Resolution") { Segmented(options: [(72.0, "72 dpi"), (150.0, "150 dpi"), (300.0, "300 dpi")], selection: $dpi) }
        }, each: { url in
            try await offMain {
                let doc = try loadPDF(url)
                let dir = try newFolder("\(baseName(url)) pages")
                for i in 0..<doc.pageCount {
                    guard let page = doc.page(at: i) else { continue }
                    let b = page.bounds(for: .mediaBox), s = dpi / 72
                    let img = page.thumbnail(of: NSSize(width: b.width * s, height: b.height * s), for: .mediaBox)
                    guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                          let data = rep.representation(using: jpeg ? .jpeg : .png, properties: jpeg ? [.compressionFactor: 0.85] : [:]) else { continue }
                    try data.write(to: dir.appendingPathComponent(String(format: "Page %03d.%@", i + 1, jpeg ? "jpg" : "png")))
                }
                return dir
            }
        })
    }
}

// MARK: - Markdown → PDF

// A small Markdown renderer: headings, lists, quotes, code blocks, rules, bold/italic/code/links/images.
func markdownToHTML(_ md: String) -> String {
    func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
    func inline(_ s: String) -> String {
        var t = esc(s)
        let rules: [(String, String)] = [
            (#"!\[([^\]]*)\]\(([^)]+)\)"#, "<img alt=\"$1\" src=\"$2\">"),
            (#"\[([^\]]+)\]\(([^)]+)\)"#, "<a href=\"$2\">$1</a>"),
            (#"`([^`]+)`"#, "<code>$1</code>"),
            (#"\*\*([^*]+)\*\*"#, "<strong>$1</strong>"),
            (#"__([^_]+)__"#, "<strong>$1</strong>"),
            (#"(?<![*\w])\*([^*]+)\*(?![*\w])"#, "<em>$1</em>"),
            (#"(?<![_\w])_([^_]+)_(?![_\w])"#, "<em>$1</em>"),
            (#"~~([^~]+)~~"#, "<del>$1</del>"),
        ]
        for (p, r) in rules { t = t.replacingOccurrences(of: p, with: r, options: .regularExpression) }
        return t
    }
    var out: [String] = [], para: [String] = [], list: String?, inCode = false
    func flush() {
        if !para.isEmpty { out.append("<p>" + inline(para.joined(separator: " ")) + "</p>"); para = [] }
    }
    func closeList() { if let l = list { out.append("</\(l)>"); list = nil } }
    for line in md.components(separatedBy: .newlines) {
        if line.hasPrefix("```") { flush(); closeList(); out.append(inCode ? "</code></pre>" : "<pre><code>"); inCode.toggle(); continue }
        if inCode { out.append(esc(line)); continue }
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { flush(); closeList(); continue }
        if let m = t.range(of: #"^#{1,6} "#, options: .regularExpression) {
            flush(); closeList()
            let level = t[m].count - 1
            out.append("<h\(level)>\(inline(String(t[m.upperBound...])))</h\(level)>")
        } else if t.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil {
            flush(); closeList(); out.append("<hr>")
        } else if t.hasPrefix(">") {
            flush(); closeList(); out.append("<blockquote>\(inline(String(t.dropFirst()).trimmingCharacters(in: .whitespaces)))</blockquote>")
        } else if let m = t.range(of: #"^([-*+]|\d+\.) "#, options: .regularExpression) {
            flush()
            let kind = t[m].first!.isNumber ? "ol" : "ul"
            if list != kind { closeList(); out.append("<\(kind)>"); list = kind }
            out.append("<li>\(inline(String(t[m.upperBound...])))</li>")
        } else {
            closeList(); para.append(t)
        }
    }
    flush(); closeList()
    if inCode { out.append("</code></pre>") }
    let css = """
    body { font-family: -apple-system, Helvetica Neue, sans-serif; font-size: 11pt; line-height: 1.5; color: #1d1d1f; }
    h1 { font-size: 22pt; margin: 0 0 8pt; } h2 { font-size: 16pt; margin: 14pt 0 6pt; } h3 { font-size: 13pt; margin: 12pt 0 4pt; }
    code { font-family: Menlo, monospace; font-size: 9.5pt; background: #f2f2f4; }
    pre { background: #f2f2f4; padding: 8pt; font-family: Menlo, monospace; font-size: 9.5pt; }
    blockquote { color: #555; border-left: 3px solid #ccc; padding-left: 8pt; margin-left: 0; }
    a { color: #0a64d6; } img { max-width: 100%; } hr { border: none; border-top: 1px solid #ddd; }
    """
    return "<html><head><meta charset=\"utf-8\"><style>\(css)</style></head><body>\(out.joined(separator: "\n"))</body></html>"
}

struct MarkdownToPDFTool: View {
    var body: some View {
        FileTool(types: [.plainText], action: "Make PDF", prompt: "Drop Markdown files (.md)", options: {
            Text("Headings, lists, quotes, code blocks, links and images. Relative image paths are resolved next to the file.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }, each: { url in
            let md = try String(contentsOf: url, encoding: .utf8)
            let html = markdownToHTML(md)
            return try await MainActor.run {
                let opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [
                    .documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue,
                    NSAttributedString.DocumentReadingOptionKey(rawValue: "BaseURL"): url.deletingLastPathComponent(),
                ]
                let text = try NSAttributedString(data: Data(html.utf8), options: opts, documentAttributes: nil)
                let out = uniqueURL(baseName(url), "pdf")
                try renderPDF(text, to: out)
                return out
            }
        })
    }
}

// MARK: - PowerPoint → PDF (via Keynote)

let slideTypes: [UTType] = ["pptx", "ppt", "key"].compactMap { UTType(filenameExtension: $0) }
let hasKeynote = FileManager.default.fileExists(atPath: "/Applications/Keynote.app")

func applescriptPath(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

struct PPTXToPDFTool: View {
    var body: some View {
        FileTool(types: slideTypes, action: "Convert to PDF", prompt: "Drop presentations", ready: { !$0.isEmpty && hasKeynote }, options: {
            if hasKeynote {
                Text("Uses Keynote to open the slides and export them. The first time, macOS asks to let Stash control Keynote.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Label("Needs Keynote (free on the Mac App Store).", systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange)
            }
        }, each: { url in
            let out = uniqueURL(baseName(url), "pdf")
            let script = """
            tell application "Keynote"
                set d to open (POSIX file "\(applescriptPath(url.path))")
                export d to (POSIX file "\(applescriptPath(out.path))") as PDF
                close d saving no
            end tell
            """
            let r = await appleScript(script)
            guard FileManager.default.fileExists(atPath: out.path) else { throw ToolError("Keynote couldn't convert \(url.lastPathComponent). \(r.out)") }
            return out
        })
    }
}

// MARK: - Sign

struct SignPDFTool: View {
    @State private var files: [URL] = []
    @State private var doc: PDFDocument?
    @State private var pageIndex = 0
    @State private var typing = false
    @State private var name = ""
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var spot = CGPoint(x: 0.7, y: 0.85) // where the signature goes, as a fraction of the page
    @State private var width = 0.3                    // signature width as a fraction of the page width
    @State private var saved: URL?
    @State private var error: String?

    let padSize = CGSize(width: 250, height: 100)

    var body: some View {
        Group {
            if let doc {
                HStack(alignment: .top, spacing: 16) {
                    pagePreview(doc)
                    sidebar.frame(width: 280)
                }
            } else {
                FileDrop(files: $files, types: [.pdf], multiple: false, prompt: "Drop the PDF to sign")
            }
        }
        .onChange(of: files) { doc = files.first.flatMap { try? loadPDF($0) }; pageIndex = 0; saved = nil }
    }

    func pagePreview(_ doc: PDFDocument) -> some View {
        let page = doc.page(at: pageIndex)!
        let b = page.bounds(for: .mediaBox)
        return VStack(spacing: 10) {
            Image(nsImage: page.thumbnail(of: NSSize(width: 900, height: 1200), for: .mediaBox))
                .resizable().aspectRatio(b.width / b.height, contentMode: .fit)
                .overlay {
                    GeometryReader { g in
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { loc in spot = CGPoint(x: loc.x / g.size.width, y: loc.y / g.size.height) }
                        if let sig = signatureImage() {
                            let w = g.size.width * width, h = w * sig.size.height / sig.size.width
                            Image(nsImage: sig).resizable().frame(width: w, height: h)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4])))
                                .position(x: spot.x * g.size.width, y: spot.y * g.size.height)
                                .gesture(DragGesture().onChanged { v in spot = CGPoint(x: v.location.x / g.size.width, y: v.location.y / g.size.height) })
                        }
                    }
                }
                .frame(maxHeight: 620)
                .shadow(radius: 8)
            HStack {
                Button { pageIndex = max(0, pageIndex - 1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).disabled(pageIndex == 0)
                Text("Page \(pageIndex + 1) of \(doc.pageCount)").font(.system(size: 12)).foregroundStyle(.secondary)
                Button { pageIndex = min(doc.pageCount - 1, pageIndex + 1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain).disabled(pageIndex == doc.pageCount - 1)
            }
            Text("Click the page to place your signature, or drag it.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    var sidebar: some View {
        VStack(spacing: 12) {
            CardBox {
                VStack(alignment: .leading, spacing: 12) {
                    Segmented(options: [(false, "Draw"), (true, "Type")], selection: $typing)
                    if typing {
                        TextField("Your name", text: $name).textFieldStyle(.roundedBorder)
                    } else {
                        Canvas { ctx, _ in
                            for s in strokes + [current] where s.count > 1 {
                                var p = Path()
                                p.addLines(s)
                                ctx.stroke(p, with: .color(.black), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                            }
                        }
                        .frame(width: padSize.width, height: padSize.height)
                        .background(.white, in: RoundedRectangle(cornerRadius: 10))
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { current.append($0.location) }
                            .onEnded { _ in strokes.append(current); current = [] })
                        HStack {
                            Text("Sign in the box").font(.system(size: 11)).foregroundStyle(.secondary)
                            Spacer()
                            SecondaryButton(title: "Clear") { strokes = [] }
                        }
                    }
                    OptionRow(label: "Size") { Slider(value: $width, in: 0.12...0.6) }
                }
            }
            PrimaryButton(title: "Save Signed PDF", symbol: "signature", disabled: signatureImage() == nil) { saveSigned() }
            if let saved { SecondaryButton(title: "Show \(saved.lastPathComponent)", symbol: "folder") { reveal([saved]) } }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
            SecondaryButton(title: "Choose Another PDF") { files = []; doc = nil }
        }
    }

    // The signature as a transparent image (ink only), at print resolution.
    func signatureImage() -> NSImage? {
        if typing {
            guard !name.isEmpty else { return nil }
            let font = NSFont(name: "SnellRoundhand-Bold", size: 120) ?? NSFont.systemFont(ofSize: 120)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(red: 0.05, green: 0.1, blue: 0.35, alpha: 1)]
            let size = (name as NSString).size(withAttributes: attrs)
            return NSImage(size: NSSize(width: size.width + 20, height: size.height), flipped: false) { _ in
                (name as NSString).draw(at: NSPoint(x: 10, y: 0), withAttributes: attrs); return true
            }
        }
        let all = strokes.flatMap { $0 }
        guard all.count > 2 else { return nil }
        let minX = all.map(\.x).min()! - 4, maxX = all.map(\.x).max()! + 4, minY = all.map(\.y).min()! - 4, maxY = all.map(\.y).max()! + 4
        let s: CGFloat = 4
        return NSImage(size: NSSize(width: (maxX - minX) * s, height: (maxY - minY) * s), flipped: true) { _ in
            let path = NSBezierPath()
            path.lineWidth = 2.4 * s; path.lineCapStyle = .round; path.lineJoinStyle = .round
            for stroke in strokes where stroke.count > 1 {
                path.move(to: NSPoint(x: (stroke[0].x - minX) * s, y: (stroke[0].y - minY) * s))
                for p in stroke.dropFirst() { path.line(to: NSPoint(x: (p.x - minX) * s, y: (p.y - minY) * s)) }
            }
            NSColor(red: 0.05, green: 0.1, blue: 0.35, alpha: 1).setStroke()
            path.stroke()
            return true
        }
    }

    // Redraws every page into a new PDF, adding the signature on the chosen page, so it's part of the page, not an editable layer.
    func saveSigned() {
        guard let doc, let src = files.first, let sig = signatureImage(), let cg = sig.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let out = uniqueURL("\(baseName(src)) (signed)", "pdf")
        guard let ctx = CGContext(out as CFURL, mediaBox: nil, nil) else { error = "Couldn't create the PDF"; return }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            var box = page.bounds(for: .mediaBox)
            ctx.beginPage(mediaBox: &box)
            page.draw(with: .mediaBox, to: ctx)
            if i == pageIndex {
                let w = box.width * width, h = w * sig.size.height / sig.size.width
                ctx.draw(cg, in: CGRect(x: box.minX + spot.x * box.width - w / 2, y: box.minY + (1 - spot.y) * box.height - h / 2, width: w, height: h))
            }
            ctx.endPage()
        }
        ctx.closePDF()
        saved = out
        error = nil
    }
}

// MARK: - Compress

struct CompressPDFTool: View {
    var body: some View {
        FileTool(types: [.pdf], action: "Compress", prompt: "Drop PDFs", savings: true, options: {
            Text("Re-saves pictures as screen-quality JPEGs. Text stays sharp and selectable. PDFs that are mostly text may not get much smaller.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }, each: { url in
            try await offMain {
                let doc = try loadPDF(url)
                let out = try save(doc, as: "\(baseName(url)) (compressed)", options: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true])
                if fileSize(out) >= fileSize(url) { try? FileManager.default.removeItem(at: out); return url } // already as small as it gets
                return out
            }
        })
    }
}
