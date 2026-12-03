// Developer tools: JSON formatter, link cleaner, password generator, time converter, CSV ↔ JSON, hashes.
import AppKit
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

let devTools: [Tool] = [
    Tool(id: "json", name: "JSON Formatter", category: .developer, symbol: "curlybraces", summary: "Pretty-print, minify and validate JSON",
         keywords: "format beautify minify validate", view: { AnyView(JSONTool()) }),
    Tool(id: "clean-links", name: "Clean Links", category: .developer, symbol: "link.badge.plus", summary: "Strip tracking junk from links",
         keywords: "utm url tracking fbclid", quick: { cleanClipboardLinks() }, view: { AnyView(CleanLinksTool()) }),
    Tool(id: "password", name: "Password Generator", category: .developer, symbol: "key.fill", summary: "Strong passwords and passphrases",
         keywords: "random secure passphrase", quick: {
             copyToClipboard(makePassword(length: 20, upper: true, digits: true, symbols: true), concealed: true)
             toast("Strong password copied", symbol: "key.fill")
         }, view: { AnyView(PasswordTool()) }),
    Tool(id: "time", name: "Time Converter", category: .developer, symbol: "clock", summary: "Unix timestamps ↔ dates and time zones",
         keywords: "unix epoch timestamp date timezone iso", view: { AnyView(TimeTool()) }),
    Tool(id: "csv-json", name: "CSV ↔ JSON", category: .developer, symbol: "tablecells", summary: "Turn spreadsheets into JSON and back",
         keywords: "csv json convert table spreadsheet", view: { AnyView(CSVTool()) }),
    Tool(id: "hash", name: "Hash Generator", category: .developer, symbol: "number", summary: "MD5, SHA-1, SHA-256 and SHA-512 of text or files",
         keywords: "checksum md5 sha verify", view: { AnyView(HashTool()) }),
]

// MARK: - JSON

func formatJSON(_ s: String, pretty: Bool, sorted: Bool) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return "" }
    do {
        let obj = try JSONSerialization.jsonObject(with: Data(t.utf8), options: .fragmentsAllowed)
        var opts: JSONSerialization.WritingOptions = [.withoutEscapingSlashes, .fragmentsAllowed]
        if pretty { opts.insert(.prettyPrinted) }
        if sorted { opts.insert(.sortedKeys) }
        return String(data: try JSONSerialization.data(withJSONObject: obj, options: opts), encoding: .utf8) ?? ""
    } catch {
        let detail = (error as NSError).userInfo["NSDebugDescription"] as? String ?? error.localizedDescription
        return "⚠️ Not valid JSON\n\n\(detail)"
    }
}

struct JSONTool: View {
    @State private var pretty = true
    @State private var sorted = false
    var body: some View {
        TextTool(placeholder: "{\"paste\": \"some JSON\"}", options: {
            HStack(spacing: 16) {
                Segmented(options: [(true, "Pretty"), (false, "Minify")], selection: $pretty).frame(width: 200)
                Toggle("Sort keys", isOn: $sorted)
                Spacer()
            }
        }, transform: { formatJSON($0, pretty: pretty, sorted: sorted) })
    }
}

// MARK: - Clean links

let trackingParams: Set<String> = ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid", "igshid", "igsh", "si",
                                   "ref_src", "ref_url", "_hsenc", "_hsmi", "mkt_tok", "yclid", "twclid", "ttclid", "s_cid", "vero_id",
                                   "oly_anon_id", "oly_enc_id", "rb_clickid", "_ga", "_gl", "spm", "scm", "trk", "trkcampaign", "sc_campaign", "xtor"]
let redirectHosts: Set<String> = ["www.google.com", "google.com", "l.facebook.com", "lm.facebook.com", "l.instagram.com", "out.reddit.com", "www.youtube.com"]

// Removes tracking parameters and unwraps redirect links (google.com/url?q=…).
func cleanLink(_ s: String) -> String {
    guard var c = URLComponents(string: s), let scheme = c.scheme, scheme.hasPrefix("http") else { return s }
    if let host = c.host, redirectHosts.contains(host), ["/url", "/l.php", "/redirect"].contains(c.path),
       let target = c.queryItems?.first(where: { ["q", "u", "url"].contains($0.name) })?.value, target.hasPrefix("http") {
        return cleanLink(target)
    }
    c.queryItems = c.queryItems?.filter { let n = $0.name.lowercased(); return !n.hasPrefix("utm_") && !trackingParams.contains(n) }
    if c.queryItems?.isEmpty == true { c.queryItems = nil }
    return c.string ?? s
}

// Cleans every link inside a block of text.
func cleanLinks(in text: String) -> String {
    guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return text }
    var out = text
    for m in det.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
        guard let r = Range(m.range, in: out) else { continue }
        out.replaceSubrange(r, with: cleanLink(String(out[r])))
    }
    return out
}

func cleanClipboardLinks() {
    guard let s = NSPasteboard.general.string(forType: .string) else { toast("Clipboard has no text", symbol: "exclamationmark.triangle"); return }
    let cleaned = cleanLinks(in: s)
    if cleaned == s { toast("No tracking found", symbol: "checkmark.seal"); return }
    copyToClipboard(cleaned)
    toast("Link cleaned and copied", symbol: "link")
}

struct CleanLinksTool: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Removes utm_…, fbclid, gclid and 30 other trackers, and unwraps Google/Facebook redirect links. Tip: pin this tool, then use it from the shelf to clean whatever link is on your clipboard.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            TextTool(placeholder: "https://example.com/page?utm_source=newsletter&fbclid=…", outputFont: .system(size: 12.5)) { cleanLinks(in: $0) }
        }
    }
}

// MARK: - Passwords

func makePassword(length: Int, upper: Bool, digits: Bool, symbols: Bool) -> String {
    let sets = [("abcdefghijkmnopqrstuvwxyz", true), ("ABCDEFGHJKLMNPQRSTUVWXYZ", upper), ("23456789", digits), ("!@#$%^&*-_=+?", symbols)]
        .filter(\.1).map { Array($0.0) }
    let pool = sets.flatMap { $0 }
    var g = SystemRandomNumberGenerator() // cryptographically secure on macOS
    while true {
        let pw = (0..<length).map { _ in pool.randomElement(using: &g)! }
        if length < sets.count || sets.allSatisfy({ s in pw.contains { s.contains($0) } }) { return String(pw) }
    }
}

let passphraseWords: [String] = {
    let all = (try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8)) ?? ""
    return all.split(separator: "\n").map(String.init).filter { (4...7).contains($0.count) && $0.allSatisfy { $0.isLowercase && $0.isASCII } }
}()

func makePassphrase(words: Int) -> String {
    var g = SystemRandomNumberGenerator()
    return (0..<words).map { _ in passphraseWords.randomElement(using: &g) ?? "word" }.joined(separator: "-")
}

struct PasswordTool: View {
    @State private var phrase = false
    @State private var length = 20.0
    @State private var words = 5.0
    @State private var upper = true
    @State private var digits = true
    @State private var symbols = true
    @State private var value = ""

    var bits: Int {
        if phrase { return Int(words * log2(Double(max(passphraseWords.count, 2)))) }
        let pool = 25 + (upper ? 24 : 0) + (digits ? 8 : 0) + (symbols ? 13 : 0)
        return Int(length * log2(Double(pool)))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                CardBox(padding: 22) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(value).font(.system(size: 22, weight: .medium, design: .monospaced)).textSelection(.enabled).lineLimit(3)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                        HStack {
                            SecondaryButton(title: "New", symbol: "arrow.clockwise") { generate() }
                            SecondaryButton(title: "Copy", symbol: "doc.on.doc") { copyToClipboard(value, concealed: true); toast("Copied — not saved to history", symbol: "key.fill") }
                        }
                    }
                }
                Text("Copied passwords are marked as secret, so Stash and other clipboard managers don't keep them.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 14) {
                        Segmented(options: [(false, "Password"), (true, "Passphrase")], selection: $phrase)
                        if phrase {
                            OptionRow(label: "Words: \(Int(words))") { Slider(value: $words, in: 3...10, step: 1) }
                        } else {
                            OptionRow(label: "Length: \(Int(length))") { Slider(value: $length, in: 8...64, step: 1) }
                            Toggle("Capital letters", isOn: $upper)
                            Toggle("Numbers", isOn: $digits)
                            Toggle("Symbols", isOn: $symbols)
                        }
                    }
                }
                StatCard(label: "Strength", value: "\(bits)", unit: "bits", caption: bits >= 80 ? "Very strong" : bits >= 60 ? "Strong" : "Okay for low-stakes accounts",
                         tint: bits >= 60 ? .green : .orange)
            }
            .frame(width: 270)
        }
        .onAppear(perform: generate)
        .onChange(of: phrase) { generate() }
        .onChange(of: length) { generate() }
        .onChange(of: words) { generate() }
        .onChange(of: upper) { generate() }
        .onChange(of: digits) { generate() }
        .onChange(of: symbols) { generate() }
    }

    func generate() {
        value = phrase ? makePassphrase(words: Int(words)) : makePassword(length: Int(length), upper: upper, digits: digits, symbols: symbols)
    }
}

// MARK: - Time

// Accepts unix seconds or milliseconds, ISO 8601, or most written dates ("next friday 3pm", "2026-12-02 14:00").
func parseDate(_ s: String) -> Date? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty || t.lowercased() == "now" { return Date() }
    if let n = Double(t) { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
    let iso = ISO8601DateFormatter()
    for o: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime], [.withFullDate]] {
        iso.formatOptions = o
        if let d = iso.date(from: t) { return d }
    }
    let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    return det?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t))?.date
}

struct TimeTool: View {
    @State private var input = ""
    @State private var zone = "America/Los_Angeles"
    @State private var now = Date()

    var body: some View {
        let date = parseDate(input)
        VStack(alignment: .leading, spacing: 14) {
            CardBox(padding: 14) {
                HStack {
                    Image(systemName: "clock").foregroundStyle(.secondary)
                    TextField("Unix time, ISO date or anything like “tomorrow 9am” — empty means now", text: $input)
                        .textFieldStyle(.plain).font(.system(size: 16))
                }
            }
            HStack(alignment: .top, spacing: 16) {
                CardBox {
                    VStack(alignment: .leading, spacing: 0) {
                        if let d = date {
                            ValueRow(label: "Local", value: d.formatted(date: .complete, time: .standard))
                            ValueRow(label: "UTC", value: fmt(d, "UTC"))
                            ValueRow(label: zoneLabel, value: fmt(d, zone))
                            ValueRow(label: "ISO 8601", value: ISO8601DateFormatter().string(from: d))
                            ValueRow(label: "Unix (s)", value: String(Int(d.timeIntervalSince1970)))
                            ValueRow(label: "Unix (ms)", value: String(Int64(d.timeIntervalSince1970 * 1000)))
                            ValueRow(label: "Relative", value: d.formatted(.relative(presentation: .named)))
                        } else {
                            Text("Couldn't read that as a date or time.").foregroundStyle(.orange)
                        }
                    }
                }
                VStack(spacing: 12) {
                    StatCard(label: "Unix time now", value: String(Int(now.timeIntervalSince1970)), caption: now.formatted(date: .omitted, time: .standard))
                    CardBox {
                        OptionRow(label: "Extra time zone") {
                            Picker("", selection: $zone) {
                                ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) }
                            }.labelsHidden()
                        }
                    }
                }
                .frame(width: 270)
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    var zoneLabel: String { zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone }

    func fmt(_ d: Date, _ zone: String) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: zone)
        f.dateFormat = "EEE, MMM d yyyy, HH:mm:ss zzz"
        return f.string(from: d)
    }
}

// MARK: - CSV ↔ JSON

// RFC 4180 CSV: quoted fields, doubled quotes, newlines inside quotes.
func parseCSV(_ s: String, delimiter: Character = ",") -> [[String]] {
    var rows: [[String]] = [], row: [String] = [], field = "", inQuotes = false
    let chars = Array(s)
    var i = 0
    while i < chars.count {
        let ch = chars[i]
        if inQuotes {
            if ch == "\"" {
                if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
            } else { field.append(ch) }
        } else if ch == "\"" {
            inQuotes = true
        } else if ch == delimiter {
            row.append(field); field = ""
        } else if ch == "\n" || ch == "\r\n" || ch == "\r" {
            row.append(field); rows.append(row); row = []; field = ""
        } else {
            field.append(ch)
        }
        i += 1
    }
    if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
    return rows
}

func jsonFragment(_ v: Any) -> String {
    (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
}

// Keeps the CSV's column order (JSONSerialization would shuffle keys).
func csvToJSON(_ s: String, delimiter: Character, typed: Bool) -> String {
    let rows = parseCSV(s, delimiter: delimiter).filter { !($0.count == 1 && $0[0].isEmpty) }
    guard let header = rows.first else { return "" }
    let objects = rows.dropFirst().map { r -> String in
        let pairs = header.indices.map { i -> String in
            let raw = i < r.count ? r[i] : ""
            var value: Any = raw
            if typed {
                if let n = Int(raw) { value = n } else if let d = Double(raw) { value = d }
                else if raw == "true" || raw == "false" { value = raw == "true" } else if raw.isEmpty { value = NSNull() }
            }
            return "    \(jsonFragment(header[i])): \(jsonFragment(value))"
        }
        return "  {\n" + pairs.joined(separator: ",\n") + "\n  }"
    }
    return "[\n" + objects.joined(separator: ",\n") + "\n]"
}

func jsonToCSV(_ s: String, delimiter: Character) -> String {
    guard let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) else { return "⚠️ Not valid JSON" }
    let items: [[String: Any]] = (obj as? [[String: Any]]) ?? ((obj as? [String: Any]).map { [$0] } ?? [])
    guard !items.isEmpty else { return "⚠️ Expected a JSON array of objects" }
    var keys: [String] = []
    for item in items { for k in item.keys.sorted() where !keys.contains(k) { keys.append(k) } }
    func cell(_ v: Any?) -> String {
        var t: String
        switch v {
        case nil, is NSNull: t = ""
        case let s as String: t = s
        case let n as NSNumber: t = CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue
        default: t = jsonFragment(v!)
        }
        if t.contains(delimiter) || t.contains("\"") || t.contains("\n") { t = "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return t
    }
    let d = String(delimiter)
    return ([keys.map { cell($0) }.joined(separator: d)] + items.map { item in keys.map { cell(item[$0]) }.joined(separator: d) }).joined(separator: "\n")
}

struct CSVTool: View {
    @State private var toJSON = true
    @State private var delimiter: Character = ","
    @State private var typed = true
    var body: some View {
        TextTool(placeholder: toJSON ? "name,email\nAda,ada@example.com" : "[{\"name\": \"Ada\"}]", options: {
            HStack(spacing: 16) {
                Segmented(options: [(true, "CSV → JSON"), (false, "JSON → CSV")], selection: $toJSON).frame(width: 240)
                Segmented(options: [(Character(","), "Comma"), (Character(";"), "Semicolon"), (Character("\t"), "Tab")], selection: $delimiter).frame(width: 250)
                if toJSON { Toggle("Detect numbers", isOn: $typed) }
                Spacer()
            }
        }, transform: { toJSON ? csvToJSON($0, delimiter: delimiter, typed: typed) : jsonToCSV($0, delimiter: delimiter) })
    }
}

// MARK: - Hashes

struct Hashes { var md5 = "", sha1 = "", sha256 = "", sha512 = "" }

func hashes(of data: Data) -> Hashes {
    Hashes(md5: Insecure.MD5.hash(data: data).hex, sha1: Insecure.SHA1.hash(data: data).hex,
           sha256: SHA256.hash(data: data).hex, sha512: SHA512.hash(data: data).hex)
}

// Streams the file so large files don't need to fit in memory.
func hashes(ofFile url: URL) throws -> Hashes {
    let h = try FileHandle(forReadingFrom: url)
    defer { try? h.close() }
    var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), s256 = SHA256(), s512 = SHA512()
    while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty {
        md5.update(data: chunk); sha1.update(data: chunk); s256.update(data: chunk); s512.update(data: chunk)
    }
    return Hashes(md5: md5.finalize().hex, sha1: sha1.finalize().hex, sha256: s256.finalize().hex, sha512: s512.finalize().hex)
}

extension Digest { var hex: String { map { String(format: "%02x", $0) }.joined() } }

struct HashTool: View {
    @State private var fileMode = false
    @State private var text = ""
    @State private var files: [URL] = []
    @State private var result = Hashes()
    @State private var expected = ""
    @State private var working = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                Segmented(options: [(false, "Text"), (true, "File")], selection: $fileMode).frame(width: 220)
                if fileMode {
                    FileDrop(files: $files, types: [.item], multiple: false, prompt: "Drop a file to hash")
                } else {
                    CardBox(padding: 12) {
                        TextEditor(text: $text).font(.system(size: 12.5, design: .monospaced)).scrollContentBackground(.hidden).frame(minHeight: 140)
                    }
                }
                CardBox {
                    VStack(alignment: .leading, spacing: 0) {
                        if working { ProgressView().controlSize(.small) }
                        ForEach([("MD5", result.md5), ("SHA-1", result.sha1), ("SHA-256", result.sha256), ("SHA-512", result.sha512)], id: \.0) { name, v in
                            HStack {
                                ValueRow(label: name, value: v)
                                if !expected.isEmpty, !v.isEmpty, v == expected.lowercased().trimmingCharacters(in: .whitespaces) {
                                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                                }
                            }
                        }
                    }
                }
            }
            VStack(spacing: 12) {
                CardBox {
                    OptionRow(label: "Compare with an expected hash") {
                        TextField("Paste a checksum", text: $expected).textFieldStyle(.roundedBorder)
                    }
                }
                if !expected.isEmpty {
                    let match = [result.md5, result.sha1, result.sha256, result.sha512].contains(expected.lowercased().trimmingCharacters(in: .whitespaces))
                    StatCard(label: "Match", value: match ? "Yes" : "No", caption: match ? "The file is what it claims to be." : "Doesn't match any of the hashes.",
                             tint: match ? .green : .red)
                }
            }
            .frame(width: 270)
        }
        .onChange(of: text) { if !fileMode { result = hashes(of: Data(text.utf8)) } }
        .onChange(of: files) { compute() }
        .onChange(of: fileMode) { result = Hashes(); if fileMode { compute() } else { result = hashes(of: Data(text.utf8)) } }
    }

    func compute() {
        guard let f = files.first else { result = Hashes(); return }
        working = true
        Task {
            result = (try? await offMain { try hashes(ofFile: f) }) ?? Hashes()
            working = false
        }
    }
}
