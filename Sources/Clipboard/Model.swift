// Clip model, type detection, color math, text transforms and search filters.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import SQLite3

// MARK: - Model

enum Kind: String, Codable, CaseIterable { case text, link, image, file, color }

struct Clip: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var kind: Kind
    var text = ""                // text / url / color / file paths joined by \n
    var image: String? = nil     // sha256.png in images dir
    var app: String? = nil
    var bundle: String? = nil    // source app bundle id, for its icon
    var ocr: String? = nil
    var pinned = false
    var rich: String? = nil      // sha256.rtf / .html in images dir: formatting for text clips
    var collection: String? = nil
    var pinOrder: Int? = nil     // order inside Favorites
    var title: String? = nil     // user-given name
    var kept: Bool { pinned || collection != nil } // never auto-deleted
    var plainText: String { kind == .image ? (ocr ?? "") : text }
    var searchable: String { "\(title ?? "") \(text) \(ocr ?? "") \(app ?? "") \(kind.rawValue) \(collection ?? "")".lowercased() }
}

func classify(_ s: String) -> Kind {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.range(of: #"^(#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})|(rgb|hsl)a?\([^)]*\))$"#, options: .regularExpression) != nil { return .color }
    if !t.contains(where: \.isWhitespace), let u = URL(string: t), ["http", "https"].contains(u.scheme ?? ""), u.host != nil { return .link }
    return .text
}

// MARK: - Colors

typealias RGB = (r: Int, g: Int, b: Int)

func rgb(_ s: String) -> RGB? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if t.hasPrefix("#") {
        var h = String(t.dropFirst())
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count >= 6, let v = UInt64(h.prefix(6), radix: 16) else { return nil }
        return (Int(v >> 16 & 255), Int(v >> 8 & 255), Int(v & 255))
    }
    let n = t.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
    guard n.count >= 3 else { return nil }
    if t.hasPrefix("rgb") { return (Int(n[0]), Int(n[1]), Int(n[2])) }
    if t.hasPrefix("hsl") { return rgbFromHSL(n[0], n[1], n[2]) }
    return nil
}

func hex(_ c: RGB) -> String { String(format: "#%02X%02X%02X", c.r, c.g, c.b) }

func hsl(_ c: RGB) -> (h: Double, s: Double, l: Double) {
    let r = Double(c.r) / 255, g = Double(c.g) / 255, b = Double(c.b) / 255
    let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
    guard d > 0 else { return (0, 0, l * 100) }
    let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
    let h: Double
    switch mx {
    case r: h = (g - b) / d + (g < b ? 6 : 0)
    case g: h = (b - r) / d + 2
    default: h = (r - g) / d + 4
    }
    return (h * 60, s * 100, l * 100)
}

func rgbFromHSL(_ h: Double, _ s: Double, _ l: Double) -> RGB {
    let s = s / 100, l = l / 100
    let c = (1 - abs(2 * l - 1)) * s
    let hp = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
    let p: (Double, Double, Double) = hp < 1 ? (c, x, 0) : hp < 2 ? (x, c, 0) : hp < 3 ? (0, c, x) : hp < 4 ? (0, x, c) : hp < 5 ? (x, 0, c) : (c, 0, x)
    return (Int(((p.0 + m) * 255).rounded()), Int(((p.1 + m) * 255).rounded()), Int(((p.2 + m) * 255).rounded()))
}

func parseColor(_ s: String) -> Color? {
    rgb(s).map { Color(red: Double($0.r) / 255, green: Double($0.g) / 255, blue: Double($0.b) / 255) }
}

func colorFormats(_ v: RGB) -> [(title: String, result: String)] {
    let c = hsl(v)
    return [
        ("Convert to Hex", hex(v)),
        ("Convert to RGB", "rgb(\(v.r), \(v.g), \(v.b))"),
        ("Convert to HSL", "hsl(\(Int(c.h.rounded())), \(Int(c.s.rounded()))%, \(Int(c.l.rounded()))%)"),
        ("SwiftUI Color", String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", Double(v.r) / 255, Double(v.g) / 255, Double(v.b) / 255)),
    ]
}

// MARK: - Text actions

func json(_ s: String, pretty: Bool) -> String? {
    guard let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)), obj is [Any] || obj is [String: Any],
          let d = try? JSONSerialization.data(withJSONObject: obj, options: pretty ? [.prettyPrinted, .withoutEscapingSlashes] : [.withoutEscapingSlashes])
    else { return nil }
    return String(data: d, encoding: .utf8)
}

// Right-click "Transform" / "Color Tools" items. Only results that differ from the input are offered.
func transforms(_ c: Clip) -> [(title: String, result: String)] {
    let t = c.plainText
    guard !t.isEmpty, c.kind != .file else { return [] }
    var out: [(String, String?)] = []
    if c.kind == .color, let v = rgb(t) {
        let h = hsl(v)
        out = colorFormats(v).map { ($0.title, $0.result) } + [
            ("Lighter (+10%)", hex(rgbFromHSL(h.h, h.s, min(100, h.l + 10)))),
            ("Darker (−10%)", hex(rgbFromHSL(h.h, h.s, max(0, h.l - 10)))),
            ("Complementary", hex(rgbFromHSL(h.h + 180, h.s, h.l))),
        ]
    } else {
        let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
        out = [
            ("UPPERCASE", t.uppercased()), ("lowercase", t.lowercased()), ("Title Case", t.capitalized),
            ("Trim Whitespace", trimmed),
            ("Join Lines", t.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")),
            ("Format JSON", json(t, pretty: true)), ("Minify JSON", json(t, pretty: false)),
            ("URL Encode", t.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))),
            ("URL Decode", t.removingPercentEncoding),
            ("Base64 Encode", Data(t.utf8).base64EncodedString()),
            ("Base64 Decode", Data(base64Encoded: trimmed).flatMap { String(data: $0, encoding: .utf8) }),
        ]
    }
    return out.compactMap { title, r in r.flatMap { $0 != t && !$0.isEmpty ? (title, $0) : nil } }
}

// MARK: - Search

// Parses filters out of the search text: app:safari type:image in:prompts is:fav today yesterday <2h >1w — the rest are plain words.
struct Query {
    var words: [String] = []
    var app: String?, kind: Kind?, collection: String?
    var fav = false
    var after: Date?, before: Date?

    init(_ s: String, now: Date = Date()) {
        let cal = Calendar.current
        for raw in s.lowercased().split(separator: " ").map(String.init) {
            if raw.hasPrefix("app:"), raw.count > 4 { app = String(raw.dropFirst(4)); continue }
            if raw.hasPrefix("in:"), raw.count > 3 { collection = String(raw.dropFirst(3)); continue }
            if raw.hasPrefix("type:") {
                var t = String(raw.dropFirst(5))
                if t.hasSuffix("s") { t.removeLast() }
                if let k = Kind(rawValue: t) { kind = k; continue }
            }
            if ["is:fav", "is:favorite", "is:pinned", "is:starred"].contains(raw) { fav = true; continue }
            if raw == "today" { after = cal.startOfDay(for: now); continue }
            if raw == "yesterday" {
                let today = cal.startOfDay(for: now)
                after = cal.date(byAdding: .day, value: -1, to: today); before = today; continue
            }
            if let op = raw.first, "<>".contains(op), let unit = raw.last, let secs = ["m": 60.0, "h": 3600, "d": 86400, "w": 604800][String(unit)],
               let n = Double(raw.dropFirst().dropLast()) {
                if op == "<" { after = now.addingTimeInterval(-n * secs) } else { before = now.addingTimeInterval(-n * secs) }
                continue
            }
            words.append(raw)
        }
    }

    func matches(_ c: Clip) -> Bool {
        if let kind, c.kind != kind { return false }
        if let app, !(c.app ?? "").lowercased().contains(app) { return false }
        if let collection, !(c.collection ?? "").lowercased().hasPrefix(collection) { return false }
        if fav && !c.pinned { return false }
        if let after, c.date < after { return false }
        if let before, c.date >= before { return false }
        let s = c.searchable
        return words.allSatisfy { s.contains($0) }
    }
}

func favOrder(_ a: Clip, _ b: Clip) -> Bool { (a.pinOrder ?? .max, b.date) < (b.pinOrder ?? .max, a.date) }
