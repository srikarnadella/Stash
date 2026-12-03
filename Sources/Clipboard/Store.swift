// Clip storage: SQLite (one row per clip) plus image/rich-text files, undoable deletes, collections.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import SQLite3

// MARK: - Storage (SQLite: one row per clip, so a change writes one row instead of the whole history)

let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class DB {
    private var db: OpaquePointer?

    init?(path: String) {
        guard sqlite3_open(path, &db) == SQLITE_OK else { return nil }
        exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; CREATE TABLE IF NOT EXISTS clips(id TEXT PRIMARY KEY, date REAL, json BLOB)")
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    private func each(_ sql: String, _ items: Int, _ bind: (OpaquePointer?, Int) -> Void) {
        guard items > 0 else { return }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
        exec("BEGIN")
        for i in 0..<items { bind(st, i); sqlite3_step(st); sqlite3_reset(st) }
        exec("COMMIT")
        sqlite3_finalize(st)
    }

    func save(_ clips: [Clip]) {
        let enc = JSONEncoder()
        each("INSERT OR REPLACE INTO clips(id, date, json) VALUES(?, ?, ?)", clips.count) { st, i in
            let c = clips[i]
            let data = (try? enc.encode(c)) ?? Data()
            sqlite3_bind_text(st, 1, c.id.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double(st, 2, c.date.timeIntervalSince1970)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(st, 3, $0.baseAddress, Int32(data.count), SQLITE_TRANSIENT) }
        }
    }

    func delete(_ ids: [UUID]) {
        each("DELETE FROM clips WHERE id = ?", ids.count) { st, i in sqlite3_bind_text(st, 1, ids[i].uuidString, -1, SQLITE_TRANSIENT) }
    }

    func load() -> [Clip] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT json FROM clips ORDER BY date DESC", -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        var out: [Clip] = []
        let dec = JSONDecoder()
        while sqlite3_step(st) == SQLITE_ROW {
            guard let p = sqlite3_column_blob(st, 0) else { continue }
            if let c = try? dec.decode(Clip.self, from: Data(bytes: p, count: Int(sqlite3_column_bytes(st, 0)))) { out.append(c) }
        }
        return out
    }
}

final class Store: ObservableObject {
    static let shared = Store()
    let dir = ProcessInfo.processInfo.environment["STASH_DIR"].map { URL(fileURLWithPath: $0) } ?? Store.dataFolder()

    // ~/Library/Application Support/Stash. The app used to be called Clipshelf; its folder is moved over once.
    static func dataFolder() -> URL {
        let fm = FileManager.default, base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let new = base.appendingPathComponent("Stash"), old = base.appendingPathComponent("Clipshelf")
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) { try? fm.moveItem(at: old, to: new) }
        return new
    }
    var imagesDir: URL { dir.appendingPathComponent("images") } // images + rich-text blobs
    let thumbs = NSCache<NSString, NSImage>()
    lazy var db: DB? = isMock ? nil : DB(path: dir.appendingPathComponent("clips.sqlite").path)
    @Published var clips: [Clip] = []
    @Published var paused = false
    @Published var undoAvailable = false
    @Published var collections: [String] = UserDefaults.standard.stringArray(forKey: "collections") ?? [] {
        didSet { if !isMock && !isSelfTest { UserDefaults.standard.set(collections, forKey: "collections") } }
    }
    @Published var collectionColors: [String: String] = UserDefaults.standard.dictionary(forKey: "collectionColors") as? [String: String] ?? [:] {
        didSet { if !isMock && !isSelfTest { UserDefaults.standard.set(collectionColors, forKey: "collectionColors") } }
    }
    private var trash: [(clip: Clip, index: Int)] = []
    private var undoTimer: Timer?

    init() {
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        guard let db else { return }
        clips = db.load()
        // One-time move from the old history.json; the file is kept as history.json.migrated.
        let legacy = dir.appendingPathComponent("history.json")
        if clips.isEmpty, let d = try? Data(contentsOf: legacy), let c = try? JSONDecoder().decode([Clip].self, from: d) {
            clips = c
            db.save(c)
            try? FileManager.default.moveItem(at: legacy, to: legacy.appendingPathExtension("migrated"))
        }
    }

    func persist(_ list: [Clip]) { db?.save(list) }

    func saveBlob(_ data: Data, _ ext: String) -> String {
        let name = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + "." + ext
        let url = imagesDir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) { try? data.write(to: url) }
        return name
    }

    // Deletes image/rich-text files no remaining (or undoable) clip still points at.
    private func purgeBlobs(_ list: [Clip]) {
        let live = Set((clips + trash.map(\.clip)).flatMap { [$0.image, $0.rich] }.compactMap { $0 })
        for name in Set(list.flatMap { [$0.image, $0.rich] }.compactMap { $0 }) where !live.contains(name) {
            try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
            thumbs.removeObject(forKey: name as NSString)
        }
    }

    func add(_ new: Clip) {
        var clip = new
        if let i = clips.firstIndex(where: { $0.kind == clip.kind && $0.text == clip.text && $0.image == clip.image }) {
            let old = clips.remove(at: i)
            clip.pinned = old.pinned; clip.pinOrder = old.pinOrder; clip.collection = old.collection; clip.title = old.title
            clip.ocr = old.ocr
            db?.delete([old.id])
            if old.rich != clip.rich { purgeBlobs([old]) }
        }
        clips.insert(clip, at: 0)
        persist([clip])
        if PasteQueue.shared.active { PasteQueue.shared.enqueue(clip) }
        trim()
    }

    // Drops clips past the history size or older than the retention setting. Kept clips (favorites, collections) are exempt.
    func trim() {
        let d = UserDefaults.standard
        let limit = d.integer(forKey: "historyLimit"), days = d.integer(forKey: "retentionDays")
        let cutoff = days > 0 ? Date().addingTimeInterval(-Double(days) * 86400) : .distantPast
        var n = 0
        let dropped = clips.filter { c in
            guard !c.kept else { return false }
            n += 1
            return n > limit || c.date < cutoff
        }
        if !dropped.isEmpty { remove(dropped) }
    }

    func update(_ id: UUID, _ f: (inout Clip) -> Void) {
        if let i = clips.firstIndex(where: { $0.id == id }) { f(&clips[i]); persist([clips[i]]) }
    }

    func bump(_ id: UUID) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        var c = clips.remove(at: i)
        c.date = Date()
        clips.insert(c, at: 0)
        persist([c])
    }

    // System removal (trimming): permanent, files deleted right away.
    func remove(_ list: [Clip]) {
        let ids = Set(list.map(\.id))
        clips.removeAll { ids.contains($0.id) }
        db?.delete(Array(ids))
        purgeBlobs(list)
    }

    // User deletion: undoable with ⌘Z until the next deletion. Files are kept until then.
    func deleteByUser(_ list: [Clip]) {
        guard !list.isEmpty else { return }
        purgeTrash()
        let ids = Set(list.map(\.id))
        trash = clips.enumerated().filter { ids.contains($0.element.id) }.map { ($0.element, $0.offset) }
        clips.removeAll { ids.contains($0.id) }
        db?.delete(Array(ids))
        undoAvailable = true
        undoTimer?.invalidate()
        undoTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in self?.undoAvailable = false }
    }

    func undoDelete() {
        guard !trash.isEmpty else { return }
        for t in trash.sorted(by: { $0.index < $1.index }) { clips.insert(t.clip, at: min(t.index, clips.count)) }
        persist(trash.map(\.clip))
        trash = []
        undoAvailable = false
    }

    func purgeTrash() {
        let old = trash.map(\.clip)
        trash = []
        purgeBlobs(old)
    }

    func clearUnpinned() { deleteByUser(clips.filter { !$0.kept }) }

    func togglePin(_ id: UUID) {
        let next = (clips.compactMap(\.pinOrder).max() ?? -1) + 1
        update(id) { $0.pinned.toggle(); $0.pinOrder = $0.pinned ? next : nil }
    }

    func movePinned(_ id: UUID, to target: UUID) {
        var favs = clips.filter(\.pinned).sorted(by: favOrder).map(\.id)
        guard let from = favs.firstIndex(of: id), let to = favs.firstIndex(of: target) else { return }
        favs.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        for (i, fid) in favs.enumerated() { if let j = clips.firstIndex(where: { $0.id == fid }) { clips[j].pinOrder = i } }
        persist(clips.filter(\.pinned))
    }

    // MARK: collections

    func addCollection(_ name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        if !collections.contains(n) {
            collectionColors[n] = collectionPalette[collections.count % collectionPalette.count]
            collections.append(n)
        }
        return n
    }

    func renameCollection(_ old: String, to new: String) {
        let n = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != old, !collections.contains(n), let i = collections.firstIndex(of: old) else { return }
        collections[i] = n
        collectionColors[n] = collectionColors.removeValue(forKey: old)
        for j in clips.indices where clips[j].collection == old { clips[j].collection = n }
        persist(clips.filter { $0.collection == n })
    }

    func moveCollection(_ name: String, by delta: Int) {
        guard let i = collections.firstIndex(of: name), collections.indices.contains(i + delta) else { return }
        collections.swapAt(i, i + delta)
    }

    func deleteCollection(_ name: String) {
        let affected = clips.indices.filter { clips[$0].collection == name }
        collections.removeAll { $0 == name }
        collectionColors[name] = nil
        for i in affected { clips[i].collection = nil }
        persist(affected.map { clips[$0] })
    }

    func color(of collection: String) -> Color { parseColor(collectionColors[collection] ?? "#7B61FF") ?? .purple }

    // ponytail: full image decoded for thumbnails, cached; generate real thumbnails if memory matters
    func thumbnail(_ name: String) -> NSImage? {
        if let c = thumbs.object(forKey: name as NSString) { return c }
        guard let img = NSImage(contentsOf: imagesDir.appendingPathComponent(name)) else { return nil }
        thumbs.setObject(img, forKey: name as NSString)
        return img
    }
}
