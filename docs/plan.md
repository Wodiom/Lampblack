# Lampblack: implementation plan

Builds the design in `docs/design.md`. Each phase ends in something that can be checked on its own. Phase 2 stops for the owner's approval of the icon look before any UI or helper work starts.

## Conventions (same as Lector and Spyglass)

- XcodeGen `project.yml` at the root; the Xcode project is generated, not committed by hand.
- Shared code in a local Swift package `LampblackKit/` (like `LectorKit/`), tested with `swift test`.
- Bundle ID prefix `com.magicelklabs`, team `V8K8L3ZSD5`, Swift 6, deployment target macOS 26.0.
- Sparkle 2.9.5+, appcast attached to every GitHub release.
- Unsandboxed, Developer ID, notarized. License PolyForm Shield 1.0.0.
- Tests never touch real apps: every write test runs on app copies in a temp folder.

## Layout

```
lampblack/
  project.yml
  App/                  SwiftUI app
  Helper/               privileged daemon
  PlateHost/            tiny valid app with a transparent icon (bundled as a resource)
  LampblackKit/
    Package.swift
    Sources/LampblackKit/
      Icns/             IcnsReader, IcnsBuilder
      Scan/             Scanner, NativeDarkDetector (assetutil)
      Plate/            PlateCapture, PlateCache
      Generate/         LogoExtractor, ContrastFixer, ShadowRenderer, DarkGenerator, QualityCheck
      Apply/            CustomIconWriter, IconService, DockRefresher
      State/            StateStore (AppRecord)
      XPC/              Helper (protocol, listener, client, signing requirements)
      Watch/            FolderWatcher
    Sources/lampblack-cli/  developer tool: scan, generate, sheet, apply, revert
    Tests/LampblackKitTests/
  docs/
```

## Phase 1: icon file plumbing

1. **Package skeleton.** `LampblackKit/Package.swift` with the library, the `lampblack-cli` executable and the test target.
2. **IcnsReader.** Parse an icns into typed entries, including a nested `0xFDD92FA8` dark set. Load the best light source at 1024 px from an app: `CFBundleIconFile` icns, or the `CFBundleIconName` image from `Assets.car` through `NSWorkspace`/`NSImage` in Light appearance.
3. **IcnsBuilder.** Write light entries `ic07–ic14` plus the dark set in `0xFDD92FA8`, matching Apple's layout (bare entries).
   - Test: build, then read back with IcnsReader; the dark slot is present and parses. Compare the structure with `CoreTypes.bundle/.../TrashIcon.icns`.
4. **CustomIconWriter** (Kit code, run as the user in tests): write `Icon\r` with the `'icns'` resource ID -16455 (resource fork written directly, no `Rez` dependency), set the `kHasCustomIcon` flag on the bundle and the invisible flag on `Icon\r`, touch the bundle. Save any existing custom icon first. `revert` deletes or restores.
   - Integration test on a temp copy of a test app: after apply, `NSWorkspace.icon(forFile:)` in Light and Dark gives the light and dark colours; after revert, the original. Restoring a previous custom icon is covered too.

**Check:** `swift test` passes; `lampblack-cli apply --icns test.icns <copy.app>` switches in Finder.

## Phase 2: dark icon generation and the comparison sheet

1. **PlateHost.** A minimal valid app bundle (real executable, transparent icns) built as a separate target and embedded in the app's resources.
2. **PlateCapture.** Copy PlateHost to a temp folder, register it with LaunchServices, render `NSWorkspace.icon(forFile:)` in `darkAqua` at 16–1024 px, unregister and delete it. Produce the plate bitmaps and the plate mask.
   - **PlateCache:** stores them under the app's caches folder, keyed by `ProductBuildVersion`.
   - Test: the captured plate equals a fresh render of macOS's own darkening of an icns-only app on the plate area (0 differing pixels along the plate).
3. **LogoExtractor.** Estimate the light plate colour from the edge band and mask the logo. Handle the no-plate case (whole opaque shape). Map the logo into the system plate's content area, keeping its position and proportions.
4. **ContrastFixer.** Per connected logo region, measure contrast against the plate; lighten regions below the threshold, keep the rest.
5. **ShadowRenderer.** Soft drop shadow under the logo. Tune it against Spyglass and Lector rendered in Dark (their Icon Composer shadow).
6. **DarkGenerator + QualityCheck.** Composite at every size and score logo coverage, contrast and edge artifacts; mark failures `needsReview` with a reason.
7. **`lampblack-cli sheet`.** Scan, generate dark icons for every eligible app, and write a PNG sheet: light icon, generated dark icon, and macOS's current generic dark icon per app, plus the `needsReview` reasons. Writes nothing to any app.

**Check, and stop:** show the sheet for the 19 eligible apps to the owner. Tune until the owner approves the look. Nothing below starts before that.

## Phase 3: scanning

1. **NativeDarkDetector.** Read `Assets.car` with `/usr/bin/assetutil --info` and look for a dark-appearance rendition of the icon name; without a catalog icon, look for a dark set in the icns. (Replaces the planned CoreUI `CUICatalog` reader and render-compare fallback: `assetutil` is public, ships with macOS, and Icon Services' renders follow the system appearance, so a Light/Dark render compare can't be done reliably.)
2. **Scanner.** Classify apps in `/Applications` and `~/Applications` (one folder deep) as `nativeDark`, `needsDark`, `alreadyFine`, `hasCustomIcon` or `applied`; skip `com.apple.*` apps.
   - Tests build throwaway apps with catalogs compiled by `actool` (an Icon Composer icon and a classic icon set).

**Check:** `lampblack-cli scan` prints the groups.

## Phase 4: privileged helper

1. **XPC** in Kit (`XPC/Helper.swift`): `HelperProtocol` (`apply`, `revert`, `revertAll`, `status`), `HelperListener`, `HelperClient`, and `HelperIdentity` with the code-signing requirements both sides check (Apple-issued, team `V8K8L3ZSD5`, exact identifier).
2. **IconService.** What the helper runs: apply, revert, revertAll, reconcile, with the folder and icns checks. Thread-safe, shared by XPC connections and the watcher.
3. **Helper target.** `lampblack-helper`, embedded in `Contents/MacOS`, launchd plist in `Contents/Library/LaunchDaemons`, `KeepAlive` so it can watch.
4. **StateStore.** `state.json` plus hash-named `icons/` and `previous/` in `/Library/Application Support/Lampblack/`.
5. **DockRefresher.** Runs in the app as the user (the Dock cache is per user).
6. **FolderWatcher.** FSEvents; the helper reconciles on every burst of changes. `setAutoMode` was dropped from the helper: auto mode generates icons, which only the app can do (phase 5).
   - Tests: IconService on temp copies (apply, re-apply keeps the user's original, refused paths and data, restart, update with same and new icon, watcher brings the icon back), XPC over an anonymous listener, and a caller that fails the requirement is turned away.
7. **Developer commands** in the app (`Lampblack.app/Contents/MacOS/Lampblack install-helper | status | apply | revert | revert-all | refresh-dock`) until the UI exists.

**Check:** the helper installs on approval; apply, revert and simulated-update re-apply work on temp app copies.

## Phase 5: app UI

Read `native-mac-ui-rules` and `macos-settings-ui` first; review screens with `ui-board`.

1. **Welcome and helper approval:** open System Settings › Login Items and poll `SMAppService.status` until approved.
2. **Main window** (mockup layout A, approved): sidebar groups Ready, Applied, Custom Icons, Already Dark; tiles with the current and the new icon; checkboxes, Include, Revert, Apply with a Dock refresh; errors on each tile. AppKit lifecycle with an `NSWindow` hosting SwiftUI, so the app can run without a window.
3. **Background:** auto mode registers a login agent (`--background`); the app watches the Applications folders, applies new `needsDark` apps (not `needsReview`) with an Undo notification, and regenerates apps the helper marks `needsNewIcon`.
4. **Settings:** handle new apps automatically, Revert all. Check for updates moves to phase 6 with Sparkle.
5. **App icon** (`app-icon-composer` skill) once the name is final.

**Check:** the full first run works on this Mac with real apps, after the owner OKs applying to them.

## Phase 6: verification and release

1. **On this Mac (ask first):** the Dock shows the dark icons, with the Dock visible for a moment. Also check how the Tinted and Clear icon styles look.
2. **macOS 26 in UTM:** install, apply, switch Light/Dark, check Finder and the Dock, simulate an update, Revert all.
3. **Sparkle:** add the package, an EdDSA key, `SUFeedURL`/`SUPublicEDKey`, and the "Check for updates automatically" setting.
4. **Release** with the `macos-release` skill: Developer ID, notarization, DMG, Sparkle appcast, Homebrew cask, and a page on magicelklabs.com.

## Waiting on the owner

- After phase 2: approve the icon look.
- Before phase 5's real-app check and phase 6.1: OK to apply to real apps and to show the Dock.
- Before release: pricing, final name and icon.
