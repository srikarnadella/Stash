# One Stash: Settings, Welcome Guide and the three features in step

## Intent
The notch, ⌘Tab and Dock previews share one job (getting around the Mac easily) but feel like three apps.
Make them look, set up and be introduced as one. Keep every core feature.

## Goals
1. Settings reorganised as a sidebar window.
2. One Welcome Guide that replaces the Welcome Guide and the Switcher Tour.
3. ⌘Tab and Dock previews share one window card and panel; all three share a panel style: Black, Light, Glass.

## Not now
Main window and tool pages, renaming ("Shortcuts", "Stash"), menu bar beyond removing "Switcher Tour".
No windows inside the notch.

## Approaches
- Same look only: quick, but still set up and explained three times.
- **Same family (chosen):** same look, plus shared settings and one guide. Each feature still switches off on its own.
- One hub in the notch: rejected, windows belong only in ⌘Tab and on Dock hover.

## Panel style and pictures
- black | light | glass, chosen separately for the shelf (`shelfStyle`), ⌘Tab (`switcherStyle`) and Dock previews (`dockStyle`).
  Unset falls back to the earlier shared `panelStyle`, then `lightShelf`. The guide's picker sets all three.
- Default black, so ⌘Tab changes from glass to black until the user picks Glass. The strip beside the physical notch stays black.
- Glass: Liquid Glass on macOS 26, frosted material before that (as ⌘Tab does now).
- One "window pictures" setting, Thumbnail | Full screen, for ⌘Tab and Dock. `switcherPreview` keeps its values
  (off stays a ⌘Tab-only switch); `dockPreviewStyle` is dropped (never released).
- Window card: picture, app icon and title underneath, accent ring on the current one. ⌘Tab gains the titles.

## Settings (every current option; keys unchanged unless said above)
- **General:** launch at login; `spotlightTools` (re-runs updateSpotlight); `autoUpdate`; show Welcome Guide.
- **Notch, ⌘Tab & Dock:** live preview strip; panel style; window pictures;
  `notchPlayer`, `notchHover`, `notchHUD`;
  `appSwitcher` (through setEnabled, stays off without Accessibility), show window pictures in ⌘Tab, `switcherNames`;
  `dockPreview` (through setEnabled, auto-hide note); `windowSnapKeys` (also stays on the tool page).
- **Shelf:** `shelfOrder`.
- **Clipboard:** `historyLimit` and `retentionDays` (trim on change), Clear History with its confirmation,
  `screenshotsOn`, `screenshotFolder`, `ignoredApps`.
- **Keyboard:** every shortcut recorder, global and in-shelf.
- **Permissions:** Accessibility, Screen Recording, Calendar, Camera, Microphone, Location, Automation:
  what uses each, on or off where macOS lets an app ask, and a button to the right System Settings pane.

## Welcome Guide
Welcome · try the shelf shortcut · permissions (Accessibility, Screen Recording; first, since the switches need them) ·
notch (hover switch) · ⌘Tab (switch) · Dock (switch) · style, login, screenshots · tips. It resumes on the same
page if macOS restarts Stash after Screen Recording is allowed.
Switches go through the same setEnabled calls as Settings. ⌘Tab and Dock stay off unless switched on.
Turning either on no longer opens a separate tour. People already set up don't see the guide again by itself;
it stays in the menu and Settings.

## Also
Update the "Settings → …" paths in README.
