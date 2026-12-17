// Shared building blocks for the main window's tools: the tool registry, usage store, and the Toolbox-style UI kit
// (cards, stat tiles, drop zone, generic file/text tool screens) that every tool is built from.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Tool model

enum ToolCategory: String, CaseIterable, Identifiable {
    case video = "Video", audio = "Audio", images = "Images", docs = "Docs", files = "Files", mac = "Mac", developer = "Developer"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .video: return "film"
        case .audio: return "waveform"
        case .images: return "photo.on.rectangle.angled"
        case .docs: return "doc.richtext"
        case .files: return "folder"
        case .mac: return "laptopcomputer"
        case .developer: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var color: Color {
        switch self {
        case .video: return Color(red: 0.58, green: 0.38, blue: 0.98)
        case .audio: return Color(red: 0.96, green: 0.33, blue: 0.52)
        case .images: return Color(red: 0.16, green: 0.72, blue: 0.68)
        case .docs: return Color(red: 0.24, green: 0.52, blue: 0.98)
        case .files: return Color(red: 0.98, green: 0.6, blue: 0.2)
        case .mac: return Color(red: 0.45, green: 0.55, blue: 0.62)
        case .developer: return Color(red: 0.38, green: 0.42, blue: 0.95)
        }
    }

    var blurb: String {
        switch self {
        case .video: return "Download, record, compress and convert video"
        case .audio: return "Record, extract and convert audio"
        case .images: return "Capture, convert, shrink and clean up images"
        case .docs: return "Convert, combine, sign and slim down documents"
        case .files: return "Tidy up, find duplicates and archive files"
        case .mac: return "Check, tune and tidy up your Mac"
        case .developer: return "Format, convert and generate developer bits"
        }
    }
}

struct Tool: Identifiable {
    let id: String
    let name: String
    let category: ToolCategory
    let symbol: String
    let summary: String
    var keywords = ""
    var quick: (() -> Void)? = nil  // runs straight from the shelf hot bar without opening the window
    let view: () -> AnyView

    func matches(_ q: String) -> Bool {
        let q = q.lowercased().trimmingCharacters(in: .whitespaces)
        return !q.isEmpty && "\(name) \(keywords) \(category.rawValue)".lowercased().contains(q)
    }
}

let allTools: [Tool] = videoTools + audioTools + imageTools + screenTools + docTools + fileTools + macTools + devTools
func tool(_ id: String) -> Tool? { allTools.first { $0.id == id } }

// MARK: - Usage: shortcuts (stored as `favorites`, in order), recents, bytes saved

final class ToolStore: ObservableObject {
    static let shared = ToolStore()
    private let d = UserDefaults.standard
    private var persists: Bool { !isMock && !isSelfTest }

    @Published var favorites: [String] { didSet { if persists { d.set(favorites, forKey: "favoriteTools") } } }
    @Published var recent: [String] { didSet { if persists { d.set(recent, forKey: "recentTools") } } }
    @Published var uses: [String: Int] { didSet { if persists { d.set(uses, forKey: "toolUses") } } }
    @Published var savedLog: [[Double]] { didSet { if persists { d.set(savedLog, forKey: "savedBytesLog") } } } // [timestamp, bytes]
    // Per-tile overrides in Shortcuts: "name", "symbol", "color" (hex), "size" ("normal"/"wide").
    @Published var looks: [String: [String: String]] { didSet { if persists { d.set(looks, forKey: "tileLooks") } } }

    init() {
        favorites = d.stringArray(forKey: "favoriteTools") ?? ["screenshot", "color-picker", "clean-links", "password", "stay-awake"]
        recent = d.stringArray(forKey: "recentTools") ?? []
        uses = d.dictionary(forKey: "toolUses") as? [String: Int] ?? [:]
        savedLog = d.array(forKey: "savedBytesLog") as? [[Double]] ?? []
        looks = d.dictionary(forKey: "tileLooks") as? [String: [String: String]] ?? [:]
    }

    func touch(_ id: String) {
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        recent = Array(recent.prefix(5))
        uses[id, default: 0] += 1
    }

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) { favorites.removeAll { $0 == id } } else { favorites.append(id) }
    }

    func recordSaved(_ bytes: Int64) {
        guard bytes > 0 else { return }
        let cutoff = Date().addingTimeInterval(-30 * 86400).timeIntervalSince1970
        savedLog = savedLog.filter { $0[0] > cutoff } + [[Date().timeIntervalSince1970, Double(bytes)]]
    }

    // Bytes saved on each of the last 7 days, oldest first.
    var week: [Double] {
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        return (0..<7).reversed().map { back in
            let start = cal.date(byAdding: .day, value: -back, to: today)!.timeIntervalSince1970
            return savedLog.filter { $0[0] >= start && $0[0] < start + 86400 }.reduce(0) { $0 + $1[1] }
        }
    }
}

// MARK: - Navigation

enum Route: Equatable { case home, category(ToolCategory), tool(String) }

final class MainModel: ObservableObject {
    static let shared = MainModel()
    @Published var route: Route = .home
    @Published var search = ""
    @Published var back: [Route] = []

    func go(_ r: Route) {
        guard r != route else { return }
        back.append(route)
        route = r
        search = ""
        if case .tool(let id) = r { ToolStore.shared.touch(id) }
    }

    func goBack() { if let r = back.popLast() { route = r } }
}

// MARK: - Helpers

// Results go to Downloads (STASH_OUT overrides it for the tool check; a Finder Quick Action saves next to the file).
var outputDir: URL {
    quickActionDir ?? ProcessInfo.processInfo.environment["STASH_OUT"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
}

// "name.ext" in the folder, or "name 2.ext", "name 3.ext"… if taken.
func uniqueURL(_ name: String, _ ext: String, in dir: URL = outputDir) -> URL {
    let fm = FileManager.default
    let suffix = ext.isEmpty ? "" : ".\(ext)"
    var url = dir.appendingPathComponent(name + suffix)
    var n = 2
    while fm.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(name) \(n)\(suffix)"); n += 1 }
    return url
}

func baseName(_ u: URL) -> String { u.deletingPathExtension().lastPathComponent }

func fileSize(_ u: URL) -> Int64 {
    if u.hasDirectoryPath { return folderSize(u) }
    return Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
}

func folderSize(_ u: URL) -> Int64 {
    guard let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
    var total: Int64 = 0
    for case let f as URL in e {
        if let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]), v.isRegularFile == true {
            total += Int64(v.totalFileAllocatedSize ?? 0)
        }
    }
    return total
}

func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
func bytesParts(_ n: Int64) -> (String, String) {
    let parts = bytes(n).split(separator: " ")
    return (String(parts.first ?? ""), parts.count > 1 ? String(parts[1]) : "")
}

func reveal(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }

// The shelf, notch and toasts sit at status-bar level, above a modal panel: drop them under it while it's up.
extension NSSavePanel {
    func runAboveStash() -> NSApplication.ModalResponse {
        let raised = NSApp.windows.filter { $0 !== self && $0.level > .modalPanel }
        let levels = raised.map(\.level)
        raised.forEach { $0.level = .normal }
        defer { zip(raised, levels).forEach { $0.level = $1 } }
        return runModal()
    }
}

struct ToolError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

// Runs blocking work off the main thread.
func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
    try await Task.detached(priority: .userInitiated) { try work() }.value
}

// Runs a command-line tool and returns its exit code and combined output.
@discardableResult
func shell(_ exe: String, _ args: [String]) async -> (code: Int32, out: String) {
    await Task.detached {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }.value
}

// Runs AppleScript via osascript (async, so the UI stays responsive).
func appleScript(_ source: String) async -> (code: Int32, out: String) { await shell("/usr/bin/osascript", ["-e", source]) }

func copyToClipboard(_ s: String, concealed: Bool = false) {
    fillPasteboard { pb in
        pb.setString(s, forType: .string)
        // Tells clipboard managers (including ours) not to keep it.
        if concealed { pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
    }
}

// MARK: - UI kit (Toolbox look: dark rounded cards, big numbers, one blue action)

let windowBG = Color(red: 0.075, green: 0.078, blue: 0.09)
let cardBG = Color(white: 0.135)

struct CardBox<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(cardBG, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.06)))
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase) }
}

struct PrimaryButton: View {
    let title: String
    var symbol: String? = nil
    var disabled = false
    var tint: Color = .accentColor
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16).frame(height: 32)
            .frame(maxWidth: .infinity)
            .background(disabled ? Color.white.opacity(0.08) : tint, in: Capsule())
            .foregroundStyle(disabled ? Color.white.opacity(0.35) : .white)
        }
        .buttonStyle(.plain).disabled(disabled)
    }
}

struct SecondaryButton: View {
    let title: String
    var symbol: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12).frame(height: 26)
            .background(.white.opacity(0.1), in: Capsule())
        }.buttonStyle(.plain)
    }
}

struct StatCard: View {
    let label: String
    let value: String
    var unit = ""
    var caption = ""
    var tint: Color = .accentColor
    var body: some View {
        CardBox {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(tint).frame(width: 6, height: 6)
                    Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(size: 36, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                    Text(unit).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                if !caption.isEmpty { Text(caption).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }
            }
        }
    }
}

struct ToolIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 36
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [color, color.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white))
    }
}

struct ToolHeader: View {
    let tool: Tool
    @ObservedObject var store = ToolStore.shared
    var body: some View {
        HStack(spacing: 12) {
            ToolIcon(symbol: tool.symbol, color: tool.category.color, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(tool.category.rawValue) · \(tool.summary)").font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text(tool.name).font(.system(size: 24, weight: .bold))
                    let added = store.favorites.contains(tool.id)
                    Button { store.toggleFavorite(tool.id); if !added { addedToast(tool.id) } } label: {
                        Label(added ? "In Shortcuts" : "Add to Shortcuts", systemImage: added ? "checkmark" : "plus")
                            .font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 10).frame(height: 24)
                            .background(added ? Color.accentColor.opacity(0.25) : .white.opacity(0.1), in: Capsule())
                            .foregroundStyle(added ? Color.accentColor : .primary)
                    }.buttonStyle(.plain).help("Shortcuts live in the shelf — open them with \(shortcutsHotkeyLabel)")
                }
            }
            Spacer()
        }
    }
}

// Segmented options in the Toolbox style.
struct Segmented<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let (v, label) = options[i]
                Button { selection = v } label: {
                    Text(label).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 26)
                        .background(selection == v ? Color.white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(selection == v ? .primary : .secondary)
                }.buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct OptionRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            content
        }
    }
}

// MARK: - Drop zone

struct FileDrop: View {
    @Binding var files: [URL]
    let types: [UTType]
    var multiple = true
    var prompt = "Drop files here"
    @State private var targeted = false

    var body: some View {
        Group {
            if files.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.doc").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                    Text(prompt).font(.system(size: 14, weight: .medium))
                    Text(typesLabel).font(.system(size: 11)).foregroundStyle(.secondary)
                    SecondaryButton(title: "Choose…", action: choose)
                }
                .frame(maxWidth: .infinity, minHeight: 190)
                .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(targeted ? 0.06 : 0.02)))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(targeted ? Color.accentColor : .white.opacity(0.15)))
            } else {
                CardBox(padding: 10) {
                    VStack(spacing: 2) {
                        ForEach(Array(files.enumerated()), id: \.element) { i, f in
                            HStack(spacing: 10) {
                                if multiple, files.count > 1 {
                                    Button { files.swapAt(i, i - 1) } label: { Image(systemName: "arrow.up") }
                                        .buttonStyle(.plain).foregroundStyle(i == 0 ? Color.clear : .secondary).disabled(i == 0).help("Move up")
                                }
                                Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 26, height: 26)
                                Text(f.lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if !f.hasDirectoryPath { Text(bytes(fileSize(f))).font(.system(size: 11)).foregroundStyle(.secondary) }
                                Button { files.removeAll { $0 == f } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 4)
                        }
                        HStack {
                            if multiple { SecondaryButton(title: "Add More…", symbol: "plus", action: choose) }
                            Spacer()
                            SecondaryButton(title: "Clear") { files = [] }
                        }.padding(.top, 6)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, lineWidth: targeted ? 2 : 0))
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, accepts(url) else { return }
                    DispatchQueue.main.async {
                        if !multiple { files = [] }
                        if !files.contains(url) { files.append(url) }
                    }
                }
            }
            return true
        }
    }

    var typesLabel: String {
        if types.contains(.item) { return "" } // the prompt says what fits
        return types.compactMap { $0.preferredFilenameExtension?.uppercased() ?? $0.localizedDescription }.prefix(6).joined(separator: ", ")
    }

    func accepts(_ url: URL) -> Bool {
        if url.hasDirectoryPath {
            if let t = UTType(filenameExtension: url.pathExtension), t.conforms(to: .package), types.contains(where: { t.conforms(to: $0) }) { return true }
            return types.contains(.folder) || types.contains(.directory)
        }
        guard let t = UTType(filenameExtension: url.pathExtension) else { return types.contains(.data) || types.contains(.item) }
        return types.contains { t.conforms(to: $0) }
    }

    func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = types
        p.allowsMultipleSelection = multiple
        p.canChooseDirectories = types.contains(.folder) || types.contains(.directory)
        p.canChooseFiles = !(types == [.folder])
        NSApp.activate()
        if p.runAboveStash() == .OK { files = multiple ? files + p.urls.filter { !files.contains($0) } : Array(p.urls.prefix(1)) }
    }
}

// MARK: - Generic "drop files → options → run → results" screen

struct FileResult: Identifiable {
    let id = UUID()
    let output: URL
    let before: Int64
    let after: Int64
    var savedPercent: Int? { before > 0 && after < before ? Int((1 - Double(after) / Double(before)) * 100) : nil }
}

struct FileTool<Options: View>: View {
    let types: [UTType]
    var multiple = true
    let action: String
    var prompt = "Drop files here"
    var savings = false
    let options: () -> Options
    var each: ((URL) async throws -> URL)?
    var batch: (([URL]) async throws -> [URL])?
    var ready: ([URL]) -> Bool = { !$0.isEmpty }

    @State private var files: [URL] = []
    @State private var results: [FileResult] = []
    @State private var running = false
    @State private var progress = 0.0
    @State private var error: String?

    init(types: [UTType], multiple: Bool = true, action: String, prompt: String = "Drop files here", savings: Bool = false,
         ready: @escaping ([URL]) -> Bool = { !$0.isEmpty },
         @ViewBuilder options: @escaping () -> Options,
         each: ((URL) async throws -> URL)? = nil, batch: (([URL]) async throws -> [URL])? = nil) {
        self.types = types; self.multiple = multiple; self.action = action; self.prompt = prompt; self.savings = savings
        self.ready = ready; self.options = options; self.each = each; self.batch = batch
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                FileDrop(files: $files, types: types, multiple: multiple, prompt: prompt)
                if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading) }
                if !results.isEmpty { resultsList }
            }
            VStack(spacing: 12) {
                let opts = options()
                if !(opts is EmptyView) {
                    CardBox { VStack(alignment: .leading, spacing: 14) { SectionLabel(text: "Options"); opts } }
                }
                if savings, !results.isEmpty { savingsCard }
                if running { ProgressView(value: progress).progressViewStyle(.linear) }
                PrimaryButton(title: running ? "Working…" : action, disabled: running || !ready(files)) { run() }
            }
            .frame(width: 270)
        }
    }

    var resultsList: some View {
        CardBox(padding: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    SectionLabel(text: "Done · saved to \(results.first?.output.deletingLastPathComponent().lastPathComponent ?? "")")
                    Spacer()
                    SecondaryButton(title: "Show in Finder", symbol: "folder") { reveal(results.map(\.output)) }
                }.padding(.horizontal, 6).padding(.bottom, 4)
                ForEach(results) { r in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: r.output.path)).resizable().frame(width: 26, height: 26)
                        Text(r.output.lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if r.before > 0 { Text("\(bytes(r.before)) → \(bytes(r.after))").font(.system(size: 11)).foregroundStyle(.secondary) }
                        if let p = r.savedPercent { Text("−\(p)%").font(.system(size: 11, weight: .bold)).foregroundStyle(.green) }
                        Button { reveal([r.output]) } label: { Image(systemName: "magnifyingglass.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .onDrag { NSItemProvider(contentsOf: r.output) ?? NSItemProvider() }
                }
            }
        }
    }

    var savingsCard: some View {
        let before = results.map(\.before).reduce(0, +), after = results.map(\.after).reduce(0, +)
        let (v, u) = bytesParts(max(0, before - after))
        return StatCard(label: "Saved", value: v, unit: u, caption: "\(bytes(before)) → \(bytes(after)) across \(results.count) file\(results.count == 1 ? "" : "s")", tint: .green)
    }

    func run() {
        running = true; error = nil; results = []; progress = 0
        let inputs = files
        Task {
            do {
                if let batch {
                    let outs = try await batch(inputs)
                    let before = try await offMain { inputs.map(fileSize).reduce(0, +) }
                    for o in outs { results.append(FileResult(output: o, before: outs.count == 1 ? before : 0, after: try await offMain { fileSize(o) })) }
                } else if let each {
                    // One file that can't be done doesn't stop the rest; each problem is listed.
                    var problems: [String] = []
                    for (i, f) in inputs.enumerated() {
                        do {
                            let out = try await each(f)
                            let (b, a) = try await offMain { (fileSize(f), fileSize(out)) }
                            results.append(FileResult(output: out, before: out == f ? 0 : b, after: a))
                        } catch { problems.append(error.localizedDescription) }
                        progress = Double(i + 1) / Double(inputs.count)
                    }
                    if !problems.isEmpty { self.error = problems.joined(separator: "\n") }
                }
                if savings { ToolStore.shared.recordSaved(results.map { max(0, $0.before - $0.after) }.reduce(0, +)) }
            } catch {
                self.error = error.localizedDescription
            }
            running = false
        }
    }
}

extension FileTool where Options == EmptyView {
    init(types: [UTType], multiple: Bool = true, action: String, prompt: String = "Drop files here", savings: Bool = false,
         ready: @escaping ([URL]) -> Bool = { !$0.isEmpty },
         each: ((URL) async throws -> URL)? = nil, batch: (([URL]) async throws -> [URL])? = nil) {
        self.init(types: types, multiple: multiple, action: action, prompt: prompt, savings: savings, ready: ready, options: { EmptyView() }, each: each, batch: batch)
    }
}

// MARK: - Generic "text in → text out" screen

struct TextTool<Options: View>: View {
    var placeholder = "Paste or type here"
    let options: () -> Options
    let transform: (String) -> String
    var outputFont: Font = .system(size: 12.5, design: .monospaced)
    @State private var input = ""

    init(placeholder: String = "Paste or type here", outputFont: Font = .system(size: 12.5, design: .monospaced),
         @ViewBuilder options: @escaping () -> Options, transform: @escaping (String) -> String) {
        self.placeholder = placeholder; self.outputFont = outputFont; self.options = options; self.transform = transform
    }

    var body: some View {
        let output = transform(input)
        VStack(alignment: .leading, spacing: 12) {
            let opts = options()
            if !(opts is EmptyView) { CardBox(padding: 12) { opts } }
            HStack(alignment: .top, spacing: 14) {
                CardBox(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SectionLabel(text: "Input")
                            Spacer()
                            SecondaryButton(title: "Paste", symbol: "doc.on.clipboard") { input = NSPasteboard.general.string(forType: .string) ?? input }
                            SecondaryButton(title: "Clear") { input = "" }
                        }
                        ZStack(alignment: .topLeading) {
                            if input.isEmpty { Text(placeholder).foregroundStyle(.tertiary).padding(.top, 1).padding(.leading, 5) }
                            TextEditor(text: $input).font(.system(size: 12.5, design: .monospaced)).scrollContentBackground(.hidden)
                        }
                        .frame(minHeight: 320)
                    }
                }
                CardBox(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SectionLabel(text: "Output")
                            Spacer()
                            SecondaryButton(title: "Copy", symbol: "doc.on.doc") { copyToClipboard(output) }
                        }
                        ScrollView {
                            Text(output).font(outputFont).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                        .frame(minHeight: 320)
                    }
                }
            }
        }
    }
}

extension TextTool where Options == EmptyView {
    init(placeholder: String = "Paste or type here", outputFont: Font = .system(size: 12.5, design: .monospaced), transform: @escaping (String) -> String) {
        self.init(placeholder: placeholder, outputFont: outputFont, options: { EmptyView() }, transform: transform)
    }
}

// A row of "label — value — copy" lines, used by several tools.
struct ValueRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(value).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button { copyToClipboard(value) } label: { Image(systemName: "doc.on.doc").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(.secondary).help("Copy")
        }
        .padding(.vertical, 5)
    }
}
