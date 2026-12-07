#!/bin/sh
# Builds Stash into build/Stash.app.
#   ./build.sh           build and run the self-test
#   ./build.sh install   build, then replace /Applications/Stash.app and relaunch it
#   ./build.sh dmg       build a universal (Apple Silicon + Intel) app and package it as build/Stash.dmg
set -e
cd "$(dirname "$0")"
OUT=build
APP=$OUT/Stash.app
mkdir -p "$OUT"

# App icon: re-rendered from Design/icon.swift only when the drawing changes.
if [ ! -f $OUT/AppIcon.icns ] || [ Design/icon.swift -nt $OUT/AppIcon.icns ]; then
  swift Design/icon.swift $OUT/icon-1024.png
  rm -rf $OUT/AppIcon.iconset && mkdir $OUT/AppIcon.iconset
  for s in 16 32 128 256 512; do
    sips -z $s $s $OUT/icon-1024.png --out $OUT/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) $OUT/icon-1024.png --out $OUT/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $OUT/AppIcon.iconset -o $OUT/AppIcon.icns
  rm -rf $OUT/AppIcon.iconset
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ "$1" = "dmg" ]; then
  # Universal binary so the download runs on Intel Macs too.
  for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -target $arch-apple-macos15 -o "$OUT/Stash-$arch" $(find Sources -name '*.swift')
  done
  lipo -create "$OUT/Stash-arm64" "$OUT/Stash-x86_64" -output "$APP/Contents/MacOS/Stash"
  rm "$OUT/Stash-arm64" "$OUT/Stash-x86_64"
else
  swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/Stash" $(find Sources -name '*.swift')
fi
cp $OUT/AppIcon.icns "$APP/Contents/Resources/"
# The bundle ID and signing certificate keep the app's original name (Clipshelf): macOS ties the Accessibility
# permission, settings and login item to them, so changing them would mean granting everything again.
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.clipshelf</string>
  <key>CFBundleName</key><string>Stash</string>
  <key>CFBundleDisplayName</key><string>Stash</string>
  <key>CFBundleExecutable</key><string>Stash</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>3.1</string>
  <key>CFBundleVersion</key><string>6</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCameraUsageDescription</key><string>Stash uses the camera only for Screen + Camera recordings, and only while that tool is open or recording.</string>
  <key>NSMicrophoneUsageDescription</key><string>Stash records audio only when you use Record Audio or turn on the microphone in a screen recording.</string>
  <key>NSLocationUsageDescription</key><string>macOS only tells apps your Wi-Fi network's name with Location access. Stash uses it for Wi-Fi QR Code and never stores your location.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>macOS only tells apps your Wi-Fi network's name with Location access. Stash uses it for Wi-Fi QR Code and never stores your location.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Stash shows your next meeting in the notch. Events never leave your Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>Stash asks Keynote to export slides to PDF, Finder to move admin-installed apps to the Trash when you uninstall them, and Music or Spotify to show what's playing.</string>
</dict></plist>
EOF

# Sign with the local "Clipshelf Local Signing" certificate if it exists, so macOS keeps the Accessibility
# permission across rebuilds. Falls back to ad-hoc signing (permission must be re-granted after each build).
if security find-identity -v -p codesigning | grep -q "Clipshelf Local Signing"; then
  codesign --force -s "Clipshelf Local Signing" "$APP"
else
  echo "note: no 'Clipshelf Local Signing' certificate; ad-hoc signing (Accessibility must be re-granted after each build)"
  codesign --force -s - "$APP"
fi
"$APP/Contents/MacOS/Stash" --selftest
echo "Built $APP"

if [ "$1" = "dmg" ]; then
  # Drag-to-Applications disk image. Not notarized (needs a paid Apple Developer ID), so the
  # first launch on someone else's Mac is blocked once; the note in the image says how to allow it.
  STAGE=$OUT/dmg && rm -rf $STAGE $OUT/Stash.dmg && mkdir $STAGE
  cp -R "$APP" $STAGE/
  ln -s /Applications $STAGE/Applications
  cat > "$STAGE/If macOS blocks Stash.txt" <<'TXT'
1. Drag Stash onto the Applications folder.
2. Open Stash from Applications. If macOS says it can't be opened or can't check it for malware:
   open System Settings > Privacy & Security, scroll down, click "Open Anyway" next to Stash, and confirm.
3. When Stash asks, grant Accessibility so it can paste for you.
TXT
  hdiutil create -volname Stash -srcfolder $STAGE -fs HFS+ -format UDZO -ov $OUT/Stash.dmg >/dev/null
  rm -rf $STAGE
  echo "Packaged $OUT/Stash.dmg"
fi

if [ "$1" = "install" ]; then
  pkill -x Stash || true
  pkill -x Clipshelf || true          # the app's old name
  rm -rf /Applications/Clipshelf.app  # replaced by Stash.app
  sleep 0.5
  rm -rf /Applications/Stash.app
  cp -R "$APP" /Applications/
  # Only one Stash on disk, so macOS (login item, Spotlight, Open With) always uses the installed copy.
  LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  $LSR -u "$PWD/$APP" >/dev/null 2>&1 || true
  rm -rf "$APP"
  $LSR -f /Applications/Stash.app >/dev/null 2>&1 || true
  open /Applications/Stash.app
  echo "Installed and launched /Applications/Stash.app"
fi
