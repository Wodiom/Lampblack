#!/bin/bash
# Builds a distributable Lampblack: universal, signed with Developer ID, notarized and
# stapled, as Lampblack.dmg for downloading.
#
# Needs, once per Mac:
#   - a "Developer ID Application" certificate in the login keychain;
#   - notarization credentials saved with
#     `xcrun notarytool store-credentials <profile> --apple-id … --team-id V8K8L3ZSD5`
#     (the profile name goes in NOTARY_PROFILE; the team's existing one is the default).
#
# Usage: scripts/release.sh                 build, sign, notarize, staple
#        scripts/release.sh --no-notarize   stop after the signed DMG
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/build/release"
REL="$DERIVED/Build/Products/Release"
# Signing happens outside the repo: a synced folder can stamp Finder info on the bundle
# mid-sign, which codesign rejects as "detritus".
WORK="/private/tmp/lampblack-release"
APP="$WORK/Lampblack.app"
HELPER="$APP/Contents/MacOS/lampblack-helper"
ENTITLEMENTS="$ROOT/App/Lampblack.entitlements"
NOTARY_PROFILE="${NOTARY_PROFILE:-viaduct-notary}"
OUT="$ROOT/Lampblack.dmg"
NOTARIZE=1
[ "${1:-}" = "--no-notarize" ] && NOTARIZE=0

SIGN_ID="$(security find-identity -v -p codesigning | grep 'Developer ID Application' | head -1 | grep -oE '[A-F0-9]{40}')"
[ -n "$SIGN_ID" ] || { echo "FAILED: no Developer ID Application identity in the keychain"; exit 1; }
echo "==> Signing identity: $SIGN_ID"

# The Xcode project is generated from project.yml; without this a bumped version never
# reaches Info.plist.
echo "==> Generating the Xcode project"
(cd "$ROOT" && xcodegen generate --quiet)

echo "==> Building (Release, arm64 + x86_64, unsigned)"
rm -rf "$REL"
# The generic destination keeps both architectures; "My Mac" would build only this one.
# Building unsigned and signing below keeps Xcode's get-task-allow entitlement out,
# which notarization rejects.
xcodebuild -project "$ROOT/Lampblack.xcodeproj" -scheme Lampblack -configuration Release \
  -derivedDataPath "$DERIVED" -destination 'generic/platform=macOS' \
  CODE_SIGNING_ALLOWED=NO >/dev/null

echo "==> Staging in $WORK"
rm -rf "$WORK" && mkdir -p "$WORK"
ditto "$REL/Lampblack.app" "$APP"
rm -rf "$REL/Lampblack.app"

for binary in "$APP/Contents/MacOS/Lampblack" "$HELPER"; do
  ARCHS="$(lipo -archs "$binary")"
  case "$ARCHS" in
    *arm64*x86_64*|*x86_64*arm64*) ;;
    *) echo "FAILED: $(basename "$binary") built for '$ARCHS' only"; exit 1 ;;
  esac
done

# Inside out: the helper, then the app. A secure timestamp and the hardened runtime are
# what notarization requires. The helper's identifier is what the app and the helper
# check each other against (HelperIdentity), so it's set explicitly.
echo "==> Signing"
xattr -cr "$APP"
sign() { codesign --force --sign "$SIGN_ID" --timestamp --options runtime "$@"; }
sign --identifier com.wodiom.lampblack.helper "$HELPER"
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  echo "FAILED: the app carries get-task-allow"; exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
WANT="$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' "$ROOT/project.yml" | head -1)"
[ "$VERSION" = "$WANT" ] || { echo "FAILED: built $VERSION, but project.yml says $WANT"; exit 1; }

echo "==> Building Lampblack.dmg ($VERSION)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Lampblack.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$OUT"
hdiutil create -srcfolder "$STAGE" -volname Lampblack -fs HFS+ -format UDZO \
  -imagekey zlib-level=9 -ov "$OUT" >/dev/null
# A signed DMG lets Gatekeeper check the disk image itself, not only the app inside.
codesign --sign "$SIGN_ID" --timestamp "$OUT"

if [ "$NOTARIZE" = 0 ]; then
  rm -rf "$WORK"
  echo "==> Done, not notarized: $OUT (other Macs will refuse to open it)"
  exit 0
fi

echo "==> Notarizing (waits for Apple, usually a few minutes)"
xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$OUT"
xcrun stapler validate "$OUT"
rm -rf "$WORK"

echo "==> Done: $OUT"
echo "Publish with tag v$VERSION:"
echo "  gh release create v$VERSION \"$OUT\" --title \"Lampblack $VERSION\" --notes-file notes.md"
