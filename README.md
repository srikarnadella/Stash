<img src="docs/screenshots/icon.png" width="96" align="right" alt="Stash icon">

# Stash

Clipboard history, a Shortcuts shelf, a live notch and a toolbox of 54 tools for macOS — all local. No accounts, no uploads; nothing leaves your Mac (the exceptions: the Network Speed Test uses Apple's built-in `networkQuality`, Download Video fetches the link you give it, Spotify album art comes from Spotify, and the daily update check asks GitHub for the latest release).

![The shelf in Clipboard mode](docs/screenshots/shelf-clipboard.png)

## Download

**[⬇ Download Stash.dmg](https://github.com/srikarnadella/Stash/releases/latest/download/Stash.dmg)** · [Website](https://srikarnadella.github.io/Stash/) — macOS 15 or later, Apple Silicon and Intel.

1. Open `Stash.dmg` and drag **Stash** onto **Applications**.
2. Open Stash from Applications. macOS will say it can't verify the app (it isn't notarized by Apple). Click **Done**, then open **System Settings → Privacy & Security**, scroll down, click **Open Anyway** next to Stash and confirm. You only do this once.
3. When Stash asks, turn on **Accessibility** for it so it can paste for you.
4. Press **⌃⌘V** to open your clipboard history.

Stash checks for updates once a day and asks before installing (menu-bar icon → **Check for Updates…**; turn it off in Settings).

## What it does

**The shelf** drops down from the top of the screen.

| Shortcut | Opens |
|---|---|
| ⌃⌘V | **Clipboard** — everything you've copied: text, links, images (searchable by the text inside them), files, colors |
| ⌃⌘B | **Shortcuts** — your chosen tools as tiles; 1–9 runs one. Type to search every tool *and* your apps: matching apps come first, so `vscode` ↩ opens VS Code |
| ⌃⌘G | **Glance** — the notch panel in the shelf: song, next meeting, timers, file tray; type to open an app, or type math |
| Tab | cycles Clipboard → Shortcuts → **Glance** (the notch panel: song, next meeting, timers, file tray, app search); reorder the tabs in **Settings → Shelf** |
| ⌘← ⌘→ | changes Clipboard tab (Favorites, History, kinds, collections) |
| ⌃⌘1…⌃⌘0 | pastes a recent clip without opening anything |

The shelf's tabs are icons; point at one to see its name. The pin in the search row keeps the shelf open while you work in other apps (pastes still go to the app underneath); Esc or the shortcut closes it and lets go of the pin.

Every shortcut, in any app or inside the shelf, can be changed in **Settings → Keyboard**: click it and press the keys you want.

Clipboard extras: search filters (`app:safari type:image today >1w`), favorites and colored collections, titles, ⌘-click multi-paste, a paste queue, Quick Look (Space), text/color/image transforms, undo delete (⌘Z). Copies that password managers mark as secret are never saved.

![The shelf in Shortcuts mode](docs/screenshots/shelf-shortcuts.png)

Shortcuts tiles are yours to arrange: right-click → **Customize Tile…** to make one wide, rename it, recolour it or change its icon. While Music or Spotify plays, a player tile joins the row (album art, vinyl or waves; drag it anywhere, or hide it).

![Shortcuts with the music player](docs/screenshots/shelf-player.png)

**The notch** comes alive: album art and levels beside it while music plays, a running timer, and a moment of volume or charging as they change. Hover it and the shelf drops down on its **Glance** tab: the song with progress and controls, your next meeting, quick timers, and a file tray you can drag files onto and AirDrop from, with search and the other tabs a click away. It doesn't take the keyboard and goes away when the pointer leaves, unless you click into it or pin it. Double-click the tray (or click **+**) to pick several files in Finder. The tray's ✨ button runs a batch job on everything in it: compress images, PDFs or videos, convert images to JPEG, strip photo metadata, convert to Markdown, merge into one PDF, or zip it all. Results land in Downloads and take their originals' places in the tray. Right-click a PDF, Word or PowerPoint file in the tray, or a copied one in Clipboard, for **Copy as Markdown**. The timer's **Focus** button runs Pomodoro rounds: 25 minutes of focus, a 5-minute break, four rounds, then a 15-minute break, each starting by itself; breaks show in green. Each part can be turned off in Settings.

**A calculator in Glance**: press ⌃⌘G and type math, like `1200*0.15+40`, `80*15%` or `sqrt(144)*2^3`. The answer shows as you type, and Return copies it. Type an equation in one unknown, like `0.2x + 5 = 45` or `x^2 = 9`, and it solves for x. Unmatched parentheses outline the search box in red.

![The Glance tab](docs/screenshots/shelf-glance.png)

**The main window** (menu-bar icon → Open Stash, or open the app from Spotlight/Finder) holds every tool. Drag any tool onto the shelf to add it to Shortcuts. Every tool is also searchable in Spotlight (⌘Space → "compress pdf").

![Main window](docs/screenshots/main-home.png)

| Category | Tools |
|---|---|
| Video | Download Video, Record Screen, Screen + Camera, Camera Mirror, Video to GIF, Compress Video |
| Audio | Record Audio, Extract Audio, Convert Audio |
| Images | Screenshot, Text from Screen, Scrolling Screenshot, Convert, Compress, Rotate & Flip, Remove Metadata, Color Picker |
| Docs | PDF ↔ Word, Convert to Markdown (PDF, Word, PowerPoint), Merge, Organize, Extract/Delete Pages, Split, PDF to Images, Markdown to PDF, PowerPoint to PDF, Sign, Compress PDF |
| Files | Find Duplicates, Zip & Unzip, Organize Downloads, File Tray |
| Mac | Network/Disk Speed Test, Display Control, Clipboard History, Battery Health, Clean Keyboard, Fix "App Is Damaged", Storage Explorer, Stay Awake, Wi-Fi QR Code, Uninstall App, Eject Disks, Empty Trash, Window Snap (⌃⌥ arrows and letters) |
| Developer | JSON Formatter, Clean Links, Password Generator, Time Converter, CSV ↔ JSON, Hash Generator |

**App Switcher** (off by default): Settings → Notch, ⌘Tab & Dock → "Use Stash's App Switcher" replaces the system ⌘Tab with Stash's own switcher, in the style you pick for it. One icon per app, Finder always first, then most recent first, with Dock badges. ⌘Tab / ⌘⇧Tab step through every window: an app with two windows is two stops, so you never need another key to reach the second one. ←/→ also move, ⌘Q quits and ⌘H hides the selected app, ⌘Esc cancels, and letting go of ⌘ switches (restoring a hidden app or minimized window). "Show window pictures" shows a card for each window of the selected app above the icons, the current one ringed, or, with Window pictures set to Full screen, the window full size right where it sits; "Names under icons" puts a name under every icon. Previews need Screen Recording, the switcher needs Accessibility. macOS can't draw a window on another desktop (full-screen apps are on their own), so those show the last picture Stash took of them, retaken every few seconds while you're on that desktop; until you've been there once, the card says "Switch to it once to preview". The pictures stay in memory and are never saved. There are no tiles grouped by desktop.

**Looks and the guide:** in Settings → Notch, ⌘Tab & Dock, the shelf that drops from the notch, ⌘Tab and Dock previews each have their own Style (Black, Light, Glass). The **Welcome Guide** (menu bar, or Settings → General) walks through all of them.

**Dock window previews** (off by default): Settings → Notch, ⌘Tab & Dock → "Show window previews on hover". Rest the pointer on a running app's Dock icon and its windows (up to 8) rise above it with their titles; click one to bring it forward. "Window pictures" picks Thumbnail, or Full screen, which also shows the window you're pointing at full size where it sits. It needs Accessibility and Screen Recording. A window that's minimized or on another desktop shows the last picture Stash took of it. It doesn't work with an auto-hidden Dock yet.

**New file from the Desktop**: right-click an empty spot on the Desktop and choose **New Markdown File** or **New Text Note**. Turn it on once under **Settings → General**. It works on the Desktop only, and may not show if your Desktop is synced with iCloud.

**Finder Quick Actions**: right-click a file in Finder and choose **Quick Actions** (or **Services**) to run a tool on it without opening Stash. Each action shows only for the files it works on, and saves its result next to the original:

| Right-click on | Actions |
|---|---|
| Word, RTF, ODT, HTML, Markdown, PowerPoint, Keynote | Convert to PDF |
| PDF | Convert to Word, Convert to Markdown, Compress PDF, PDF to Images, Merge into PDF |
| Word, PowerPoint | Convert to Markdown |
| Images | Convert to PNG, Convert to JPEG, Compress Image, Remove Metadata, Merge into PDF |
| Videos | Compress Video, Extract Audio, Make GIF |

If an action is missing, turn it on in System Settings → Keyboard → Keyboard Shortcuts → Services → Files and Folders.

![Screen + Camera tool](docs/screenshots/tool-screen-camera.png)

## Build and install

Requires macOS 15+ and the Xcode command-line tools (`xcode-select --install`). No other dependencies.

```sh
./build.sh            # builds build/Stash.app and runs the self-test
./build.sh install    # also replaces /Applications/Stash.app and relaunches it
./build.sh dmg        # builds a universal app and packages build/Stash.dmg for sharing
```

On first launch, grant **Accessibility** (System Settings → Privacy & Security) so Stash can paste for you. Some tools ask for more when first used: Screen Recording, Camera, Microphone, Location (for the Wi-Fi network name), Calendar (next meeting in the notch), and control of Keynote, Music or Spotify.

Optional: `brew install yt-dlp` lets Download Video handle YouTube and similar sites (direct video links work without it).

### Signing

`build.sh` signs with a local self-signed certificate named **Clipshelf Local Signing** if it's in your keychain, so macOS keeps the Accessibility permission across rebuilds. Without it the build is ad-hoc signed and the permission has to be re-granted after every build.

## Checks

| Command | What it checks |
|---|---|
| `build/Stash.app/Contents/MacOS/Stash --selftest` | Logic: clip storage, search filters, colors, text transforms, Shortcuts list and tile looks, layouts, scrolling-screenshot stitching, window snap positions (runs on every build) |
| `… --toolcheck` | Real file pipelines on generated samples: image/PDF/Word/Markdown/audio/video/GIF/zip conversions and the Screen + Camera compositor |
| `… --spotlightcheck` | Tools are indexed and findable in Spotlight |
| `… --mock` | Sample data for screenshots (`MOCK_MAIN=home`, `MOCK_MODE=shortcuts`, `MOCK_PLAYER=1`, `MOCK_NOTCH=open`, …; see `runMock` in `AppDelegate.swift`). Nothing is saved |

All checks work in temp folders and never touch your real history or settings.

## Project layout

```
Sources/
  main.swift          entry point
  App/                app delegate, menus, settings, onboarding, Spotlight, Finder Quick Actions
  Shared/             code the app and the Finder extension both use
  Clipboard/          clip model, SQLite store, clipboard watcher, pasting, hotkeys
  Shelf/              the shelf UI, Shortcuts mode, the music player and the live notch
  Tools/              tool kit (shared UI), main window, and the tools by category
  Checks/             --selftest and --toolcheck
Extension/            the Finder extension: the Desktop's New file menu
Design/icon.swift     draws the app icon (build.sh turns it into AppIcon.icns)
docs/screenshots/     images for this README
build/                build output (not checked in)
```

## Where data lives

- Clips: `~/Library/Application Support/Stash/` (`clips.sqlite` plus an `images/` folder)
- Settings: the `local.clipshelf` defaults domain
- Tool results: `~/Downloads` (Finder Quick Actions: next to the original file)

The app was called **Clipshelf** before; the bundle ID (`local.clipshelf`) and the signing certificate keep that name on purpose, because macOS ties permissions, settings and the login item to them. An old `Application Support/Clipshelf` folder is moved to `Stash` automatically on first launch.
