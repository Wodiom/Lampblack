#!/bin/bash
# Packages a Lampblack.app as the disk image people download: the app and an Applications
# link on scripts/dmg/background.png. Signing and notarizing the image are release.sh's.
#
# Plain hdiutil and a short Finder script: create-dmg's own Finder script fails on
# recent macOS, and only Finder writes a background that Finder will show.
# The background is drawn by scripts/dmg/make-background.swift and checked in, so a
# release doesn't need the website repo's font; re-run that script after changing it.
#
# Usage: scripts/make-dmg.sh <Lampblack.app> <output.dmg>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?usage: make-dmg.sh <Lampblack.app> <output.dmg>}"
OUT="${2:?usage: make-dmg.sh <Lampblack.app> <output.dmg>}"
[ -d "$APP" ] || { echo "FAILED: no app at $APP"; exit 1; }

VOL="Lampblack"
# Finder finds the disk by name, and only under /Volumes.
MOUNT="/Volumes/$VOL"
[ -e "$MOUNT" ] && { echo "FAILED: eject the Lampblack disk that's mounted at $MOUNT first"; exit 1; }
STAGE="$(mktemp -d)"
RW="$(mktemp -u).dmg"
trap 'hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true; rm -rf "$STAGE" "$RW"' EXIT

ditto "$APP" "$STAGE/Lampblack.app"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
cp "$ROOT/scripts/dmg/background.png" "$STAGE/.background/background.png"

hdiutil create -srcfolder "$STAGE" -volname "$VOL" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
hdiutil attach "$RW" -mountpoint "$MOUNT" -nobrowse -noautoopen >/dev/null
xcrun SetFile -a E "$MOUNT/Lampblack.app"
chflags hidden "$MOUNT/.background"

# The icon positions match the background's 640×440 layout. Finder keeps a strip above
# the icons even with the toolbar hidden, 68 points on macOS 27, so the window is that
# much taller than the background.
osascript <<EOF
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set pathbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 628}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.png"
    -- Out of sight for anyone whose Finder shows hidden files.
    set position of item ".background" of container window to {900, 160}
    set position of item "Lampblack.app" of container window to {180, 300}
    set position of item "Applications" of container window to {460, 300}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF

# The disk's icon is Lampblack's. Only now: Finder's `update` above deletes a volume icon,
# but without it Finder doesn't keep the path bar hidden.
cp "$APP/Contents/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
chflags hidden "$MOUNT/.VolumeIcon.icns"
xcrun SetFile -a C "$MOUNT"
osascript <<EOF
tell application "Finder"
  tell disk "$VOL"
    open
    set position of item ".VolumeIcon.icns" of container window to {900, 300}
    delay 1
    close
  end tell
end tell
EOF

sync
# Finder can hold on to the volume for a moment after closing its window.
for attempt in 1 2 3 4 5; do
  hdiutil detach "$MOUNT" >/dev/null 2>&1 && break
  [ "$attempt" = 5 ] && hdiutil detach "$MOUNT" -force >/dev/null
  sleep 1
done
rm -f "$OUT"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null
