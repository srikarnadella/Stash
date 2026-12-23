// The Finder extension inside Stash.app: adds New Markdown File and New Text Note to the Desktop's right-click menu.
import AppKit
import FinderSync

@objc(StashFinderSync)
final class StashFinderSync: FIFinderSync {
    // The real Desktop: a sandboxed extension's own home folder is its container.
    private let desktop = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir)).appendingPathComponent("Desktop")

    override init() {
        super.init()
        // "/" and not just the Desktop: with only the Desktop listed, macOS 26 asks for a menu in a window showing that folder but never
        // on the wallpaper itself. menu(for:) is what limits the items to the Desktop.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/"), desktop]
    }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        // Only the empty space of the Desktop itself, not the folders inside it.
        guard kind == .contextualMenuForContainer,
              FIFinderSyncController.default().targetedURL()?.standardizedFileURL.path == desktop.path else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: "New Markdown File", action: #selector(newMarkdown), keyEquivalent: "").image = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: nil)
        menu.addItem(withTitle: "New Text Note", action: #selector(newText), keyEquivalent: "").image = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)
        return menu
    }

    @objc func newMarkdown() { create("md") }
    @objc func newText() { create("txt") }

    private func create(_ ext: String) {
        do { NSWorkspace.shared.open(try newEmptyFile(in: desktop, ext: ext)) }
        catch { NSLog("Stash new file failed: %@", error.localizedDescription); NSSound.beep() }
    }
}
