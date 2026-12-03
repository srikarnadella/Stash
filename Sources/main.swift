// Stash — clipboard history, a Shortcuts shelf and a toolbox for macOS. Everything stays on this Mac.
// Entry point: check modes, then start the app. The code lives in Sources/{App,Clipboard,Shelf,Tools,Checks}.
import AppKit

let isMock = CommandLine.arguments.contains("--mock")          // sample data for screenshots; nothing is saved
let isSelfTest = CommandLine.arguments.contains("--selftest")

if CommandLine.arguments.contains("--toolcheck") { runToolCheck() }
if CommandLine.arguments.contains("--spotlightcheck") { runSpotlightCheck() }
if isSelfTest { runSelfTest() }

registerDefaults()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
