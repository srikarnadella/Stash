// File and Mac utilities. Anything that removes files moves them to the Trash (except Empty Trash, which asks first).
import AppKit
import SwiftUI
import CryptoKit
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import CoreWLAN
import CoreLocation
import CoreImage
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

let fileTools: [Tool] = [
    Tool(id: "duplicates", name: "Find Duplicates", category: .files, symbol: "doc.on.doc.fill", summary: "Find identical files and clear the extras",
         keywords: "duplicate copies same space", view: { AnyView(DuplicatesTool()) }),
    Tool(id: "zip", name: "Zip & Unzip", category: .files, symbol: "doc.zipper", summary: "Compress files into a .zip, or open one",
         keywords: "archive compress extract unzip", view: { AnyView(ZipTool()) }),
    Tool(id: "organize-downloads", name: "Organize Downloads", category: .files, symbol: "tray.full", summary: "Sort Downloads into tidy folders",
         keywords: "clean tidy sort downloads folders", view: { AnyView(OrganizeDownloadsTool()) }),
    Tool(id: "file-tray", name: "File Tray", category: .files, symbol: "tray.and.arrow.down.fill", summary: "Park files in the notch, then drag them out or AirDrop them",
         keywords: "shelf dropzone airdrop notch hold drag later", quick: { Notch.shared.openPinned() }, view: { AnyView(FileTrayTool()) }),
]

let macTools: [Tool] = [
    Tool(id: "network-speed", name: "Network Speed Test", category: .mac, symbol: "speedometer", summary: "Download, upload and responsiveness",
         keywords: "internet wifi speed bandwidth", view: { AnyView(NetworkSpeedTool()) }),
    Tool(id: "disk-speed", name: "Disk Speed Test", category: .mac, symbol: "internaldrive", summary: "How fast your drives read and write",
         keywords: "ssd drive benchmark", view: { AnyView(DiskSpeedTool()) }),
    Tool(id: "display-control", name: "Display Control", category: .mac, symbol: "display", summary: "Brightness and resolution for every display",
         keywords: "brightness resolution monitor screen scale", view: { AnyView(DisplayTool()) }),
    Tool(id: "clipboard-history", name: "Clipboard History", category: .mac, symbol: "doc.on.clipboard", summary: "Everything you've copied, in the shelf",
         keywords: "clipboard paste history shelf", quick: { (NSApp.delegate as? AppDelegate)?.show() }, view: { AnyView(ClipboardInfoTool()) }),
    Tool(id: "battery", name: "Battery Health", category: .mac, symbol: "battery.75percent", summary: "Capacity, cycles and temperature",
         keywords: "battery health cycles capacity", view: { AnyView(BatteryTool()) }),
    Tool(id: "clean-keyboard", name: "Clean Keyboard", category: .mac, symbol: "keyboard", summary: "Lock the keys so you can wipe them",
         keywords: "lock wipe clean keyboard", quick: { KeyboardCleaner.shared.start() }, view: { AnyView(CleanKeyboardTool()) }),
    Tool(id: "fix-damaged", name: "Fix “App Is Damaged”", category: .mac, symbol: "bandage", summary: "Open apps macOS wrongly calls damaged",
         keywords: "gatekeeper quarantine damaged can't be opened", view: { AnyView(FixDamagedTool()) }),
    Tool(id: "storage", name: "Storage Explorer", category: .mac, symbol: "externaldrive.badge.questionmark", summary: "See what's filling your disk",
         keywords: "disk space hogs cleanup storage", view: { AnyView(StorageTool()) }),
    Tool(id: "stay-awake", name: "Stay Awake", category: .mac, symbol: "cup.and.saucer.fill", summary: "Keep your Mac from sleeping",
         keywords: "caffeinate awake sleep amphetamine", quick: { Caffeine.shared.toggle() }, view: { AnyView(StayAwakeTool()) }),
    Tool(id: "wifi-qr", name: "Wi-Fi QR Code", category: .mac, symbol: "qrcode", summary: "Share your Wi-Fi with a QR code",
         keywords: "wifi password qr share network", view: { AnyView(WiFiQRTool()) }),
    Tool(id: "uninstall", name: "Uninstall App", category: .mac, symbol: "trash.square", summary: "Remove an app and its leftovers",
         keywords: "uninstall remove delete app leftovers", view: { AnyView(UninstallTool()) }),
    Tool(id: "empty-trash", name: "Empty Trash", category: .mac, symbol: "trash.fill", summary: "Empty the Finder Trash, after asking",
         keywords: "empty trash bin delete clear finder", quick: { emptyTrash() }, view: { AnyView(EmptyTrashTool()) }),
    Tool(id: "eject", name: "Eject Disks", category: .mac, symbol: "eject.fill", summary: "Safely eject every external drive",
         keywords: "eject usb drive unmount", quick: { ejectAll() }, view: { AnyView(EjectTool()) }),
]

// MARK: - Shared

func trash(_ urls: [URL]) -> (moved: Int, failed: [String]) {
    var moved = 0, failed: [String] = []
    for u in urls {
        do { try FileManager.default.trashItem(at: u, resultingItemURL: nil); moved += 1 } catch { failed.append(u.lastPathComponent) }
    }
    return (moved, failed)
}

func modified(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }

// MARK: - Duplicates

struct DupGroup: Identifiable {
    let id = UUID()
    let size: Int64
    var files: [URL]
}

func findDuplicates(in roots: [URL], status: @escaping (String) -> Void) throws -> [DupGroup] {
    var bySize: [Int64: [URL]] = [:]
    var scanned = 0
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
    for root in roots {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
        for case let f as URL in e {
            guard let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, let s = v.fileSize, s > 0 else { continue }
            bySize[Int64(s), default: []].append(f)
            scanned += 1
            if scanned % 500 == 0 { status("Looked at \(scanned) files…") }
        }
    }
    var groups: [DupGroup] = []
    let candidates = bySize.filter { $0.value.count > 1 }
    for (n, (size, files)) in candidates.enumerated() {
        status("Comparing \(n + 1) of \(candidates.count) possible matches…")
        var byHash: [String: [URL]] = [:]
        for f in files { if let h = try? hashes(ofFile: f).sha256 { byHash[h, default: []].append(f) } }
        for same in byHash.values where same.count > 1 { groups.append(DupGroup(size: size, files: same.sorted { modified($0) < modified($1) })) }
    }
    return groups.sorted { $0.size * Int64($0.files.count - 1) > $1.size * Int64($1.files.count - 1) }
}

struct DuplicatesTool: View {
    @State private var folders: [URL] = []
    @State private var groups: [DupGroup] = []
    @State private var marked: Set<URL> = []
    @State private var status = ""
    @State private var scanning = false
    @State private var scanned = false

    var markedBytes: Int64 { groups.flatMap { g in g.files.filter { marked.contains($0) }.map { _ in g.size } }.reduce(0, +) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                FileDrop(files: $folders, types: [.folder], prompt: "Drop folders to search")
                if !status.isEmpty { Text(status).font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(groups) { g in
                    CardBox(padding: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(g.files.count) copies · \(bytes(g.size)) each").font(.system(size: 12, weight: .semibold))
                            ForEach(g.files, id: \.self) { f in
                                HStack(spacing: 8) {
                                    Toggle("", isOn: Binding(get: { marked.contains(f) }, set: { if $0 { marked.insert(f) } else { marked.remove(f) } })).labelsHidden()
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 20, height: 20)
                                    Text(f.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 11.5)).lineLimit(1).truncationMode(.head)
                                    Spacer()
                                    Text(modified(f).formatted(date: .abbreviated, time: .omitted)).font(.system(size: 11)).foregroundStyle(.secondary)
                                    Button { reveal([f]) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            VStack(spacing: 12) {
                PrimaryButton(title: scanning ? "Searching…" : "Find Duplicates", symbol: "magnifyingglass", disabled: scanning || folders.isEmpty) { scan() }
                if scanned {
                    let (v, u) = bytesParts(markedBytes)
                    StatCard(label: "Selected extras", value: v, unit: u, caption: "\(marked.count) files · the oldest copy of each is kept unselected", tint: .orange)
                    PrimaryButton(title: "Move \(marked.count) to Trash", symbol: "trash", disabled: marked.isEmpty, tint: .red) {
                        let r = trash(Array(marked))
                        status = "Moved \(r.moved) files to the Trash." + (r.failed.isEmpty ? "" : " Couldn't move: \(r.failed.joined(separator: ", "))")
                        groups = groups.map { var g = $0; g.files.removeAll { marked.contains($0) }; return g }.filter { $0.files.count > 1 }
                        marked = []
                    }
                }
            }
            .frame(width: 270)
        }
    }

    func scan() {
        scanning = true; groups = []; marked = []; status = "Starting…"
        let roots = folders
        Task {
            let found = (try? await offMain { try findDuplicates(in: roots) { s in DispatchQueue.main.async { status = s } } }) ?? []
            groups = found
            marked = Set(found.flatMap { $0.files.dropFirst() })
            status = found.isEmpty ? "No duplicates found." : "Found \(found.count) sets of identical files."
            scanning = false; scanned = true
        }
    }
}

// MARK: - Zip

struct ZipTool: View {
    var body: some View {
        FileTool(types: [.item, .folder], action: "Zip / Unzip", prompt: "Drop files to zip, or .zip files to open", options: {
            Text("Several files become one Archive.zip. Dropped .zip files are opened into folders. Results go to Downloads.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }, batch: { files in
            if files.allSatisfy({ $0.pathExtension.lowercased() == "zip" }) {
                var outs: [URL] = []
                for z in files {
                    let dir = try newFolder(baseName(z))
                    let r = await shell("/usr/bin/ditto", ["-x", "-k", z.path, dir.path])
                    guard r.code == 0 else { throw ToolError("Couldn't open \(z.lastPathComponent): \(r.out)") }
                    outs.append(dir)
                }
                return outs
            }
            return [try await zipItems(files)]
        })
    }
}

// One file becomes Name.zip; several become Archive.zip. Shared by Zip & Unzip and the file tray.
func zipItems(_ files: [URL]) async throws -> URL {
    let out = uniqueURL(files.count == 1 ? files[0].deletingPathExtension().lastPathComponent : "Archive", "zip")
    if files.count == 1 {
        let r = await shell("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", files[0].path, out.path])
        guard r.code == 0 else { throw ToolError(r.out) }
    } else {
        // ditto zips one item, so gather everything into a temporary folder first.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("stash-zip-\(UUID().uuidString)/\(baseName(out))")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }
        for f in files { try FileManager.default.copyItem(at: f, to: tmp.appendingPathComponent(f.lastPathComponent)) }
        let r = await shell("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", tmp.path, out.path])
        guard r.code == 0 else { throw ToolError(r.out) }
    }
    return out
}

// MARK: - Organize Downloads

let downloadBuckets: [(String, String, Set<String>)] = [
    ("Images", "photo", ["jpg", "jpeg", "png", "gif", "heic", "webp", "svg", "tif", "tiff", "bmp", "avif"]),
    ("Videos", "film", ["mp4", "mov", "m4v", "avi", "mkv", "webm"]),
    ("Audio", "waveform", ["mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "ogg"]),
    ("Documents", "doc.text", ["pdf", "doc", "docx", "pages", "txt", "rtf", "md", "xls", "xlsx", "numbers", "csv", "ppt", "pptx", "key", "odt", "epub"]),
    ("Archives", "doc.zipper", ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"]),
    ("Installers", "shippingbox", ["dmg", "pkg", "mpkg", "iso"]),
    ("Code", "chevron.left.forwardslash.chevron.right", ["swift", "py", "js", "ts", "json", "html", "css", "sh", "java", "c", "cpp", "h", "rb", "go", "rs", "ipynb", "xml", "yml", "yaml"]),
]

func bucket(for u: URL) -> String {
    let ext = u.pathExtension.lowercased()
    return downloadBuckets.first { $0.2.contains(ext) }?.0 ?? "Other"
}

struct OrganizeDownloadsTool: View {
    @State private var olderThan = 0
    @State private var plan: [URL] = []
    @State private var lastMoves: [(URL, URL)] = []
    @State private var message = ""

    var downloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }
    var names: Set<String> { Set(downloadBuckets.map(\.0) + ["Other"]) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(downloadBuckets.map { ($0.0, $0.1) } + [("Other", "questionmark.folder")], id: \.0) { name, sym in
                        let n = plan.filter { bucket(for: $0) == name }.count
                        CardBox(padding: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Image(systemName: sym).font(.system(size: 18)).foregroundStyle(ToolCategory.files.color)
                                Text(name).font(.system(size: 13, weight: .semibold))
                                Text("\(n) file\(n == 1 ? "" : "s")").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                        .opacity(n == 0 ? 0.45 : 1)
                    }
                }
                if !message.isEmpty { Text(message).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "Which files")
                        Segmented(options: [(0, "All"), (1, "1 day+"), (7, "1 week+"), (30, "1 month+")], selection: $olderThan)
                        Text("Only loose files at the top of Downloads are moved. Folders are left alone.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                PrimaryButton(title: "Organize \(plan.count) Files", symbol: "tray.and.arrow.down", disabled: plan.isEmpty) { organize() }
                if !lastMoves.isEmpty { SecondaryButton(title: "Undo", symbol: "arrow.uturn.backward") { undo() } }
                SecondaryButton(title: "Open Downloads", symbol: "folder") { NSWorkspace.shared.open(downloads) }
            }
            .frame(width: 270)
        }
        .onAppear(perform: refresh)
        .onChange(of: olderThan) { refresh() }
    }

    func refresh() {
        let items = (try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        let cutoff = Date().addingTimeInterval(-Double(olderThan) * 86400)
        plan = items.filter { u in
            let dir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return !dir && !["download", "crdownload", "part"].contains(u.pathExtension.lowercased()) && (olderThan == 0 || modified(u) < cutoff)
        }
    }

    func organize() {
        var moves: [(URL, URL)] = []
        for f in plan {
            let dir = downloads.appendingPathComponent(bucket(for: f))
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = uniqueURL(baseName(f), f.pathExtension, in: dir)
            if (try? FileManager.default.moveItem(at: f, to: dest)) != nil { moves.append((f, dest)) }
        }
        lastMoves = moves
        message = "Moved \(moves.count) files into folders."
        refresh()
    }

    func undo() {
        for (from, to) in lastMoves { try? FileManager.default.moveItem(at: to, to: from) }
        message = "Put \(lastMoves.count) files back."
        lastMoves = []
        refresh()
    }
}

// MARK: - Network speed (Apple's networkQuality — contacts Apple's test servers)

struct SpeedResult { var down = 0.0, up = 0.0, rpm = 0.0, latency = 0.0 }

struct NetworkSpeedTool: View {
    @State private var running = false
    @State private var result: SpeedResult?
    @State private var error: String?
    @AppStorage("speedHistory") private var history = "" // "time,down,up" lines

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 28) {
                VStack(spacing: 16) {
                    ZStack {
                        Circle().trim(from: 0.15, to: 0.85).stroke(.white.opacity(0.08), style: StrokeStyle(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(90))
                        Circle().trim(from: 0.15, to: 0.15 + 0.7 * min(1, (result?.down ?? 0) / 1000))
                            .stroke(Color.cyan, style: StrokeStyle(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(90))
                            .animation(.easeOut(duration: 0.8), value: result?.down)
                        VStack(spacing: 0) {
                            if running { ProgressView() } else {
                                Text(result.map { String(format: "%.0f", $0.down) } ?? "–").font(.system(size: 54, weight: .semibold, design: .rounded))
                                Text("Mbps down").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 230, height: 230)
                    Text(running ? "Testing… this takes about 20 seconds." : verdict).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
                }
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 12) {
                StatCard(label: "Upload", value: result.map { String(format: "%.0f", $0.up) } ?? "–", unit: "Mbps", tint: .purple)
                StatCard(label: "Responsiveness", value: result.map { $0.rpm >= 1000 ? "High" : $0.rpm >= 200 ? "Medium" : "Low" } ?? "–",
                         caption: "How well calls and games hold up while the line is busy", tint: .green)
                StatCard(label: "Latency", value: result.map { String(format: "%.0f", $0.latency) } ?? "–", unit: "ms", tint: .orange)
                PrimaryButton(title: running ? "Testing…" : "Run Test", symbol: "speedometer", disabled: running) { run() }
                Text("Uses macOS's built-in networkQuality test, which talks to Apple's servers.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 270)
        }
    }

    var verdict: String {
        guard let r = result else { return "Measures your connection with Apple's own test." }
        return r.down >= 100 ? "Fast enough for 4K streaming and big downloads." : r.down >= 25 ? "Good for HD streaming and video calls." : "Fine for browsing; video may struggle."
    }

    func run() {
        running = true; error = nil
        Task {
            let r = await shell("/usr/bin/networkQuality", ["-c"])
            if let obj = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any] {
                let num = { (k: String) in (obj[k] as? NSNumber)?.doubleValue ?? 0 }
                result = SpeedResult(down: num("dl_throughput") / 1e6, up: num("ul_throughput") / 1e6,
                                     rpm: num("responsiveness") > 0 ? num("responsiveness") : num("dl_responsiveness"), latency: num("base_rtt"))
            } else {
                error = "The test didn't finish. Are you online?"
            }
            running = false
        }
    }
}

// MARK: - Disk speed

func diskSpeed(in dir: URL, megabytes: Int) throws -> (write: Double, read: Double) {
    let path = dir.appendingPathComponent(".stash-speedtest-\(UUID().uuidString)").path
    defer { unlink(path) }
    let chunk = 8 << 20
    let buf = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
    defer { buf.deallocate() }
    arc4random_buf(buf, chunk)
    let count = megabytes * (1 << 20) / chunk
    var fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
    guard fd >= 0 else { throw ToolError("Can't write to \(dir.lastPathComponent)") }
    _ = fcntl(fd, F_NOCACHE, 1) // measure the drive, not the memory cache
    var t = Date()
    for _ in 0..<count { guard write(fd, buf, chunk) == chunk else { close(fd); throw ToolError("Not enough free space") } }
    _ = fcntl(fd, F_FULLFSYNC)
    close(fd)
    let w = Double(megabytes) / Date().timeIntervalSince(t)
    fd = open(path, O_RDONLY)
    _ = fcntl(fd, F_NOCACHE, 1)
    t = Date()
    while read(fd, buf, chunk) > 0 {}
    close(fd)
    return (w, Double(megabytes) / Date().timeIntervalSince(t))
}

func volumes() -> [URL] {
    FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey, .volumeIsReadOnlyKey], options: [.skipHiddenVolumes])?
        .filter { (try? $0.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) != true } ?? []
}

func volumeName(_ u: URL) -> String { (try? u.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? u.lastPathComponent }

struct DiskSpeedTool: View {
    @State private var volume = URL(fileURLWithPath: "/")
    @State private var size = 1024
    @State private var running = false
    @State private var result: (write: Double, read: Double)?
    @State private var error: String?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    StatCard(label: "Write", value: result.map { String(format: "%.0f", $0.write) } ?? "–", unit: "MB/s", tint: .orange)
                    StatCard(label: "Read", value: result.map { String(format: "%.0f", $0.read) } ?? "–", unit: "MB/s", tint: .cyan)
                }
                CardBox {
                    Text(result.map { r in
                        r.read > 2500 ? "Very fast — a modern internal SSD." : r.read > 800 ? "Fast — great for editing video." :
                            r.read > 300 ? "Good — a typical external SSD." : "Slow — likely a USB stick or hard drive."
                    } ?? "Writes a test file, reads it back, then deletes it. Caching is turned off so you see the real drive speed.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        OptionRow(label: "Drive") {
                            Picker("", selection: $volume) { ForEach(volumes(), id: \.self) { Text(volumeName($0)).tag($0) } }.labelsHidden()
                        }
                        OptionRow(label: "Test size") { Segmented(options: [(512, "512 MB"), (1024, "1 GB"), (4096, "4 GB")], selection: $size) }
                    }
                }
                PrimaryButton(title: running ? "Testing…" : "Test Speed", symbol: "gauge.with.dots.needle.67percent", disabled: running) {
                    running = true; error = nil
                    let v = volume.path == "/" ? FileManager.default.temporaryDirectory : volume, mb = size
                    Task {
                        do { result = try await offMain { try diskSpeed(in: v, megabytes: mb) } } catch { self.error = error.localizedDescription }
                        running = false
                    }
                }
                if running { ProgressView().controlSize(.small) }
            }
            .frame(width: 270)
        }
    }
}

// MARK: - Display control

private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
private let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

// Built-in display brightness (Apple's DisplayServices — the same thing the brightness keys use).
func displayBrightness(_ id: CGDirectDisplayID) -> Float? {
    guard let sym = dlsym(displayServices, "DisplayServicesGetBrightness") else { return nil }
    var v: Float = 0
    return unsafeBitCast(sym, to: GetBrightness.self)(id, &v) == 0 ? v : nil
}

func setDisplayBrightness(_ id: CGDirectDisplayID, _ v: Float) {
    guard let sym = dlsym(displayServices, "DisplayServicesSetBrightness") else { return }
    _ = unsafeBitCast(sym, to: SetBrightness.self)(id, v)
}

struct DisplayMode: Hashable {
    let width: Int, height: Int, hiDPI: Bool
    let mode: CGDisplayMode
    static func == (a: Self, b: Self) -> Bool { a.width == b.width && a.height == b.height && a.hiDPI == b.hiDPI }
    func hash(into h: inout Hasher) { h.combine(width); h.combine(height); h.combine(hiDPI) }
}

func displayModes(_ id: CGDirectDisplayID) -> [DisplayMode] {
    let all = (CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode]) ?? []
    var seen: [DisplayMode] = []
    for m in all where m.isUsableForDesktopGUI() {
        let d = DisplayMode(width: m.width, height: m.height, hiDPI: m.pixelWidth > m.width, mode: m)
        if !seen.contains(d) { seen.append(d) }
    }
    return seen.sorted { ($0.hiDPI ? 1 : 0, $0.width) > ($1.hiDPI ? 1 : 0, $1.width) }
}

struct DisplayCard: View {
    let screen: NSScreen
    @State private var level: Float = 0.5
    @State private var hasBrightness = false
    @State private var modes: [DisplayMode] = []
    @State private var current: DisplayMode?

    var id: CGDirectDisplayID { (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }

    var body: some View {
        CardBox(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: CGDisplayIsBuiltin(id) != 0 ? "laptopcomputer" : "display").font(.system(size: 22))
                    VStack(alignment: .leading) {
                        Text(screen.localizedName).font(.system(size: 15, weight: .semibold))
                        Text("\(Int(screen.frame.width)) × \(Int(screen.frame.height)) · \(Int(screen.maximumFramesPerSecond)) Hz").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                if hasBrightness {
                    OptionRow(label: "Brightness: \(Int(level * 100))%") {
                        HStack {
                            Image(systemName: "sun.min")
                            Slider(value: $level, in: 0...1).onChange(of: level) { setDisplayBrightness(id, level) }
                            Image(systemName: "sun.max.fill")
                        }
                    }
                } else {
                    Text("Brightness control isn't available for this display.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                OptionRow(label: "Looks like") {
                    Picker("", selection: Binding(get: { current }, set: { m in
                        guard let m else { return }
                        var cfg: CGDisplayConfigRef?
                        CGBeginDisplayConfiguration(&cfg)
                        CGConfigureDisplayWithDisplayMode(cfg, id, m.mode, nil)
                        CGCompleteDisplayConfiguration(cfg, .permanently)
                        current = m
                    })) {
                        ForEach(modes, id: \.self) { m in Text("\(m.width) × \(m.height)\(m.hiDPI ? "" : " (low resolution)")").tag(Optional(m)) }
                    }.labelsHidden()
                }
            }
        }
        .onAppear {
            if let b = displayBrightness(id) { level = b; hasBrightness = true }
            modes = displayModes(id)
            if let cur = CGDisplayCopyDisplayMode(id) { current = modes.first { $0.width == cur.width && $0.height == cur.height && $0.hiDPI == (cur.pixelWidth > cur.width) } }
        }
    }
}

struct DisplayTool: View {
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 14)], spacing: 14) {
            ForEach(NSScreen.screens, id: \.self) { DisplayCard(screen: $0) }
        }
    }
}

// MARK: - Clipboard history (lives in the shelf)

struct ClipboardInfoTool: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your clipboard history lives in the shelf").font(.system(size: 18, weight: .semibold))
                    Text("Press \(hotkeyLabel) in any app. Search, filter, preview with Space, ⌘-click to paste several, and run pinned tools from the same place.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    PrimaryButton(title: "Open the Shelf", symbol: "rectangle.topthird.inset.filled") { (NSApp.delegate as? AppDelegate)?.show() }.frame(width: 220)
                }
            }
            VStack(spacing: 12) {
                StatCard(label: "Clips saved", value: "\(store.clips.count)")
                StatCard(label: "Favorites", value: "\(store.clips.filter(\.pinned).count)", tint: .yellow)
            }
            .frame(width: 270)
        }
    }
}

// MARK: - Battery

func batteryInfo() -> [String: Any]? {
    let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard svc != 0 else { return nil }
    defer { IOObjectRelease(svc) }
    var props: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
    return props?.takeRetainedValue() as? [String: Any]
}

struct BatteryTool: View {
    @State private var info = batteryInfo()

    func int(_ k: String) -> Int? { (info?[k] as? NSNumber)?.intValue }

    var body: some View {
        if info == nil {
            CardBox { Text("This Mac doesn't have a battery.").foregroundStyle(.secondary) }
        } else {
            let design = int("DesignCapacity") ?? 0, maxCap = int("AppleRawMaxCapacity") ?? int("NominalChargeCapacity") ?? 0
            let health = design > 0 ? Int(Double(maxCap) / Double(design) * 100) : 0
            let cycles = int("CycleCount") ?? 0, designCycles = int("DesignCycleCount9C") ?? 1000
            let charge = int("CurrentCapacity") ?? 0, temp = Double(int("Temperature") ?? 0) / 100
            let charging = (info?["IsCharging"] as? Bool) == true, plugged = (info?["ExternalConnected"] as? Bool) == true
            let watts = ((info?["AdapterDetails"] as? [String: Any])?["Watts"] as? NSNumber)?.intValue
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    StatCard(label: "Health", value: "\(min(health, 100))", unit: "%", caption: health >= 80 ? "Normal — holds most of its original charge" : "Service recommended",
                             tint: health >= 80 ? .green : .orange)
                    StatCard(label: "Cycles", value: "\(cycles)", unit: "of \(designCycles)", caption: "Designed for about \(designCycles) full charges", tint: .blue)
                    StatCard(label: "Charge", value: "\(charge)", unit: "%", caption: charging ? "Charging" : plugged ? "Plugged in, not charging" : "On battery", tint: .mint)
                    StatCard(label: "Temperature", value: String(format: "%.1f", temp), unit: "°C", caption: temp < 35 ? "Cool" : temp < 45 ? "Warm" : "Hot", tint: .orange)
                    StatCard(label: "Capacity", value: "\(maxCap)", unit: "mAh", caption: "New, it held \(design) mAh", tint: .purple)
                    if let watts { StatCard(label: "Power adapter", value: "\(watts)", unit: "W", tint: .gray) }
                }
                SecondaryButton(title: "Refresh", symbol: "arrow.clockwise") { info = batteryInfo() }
            }
        }
    }
}

// MARK: - Clean keyboard

final class KeyboardCleaner {
    static let shared = KeyboardCleaner()
    private var windows: [NSWindow] = []
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    func start() {
        guard windows.isEmpty else { return }
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .black
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: CleanOverlay { KeyboardCleaner.shared.stop() })
            w.setFrame(screen.frame, display: true)
            w.makeKeyAndOrderFront(nil)
            windows.append(w)
        }
        NSApp.activate()
        // Swallow every key press (including media keys) system-wide. Needs Accessibility; without it only our window gets the keys.
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue) | (1 << 14))
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                callback: { _, _, _, _ in nil }, userInfo: nil)
        if let tap {
            source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

struct CleanOverlay: View {
    let done: () -> Void
    @State private var left = 90
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "keyboard").font(.system(size: 80, weight: .ultraLight))
            Text("Keyboard locked").font(.system(size: 34, weight: .bold))
            Text("Wipe away. Unlocks automatically in \(left) s, or click Done.").font(.system(size: 16)).foregroundStyle(.secondary)
            Button(action: done) { Text("Done").font(.system(size: 16, weight: .semibold)).padding(.horizontal, 34).frame(height: 44).background(.white, in: Capsule()).foregroundStyle(.black) }
                .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in left -= 1; if left <= 0 { done() } }
    }
}

struct CleanKeyboardTool: View {
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 28) {
                VStack(spacing: 14) {
                    Image(systemName: "keyboard").font(.system(size: 60, weight: .ultraLight))
                    Text("Locks every key — including volume and brightness — so you can wipe the keyboard without typing gibberish. The screen goes black; click Done or wait 90 seconds.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, minHeight: 240)
            }
            VStack(spacing: 12) {
                PrimaryButton(title: "Lock Keyboard", symbol: "lock.fill") { KeyboardCleaner.shared.start() }
                Text("Uses the Accessibility permission Stash already has for pasting.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 270)
        }
    }
}

// MARK: - Fix "app is damaged"

struct FixDamagedTool: View {
    @State private var resign = false
    var body: some View {
        FileTool(types: [.applicationBundle], action: "Fix Apps", prompt: "Drop the app that won't open", options: {
            Label("Only for apps you trust. This removes the download warning macOS attaches, so Gatekeeper stops blocking the app.",
                  systemImage: "exclamationmark.shield.fill").font(.system(size: 12)).foregroundStyle(.orange)
            Toggle("Also re-sign the app (if it still won't open)", isOn: $resign)
        }, each: { app in
            let path = app.path
            var r = await shell("/usr/bin/xattr", ["-dr", "com.apple.quarantine", path])
            if r.code != 0 { // owned by another user (e.g. installed by an admin): ask macOS for the password
                r = await appleScript("do shell script \"xattr -dr com.apple.quarantine \" & quoted form of \"\(applescriptPath(path))\" with administrator privileges")
                guard r.code == 0 else { throw ToolError("Couldn't fix \(app.lastPathComponent): \(r.out)") }
            }
            if resign {
                let s = await shell("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", path])
                guard s.code == 0 else { throw ToolError("Re-signing failed: \(s.out)") }
            }
            return app
        })
    }
}

// MARK: - Storage explorer

struct Hog: Identifiable {
    let id: String
    let name: String
    let detail: String
    let symbol: String
    let path: String
    var cleanable = true
    var size: Int64?
}

let hogTemplates: [Hog] = [
    Hog(id: "derived", name: "Xcode build files", detail: "Rebuilt automatically next time you build.", symbol: "hammer", path: "~/Library/Developer/Xcode/DerivedData"),
    Hog(id: "archives", name: "Xcode archives", detail: "Old app builds you archived.", symbol: "archivebox", path: "~/Library/Developer/Xcode/Archives"),
    Hog(id: "sims", name: "iOS Simulators", detail: "Remove unused ones in Xcode › Window › Devices and Simulators.", symbol: "iphone", path: "~/Library/Developer/CoreSimulator/Devices", cleanable: false),
    Hog(id: "caches", name: "App caches", detail: "Apps rebuild these; some feel slower once afterwards.", symbol: "shippingbox", path: "~/Library/Caches"),
    Hog(id: "npm", name: "npm cache", detail: "Downloaded JavaScript packages. Safe to remove.", symbol: "cube.box", path: "~/.npm/_cacache"),
    Hog(id: "docker", name: "Docker", detail: "Images, containers and volumes. Clean up from Docker itself.", symbol: "server.rack", path: "~/Library/Containers/com.docker.docker/Data", cleanable: false),
    Hog(id: "backups", name: "iPhone & iPad backups", detail: "Remove old backups in Finder when a device is connected.", symbol: "iphone.gen3", path: "~/Library/Application Support/MobileSync/Backup", cleanable: false),
    Hog(id: "trash", name: "Trash", detail: "Files you've deleted still use space until you empty the Trash.", symbol: "trash", path: "~/.Trash"),
    Hog(id: "old-downloads", name: "Old downloads", detail: "Files in Downloads you haven't touched in 90 days.", symbol: "tray.and.arrow.down", path: "~/Downloads"),
]

func oldDownloads() -> [URL] {
    let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    let cutoff = Date().addingTimeInterval(-90 * 86400)
    return ((try? FileManager.default.contentsOfDirectory(at: dl, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? [])
        .filter { modified($0) < cutoff }
}

func hogItems(_ h: Hog) -> [URL] {
    if h.id == "old-downloads" { return oldDownloads() }
    let u = URL(fileURLWithPath: (h.path as NSString).expandingTildeInPath)
    return (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
}

struct StorageTool: View {
    @State private var tab = 0
    @State private var hogs = hogTemplates
    @State private var confirm: Hog?
    @State private var message = ""
    // Explore tab
    @State private var folder = URL(fileURLWithPath: NSHomeDirectory())
    @State private var children: [(URL, Int64)] = []
    @State private var loading = false

    var disk: (total: Int64, free: Int64) {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return (Int64(v?.volumeTotalCapacity ?? 0), v?.volumeAvailableCapacityForImportantUsage ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Segmented(options: [(0, "Space Hogs"), (1, "Explore")], selection: $tab).frame(width: 260)
            HStack(alignment: .top, spacing: 16) {
                if tab == 0 { hogList } else { explorer }
                VStack(spacing: 12) {
                    let d = disk
                    CardBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Startup disk").font(.system(size: 12, weight: .semibold))
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.1))
                                    Capsule().fill(Color.accentColor).frame(width: g.size.width * CGFloat(d.total > 0 ? Double(d.total - d.free) / Double(d.total) : 0))
                                }
                            }.frame(height: 8)
                            Text("\(bytes(d.free)) free of \(bytes(d.total))").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    let found = hogs.compactMap(\.size).reduce(0, +)
                    let (v, u) = bytesParts(found)
                    StatCard(label: "Found", value: v, unit: u, caption: "in the places listed here", tint: .orange)
                    if !message.isEmpty { Text(message).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                .frame(width: 270)
            }
        }
        .onAppear(perform: measure)
        .alert(item: $confirm) { h in
            h.id == "trash"
                ? Alert(title: Text("Empty the Trash?"), message: Text("This permanently deletes \(bytes(h.size ?? 0)). It can't be undone."),
                        primaryButton: .destructive(Text("Empty Trash")) { clean(h) }, secondaryButton: .cancel())
                : Alert(title: Text("Move \(h.name.lowercased()) to the Trash?"), message: Text("\(bytes(h.size ?? 0)) will move to the Trash, so you can still get it back."),
                        primaryButton: .destructive(Text("Move to Trash")) { clean(h) }, secondaryButton: .cancel())
        }
    }

    var hogList: some View {
        CardBox(padding: 8) {
            VStack(spacing: 0) {
                ForEach(hogs) { h in
                    HStack(spacing: 12) {
                        Image(systemName: h.symbol).font(.system(size: 15)).frame(width: 30, height: 30).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.name).font(.system(size: 13, weight: .medium))
                            Text(h.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let s = h.size { Text(bytes(s)).font(.system(size: 12, weight: .semibold)).monospacedDigit() } else { ProgressView().controlSize(.small) }
                        if h.cleanable, (h.size ?? 0) > 0 {
                            SecondaryButton(title: h.id == "trash" ? "Empty" : "Clean") { confirm = h }
                        }
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: (h.path as NSString).expandingTildeInPath)) } label: { Image(systemName: "arrow.right.circle") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 9)
                }
            }
        }
    }

    var explorer: some View {
        CardBox(padding: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button { folder = folder.deletingLastPathComponent(); explore() } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).disabled(folder.path == "/")
                    Text(folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.head)
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                    SecondaryButton(title: "Choose…") {
                        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
                        if p.runAboveStash() == .OK, let u = p.url { folder = u; explore() }
                    }
                }.padding(6)
                let top = max(children.first?.1 ?? 1, 1)
                ForEach(children, id: \.0) { u, size in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 20, height: 20)
                        Text(u.lastPathComponent).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        GeometryReader { g in Capsule().fill(Color.accentColor.opacity(0.7)).frame(width: g.size.width * CGFloat(Double(size) / Double(top))) }.frame(width: 120, height: 6)
                        Text(bytes(size)).font(.system(size: 11.5)).monospacedDigit().frame(width: 76, alignment: .trailing)
                        Button { reveal([u]) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture { if u.hasDirectoryPath { folder = u; explore() } }
                }
            }
        }
        .onAppear { if children.isEmpty { explore() } }
    }

    func measure() {
        for (i, h) in hogs.enumerated() {
            Task {
                let size = await Task.detached { hogItems(h).map(fileSize).reduce(0, +) }.value
                hogs[i].size = size
            }
        }
    }

    func explore() {
        loading = true
        let dir = folder
        Task {
            let list = await Task.detached {
                ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                    .map { ($0, fileSize($0)) }.sorted { $0.1 > $1.1 }
            }.value
            if dir == folder { children = list }
            loading = false
        }
    }

    func clean(_ h: Hog) {
        let items = hogItems(h)
        if h.id == "trash" {
            var removed = 0
            for u in items { if (try? FileManager.default.removeItem(at: u)) != nil { removed += 1 } }
            message = "Emptied \(removed) items from the Trash."
        } else {
            let r = trash(items)
            message = "Moved \(r.moved) items to the Trash." + (r.failed.isEmpty ? "" : " \(r.failed.count) were in use.")
        }
        if let i = hogs.firstIndex(where: { $0.id == h.id }) { hogs[i].size = nil }
        measure()
    }
}

// MARK: - Stay awake

final class Caffeine: ObservableObject {
    static let shared = Caffeine()
    @Published var active = false
    @Published var until: Date?
    // Keeping the display on also has to keep the screen saver (and the lock after it) away: a "don't sleep the
    // display" assertion doesn't reset the idle clock that starts them, so we also say the user is active.
    @Published var keepDisplay = UserDefaults.standard.object(forKey: "stayAwakeDisplay") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepDisplay, forKey: "stayAwakeDisplay")
            if active && keepDisplay != oldValue { start(until: until) } // takes effect now, same end time
        }
    }
    private var assertion: IOPMAssertionID = 0
    private var activity: IOPMAssertionID = 0
    private var timer: Timer?
    private var nudge: Timer?

    func toggle() {
        if active { stop(); toast("Stay Awake off — sleep is back to normal", symbol: "moon.zzz") }
        else { start(minutes: nil); toast("Staying awake until you turn it off", symbol: "cup.and.saucer.fill") }
    }

    func start(minutes: Int?) { start(until: minutes.map { Date().addingTimeInterval(Double($0) * 60) }) }

    func start(until end: Date?) {
        stop()
        let type = (keepDisplay ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        guard IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Stash Stay Awake" as CFString, &assertion) == kIOReturnSuccess else {
            return toast("Couldn't keep the Mac awake", symbol: "exclamationmark.triangle.fill")
        }
        active = true
        until = end
        if let end { timer = Timer.scheduledTimer(withTimeInterval: max(end.timeIntervalSinceNow, 1), repeats: false) { [weak self] _ in self?.stop() } }
        if keepDisplay {
            declareActivity()
            nudge = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.declareActivity() }
        }
    }

    // Resets the idle clock, so the screen doesn't dim, the screen saver doesn't start and the Mac doesn't lock.
    private func declareActivity() {
        IOPMAssertionDeclareUserActivity("Stash Stay Awake" as CFString, kIOPMUserActiveLocal, &activity)
    }

    func stop() {
        if active { IOPMAssertionRelease(assertion) }
        if activity != 0 { IOPMAssertionRelease(activity); activity = 0 }
        timer?.invalidate(); nudge?.invalidate()
        active = false; until = nil
    }
}

struct StayAwakeTool: View {
    @ObservedObject var c = Caffeine.shared
    @State private var now = Date()
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 28) {
                VStack(spacing: 16) {
                    Button { c.active ? c.stop() : c.start(minutes: nil) } label: {
                        ZStack {
                            Circle().fill(c.active ? Color.orange.opacity(0.25) : .white.opacity(0.06)).frame(width: 140, height: 140)
                            Image(systemName: c.active ? "cup.and.saucer.fill" : "cup.and.saucer").font(.system(size: 52)).foregroundStyle(c.active ? .orange : .secondary)
                        }
                    }.buttonStyle(.plain)
                    Text(c.active ? (c.until.map { "Awake for \(duration($0.timeIntervalSince(now)))" } ?? "Awake until you turn it off") : "Your Mac sleeps normally")
                        .font(.system(size: 20, weight: .semibold))
                    Text("Add Stay Awake to Shortcuts (\(shortcutsHotkeyLabel)) to switch it on and off in one click.").font(.system(size: 12)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 280)
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "Stay awake for")
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach([(15, "15 min"), (60, "1 hour"), (120, "2 hours"), (240, "4 hours")], id: \.0) { m, label in
                                SecondaryButton(title: label) { c.start(minutes: m) }
                            }
                        }
                        Toggle("Keep the display on too", isOn: $c.keepDisplay)
                            .help("Also stops the screen dimming, the screen saver and the lock that follows it. Off: the display can sleep but the Mac keeps running.")
                    }
                }
                if c.active { PrimaryButton(title: "Turn Off", tint: .orange) { c.stop() } }
            }
            .frame(width: 270)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }
}

// MARK: - Wi-Fi QR

final class WiFiInfo: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var ssid: String?
    private let lm = CLLocationManager()

    // macOS only reveals the network name to apps with Location permission.
    func refresh() {
        lm.delegate = self
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        ssid = CWWiFiClient.shared().interface()?.ssid()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { ssid = CWWiFiClient.shared().interface()?.ssid() }
}

func qrImage(_ text: String, size: CGFloat = 320) -> NSImage? {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(text.utf8)
    f.correctionLevel = "M"
    guard let ci = f.outputImage else { return nil }
    let scaled = ci.transformed(by: CGAffineTransform(scaleX: size / ci.extent.width, y: size / ci.extent.height))
    let rep = NSCIImageRep(ciImage: scaled)
    let img = NSImage(size: rep.size)
    img.addRepresentation(rep)
    return img
}

func wifiEscape(_ s: String) -> String {
    var out = ""
    for ch in s { if "\\;,:\"".contains(ch) { out.append("\\") }; out.append(ch) }
    return out
}

struct WiFiQRTool: View {
    @StateObject private var wifi = WiFiInfo()
    @State private var name = ""
    @State private var password = ""
    @State private var security = "WPA"
    @State private var status = ""

    var payload: String { "WIFI:T:\(security == "None" ? "nopass" : security);S:\(wifiEscape(name));P:\(wifiEscape(password));;" }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 24) {
                VStack(spacing: 14) {
                    if !name.isEmpty, let img = qrImage(payload) {
                        Image(nsImage: img).interpolation(.none).resizable().frame(width: 280, height: 280)
                            .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 16))
                        Text("Point a phone's camera at the code to join “\(name)”.").font(.system(size: 12)).foregroundStyle(.secondary)
                        HStack {
                            SecondaryButton(title: "Copy Image", symbol: "doc.on.doc") {
                                if let i = qrImage(payload, size: 1024) { fillPasteboard { $0.writeObjects([i]) }; toast("QR code copied", symbol: "qrcode") }
                            }
                            SecondaryButton(title: "Save PNG", symbol: "square.and.arrow.down") { savePNG() }
                        }
                    } else {
                        Image(systemName: "qrcode").font(.system(size: 80, weight: .ultraLight)).foregroundStyle(.secondary)
                        Text("Enter the network name to make a code.").foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, minHeight: 380)
            }
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 12) {
                        OptionRow(label: "Network name") { TextField("Wi-Fi name", text: $name).textFieldStyle(.roundedBorder) }
                        OptionRow(label: "Password") { SecureField("Password", text: $password).textFieldStyle(.roundedBorder) }
                        SecondaryButton(title: "Get Password from Keychain", symbol: "key") { fetchPassword() }
                        OptionRow(label: "Security") { Segmented(options: [("WPA", "WPA/WPA2/3"), ("WEP", "WEP"), ("None", "None")], selection: $security) }
                    }
                }
                if !status.isEmpty { Text(status).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .frame(width: 290)
        }
        .onAppear { wifi.refresh(); if let s = wifi.ssid { name = s } }
        .onChange(of: wifi.ssid) { if name.isEmpty, let s = wifi.ssid { name = s } }
    }

    // macOS shows its own password prompt before revealing a saved Wi-Fi password.
    func fetchPassword() {
        guard !name.isEmpty else { status = "Enter the network name first."; return }
        status = "macOS will ask for your password…"
        Task {
            let r = await shell("/usr/bin/security", ["find-generic-password", "-D", "AirPort network password", "-a", name, "-w"])
            if r.code == 0 { password = r.out.trimmingCharacters(in: .whitespacesAndNewlines); status = "Password filled in." }
            else { status = "Couldn't read it from the Keychain — type it in instead." }
        }
    }

    func savePNG() {
        guard let img = qrImage(payload, size: 1024), let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let out = uniqueURL("Wi-Fi \(name)", "png")
        try? png.write(to: out)
        reveal([out])
    }
}

// MARK: - Uninstall

func leftovers(for app: URL) -> [URL] {
    let fm = FileManager.default
    let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
    let name = baseName(app)
    guard let id = Bundle(url: app)?.bundleIdentifier, !id.isEmpty else { return [] }
    var paths = ["Application Support/\(name)", "Application Support/\(id)", "Caches/\(id)", "Caches/\(name)", "Preferences/\(id).plist",
                 "Containers/\(id)", "Saved Application State/\(id).savedState", "Logs/\(name)", "Logs/\(id)", "HTTPStorages/\(id)",
                 "HTTPStorages/\(id).binarycookies", "WebKit/\(id)", "Cookies/\(id).binarycookies", "Application Scripts/\(id)"]
        .map { lib.appendingPathComponent($0) }
    for dir in ["Group Containers", "LaunchAgents"] {
        let d = lib.appendingPathComponent(dir)
        paths += ((try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.contains(id) }
    }
    return paths.filter { fm.fileExists(atPath: $0.path) }
}

struct UninstallTool: View {
    @State private var apps: [URL] = []
    @State private var items: [URL] = []
    @State private var sizes: [URL: Int64] = [:]
    @State private var keep: Set<URL> = []
    @State private var message = ""

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                FileDrop(files: $apps, types: [.applicationBundle], multiple: false, prompt: "Drop an app to uninstall")
                if !items.isEmpty {
                    CardBox(padding: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            SectionLabel(text: "Will be moved to the Trash").padding(6)
                            ForEach(items, id: \.self) { u in
                                HStack(spacing: 8) {
                                    Toggle("", isOn: Binding(get: { !keep.contains(u) }, set: { if $0 { keep.remove(u) } else { keep.insert(u) } })).labelsHidden()
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 20, height: 20)
                                    Text(u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(sizes[u].map(bytes) ?? "…").font(.system(size: 11)).foregroundStyle(.secondary)
                                }.padding(.horizontal, 6).padding(.vertical, 3)
                            }
                        }
                    }
                }
                if !message.isEmpty { Text(message).font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
            VStack(spacing: 12) {
                let total = items.filter { !keep.contains($0) }.compactMap { sizes[$0] }.reduce(0, +)
                let (v, u) = bytesParts(total)
                StatCard(label: "Frees up", value: items.isEmpty ? "–" : v, unit: items.isEmpty ? "" : u, caption: "The app plus settings, caches and support files", tint: .red)
                PrimaryButton(title: "Uninstall", symbol: "trash", disabled: items.isEmpty, tint: .red) { uninstall() }
                Text("Everything goes to the Trash, so you can put it back.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 270)
        }
        .onChange(of: apps) { load() }
    }

    func load() {
        guard let app = apps.first else { items = []; return }
        if app.path.hasPrefix("/System") { message = "That's part of macOS and can't be removed."; items = []; return }
        items = [app] + leftovers(for: app)
        keep = []; sizes = [:]; message = ""
        for u in items { Task { let s = await Task.detached { fileSize(u) }.value; sizes[u] = s } }
    }

    func uninstall() {
        guard let app = apps.first else { return }
        if let id = Bundle(url: app)?.bundleIdentifier { NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() } }
        let chosen = items.filter { !keep.contains($0) }
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000) // let it quit
            var r = trash(chosen)
            if r.failed.contains(app.lastPathComponent) { // admin-installed apps: let Finder ask for the password
                let f = await appleScript("tell application \"Finder\" to delete POSIX file \"\(applescriptPath(app.path))\"")
                if f.code == 0 { r.moved += 1; r.failed.removeAll { $0 == app.lastPathComponent } }
            }
            message = "Moved \(r.moved) items to the Trash." + (r.failed.isEmpty ? "" : " Couldn't move: \(r.failed.joined(separator: ", "))")
            apps = []
            items = []
        }
    }
}

// MARK: - Eject

func externalVolumes() -> [URL] {
    let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey]
    return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []).filter { u in
        guard let v = try? u.resourceValues(forKeys: Set(keys)), v.volumeIsRootFileSystem != true else { return false }
        return v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false
    }
}

@discardableResult
func eject(_ u: URL) -> String? {
    do { try NSWorkspace.shared.unmountAndEjectDevice(at: u); return nil } catch { return "\(volumeName(u)) is in use" }
}

func ejectAll() {
    let vols = externalVolumes()
    guard !vols.isEmpty else { toast("No disks to eject", symbol: "eject"); return }
    let failed = vols.compactMap(eject)
    toast(failed.isEmpty ? "Ejected \(vols.count) disk\(vols.count == 1 ? "" : "s")" : failed.joined(separator: ", "), symbol: failed.isEmpty ? "eject.fill" : "exclamationmark.triangle")
}

struct EjectTool: View {
    @State private var vols = externalVolumes()
    @State private var message = ""
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox(padding: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    if vols.isEmpty { Text("No external disks are connected.").foregroundStyle(.secondary).padding(10) }
                    ForEach(vols, id: \.self) { u in
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 34, height: 34)
                            VStack(alignment: .leading) {
                                Text(volumeName(u)).font(.system(size: 13, weight: .medium))
                                let cap = (try? u.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity).flatMap { $0 } ?? 0
                                Text(bytes(Int64(cap))).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            SecondaryButton(title: "Eject", symbol: "eject") { message = eject(u) ?? "Ejected \(volumeName(u))."; vols = externalVolumes() }
                        }.padding(8)
                    }
                    if !message.isEmpty { Text(message).font(.system(size: 12)).foregroundStyle(.secondary).padding(8) }
                }
            }
            VStack(spacing: 12) {
                PrimaryButton(title: "Eject All", symbol: "eject.fill", disabled: vols.isEmpty) { ejectAll(); vols = externalVolumes() }
                SecondaryButton(title: "Refresh", symbol: "arrow.clockwise") { vols = externalVolumes() }
            }
            .frame(width: 270)
        }
    }
}

// MARK: - Empty Trash

// Finder empties it, the same as Finder ▸ Empty Trash: every disk's Trash, with Finder's sound.
let emptyTrashScript = "tell application \"Finder\" to empty trash"

// Permanent, so it asks first, like Finder does.
func emptyTrash() {
    let items = (try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/.Trash"))?.filter { $0 != ".DS_Store" }.count
    if items == 0 { return toast("The Trash is already empty", symbol: "trash") }
    NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert()
    a.messageText = "Empty the Trash?"
    a.informativeText = (items.map { "\($0) item\($0 == 1 ? "" : "s") will be deleted permanently. " } ?? "Everything in the Trash will be deleted permanently. ") + "You can't undo this."
    a.alertStyle = .warning
    a.addButton(withTitle: "Empty Trash").hasDestructiveAction = true
    a.addButton(withTitle: "Cancel")
    guard a.runModal() == .alertFirstButtonReturn else { return }
    Task {
        let r = await appleScript(emptyTrashScript)
        toast(r.code == 0 ? "Trash emptied" : r.out.contains("-1743") ? "Allow Stash to control Finder in Privacy & Security → Automation" : "Couldn't empty the Trash",
              symbol: r.code == 0 ? "trash.fill" : "exclamationmark.triangle")
    }
}

struct EmptyTrashTool: View {
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            CardBox {
                Text("Empties the Finder Trash on every disk, just like Finder ▸ Empty Trash. Stash asks before deleting anything; emptied files can't be recovered.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            PrimaryButton(title: "Empty Trash", symbol: "trash.fill") { emptyTrash() }.frame(width: 270)
        }
    }
}
