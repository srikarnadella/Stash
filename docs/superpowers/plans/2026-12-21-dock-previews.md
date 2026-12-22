# Dock Window Previews Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Checkboxes track steps.

**Goal:** Hovering an app's Dock icon shows its windows as clickable preview cards.
**Architecture:** `DockPreview.swift` finds the hovered icon through Accessibility and draws the cards. Window list, pictures, panels, full-size preview and bring-to-front are the App Switcher's.
**Tech Stack:** Swift, AppKit, SwiftUI, ScreenCaptureKit. Test: `./build.sh` (runs `--selftest`).
**Spec:** docs/superpowers/specs/2026-12-21-dock-previews-design.md

## Global Constraints
- Off by default, independent of the App Switcher; switcher behavior unchanged (4 windows per app).
- Dock previews: up to 8 windows per app; open delay about 0.5 s.
- No new dependencies; no version bump or release.

## Review Focus
- Pointer moves from icon up to a card, across the gap: previews stay.
- Magnified 128 pt Dock: cards don't overlap the icon.
- 8 wide windows on a small screen: grid stays on screen.
- Switcher off, previews on: pictures still get cached.
- Permission missing: the Settings switch stays off and says why.

### Task 1: Pure layout and hover rules
Files: create `Sources/App/DockPreview.swift`; modify `Sources/Checks/SelfTest.swift`.
Produces: `dockRows(_:) -> [Int]`, `enum DockEdge`, `dockLayout(aspects:item:screen:edge:) -> [CGRect]`, `enum DockMove`, `dockMove(over:open:inKeep:)`.
- [ ] Failing self-test, then implement, then `./build.sh` passes, commit.

### Task 2: Share the switcher's engine
Files: modify `Sources/App/Switcher.swift`, `SelfTest.swift`.
Produces: `AppSwitcher.windows(for:) -> [Int: [PreviewWindow]]` (book kept up to date, front first, up to 8), `AppSwitcher.shareableWindows()`, `AppSwitcher.picture(_:in:full:) async -> CGImage?`, `static makePanel`, `WindowCard` view; picture warming runs when either feature wants it.
- [ ] Failing test: `WindowBook` keeps 6 windows of one app. Raise caps to 8, trim to 4 in `loadWindows`. Commit.

### Task 3: Hover, panels, Settings
Files: modify `DockPreview.swift`, `Settings.swift`, `AppDelegate.swift`, `README.md`.
Consumes: Tasks 1 and 2, `SwitcherModel`, `SwitcherBackdrop`, `AppSwitcher.bringToFront`.
Produces: `DockPreview.shared.start()/setEnabled(_:)/close()`; defaults `dockPreview` (Bool), `dockPreviewStyle` ("thumbnail"/"full").
- [ ] Implement, build, install, check by hovering, commit.
