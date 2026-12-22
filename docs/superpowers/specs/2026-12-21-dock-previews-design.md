# Dock window previews

## Intent
Reach the right window in one move: rest the pointer on an app's Dock icon, see its windows, click one.
Reference: https://x.com/iamdavidoti/status/2134979751576023158

## Behavior
- About half a second of hover on a running app's Dock icon raises that app's windows as cards in a centered grid above the icon, each with icon and title underneath.
- The card under the pointer gets an accent ring. Clicking it brings that window forward.
- Moving away, clicking the Dock, or changing app or desktop drops them.
- An app with one window shows a card too. An app with none shows nothing. Up to 8 windows per app.

## Settings (General)
- "Show window previews when you hover the Dock", off by default, independent of the App Switcher.
- Preview style: Thumbnail (the grid) or Full screen (the grid, plus the hovered window full size where it sits).
- Needs Accessibility and Screen Recording, handled as the switcher handles them.

## Constraints and limits
- Reuse the switcher: window list and book, picture cache, capture, panels, bring-to-front. The switcher's behavior does not change.
- Minimized or other-desktop windows show the last picture taken, else "Switch to it once to preview".
- A window on another desktop is raised through its own Accessibility handle (private API), which switches desktop.
- Auto-hidden Dock is not supported in the first version; Settings says so.
- Magnification must work.

## Approaches
Reading the Dock through Accessibility is the only sensible way: macOS has no API for adding to the Dock.
Within that, we share the switcher's engine (chosen: least code, one picture cache) rather than writing a second capture pipeline.

## Not doing
A names setting, a tour, window close buttons on cards.
