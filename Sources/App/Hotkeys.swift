// Keyboard shortcuts. Every one can be changed in Settings by pressing the keys you want; each is stored as
// "keyCode,modifiers,label" under "key.<name>". Arrows, Return, Esc and the number keys in the shelf stay fixed.
import AppKit
import SwiftUI
import Carbon.HIToolbox

let comboMods: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

func modsLabel(_ m: NSEvent.ModifierFlags) -> String {
    (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "")
}

struct KeyCombo: Equatable {
    var key: Int
    var mods: NSEvent.ModifierFlags
    var keyLabel: String

    var label: String { modsLabel(mods) + keyLabel }
    var carbonMods: Int {
        (mods.contains(.command) ? cmdKey : 0) | (mods.contains(.option) ? optionKey : 0) | (mods.contains(.control) ? controlKey : 0) | (mods.contains(.shift) ? shiftKey : 0)
    }
    // A key with no ⌘, ⌃ or ⌥ would also type into the search field.
    var typesText: Bool { mods.intersection([.command, .control, .option]).isEmpty && ![48, 53, 123, 124, 125, 126].contains(key) }
    func matches(_ e: NSEvent) -> Bool { Int(e.keyCode) == key && e.modifierFlags.intersection(comboMods) == mods }

    var stored: String { "\(key),\(mods.rawValue),\(keyLabel)" }
    init(key: Int, mods: NSEvent.ModifierFlags, keyLabel: String) { self.key = key; self.mods = mods; self.keyLabel = keyLabel }
    init?(stored: String) {
        let p = stored.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
        guard p.count == 3, let k = Int(p[0]), let m = UInt(p[1]) else { return nil }
        self.init(key: k, mods: NSEvent.ModifierFlags(rawValue: m).intersection(comboMods), keyLabel: String(p[2]))
    }
}

func keyLabel(_ e: NSEvent) -> String {
    let named = [48: "⇥", 49: "Space", 36: "↩", 76: "⌤", 51: "⌫", 117: "⌦", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
                 115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
                 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
    return named[Int(e.keyCode)] ?? (e.charactersIgnoringModifiers ?? "?").uppercased()
}

enum Shortcut: String, CaseIterable, Identifiable {
    case openClipboard, openShortcuts, openGlance, pasteRecent, windowSnap
    case switchMode, nextTab, previousTab, preview, previewWhileSearching, favorite, nameClip, deleteClip, undoDelete
    var id: String { rawValue }

    var title: String {
        switch self {
        case .openClipboard: "Open Clipboard"
        case .openShortcuts: "Open Shortcuts"
        case .openGlance: "Open Glance"
        case .pasteRecent: "Paste a recent clip"
        case .windowSnap: "Window Snap"
        case .switchMode: "Next shelf tab"
        case .nextTab: "Next tab"
        case .previousTab: "Previous tab"
        case .preview: "Preview the selected clip"
        case .previewWhileSearching: "Preview while searching"
        case .favorite: "Favorite"
        case .nameClip: "Name a clip"
        case .deleteClip: "Delete"
        case .undoDelete: "Undo delete"
        }
    }
    var global: Bool { [.openClipboard, .openShortcuts, .openGlance, .pasteRecent, .windowSnap].contains(self) }
    // These two keep their own keys (1–0, arrows and letters); only the modifiers are chosen.
    var modifiersOnly: Bool { self == .pasteRecent || self == .windowSnap }
    var suffix: String { self == .pasteRecent ? "1 … 0" : self == .windowSnap ? "arrows / letters" : "" }

    var fallback: KeyCombo {
        switch self {
        case .openClipboard, .openShortcuts:
            // Carries over the letter-and-modifier choice from earlier versions.
            let d = UserDefaults.standard
            let letter = d.string(forKey: self == .openClipboard ? "hotkeyLetter" : "shortcutsLetter") ?? (self == .openClipboard ? "v" : "b")
            let legacy: [NSEvent.ModifierFlags] = [[.control, .command], [.option, .command], [.shift, .command], [.control, .option]]
            return KeyCombo(key: hotkeyCode(letter, fallback: self == .openClipboard ? kVK_ANSI_V : kVK_ANSI_B),
                            mods: legacy[min(max(d.integer(forKey: "hotkeyMods"), 0), legacy.count - 1)], keyLabel: keyName(letter))
        case .openGlance: return KeyCombo(key: kVK_ANSI_G, mods: [.control, .command], keyLabel: "G")
        case .pasteRecent: return KeyCombo(key: -1, mods: [.control, .command], keyLabel: "")
        case .windowSnap: return KeyCombo(key: -1, mods: [.control, .option], keyLabel: "")
        case .switchMode: return KeyCombo(key: kVK_Tab, mods: [], keyLabel: "⇥")
        case .nextTab: return KeyCombo(key: kVK_RightArrow, mods: .command, keyLabel: "→")
        case .previousTab: return KeyCombo(key: kVK_LeftArrow, mods: .command, keyLabel: "←")
        case .preview: return KeyCombo(key: kVK_Space, mods: [], keyLabel: "Space")
        case .previewWhileSearching: return KeyCombo(key: kVK_ANSI_Y, mods: .command, keyLabel: "Y")
        case .favorite: return KeyCombo(key: kVK_ANSI_P, mods: .command, keyLabel: "P")
        case .nameClip: return KeyCombo(key: kVK_ANSI_T, mods: .command, keyLabel: "T")
        case .deleteClip: return KeyCombo(key: kVK_Delete, mods: .command, keyLabel: "⌫")
        case .undoDelete: return KeyCombo(key: kVK_ANSI_Z, mods: .command, keyLabel: "Z")
        }
    }

    var defaultsKey: String { "key." + rawValue }
    var combo: KeyCombo { UserDefaults.standard.string(forKey: defaultsKey).flatMap(KeyCombo.init(stored:)) ?? fallback }
    var label: String { modifiersOnly ? modsLabel(combo.mods) : combo.label }

    // Another shortcut in the same place (global, or in the shelf) already set to these keys.
    var clash: Shortcut? {
        Shortcut.allCases.first { $0 != self && $0.global == global && !$0.modifiersOnly && !modifiersOnly && $0.combo.key == combo.key && $0.combo.mods == combo.mods }
    }
}

var hotkeyLabel: String { Shortcut.openClipboard.label }
var shortcutsHotkeyLabel: String { Shortcut.openShortcuts.label }
var glanceHotkeyLabel: String { Shortcut.openGlance.label }
var hotkeyParts: [String] { let c = Shortcut.openClipboard.combo; return modsLabel(c.mods).map(String.init) + [c.keyLabel] }

// Click, then press the keys. Esc cancels; shortcuts that work in any app need ⌘, ⌃ or ⌥.
struct ShortcutRecorder: View {
    let shortcut: Shortcut
    @AppStorage var stored: String
    @State private var recording = false
    @State private var monitor: Any?

    init(_ s: Shortcut) { shortcut = s; _stored = AppStorage(wrappedValue: "", s.defaultsKey) }

    var body: some View {
        let _ = stored // redraw when it changes
        HStack(spacing: 6) {
            if let other = shortcut.clash { Text("Also \(other.title)").font(.caption).foregroundStyle(.orange) }
            Button { recording ? stop() : start() } label: {
                Text(recording ? (shortcut.modifiersOnly ? "Press modifiers + any key" : "Press keys…") : shortcut.modifiersOnly ? modsLabel(shortcut.combo.mods) + " " + shortcut.suffix : shortcut.combo.label)
                    .font(.system(size: 12, weight: .medium, design: .rounded)).frame(minWidth: 96)
            }
            .buttonStyle(.bordered).tint(recording ? .accentColor : nil)
            if !stored.isEmpty {
                Button { stored = "" } label: { Image(systemName: "arrow.uturn.backward.circle") }.buttonStyle(.borderless).help("Back to \(shortcut.modifiersOnly ? modsLabel(shortcut.fallback.mods) : shortcut.fallback.label)")
            }
        }
        .onDisappear(perform: stop)
    }

    func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let mods = e.modifierFlags.intersection(comboMods)
            if e.keyCode == 53, mods.isEmpty { stop(); return nil }
            if shortcut.global, mods.intersection([.command, .control, .option]).isEmpty { NSSound.beep(); return nil }
            stored = KeyCombo(key: Int(e.keyCode), mods: mods, keyLabel: keyLabel(e)).stored
            stop()
            return nil
        }
    }

    func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }
}
