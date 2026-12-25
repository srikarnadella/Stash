// `Stash --selftest`: fast logic checks run on every build (in a temp folder; never touches real data).
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import SQLite3

func runSelfTest() {
    precondition(classify("#fff") == .color && classify("#1a2b3c") == .color && classify("rgb(1, 2, 3)") == .color)
    precondition(classify("https://example.com/a?b=1") == .link && classify("see https://x.com") == .text)
    precondition(classify("#hashtag") == .text && classify("hello\nworld") == .text)
    precondition(rgb("#FF5A5F")! == (255, 90, 95) && rgb("#fff")! == (255, 255, 255) && rgb("rgb(1, 2, 3)")! == (1, 2, 3))
    precondition(rgb("hsl(0, 100%, 50%)")! == (255, 0, 0) && hex(rgbFromHSL(hsl((46, 134, 222)).h, hsl((46, 134, 222)).s, hsl((46, 134, 222)).l)) == "#2E86DE")
    let color = Dictionary(uniqueKeysWithValues: transforms(Clip(kind: .color, text: "#ff5a5f")).map { ($0.title, $0.result) })
    precondition(color["Convert to RGB"] == "rgb(255, 90, 95)" && color["Convert to Hex"] == "#FF5A5F" && color["Convert to HSL"] == "hsl(358, 100%, 68%)")
    let t = Dictionary(uniqueKeysWithValues: transforms(Clip(kind: .text, text: "{\"a\": [1, 2]}")).map { ($0.title, $0.result) })
    precondition(t["Minify JSON"] == "{\"a\":[1,2]}" && t["Format JSON"]!.contains("\n"))
    precondition(transforms(Clip(kind: .text, text: "not json"))
        .allSatisfy { !$0.title.contains("JSON") && $0.title != "Base64 Decode" && $0.title != "Trim Whitespace" })

    let t0 = Date()
    precondition(ago(t0.addingTimeInterval(-5), now: t0) == "now" && ago(t0.addingTimeInterval(-8 * 60), now: t0) == "8m"
        && ago(t0.addingTimeInterval(-2 * 3600), now: t0) == "2h" && ago(t0.addingTimeInterval(-3 * 86400), now: t0) == "3d")

    // search filters
    let now = Date()
    let q = Query("app:saf type:links invoice >1d", now: now)
    precondition(q.app == "saf" && q.kind == .link && q.words == ["invoice"] && q.before == now.addingTimeInterval(-86400) && q.after == nil)
    let old = Clip(date: now.addingTimeInterval(-3 * 86400), kind: .link, text: "https://x.com/invoice", app: "Safari")
    precondition(q.matches(old) && !q.matches(Clip(date: now, kind: .link, text: "https://x.com/invoice", app: "Safari")))
    precondition(Query("today").matches(Clip(date: now, kind: .text, text: "a")) && !Query("is:fav").matches(Clip(kind: .text, text: "a")))
    precondition(Query("in:pro").matches(Clip(kind: .text, text: "a", collection: "Prompts")) && Query("<2h").after != nil)

    // storage
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("stash-selftest-\(UUID().uuidString).sqlite").path
    let db = DB(path: tmp)!
    let a = Clip(kind: .text, text: "alpha", title: "A"), b = Clip(date: now.addingTimeInterval(10), kind: .text, text: "beta")
    db.save([a, b]); db.delete([b.id])
    let loaded = db.load()
    precondition(loaded.count == 1 && loaded[0].text == "alpha" && loaded[0].title == "A")
    for f in [tmp, tmp + "-wal", tmp + "-shm"] { try? FileManager.default.removeItem(atPath: f) }

    // store: runs in its own temp folder, so real history and settings are never touched
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stash-selftest-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    setenv("STASH_DIR", dir.path, 1)
    registerDefaults()
    let s = Store.shared
    precondition(s.dir.standardizedFileURL.path == dir.standardizedFileURL.path && s.clips.isEmpty)
    s.add(Clip(kind: .text, text: "one")); s.add(Clip(kind: .text, text: "two")); s.add(Clip(kind: .text, text: "three"))
    precondition(s.clips.map(\.text) == ["three", "two", "one"])
    s.togglePin(s.clips[2].id)
    s.add(Clip(kind: .text, text: "one")) // copying again moves it to the front and keeps it a favorite
    precondition(s.clips.map(\.text) == ["one", "three", "two"] && s.clips[0].pinned)
    s.togglePin(s.clips[1].id)
    let favs = { s.clips.filter(\.pinned).sorted(by: favOrder).map(\.text) }
    precondition(favs() == ["one", "three"])
    s.movePinned(s.clips[1].id, to: s.clips[0].id)
    precondition(favs() == ["three", "one"])
    let before = s.clips.map(\.text)
    s.deleteByUser([s.clips[1]])
    precondition(s.clips.count == 2 && s.undoAvailable)
    s.undoDelete()
    precondition(s.clips.map(\.text) == before && !s.undoAvailable)
    precondition(s.addCollection("  Work ") == "Work" && s.collections == ["Work"] && s.collectionColors["Work"] != nil)
    s.update(s.clips[2].id) { $0.collection = "Work" }
    s.renameCollection("Work", to: "Jobs")
    precondition(s.collections == ["Jobs"] && s.clips[2].collection == "Jobs" && s.collectionColors["Jobs"] != nil)
    _ = s.addCollection("Home"); s.moveCollection("Home", by: -1)
    precondition(s.collections == ["Home", "Jobs"])
    s.deleteCollection("Jobs")
    precondition(s.collections == ["Home"] && s.clips.allSatisfy { $0.collection == nil })
    s.update(s.clips[0].id) { $0.title = "Greeting" }
    precondition(Query("greeting").matches(s.clips[0]))
    // deleted image files stay until the undo window closes, then go
    let blob = s.saveBlob(Data([1, 2, 3]), "png")
    s.add(Clip(kind: .image, image: blob))
    let blobPath = s.imagesDir.appendingPathComponent(blob).path
    s.deleteByUser([s.clips[0]])
    precondition(FileManager.default.fileExists(atPath: blobPath))
    s.purgeTrash()
    precondition(!FileManager.default.fileExists(atPath: blobPath))
    // everything above made it to disk
    let row = { (c: Clip) in "\(c.id)|\(c.title ?? "")|\(c.pinned)|\(c.pinOrder ?? -1)|\(c.collection ?? "")" }
    let onDisk = DB(path: dir.appendingPathComponent("clips.sqlite").path)!.load()
    precondition(Set(onDisk.map(row)) == Set(s.clips.map(row)) && onDisk.count == 3)
    try? FileManager.default.removeItem(at: dir)

    // image tools
    let img = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let half = NSBitmapImageRep(data: scaledPNG(img.representation(using: .png, properties: [:])!, factor: 0.5)!)!
    precondition(half.pixelsWide == 100 && half.pixelsHigh == 50)
    precondition(img.representation(using: .jpeg, properties: [.compressionFactor: 0.85]).flatMap(NSBitmapImageRep.init(data:)) != nil)
    // shortcuts: stored form round-trips; plain keys count as typing (except Tab, Esc, arrows); a press matches only its exact modifiers
    let next = KeyCombo(key: 124, mods: .command, keyLabel: "→")
    precondition(KeyCombo(stored: next.stored) == next && next.label == "⌘→" && next.carbonMods == cmdKey)
    precondition(KeyCombo(stored: "49,0,Space")!.typesText && !KeyCombo(stored: "48,0,⇥")!.typesText && KeyCombo(stored: "junk") == nil)
    let press = { (mods: NSEvent.ModifierFlags) in NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)! }
    precondition(next.matches(press(.command)) && !next.matches(press([.command, .shift])) && !next.matches(press([])))
    // app search: names starting with the query come first, then alphabetical; no query, no apps
    let apps = InstalledApps()
    apps.all = ["Notes", "Keynote", "Safari", "Notion"].map { URL(fileURLWithPath: "/Applications/\($0).app") }
    precondition(apps.matching("no").map(appDisplayName) == ["Notes", "Notion", "Keynote"] && apps.matching(" ").isEmpty)
    let code = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
    apps.all.append(code); apps.bundleIDs[code] = "com.microsoft.vscode"
    precondition(apps.matching("vscode") == [code]) // found by bundle ID
    let savedOrder = UserDefaults.standard.string(forKey: "shelfOrder")
    UserDefaults.standard.set("glance,bogus,clips", forKey: "shelfOrder")
    precondition(ShelfMode.ordered == [.glance, .clips, .shortcuts]) // unknown names dropped, missing tabs appended
    UserDefaults.standard.set(savedOrder, forKey: "shelfOrder")
    // App Switcher: most recent first; ⌘Tab lands on the previous app, ⌘⇧Tab on the last; the selection wraps; quit apps drop out
    var sw = SwitcherList(); sw.sync([1, 2, 3, 4])
    sw.activated(3)
    precondition(sw.apps == [3, 1, 2, 4] && sw.items.map(\.app) == [3, 1, 2, 4])
    sw.begin(backward: false); precondition(sw.current?.app == 1)
    sw.step(1); sw.step(1); sw.step(1); precondition(sw.current?.app == 3) // 4 apps: wrapped past the end
    sw.begin(backward: true); precondition(sw.current?.app == 4)
    sw.step(-1); precondition(sw.current?.app == 2)
    sw.sync([2, 3, 5]); precondition(sw.apps == [3, 2, 5]) // 1 and 4 quit, 5 is new and goes last
    sw.selected = 2; sw.remove(app: 5); precondition(sw.apps == [3, 2] && sw.current?.app == 2)
    // Finder is pinned first, but ⌘Tab still goes to the app you used before this one
    var pin = SwitcherList(); pin.pinned = 9; pin.sync([1, 2, 9, 3]); pin.activated(2)
    precondition(pin.apps == [9, 2, 1, 3])
    pin.begin(backward: false); precondition(pin.current?.app == 1)
    pin.begin(backward: true); precondition(pin.current?.app == 3)
    pin.activated(9); pin.begin(backward: false); precondition(pin.current?.app == 2 && pin.apps.first == 9)
    var one = SwitcherList(); one.sync([7]); one.begin(backward: false); precondition(one.current?.app == 7)
    // Dock badges: unread counts and marks only. A Handoff tile carries the sending device's type as its label, under the browser's name.
    precondition(["270", "•", "99+"].allSatisfy { isDockBadge($0, subrole: "AXApplicationDockItem") })
    precondition(!isDockBadge("", subrole: "AXApplicationDockItem") && !isDockBadge("com.apple.iphone-17-pro", subrole: "AXApplicationDockItem"))
    precondition(!isDockBadge("1", subrole: "AXHandoffDockItem"))
    // Every window is a stop: with the editor (2) having two windows, ⌘Tab from app 1 lands on the first, the next ⌘Tab on the second
    var win = SwitcherList(); win.sync([1, 2, 3]); win.wins = [2: [20, 21], 3: [30]]
    precondition(win.items == [Stop(app: 1, window: nil), Stop(app: 2, window: 20), Stop(app: 2, window: 21), Stop(app: 3, window: 30)])
    win.begin(backward: false); precondition(win.current == Stop(app: 2, window: 20))
    win.step(1); precondition(win.current == Stop(app: 2, window: 21))
    win.step(1); precondition(win.current == Stop(app: 3, window: 30))
    win.step(1); precondition(win.current == Stop(app: 1, window: nil)) // wraps
    win.begin(backward: true); precondition(win.current == Stop(app: 3, window: 30))
    var many = WindowBook() // six Finder windows: the book keeps them all (the switcher trims to four)
    let six = [CGRect(x: 0, y: 0, width: 1000, height: 800)]
    precondition(many.update(snapshot: [1: (1...6).map { PreviewWindow(id: $0, title: "t", at: six[0], cg: six[0], onScreen: true) }], rawIDs: Set(1...6), livePIDs: [1], screens: six).windows[1]?.count == 6)
    precondition(WindowServer.available) // switching to a window on another desktop needs these; a macOS update could drop them
    // The handle for a window on another desktop: process, zero, "coco", element number
    precondition([UInt8](WindowServer.token(pid: 0x0102, element: 0x2A)) == [2, 1, 0, 0, 0, 0, 0, 0, 0x6f, 0x63, 0x6f, 0x63, 0x2A, 0, 0, 0, 0, 0, 0, 0])
    precondition(PanelStyle.from(own: "junk", shared: nil, lightShelf: true) == .light)
    // Each of shelf, ⌘Tab and Dock can have its own style; unset ("" from @AppStorage) follows the earlier single choice
    precondition(PanelStyle.from(own: "black", shared: "glass", lightShelf: false) == .black && PanelStyle.from(own: "", shared: "glass", lightShelf: false) == .glass)
    precondition(PanelStyle.from(own: nil, shared: nil, lightShelf: true) == .light && PanelStyle.from(own: "", shared: "", lightShelf: false) == .black)
    // One window picture style: a choice made before carries over; "off" only ever hides ⌘Tab's
    precondition(pictureStyle(stored: nil, legacy: "full") == .full && pictureStyle(stored: nil, legacy: "off") == .thumbnail && pictureStyle(stored: "thumbnail", legacy: "full") == .thumbnail)
    precondition(switcherPictures(preview: "off", style: .full) == .off && switcherPictures(preview: nil, style: .full) == .full && switcherPictures(preview: "full", style: .thumbnail) == .thumbnail)
    // Dock previews: the grid fills from the bottom row up, stays on screen for any Dock edge, and survives the trip from icon to card
    precondition(dockRows(0) == [] && dockRows(1) == [1] && dockRows(2) == [2] && dockRows(3) == [1, 2] && dockRows(4) == [2, 2])
    precondition(dockRows(5) == [2, 3] && dockRows(6) == [3, 3] && dockRows(7) == [3, 4] && dockRows(8) == [4, 4])
    let vis = CGRect(x: 0, y: 0, width: 1440, height: 875), icon = CGRect(x: 4, y: 0, width: 128, height: 128)
    let three = dockLayout(aspects: [1.6, 1.6, 1.6], item: icon, screen: vis, edge: .bottom)
    precondition(three.count == 3 && three.allSatisfy { vis.contains($0) && $0.minY >= icon.maxY })
    precondition(three[0].minY > three[1].maxY && three[1].maxX < three[2].minX) // the odd one on top, then left to right
    let eight = dockLayout(aspects: Array(repeating: 3, count: 8), item: icon, screen: CGRect(x: 0, y: 0, width: 900, height: 500), edge: .bottom)
    precondition(eight.allSatisfy { CGRect(x: 0, y: 0, width: 900, height: 500).contains($0) && $0.minY >= icon.maxY })
    let side = CGRect(x: 0, y: 400, width: 64, height: 64), rside = CGRect(x: 1376, y: 400, width: 64, height: 64)
    precondition(dockLayout(aspects: [1.6, 0.7], item: side, screen: vis, edge: .left).allSatisfy { $0.minX >= side.maxX && vis.contains($0) })
    precondition(dockLayout(aspects: [1.6, 0.7], item: rside, screen: vis, edge: .right).allSatisfy { $0.maxX <= rside.minX && vis.contains($0) })
    // the panel reaches 12 pt past the cards, and must still leave the side Dock's icons clear
    precondition(dockLayout(aspects: [1.6], item: side, screen: vis, edge: .left)[0].minX - 12 >= side.maxX + 14)
    precondition(dockLayout(aspects: [1.6], item: rside, screen: vis, edge: .right)[0].maxX + 12 <= rside.minX - 14)
    precondition(three.allSatisfy { $0.minY >= icon.maxY + 56 }) // clear of the Dock's name label
    let tile = CGRect(x: 500, y: 0, width: 100, height: 100), grid = CGRect(x: 300, y: 160, width: 500, height: 200)
    func kept(_ x: CGFloat, _ y: CGFloat) -> Bool { dockKeeps(CGPoint(x: x, y: y), item: tile, cards: grid, edge: .bottom) }
    precondition(kept(550, 50) && kept(550, 130) && kept(320, 300)) // the icon, the gap above it, a far card
    precondition(!kept(450, 50) && !kept(650, 50) && !kept(900, 300)) // the neighbouring icons and off to the side drop them
    let l = CGRect(x: 0, y: 400, width: 100, height: 100), lg = CGRect(x: 160, y: 300, width: 300, height: 300)
    precondition(dockKeeps(CGPoint(x: 130, y: 450), item: l, cards: lg, edge: .left) && !dockKeeps(CGPoint(x: 50, y: 550), item: l, cards: lg, edge: .left))
    let r = CGRect(x: 1340, y: 400, width: 100, height: 100), rg = CGRect(x: 980, y: 300, width: 300, height: 300)
    precondition(dockKeeps(CGPoint(x: 1310, y: 450), item: r, cards: rg, edge: .right) && !dockKeeps(CGPoint(x: 1390, y: 350), item: r, cards: rg, edge: .right))
    precondition(dockMove(over: 5, open: nil, inKeep: false) == .show(5) && dockMove(over: 5, open: 5, inKeep: false) == .stay)
    precondition(dockMove(over: 6, open: 5, inKeep: true) == .show(6) && dockMove(over: nil, open: 5, inKeep: true) == .stay)
    precondition(dockMove(over: nil, open: 5, inKeep: false) == .hide && dockMove(over: nil, open: nil, inKeep: false) == .stay)
    // Window book: each case is something macOS really did (see ~/Library/Logs/Stash/switcher.log), and none may lose a window or its picture.
    func W(_ id: Int, x: CGFloat = 0, on: Bool = true, title: String = "t", z: Int = 0, w: CGFloat = 400) -> PreviewWindow {
        PreviewWindow(id: id, title: title, at: CGRect(x: x, y: 0, width: w, height: 300), cg: CGRect(x: x, y: 0, width: w, height: 300), onScreen: on, z: z)
    }
    let scr = [CGRect(x: 0, y: 0, width: 1000, height: 800)]
    var book = WindowBook()
    _ = book.update(snapshot: [1: [W(10)], 2: [W(20)], 3: [W(30)]], rawIDs: [10, 20, 30], livePIDs: [1, 2, 3], screens: scr)
    precondition(book.realIDs == [10, 20, 30])
    // a half-empty list mid desktop-switch (7 windows became 2): the others are still listed, so they stay, though not "on screen"
    var up = book.update(snapshot: [1: [W(10)]], rawIDs: [10, 20, 30], livePIDs: [1, 2, 3], screens: scr)
    precondition(up.gone.isEmpty && up.windows[2]?.first?.id == 20 && up.windows[2]?.first?.onScreen == false && up.windows[3]?.count == 1)
    // a window sliding through coordinates outside every screen keeps where it was; an empty title keeps the old one
    up = book.update(snapshot: [1: [W(10, x: -3071, title: "")]], rawIDs: [10, 20, 30], livePIDs: [1, 2, 3], screens: scr)
    precondition(book.entries[10]?.win.at.minX == 0 && book.entries[10]?.win.title == "t")
    // really closed (the window server no longer lists it) or its app quit: gone, and its picture should go with it
    up = book.update(snapshot: [2: [W(20)]], rawIDs: [20, 30], livePIDs: [1, 2, 3], screens: scr)
    precondition(up.gone == [10] && up.windows[3]?.first?.id == 30)
    up = book.update(snapshot: [2: [W(20)]], rawIDs: [20, 30], livePIDs: [1, 2], screens: scr)
    precondition(up.gone == [30])
    // never seen on screen (a hidden Settings window) and no longer passing the filters: not kept
    book = WindowBook()
    _ = book.update(snapshot: [1: [W(40, on: false)]], rawIDs: [40], livePIDs: [1], screens: scr)
    up = book.update(snapshot: [:], rawIDs: [40], livePIDs: [1], screens: scr)
    precondition(up.gone == [40] && up.windows.isEmpty)
    // a picture: blank (not on screen), covered (Chromium app not painting: Claude read 56 of 64 see-through) and good
    precondition(Shot(seeThrough: 64) == .blank && Shot(seeThrough: 56) == .covered && Shot(seeThrough: 33) == .covered
                 && Shot(seeThrough: 32) == .good && Shot(seeThrough: 0) == .good)
    // Claude keeps a see-through overlay titled like its real window: on screen, yet every picture of it is blank. Twice blank and
    // never painted is not a window to switch to (it showed as a second Claude).
    book = WindowBook()
    let pair = [1: [W(50), W(51)]]
    func shown() -> [Int] { book.update(snapshot: pair, rawIDs: [50, 51], livePIDs: [1], screens: scr).windows[1]?.map(\.id) ?? [] }
    _ = shown(); book.saw(51, .blank)
    precondition(shown() == [50, 51]) // one blank can be a window still opening
    book.saw(51, .blank)
    precondition(shown() == [50])
    up = book.update(snapshot: [1: [W(50)]], rawIDs: [50, 51], livePIDs: [1], screens: scr)
    precondition(up.gone.isEmpty && up.windows[1]?.map(\.id) == [50]) // nor back through "still listed"
    book.saw(51, .good)
    precondition(shown() == [50, 51]) // it painted after all
    book.saw(51, .blank); book.saw(51, .blank)
    precondition(shown() == [50, 51]) // a window that has painted once stays
    // only a window fully under another is skipped by the background capture
    precondition(occludedWindows([W(1, z: 0), W(2, z: 1, w: 100)]) == [2])
    precondition(occludedWindows([W(1, z: 0, w: 300), W(2, z: 1, w: 400)]).isEmpty)
    precondition(occludedWindows([W(1, z: 0, w: 100), W(2, z: 1)]).isEmpty) // a small one in front doesn't hide the big one
    // tools
    precondition(Set(allTools.map(\.id)).count == allTools.count && allTools.count == 54)
    // PDF → Markdown: sizes become heading levels, bullets become lists, wrapped lines and hyphens rejoin,
    // page numbers and a header repeated on every page are dropped
    let L = { (t: String, s: CGFloat) in PDFLine(text: t, size: s, bold: false) }
    let mdPages = [[L("Report", 24), L("Acme", 9), L("Overview", 16), L("This sentence wraps across two lines and keeps go-", 11), L("ing here.", 11), L("• first", 11), L("1", 9)],
                   [L("Acme", 9), L("Second page text runs long enough to look like a full body line.", 11), L("2", 9)],
                   [L("Acme", 9), L("End.", 11), L("•", 11), L("•", 11), L("x", 11), L("y", 11), L("3", 9)]]
    precondition(markdown(from: mdPages) == "# Report\n\n## Overview\n\nThis sentence wraps across two lines and keeps going here.\n\n- first Second page text runs long enough to look like a full body line. End.\n- x\n- y\n",
                 markdown(from: mdPages))
    // …rows with aligned cells become a table; two columns of running text don't
    let C = { (cells: [(CGFloat, String)]) in PDFLine(text: cells.map(\.1).joined(separator: " "), size: 10, bold: false, cells: cells.map { (x: $0.0, text: $0.1) }) }
    precondition(markdown(from: [[C([(50, "Model"), (200, "BLEU"), (300, "Cost")]), C([(50, "Ours"), (203, "28.4"), (300, "2.3")]), C([(50, "Base"), (210, "26"), (305, "1.0")])]])
                 == "| Model | BLEU | Cost |\n| --- | --- | --- |\n| Ours | 28.4 | 2.3 |\n| Base | 26 | 1.0 |\n")
    let prose = String(repeating: "long words in a column ", count: 3)
    precondition(!markdown(from: [[C([(50, prose), (300, prose)]), C([(50, prose), (300, prose)])]]).contains("|"))
    // Scrolling screenshot: finds a 30-row scroll despite blank rows (0) and a fixed 5-row footer; no scroll → nil
    let page = (0..<300).map { $0 % 7 == 0 ? 0 : $0 * 31 + 1 }
    let footRows = [9001, 9002, 9003, 9004, 9005]
    let shot1 = Array(page[0..<100]) + footRows, shot2 = Array(page[30..<130]) + footRows
    precondition(fixedFooter(prev: shot1, next: shot2) == 5 && scrollOffset(prev: shot1, next: shot2, footer: 5) == 30)
    precondition(scrollOffset(prev: shot1, next: shot1, footer: 5) == nil)
    // Window Snap: right half of a 1000×800 area at the bottom of a 900-high main screen, in top-left coordinates
    precondition(snapFrame(CGRect(x: 0.5, y: 0, width: 0.5, height: 1), visible: CGRect(x: 0, y: 0, width: 1000, height: 800), mainHeight: 900)
                 == CGRect(x: 500, y: 100, width: 500, height: 800))
    // Shortcut tile looks: wide is opt-in for tools, default for the player; clearing the last key drops the entry
    let looks = ToolStore.shared
    looks.setLook("json", "size", "wide")
    precondition(looks.wide("json") && looks.wide(playerID) && !looks.wide("hash"))
    looks.setLook("json", "size", nil)
    precondition(!looks.wide("json") && looks.looks["json"] == nil)
    precondition(clock(83) == "1:23" && clock(3723) == "1:02:03")
    // Screen + Camera layout: the camera stays inside the video, side by side splits the width
    var lay = CamLayout(); let cv = CGSize(width: 1920, height: 1200)
    lay.center = CGPoint(x: 1.2, y: -0.3)
    precondition(CGRect(origin: .zero, size: cv).contains(lay.cameraRect(in: cv)) && lay.cameraRect(in: cv).width == 1920 * 0.22)
    lay.style = .side; lay.split = 0.3; lay.cameraLeft = true
    precondition(lay.cameraRect(in: cv).maxX < 1920 * 0.3 && lay.screenRect(in: cv, screenAspect: 1.6).minX >= 1920 * 0.3 - 1)
    precondition(ToolStore().favorites.allSatisfy { tool($0) != nil })
    let ts = ToolStore()
    ts.favorites = []
    ts.addShortcut("json"); ts.addShortcut("hash"); ts.addShortcut("zip", at: 0); ts.addShortcut("not-a-tool")
    precondition(ts.favorites == ["zip", "json", "hash"])
    ts.moveShortcut("hash", before: "zip")
    precondition(ts.favorites == ["hash", "zip", "json"])
    ts.addShortcut("json", at: 0) // re-adding moves it, never duplicates
    precondition(ts.favorites == ["json", "hash", "zip"])
    ts.removeShortcut("hash")
    precondition(ts.favorites == ["json", "zip"])
    precondition(cleanLink("https://x.com/a?utm_source=n&id=7&fbclid=abc") == "https://x.com/a?id=7")
    precondition(cleanLink("https://www.google.com/url?q=https://site.com/p?utm_medium=x&sa=D") == "https://site.com/p")
    precondition(cleanLinks(in: "see https://a.com/?gclid=1 now") == "see https://a.com/ now")
    let csv = "name,note\nAda,\"hi, there\"\nBob,\"say \"\"yo\"\"\""
    precondition(parseCSV(csv) == [["name", "note"], ["Ada", "hi, there"], ["Bob", "say \"yo\""]])
    precondition(jsonToCSV(csvToJSON(csv, delimiter: ",", typed: false), delimiter: ",") == csv)
    precondition(csvToJSON("a,b\n1,x", delimiter: ",", typed: true).contains("\"a\": 1"))
    precondition(parseRanges("1-3, 6, 9-", pageCount: 10) == [0, 1, 2, 5, 8, 9] && parseRanges("5-2, x", pageCount: 9).isEmpty)
    let html = markdownToHTML("# Title\n\nSome **bold** and `code`.\n\n- one\n- two")
    precondition(html.contains("<h1>Title</h1>") && html.contains("<strong>bold</strong>") && html.contains("<code>code</code>") && html.contains("<li>two</li>"))
    let pw = makePassword(length: 24, upper: true, digits: true, symbols: true)
    precondition(pw.count == 24 && pw.contains { $0.isUppercase } && pw.contains { $0.isNumber } && pw.contains { "!@#$%^&*-_=+?".contains($0) })
    precondition(makePassphrase(words: 5).split(separator: "-").count == 5)
    precondition(wifiEscape("My;Net\\") == "My\\;Net\\\\")
    precondition(formatJSON("{\"b\":1,\"a\":[1,2]}", pretty: false, sorted: true) == "{\"a\":[1,2],\"b\":1}" && formatJSON("{oops", pretty: true, sorted: false).hasPrefix("⚠️"))
    precondition(parseDate("1700000000")!.timeIntervalSince1970 == 1_700_000_000 && parseDate("1700000000000")!.timeIntervalSince1970 == 1_700_000_000)
    precondition(parseDate("2026-12-02T10:00:00Z") != nil && parseDate("not a date at all") == nil)
    let rotated = transformed(img.cgImage!, 1)!
    precondition(rotated.width == 100 && rotated.height == 200)
    precondition(bucket(for: URL(fileURLWithPath: "/x/a.HEIC")) == "Images" && bucket(for: URL(fileURLWithPath: "/x/a.dmg")) == "Installers" && bucket(for: URL(fileURLWithPath: "/x/a.zzz")) == "Other")
    // updates and tray jobs
    precondition(isNewer("v3.2.10", than: "3.2.9") && isNewer("3.3", than: "3.2.4") && !isNewer("3.2", than: "3.2.0") && !isNewer("v3.2.4", than: "3.2.4") && !isNewer("3.1.9", than: "3.2"))
    let jobFiles = ["a.png", "b.jpg", "c.pdf", "d.mov", "e.docx", "f.txt"].map { URL(fileURLWithPath: "/tmp/\($0)") }
    let applies = Dictionary(uniqueKeysWithValues: trayJobs.map { ($0.title(1), jobFiles.filter($0.accepts).map(\.lastPathComponent)) })
    precondition(applies["Compress 1 Image"] == ["a.png", "b.jpg"] && applies["Convert 1 Image to JPEG"] == ["a.png"] && applies["Compress 1 PDF"] == ["c.pdf"])
    precondition(applies["Merge 1 Files into One PDF"] == ["a.png", "b.jpg", "c.pdf"] && applies["Compress 1 Video"] == ["d.mov"] && applies["Zip It"]?.count == 6)
    precondition(applies["Convert 1 File to Markdown"] == ["c.pdf", "e.docx"])
    precondition((0..<8).map(pomodoroMinutes) == [25, 5, 25, 5, 25, 5, 25, 15])

    // calculator
    let calcCases: [(String, String?)] = [
        ("2+2", "4"), ("1200*0.15+40", "220"), ("(2+3)*(4-1)", "15"), ("((1+2)*(3+4))", "21"), ("7/2", "3.5"),
        ("2^3^2", "512"), ("-2^2", "-4"), ("80*15%", "12"), ("50%", "0.5"), ("1,200+1", "1201"), ("6×7", "42"), ("9÷3", "3"),
        ("0.1+0.2", "0.3"), ("sqrt(16)+1", "5"), ("2*pi", "6.283185307"), ("ln(e)", "1"), ("log(1000)", "3"), ("abs(-3)", "3"),
        ("10^30", "1e+30"), ("1/3", "0.3333333333"), (" 2 + 3 ", "5"), ("2π", "6.283185307"), ("3(1+1)", "6"), ("2 3", nil),
        ("2048", nil), ("e", nil), ("pi", nil), ("-3", nil), ("2+", nil), ("(3", nil), ("2*(1+2))", nil), ("1/0", nil), ("sqrt(", nil),
        ("%5", nil), ("", nil), ("hello", nil), ("1..2+1", nil), (String(repeating: "(", count: 200) + "1" + String(repeating: ")", count: 200), nil),
    ]
    for (s, want) in calcCases { precondition(calcText(s) == want, "calc \(s) → \(calcText(s) ?? "nil"), want \(want ?? "nil")") }
    precondition(calcLooksLikeMath("(3+4") && calcLooksLikeMath("2*(1+2))") && calcLooksLikeMath("sqrt(2") && !calcLooksLikeMath("1password") && !calcLooksLikeMath("(notes"))
    // solving for one unknown: what Glance shows, and what Return copies
    let solveCases: [(String, String?, String?)] = [
        ("0.2x + 5 = 45", "x = 200", "200"), ("3(x-2) = x + 10", "x = 8", "8"), ("a = 3", "a = 3", "3"), ("2n/4 = 7", "n = 14", "14"),
        ("x^2 = 9", "x = -3 or 3", "-3, 3"), ("sqrt(x) + x = 6", "x = 4", "4"), ("x^3 = 27", "x = 3", "3"), ("x^2 = 0", "x = 0", "0"),
        ("x(x+1) = 6", "x = -3 or 2", "-3, 2"), ("2^x = 1024", "x = 10", "10"),
        ("x = x + 1", "no solution", nil), ("x^2 = -1", "no solution", nil), ("1/x = 0", "no solution", nil), ("2x = x + x", "x can be anything", nil),
        ("1200*0.15+40", "= 220", "220"),
    ]
    for (s, shown, copied) in solveCases {
        let a = calcAnswer(s)
        precondition(a?.shown == shown && a?.copied == copied, "solve \(s) → \(a?.shown ?? "nil") / \(a?.copied ?? "nil")")
    }
    for s in ["2x + 3y = 5", "2x + 1", "1 + 1 = 2", "e = 2", "x = ", "x = 1 = 2", "foo = 3", "2048"] { precondition(calcAnswer(s) == nil, "solve \(s) should be nil") }
    precondition(calcLooksLikeMath("(2x+1 = 3") && !calcLooksLikeMath("x (notes"))
    precondition(parenBalance("(3+4") == 1 && parenBalance("(1)") == 0 && parenBalance("2*(1+2))") == -1 && parenBalance(")(") == -1)
    precondition(allTools.contains { $0.id == "empty-trash" && $0.quick != nil }, "Empty Trash runs from the Shortcuts bar")
    precondition(emptyTrashScript == "tell application \"Finder\" to empty trash")
    // Desktop right-click → New file: an empty file that never replaces one already there
    let newDir = FileManager.default.temporaryDirectory.appendingPathComponent("stash-newfile-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: newDir, withIntermediateDirectories: true)
    let first = try! newEmptyFile(in: newDir, ext: "md")
    precondition(first.lastPathComponent == "Untitled.md" && (try! Data(contentsOf: first)).isEmpty)
    try! Data("keep".utf8).write(to: first)
    precondition(try! newEmptyFile(in: newDir, ext: "md").lastPathComponent == "Untitled 2.md")
    precondition(try! newEmptyFile(in: newDir, ext: "md").lastPathComponent == "Untitled 3.md")
    precondition(try! String(contentsOf: first, encoding: .utf8) == "keep")
    precondition(try! newEmptyFile(in: newDir, ext: "txt").lastPathComponent == "Untitled.txt")
    precondition((try? newEmptyFile(in: newDir.appendingPathComponent("missing"), ext: "md")) == nil) // fails, doesn't loop
    try? FileManager.default.removeItem(at: newDir)
    print("selftest ok")
    exit(0)
}
