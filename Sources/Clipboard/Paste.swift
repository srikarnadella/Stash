// Writing to the clipboard and pasting into the frontmost app, clip image tools, and global hotkeys.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import Vision
import CryptoKit
import ServiceManagement
import UniformTypeIdentifiers
import SQLite3

// MARK: - Paste

// Finds which physical key types `char` in the current keyboard layout (so ⌘V works on Dvorak, AZERTY, …).
func keyCode(for char: String, fallback: Int = kVK_ANSI_V) -> CGKeyCode {
    guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
          let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return CGKeyCode(fallback) }
    let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    return layoutData.withUnsafeBytes { buf -> CGKeyCode in
        guard let layout = buf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return CGKeyCode(fallback) }
        for code in 0..<128 {
            var dead: UInt32 = 0, len = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                     OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
            if err == noErr, len > 0, String(utf16CodeUnits: chars, count: len) == char { return CGKeyCode(code) }
        }
        return CGKeyCode(fallback)
    }
}

// Synthesizes ⌘V into the frontmost app. Without Accessibility permission this is a no-op (the item is still copied).
func sendCmdV() {
    guard AXIsProcessTrusted() else { return }
    PasteQueue.shared.ignoreUntil = Date().addingTimeInterval(0.8)
    let v = keyCode(for: "v")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }
    // If a queue is running, put its next item back once our paste has landed.
    if PasteQueue.shared.active { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { PasteQueue.shared.loadHead() } }
}

// Puts content on the clipboard (without re-capturing it), optionally pasting it.
func fillPasteboard(paste: Bool = false, _ fill: (NSPasteboard) -> Void) {
    let pb = NSPasteboard.general
    pb.clearContents()
    fill(pb)
    watcher.last = pb.changeCount
    if paste { sendCmdV() }
}

func write(_ clip: Clip, plain: Bool) {
    let s = Store.shared
    fillPasteboard { pb in
        if plain { pb.setString(clip.plainText, forType: .string); return }
        switch clip.kind {
        case .image: if let n = clip.image, let img = NSImage(contentsOf: s.imagesDir.appendingPathComponent(n)) { pb.writeObjects([img]) }
        case .file: pb.writeObjects(clip.text.split(separator: "\n").map { NSURL(fileURLWithPath: String($0)) })
        default:
            if let r = clip.rich, let data = try? Data(contentsOf: s.imagesDir.appendingPathComponent(r)) {
                pb.setData(data, forType: r.hasSuffix(".rtf") ? .rtf : .html)
            }
            pb.setString(clip.text, forType: .string)
        }
    }
}

func paste(_ clip: Clip, plain: Bool = false) {
    write(clip, plain: plain)
    Store.shared.bump(clip.id)
    sendCmdV()
}

// Several clips at once: images/files go as multiple items, anything with text is joined with new lines.
func pasteMany(_ clips: [Clip]) {
    let s = Store.shared
    fillPasteboard(paste: true) { pb in
        if clips.allSatisfy({ $0.kind == .image || $0.kind == .file }) {
            var objects: [NSPasteboardWriting] = []
            for c in clips {
                if c.kind == .image, let n = c.image, let img = NSImage(contentsOf: s.imagesDir.appendingPathComponent(n)) { objects.append(img) }
                if c.kind == .file { objects += c.text.split(separator: "\n").map { NSURL(fileURLWithPath: String($0)) } }
            }
            pb.writeObjects(objects)
        } else {
            pb.setString(clips.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n"), forType: .string)
        }
    }
}

func pasteText(_ text: String) { fillPasteboard(paste: true) { $0.setString(text, forType: .string) } }
func copyText(_ text: String) { fillPasteboard { $0.setString(text, forType: .string) } }

func clipProvider(_ c: Clip) -> NSItemProvider {
    switch c.kind {
    case .image: if let n = c.image, let p = NSItemProvider(contentsOf: Store.shared.imagesDir.appendingPathComponent(n)) { return p }
    // ponytail: drags only the first file of a multi-file clip; register more items if that matters
    case .file: if let f = c.text.split(separator: "\n").first, let p = NSItemProvider(contentsOf: URL(fileURLWithPath: String(f))) { return p }
    case .link: if let u = URL(string: c.text) { return NSItemProvider(object: u as NSURL) }
    default: break
    }
    return NSItemProvider(object: c.text as NSString)
}

// MARK: - Image tools

func imageData(_ c: Clip) -> Data? { c.image.flatMap { try? Data(contentsOf: Store.shared.imagesDir.appendingPathComponent($0)) } }

func pixelSize(_ c: Clip) -> CGSize? {
    imageData(c).flatMap { NSBitmapImageRep(data: $0) }.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
}

func scaledPNG(_ data: Data, factor: CGFloat) -> Data? {
    guard let src = NSBitmapImageRep(data: data) else { return nil }
    let w = max(1, Int(CGFloat(src.pixelsWide) * factor)), h = max(1, Int(CGFloat(src.pixelsHigh) * factor))
    guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
    NSGraphicsContext.current?.imageInterpolation = .high
    src.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.restoreGraphicsState()
    return out.representation(using: .png, properties: [:])
}

// ponytail: exports pile up in ~/Library/Caches/Stash/exports; macOS may clear Caches, add cleanup if it grows
func exportFile(_ data: Data, ext: String) -> URL? {
    let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Stash/exports")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
    let url = dir.appendingPathComponent("Clip \(f.string(from: Date())).\(ext)")
    return (try? data.write(to: url)) != nil ? url : nil
}

func pasteImage(_ c: Clip, factor: CGFloat) {
    guard let d = imageData(c), let png = scaledPNG(d, factor: factor) else { return }
    fillPasteboard(paste: true) { $0.setData(png, forType: .png) }
}

func pasteImageFile(_ c: Clip, jpeg: Bool) {
    guard let d = imageData(c), let rep = NSBitmapImageRep(data: d),
          let out = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) : d,
          let url = exportFile(out, ext: jpeg ? "jpg" : "png") else { return }
    fillPasteboard(paste: true) { $0.writeObjects([url as NSURL]) }
}

func saveImageAs(_ c: Clip) {
    guard let d = imageData(c) else { return }
    let p = NSSavePanel()
    p.allowedContentTypes = [.png]
    p.nameFieldStringValue = (c.title ?? "Clip") + ".png"
    NSApp.activate()
    if p.runAboveStash() == .OK, let url = p.url { try? d.write(to: url) }
}

// MARK: - Global hotkeys (Carbon, no permission needed)

var hotkeyActions: [UInt32: () -> Void] = [:]

@discardableResult
func registerHotkey(_ key: Int, mods: Int = cmdKey | controlKey, _ action: @escaping () -> Void) -> EventHotKeyRef? {
    let id = UInt32(hotkeyActions.count + 1)
    hotkeyActions[id] = action
    var ref: EventHotKeyRef?
    RegisterEventHotKey(UInt32(key), UInt32(mods), EventHotKeyID(signature: OSType(0x53545348) /* "STSH" */, id: id), GetApplicationEventTarget(), 0, &ref)
    return ref
}

func installHotkeyHandler() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var hk = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
        hotkeyActions[hk.id]?()
        return noErr
    }, 1, &spec, nil, nil)
}
