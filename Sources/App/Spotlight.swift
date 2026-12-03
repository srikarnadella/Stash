// Puts every tool into Spotlight (Core Spotlight), so typing "compress pdf" in ⌘Space finds it.
// Picking a result opens the tool (one-click tools run straight away). Only tools are indexed — never clipboard contents.
import AppKit
import SwiftUI
@preconcurrency import CoreSpotlight
import UniformTypeIdentifiers

let spotlightDomain = "stash.tools"
let oldSpotlightDomains = ["clipshelf.tools"] // from before the rename

@MainActor
func toolIconPNG(_ t: Tool) -> Data? {
    let r = ImageRenderer(content: ToolIcon(symbol: t.symbol, color: t.category.color, size: 64))
    r.scale = 2
    guard let cg = r.cgImage else { return nil }
    return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
}

@MainActor
func spotlightItems() -> [CSSearchableItem] {
    allTools.map { t in
        let a = CSSearchableItemAttributeSet(contentType: .content)
        a.title = t.name
        a.displayName = t.name
        a.contentDescription = "\(t.summary) — Stash \(t.category.rawValue) tool"
        a.keywords = [t.name, t.category.rawValue, "Stash", "tool"] + t.keywords.split(separator: " ").map(String.init)
        a.thumbnailData = toolIconPNG(t)
        let item = CSSearchableItem(uniqueIdentifier: "tool:\(t.id)", domainIdentifier: spotlightDomain, attributeSet: a)
        item.expirationDate = .distantFuture
        return item
    }
}

// Re-indexes from scratch (cheap: 47 small items), or removes everything when the setting is off.
@MainActor
func updateSpotlight(completion: ((Error?) -> Void)? = nil) {
    let index = CSSearchableIndex.default()
    let on = UserDefaults.standard.object(forKey: "spotlightTools") as? Bool ?? true
    let items = on ? spotlightItems() : []
    index.deleteSearchableItems(withDomainIdentifiers: [spotlightDomain] + oldSpotlightDomains) { err in
        guard err == nil, on else { completion?(err); return }
        index.indexSearchableItems(items) { completion?($0) }
    }
}

// A Spotlight result was picked: "tool:<id>" → open or run it.
func handleSpotlight(_ activity: NSUserActivity) -> Bool {
    guard activity.activityType == CSSearchableItemActionType,
          let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, id.hasPrefix("tool:"),
          let t = tool(String(id.dropFirst(5))) else { return false }
    DispatchQueue.main.async { launch(t) }
    return true
}

// `Stash --spotlightcheck`: indexes, then searches Stash's own Spotlight items to confirm they're there.
func runSpotlightCheck() {
    var indexErr: Error?
    var done = false
    MainActor.assumeIsolated { updateSpotlight { indexErr = $0; done = true } }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    if let indexErr { print("  ✗ indexing failed: \(indexErr.localizedDescription)"); exit(1) }
    sleep(2) // let Spotlight take them in
    for (q, expect) in [("compress", "Compress"), ("signature", "Sign PDF"), ("caffeinate", "Stay Awake"), ("zoom", "Screen + Camera")] {
        var found: [String] = []
        var finished = false
        let query = CSSearchQuery(queryString: "title == \"*\(q)*\"cd || keywords == \"*\(q)*\"cd", queryContext: {
            let c = CSSearchQueryContext(); c.fetchAttributes = ["title"]; return c
        }())
        query.foundItemsHandler = { items in found += items.compactMap { $0.attributeSet.title } }
        query.completionHandler = { _ in finished = true }
        query.start()
        let deadline = Date().addingTimeInterval(10)
        while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        let ok = found.contains { $0.contains(expect) }
        print(ok ? "  ✓ “\(q)” finds \(found.sorted().joined(separator: ", "))" : "  ✗ “\(q)” found \(found)")
        if !ok { exit(1) }
    }
    print("spotlightcheck ok")
    exit(0)
}
