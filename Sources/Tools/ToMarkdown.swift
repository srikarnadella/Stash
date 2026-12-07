// Convert to Markdown: PDF, Word and PowerPoint, built on macOS's own frameworks (PDFKit, Vision for scans,
// XMLDocument), so nothing is uploaded. Word and PowerPoint files are zips of XML, read directly.
import AppKit
import SwiftUI
import PDFKit
import UniformTypeIdentifiers

let markdownFormats = "PDF, Word (.docx, .doc) and PowerPoint (.pptx) files"

struct ToMarkdownTool: View {
    var body: some View {
        FileTool(types: [.item], action: "Convert to Markdown", prompt: "Drop Word, PowerPoint or PDF files", options: {
            Text("Headings, lists, tables, links and speaker notes come through. Scanned PDFs are read with OCR. Other kinds of file are listed as not possible.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }, each: { url in try await convertToMarkdown(url) })
    }
}

func convertToMarkdown(_ url: URL) async throws -> URL {
    let md = try await markdown(of: url)
    guard md.contains(where: { !$0.isWhitespace }) else { throw ToolError("Found nothing to convert in \(url.lastPathComponent).") }
    let out = uniqueURL(baseName(url), "md")
    try md.write(to: out, atomically: true, encoding: .utf8)
    return out
}

let markdownExtensions: Set = ["pdf", "docx", "docm", "dotx", "doc", "pptx", "pptm", "ppsx"] // what markdown(of:) reads
func canConvertToMarkdown(_ u: URL) -> Bool { markdownExtensions.contains(u.pathExtension.lowercased()) }

// Right-click → Copy as Markdown (file tray, copied files in the clipboard): the text goes on the clipboard, no file.
func copyAsMarkdown(_ urls: [URL]) {
    let files = urls.filter(canConvertToMarkdown)
    guard !files.isEmpty else { return }
    toast("Converting \(files.count == 1 ? files[0].lastPathComponent : "\(files.count) files")…", symbol: "text.page")
    Task {
        var parts: [String] = []
        for f in files {
            do { parts.append(try await markdown(of: f).trimmingCharacters(in: .whitespacesAndNewlines)) }
            catch { return toast(error.localizedDescription, symbol: "exclamationmark.triangle") }
        }
        let md = parts.joined(separator: "\n\n---\n\n") + "\n"
        await MainActor.run { copyToClipboard(md) }
        toast("Markdown copied — ⌘V to paste", symbol: "doc.on.clipboard")
    }
}

func markdown(of url: URL) async throws -> String {
    switch url.pathExtension.lowercased() {
    case "pdf": return try pdfMarkdown(url)
    case "docx", "docm", "dotx": return try await docxMarkdown(url)
    case "doc":
        // macOS reads old .doc files; saved again as .docx they go through the Word path.
        let a = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        let docx = FileManager.default.temporaryDirectory.appendingPathComponent("stash-md-\(UUID().uuidString).docx")
        defer { try? FileManager.default.removeItem(at: docx) }
        try a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]).write(to: docx)
        return try await docxMarkdown(docx)
    case "pptx", "pptm", "ppsx": return try await pptxMarkdown(url)
    default: throw ToolError("Can't convert \(url.lastPathComponent) to Markdown. Stash converts \(markdownFormats).")
    }
}

// MARK: - Shared pieces

func unzipped(_ url: URL) async throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stash-md-\(UUID().uuidString)")
    guard await shell("/usr/bin/ditto", ["-x", "-k", url.path, dir.path]).code == 0 else {
        try? FileManager.default.removeItem(at: dir)
        throw ToolError("\(url.lastPathComponent) couldn't be opened. It may be damaged or password-protected.")
    }
    return dir
}

extension XMLNode {
    // Descendants (or, with deep: false, children) with one of these names, whatever their namespace prefix, in
    // document order. A tree walk rather than XPath: XPath from a node whose XMLDocument has been freed searches
    // the whole tree.
    func els(_ names: String..., deep: Bool = true) -> [XMLElement] {
        var out: [XMLElement] = []
        func walk(_ n: XMLNode) {
            for c in n.children ?? [] {
                guard let e = c as? XMLElement else { continue }
                if names.contains(e.localName ?? "") { out.append(e) }
                if deep { walk(e) }
            }
        }
        walk(self)
        return out
    }
    var elementChildren: [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement } }
    var tag: String { (localName ?? name ?? "").lowercased() }
}
extension XMLElement { func attr(_ n: String) -> String? { attribute(forName: n)?.stringValue } }

// An Office part's relationships: id → target, resolved to a file inside the package unless it's a web link.
func officeRels(_ part: URL, root: URL) -> [String: String] {
    let file = part.deletingLastPathComponent().appendingPathComponent("_rels/\(part.lastPathComponent).rels")
    var m: [String: String] = [:]
    for r in (try? XMLDocument(contentsOf: file))?.rootElement()?.els("Relationship") ?? [] {
        guard let id = r.attr("Id"), let t = r.attr("Target") else { continue }
        m[id] = r.attr("TargetMode") == "External" ? t
            : (t.hasPrefix("/") ? root : part.deletingLastPathComponent()).appendingPathComponent(t).standardizedFileURL.path
    }
    return m
}

func collapse(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

// Bold, italic and code marks go inside any surrounding spaces, as Markdown needs.
func wrapMD(_ s: String, _ mark: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return s }
    return (s.first!.isWhitespace ? " " : "") + mark + t + mark + (s.last!.isWhitespace ? " " : "")
}

func mdTable(_ rows: [[String]]) -> String {
    let rows = rows.map { $0.map { collapse($0).replacingOccurrences(of: "|", with: "\\|") } }.filter { $0.contains { !$0.isEmpty } }
    guard let n = rows.map(\.count).max(), n > 0 else { return "" }
    let line = { (r: [String]) in "| " + (r + Array(repeating: "", count: n - r.count)).joined(separator: " | ") + " |" }
    return ([line(rows[0]), line(Array(repeating: "---", count: n))] + rows.dropFirst().map(line)).joined(separator: "\n")
}

// Blocks separated by blank lines, except that items of one list stay together.
func joinBlocks(_ blocks: [String]) -> String {
    let isItem = { (s: String) in s.prefixMatch(of: #/\s*(- |\d+\. )/#) != nil }
    var out = ""
    for (i, b) in blocks.enumerated() where !b.isEmpty {
        if i > 0, !out.isEmpty { out += isItem(b) && isItem(blocks[i - 1]) ? "\n" : "\n\n" }
        out += b
    }
    return out + "\n"
}

// MARK: - PDF

struct PDFLine { var text: String; var size: CGFloat; var bold: Bool; var cells: [(x: CGFloat, text: String)] = [] }

func pdfMarkdown(_ url: URL) throws -> String {
    let md = markdown(from: pdfLines(try loadPDF(url)))
    guard md.contains(where: { !$0.isWhitespace }) else { throw ToolError("\(url.lastPathComponent) has no text Stash could read, even with OCR.") }
    return md
}

// Lines of a PDF with the size and weight of the font most of each line is set in, split into cells where a wide
// gap suggests table columns. Pages without text (scans) are read with OCR.
func pdfLines(_ doc: PDFDocument) -> [[PDFLine]] {
    (0..<doc.pageCount).map { i in
        guard let page = doc.page(at: i) else { return [] }
        guard let a = page.attributedString, a.string.contains(where: { !$0.isWhitespace }) else { return ocrLines(page) }
        let ns = a.string as NSString
        var lines: [PDFLine] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines]) { text, range, _, _ in
            guard let text, range.length > 0 else { return lines.append(PDFLine(text: "", size: 0, bold: false)) }
            var sizes: [CGFloat: Int] = [:], boldChars = 0
            a.enumerateAttribute(.font, in: range) { v, r, _ in
                guard let f = v as? NSFont else { return }
                sizes[(f.pointSize * 2).rounded() / 2, default: 0] += r.length
                if f.fontDescriptor.symbolicTraits.contains(.bold) || f.fontName.lowercased().contains("bold") { boldChars += r.length }
            }
            let size = sizes.max { $0.value < $1.value }?.key ?? 0
            // Positions come from selections: characterBounds(at:) drifts by a character and stretches spaces.
            let lineRect = page.selection(for: range)?.bounds(for: page) ?? .zero
            if lineRect.height > lineRect.width * 1.5, text.count > 2 { return } // text running up the margin, like arXiv's stamp
            var cells: [(x: CGFloat, text: String)] = [], cellStart: Int?, cellX: CGFloat = 0, lastMaxX: CGFloat?
            let cut = { (end: Int) in cells.append((cellX, ns.substring(with: NSRange(location: cellStart!, length: end - cellStart!)).trimmingCharacters(in: .whitespaces))) }
            ns.enumerateSubstrings(in: range, options: .byWords) { _, wr, _, _ in
                guard let b = page.selection(for: wr)?.bounds(for: page), !b.isEmpty else { return }
                if let m = lastMaxX, cellStart != nil, b.minX - m > max(size, 6) * 1.2 { cut(wr.location); cellStart = nil }
                if cellStart == nil { cellStart = cells.isEmpty ? range.location : wr.location; cellX = b.minX }
                lastMaxX = b.maxX
            }
            if !cells.isEmpty, cellStart != nil { cut(NSMaxRange(range)) }
            lines.append(PDFLine(text: text, size: size, bold: boldChars * 5 > range.length * 4, cells: cells))
        }
        return lines
    }
}

func ocrLines(_ page: PDFPage) -> [PDFLine] {
    let box = page.bounds(for: .mediaBox)
    guard let cg = page.thumbnail(of: CGSize(width: box.width * 3, height: box.height * 3), for: .mediaBox)
        .cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
    return recognizeText(cg).split(separator: "\n").map { PDFLine(text: String($0), size: 0, bold: false) }
}

// Rows whose cells line up become a Markdown table, with columns found by clustering where cells start.
func pdfTable(_ run: [PDFLine]) -> String {
    let tol = max(run[0].size, 6) * 1.5
    var cols: [CGFloat] = []
    for x in run.flatMap({ $0.cells.map(\.x) }).sorted() where cols.last.map({ x - $0 > tol }) ?? true { cols.append(x) }
    let rows = run.map { l in
        var row = Array(repeating: "", count: cols.count)
        for c in l.cells { let i = cols.lastIndex { $0 <= c.x + tol / 2 } ?? 0; row[i] += (row[i].isEmpty ? "" : " ") + c.text }
        return row
    }
    let used = cols.indices.filter { i in rows.contains { !$0[i].isEmpty } }
    return mdTable(rows.map { r in used.map { r[$0] } })
}

// Headings from font size (relative to the body text), lists from bullet marks, tables from aligned columns,
// paragraphs re-joined across line wraps and pages, and running headers, footers and page numbers dropped.
// ponytail: images are skipped; tables are found only when their columns have clear gaps between them.
func markdown(from pages: [[PDFLine]]) -> String {
    let all = pages.flatMap { $0 }.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    var weight: [CGFloat: Int] = [:]
    for l in all { weight[l.size, default: 0] += l.text.count }
    let body = weight.max { $0.value < $1.value }?.key ?? 12
    let fullLine = Double(all.filter { $0.size == body }.map(\.text.count).max() ?? 80)
    // Text that turns up on most pages (titles in the margin) is a running header or footer.
    var seen: [String: Int] = [:]
    for page in pages { for t in Set(page.map { $0.text.trimmingCharacters(in: .whitespaces) }) where !t.isEmpty { seen[t, default: 0] += 1 } }
    let running = pages.count >= 3 ? Set(seen.filter { $0.value * 2 >= pages.count }.keys) : []
    let bullet = #/^\s*[•◦▪‣●○■□\u{2013}\-\*]\s+/# // \u{2013}: en dash
    let numbered = #/^\s*\d{1,3}[.)]\s+/#

    var blocks: [String] = [], para = "", lastHeading: Int?
    // Some PDFs (TextEdit's among them) give the bullet column as lines of their own, before the item text.
    // ponytail: a wrapped item's second line becomes an item of its own in that layout.
    var looseBullets = 0
    func flush() { if !para.isEmpty { blocks.append(para); para = "" } }
    for page in pages {
        looseBullets = 0
        var k = 0
        while k < page.count {
            let l = page[k]; k += 1
            let t = l.text.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); lastHeading = nil; looseBullets = 0; continue }
            if running.contains(t) || t.wholeMatch(of: #/(?i)(page\s*)?\d+(\s*(of|\/)\s*\d+)?/#) != nil { continue }
            if l.cells.count >= 2 {
                var end = k
                while end < page.count, page[end].cells.count >= 2 { end += 1 }
                let run = Array(page[(k - 1)..<end])
                // Three or more rows of short cells, most rows with the same number of them. Long cells are running
                // text in two columns; ragged rows are usually an equation with sub- and superscripts.
                let counts = Dictionary(grouping: run, by: \.cells.count).mapValues(\.count)
                if run.count >= 3, run.allSatisfy({ $0.cells.allSatisfy { $0.text.count <= 50 } }), (counts.values.max() ?? 0) * 2 >= run.count {
                    flush(); lastHeading = nil
                    blocks.append(pdfTable(run))
                    k = end
                    continue
                }
            }
            let ratio = body > 0 ? l.size / body : 1
            let level = ratio >= 1.6 ? 1 : ratio >= 1.3 ? 2 : ratio >= 1.12 || (l.bold && t.count < 70 && !t.hasSuffix(".")) ? 3 : 0
            if level > 0 {
                flush(); looseBullets = 0
                if lastHeading == level, let prev = blocks.last { blocks[blocks.count - 1] = prev + " " + t } // a heading that wrapped
                else { blocks.append(String(repeating: "#", count: level) + " " + t) }
                lastHeading = level
                continue
            }
            lastHeading = nil
            if t.wholeMatch(of: #/[•◦▪‣●○■□]/#) != nil { flush(); looseBullets += 1; continue }
            if looseBullets > 0 { flush(); looseBullets -= 1; para = "- " + t; continue }
            if let m = t.prefixMatch(of: bullet) { flush(); para = "- " + t[m.range.upperBound...]; continue }
            if t.prefixMatch(of: numbered) != nil { flush(); para = t; continue }
            if para.isEmpty { para = t }
            else if para.hasSuffix("-"), para.dropLast().last?.isLetter == true, t.first?.isLowercase == true { para = String(para.dropLast()) + t } // hy-phen
            else { para += " " + t }
            // A sentence that ends well short of the margin ends its paragraph.
            if let end = t.last, ".!?:\"”".contains(end), Double(t.count) < fullLine * 0.75 { flush() }
        }
    }
    flush()
    // A "heading" that ran on for sentences was large print (a notice, a pull quote), not a heading.
    return joinBlocks(blocks.map { b in
        guard let m = b.prefixMatch(of: #/#{1,6} /#), b.count - m.output.count > 150 else { return b }
        return String(b[m.range.upperBound...])
    })
}

// MARK: - Word

func docxMarkdown(_ url: URL) async throws -> String {
    let dir = try await unzipped(url); defer { try? FileManager.default.removeItem(at: dir) }
    let part = dir.appendingPathComponent("word/document.xml")
    guard let body = (try? XMLDocument(contentsOf: part))?.rootElement()?.els("body").first else {
        throw ToolError("\(url.lastPathComponent) isn't a Word document Stash can read.")
    }
    let links = officeRels(part, root: dir)
    // numbering id → list level → "bullet", "decimal", …
    var listFormats: [String: [String: String]] = [:]
    if let num = (try? XMLDocument(contentsOf: dir.appendingPathComponent("word/numbering.xml")))?.rootElement() {
        var abstract: [String: [String: String]] = [:]
        for a in num.els("abstractNum", deep: false) {
            abstract[a.attr("w:abstractNumId") ?? ""] = Dictionary(a.els("lvl", deep: false).map { ($0.attr("w:ilvl") ?? "0", $0.els("numFmt").first?.attr("w:val") ?? "bullet") }) { x, _ in x }
        }
        for n in num.els("num", deep: false) { listFormats[n.attr("w:numId") ?? ""] = abstract[n.els("abstractNumId").first?.attr("w:val") ?? ""] }
    }
    // Styles like "List Bullet" carry their numbering in styles.xml rather than on each paragraph.
    var styleLists: [String: XMLElement] = [:]
    for st in (try? XMLDocument(contentsOf: dir.appendingPathComponent("word/styles.xml")))?.rootElement()?.els("style", deep: false) ?? [] {
        if let id = st.attr("w:styleId"), let numPr = st.els("numPr").first { styleLists[id] = numPr }
    }

    func inline(_ e: XMLElement, plain: Bool) -> String {
        var runs: [(text: String, b: Bool, i: Bool)] = [], out = ""
        func flushRuns() {
            // Neighbouring runs with the same formatting are marked once.
            var merged: [(text: String, b: Bool, i: Bool)] = []
            for r in runs { if let last = merged.last, last.b == r.b, last.i == r.i { merged[merged.count - 1].text += r.text } else { merged.append(r) } }
            for r in merged { var t = r.text; if !plain { if r.i { t = wrapMD(t, "*") }; if r.b { t = wrapMD(t, "**") } }; out += t }
            runs = []
        }
        for c in e.elementChildren {
            switch c.tag {
            case "r":
                var t = ""
                for x in c.elementChildren {
                    switch x.tag { case "t": t += x.stringValue ?? ""; case "tab", "br", "cr": t += " "; default: break }
                }
                let pr = c.els("rPr", deep: false).first
                func on(_ n: String) -> Bool { guard let x = pr?.els(n, deep: false).first else { return false }; return !["0", "false"].contains(x.attr("w:val") ?? "") }
                runs.append((t, on("b"), on("i")))
            case "hyperlink":
                flushRuns()
                let text = inline(c, plain: true)
                if !plain, let id = c.attr("r:id"), let target = links[id], !text.isEmpty { out += "[\(text)](\(target))" } else { out += text }
            case "pPr", "rPr", "del", "moveFrom", "proofErr", "bookmarkStart", "bookmarkEnd": break
            default: flushRuns(); out += inline(c, plain: plain) // ins, smartTag, sdt, fldSimple…
            }
        }
        flushRuns()
        return out
    }

    func blocks(_ container: XMLElement) -> [String] {
        var out: [String] = []
        for e in container.elementChildren {
            switch e.tag {
            case "p":
                let style = e.els("pStyle").first?.attr("w:val") ?? ""
                if style == "Title" || style.lowercased().hasPrefix("heading") {
                    let t = collapse(inline(e, plain: true))
                    let n = style == "Title" ? 1 : min(6, Int(style.filter(\.isNumber)) ?? 1)
                    if !t.isEmpty { out.append(String(repeating: "#", count: n) + " " + t) }
                    continue
                }
                let t = inline(e, plain: false).trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty else { continue }
                if let numPr = e.els("numPr").first ?? styleLists[style], let numId = numPr.els("numId").first?.attr("w:val"), numId != "0" {
                    let lvl = numPr.els("ilvl").first?.attr("w:val") ?? "0"
                    let fmt = listFormats[numId]?[lvl] ?? "bullet"
                    out.append(String(repeating: "  ", count: Int(lvl) ?? 0) + (fmt == "bullet" || fmt == "none" ? "- " : "1. ") + t)
                } else { out.append(t) }
            case "tbl":
                out.append(mdTable(e.els("tr", deep: false).map { tr in tr.els("tc", deep: false).map { tc in tc.els("p").map { inline($0, plain: false) }.joined(separator: " ") } }))
            case "sdt": out += blocks(e.els("sdtContent", deep: false).first ?? XMLElement())
            default: break
            }
        }
        return out
    }
    return joinBlocks(blocks(body))
}

// MARK: - PowerPoint

func pptxMarkdown(_ url: URL) async throws -> String {
    let dir = try await unzipped(url); defer { try? FileManager.default.removeItem(at: dir) }
    let pres = dir.appendingPathComponent("ppt/presentation.xml")
    guard let root = (try? XMLDocument(contentsOf: pres))?.rootElement() else { throw ToolError("\(url.lastPathComponent) isn't a presentation Stash can read.") }
    let slides = officeRels(pres, root: dir)
    let paragraphs = { (e: XMLElement) in e.els("p").map { collapse($0.els("t").compactMap(\.stringValue).joined()) }.filter { !$0.isEmpty } }
    var out: [String] = []
    for (i, id) in root.els("sldId").compactMap({ $0.attr("r:id") }).enumerated() {
        guard let path = slides[id], let slide = (try? XMLDocument(contentsOf: URL(fileURLWithPath: path)))?.rootElement() else { continue }
        let slideURL = URL(fileURLWithPath: path), rels = officeRels(slideURL, root: dir)
        out.append("<!-- Slide \(i + 1) -->")
        let shapes = slide.els("sp", "pic", "graphicFrame")
        for s in shapes {
            switch s.tag {
            case "sp":
                let ph = s.els("ph").first
                let text = paragraphs(s.els("txBody").first ?? XMLElement())
                guard !text.isEmpty else { continue }
                if ["title", "ctrTitle"].contains(ph?.attr("type") ?? "") { out.append("# " + text.joined(separator: " ")) }
                else if ph != nil && !["subTitle", "ftr", "sldNum", "dt"].contains(ph?.attr("type") ?? "") { out.append(text.map { "- " + $0 }.joined(separator: "\n")) }
                else if !["ftr", "sldNum", "dt"].contains(ph?.attr("type") ?? "") { out += text }
            case "pic":
                let c = s.els("cNvPr").first
                out.append("![\(c?.attr("descr") ?? "")](\(c?.attr("name") ?? "image"))")
            default: // a table or a chart
                if let tbl = s.els("tbl").first {
                    out.append(mdTable(tbl.els("tr").map { $0.els("tc").map { paragraphs($0).joined(separator: " ") } }))
                } else if let cid = s.els("chart").first?.attr("r:id"), let cpath = rels[cid],
                          let chart = (try? XMLDocument(contentsOf: URL(fileURLWithPath: cpath)))?.rootElement() {
                    let title = chart.els("title").first.map { $0.els("t").compactMap(\.stringValue).joined() } ?? ""
                    let series = chart.els("ser")
                    let points = { (e: XMLElement?) in (e?.els("pt") ?? []).map { $0.els("v").first?.stringValue ?? "" } }
                    let cats = points(series.first?.els("cat").first)
                    var md = "### Chart" + (title.isEmpty ? "" : ": \(title)")
                    if !series.isEmpty {
                        let header = ["Category"] + series.map { $0.els("tx").first?.els("v").first?.stringValue ?? "Series" }
                        let values = series.map { points($0.els("val").first) }
                        md += "\n\n" + mdTable([header] + cats.indices.map { r in [cats[r]] + values.map { r < $0.count ? $0[r] : "" } })
                    }
                    out.append(md)
                }
            }
        }
        if let notes = rels.values.first(where: { $0.contains("notesSlide") }),
           let n = (try? XMLDocument(contentsOf: URL(fileURLWithPath: notes)))?.rootElement() {
            let text = n.els("sp").filter { $0.els("ph").first?.attr("type") == "body" }.flatMap { paragraphs($0) }
            if !text.isEmpty { out.append("### Notes\n\n" + text.joined(separator: "\n\n")) }
        }
    }
    return joinBlocks(out)
}
