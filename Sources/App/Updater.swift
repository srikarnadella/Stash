// Updates from GitHub releases: checks the latest release once a day (and from the menu), and on OK downloads
// Stash.dmg, copies the new app over this one, and relaunches. The only thing sent is GitHub's public API request.
import AppKit

let releasesAPI = URL(string: "https://api.github.com/repos/srikarnadella/Stash/releases/latest")!
var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

// "v3.2.10" is newer than "3.2.9"; "3.2" and "3.2.0" are the same.
func isNewer(_ a: String, than b: String) -> Bool {
    func parts(_ s: String) -> [Int] { s.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 } }
    let x = parts(a), y = parts(b)
    for i in 0..<max(x.count, y.count) {
        let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
        if p != q { return p > q }
    }
    return false
}

@MainActor
final class Updater {
    static let shared = Updater()
    private struct Release: Decodable {
        let tag_name: String
        let body: String?
        let assets: [Asset]
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
    }
    private var busy = false

    func start() {
        guard !isMock else { return }
        UserDefaults.standard.register(defaults: ["autoUpdate": true])
        Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in Task { @MainActor in Updater.shared.checkIfDue() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.checkIfDue() }
    }

    private func checkIfDue() {
        let d = UserDefaults.standard
        guard d.bool(forKey: "autoUpdate"), Date().timeIntervalSince1970 - d.double(forKey: "lastUpdateCheck") > 20 * 3600 else { return }
        check(manual: false)
    }

    func check(manual: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            var req = URLRequest(url: releasesAPI, timeoutInterval: 20)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let r = try? JSONDecoder().decode(Release.self, from: data) else {
                if manual { alert("Couldn't check for updates", "Check your internet connection and try again.") }
                return
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
            let version = r.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard isNewer(version, than: appVersion), let dmg = r.assets.first(where: { $0.name.hasSuffix(".dmg") }) else {
                if manual { alert("Stash is up to date", "You have the newest version, \(appVersion).") }
                return
            }
            if !manual && UserDefaults.standard.string(forKey: "skippedVersion") == version { return }
            NSApp.activate()
            let a = NSAlert()
            a.messageText = "Stash \(version) is available"
            let notes = (r.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            a.informativeText = "You have \(appVersion)." + (notes.isEmpty ? "" : "\n\n" + String(notes.prefix(600)))
            a.addButton(withTitle: "Install and Relaunch")
            a.addButton(withTitle: "Later")
            a.addButton(withTitle: "Skip This Version")
            switch a.runModal() {
            case .alertFirstButtonReturn: await install(dmg.browser_download_url, version: version)
            case .alertThirdButtonReturn: UserDefaults.standard.set(version, forKey: "skippedVersion")
            default: break
            }
        }
    }

    private func install(_ url: URL, version: String) async {
        toast("Downloading Stash \(version)…", symbol: "arrow.down.circle.fill")
        let target = URL(fileURLWithPath: Bundle.main.bundlePath)
        let staged = target.deletingLastPathComponent().appendingPathComponent(".Stash-\(version).app") // same volume, so the swap is a rename
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("stash-update-\(UUID().uuidString)")
        do {
            let (tmp, _) = try await URLSession.shared.download(from: url)
            let dmg = mount.appendingPathExtension("dmg")
            try FileManager.default.moveItem(at: tmp, to: dmg)
            defer { try? FileManager.default.removeItem(at: dmg) }
            guard await shell("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path]).code == 0 else {
                throw ToolError("Couldn't open the downloaded disk image.")
            }
            defer { Task { _ = await shell("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) } }
            let app = mount.appendingPathComponent("Stash.app")
            try? FileManager.default.removeItem(at: staged)
            let copy = await shell("/usr/bin/ditto", [app.path, staged.path])
            guard copy.code == 0 else { throw ToolError("Couldn't copy the new version next to this one (\(copy.out.trimmingCharacters(in: .whitespacesAndNewlines))).") }
            // Refuse anything that isn't a validly signed Stash.
            guard await shell("/usr/bin/codesign", ["--verify", "--deep", staged.path]).code == 0,
                  Bundle(url: staged)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                try? FileManager.default.removeItem(at: staged)
                throw ToolError("The download didn't check out, so nothing was changed.")
            }
        } catch {
            alert("Update failed", "\(error.localizedDescription)\n\nYou can download it from the website instead.")
            NSWorkspace.shared.open(url)
            return
        }
        // Swap the new app in now (this running copy keeps its already-open files), then reopen once this one has quit.
        do { _ = try FileManager.default.replaceItemAt(target, withItemAt: staged) } catch {
            try? FileManager.default.removeItem(at: staged)
            return alert("Update failed", error.localizedDescription)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", target.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
