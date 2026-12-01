# Lampblack: design

Status: approved design, not built yet.

## Goal

A Magicelk Labs macOS app that finds installed apps with no native dark icon and gives each one a dark icon that looks like the developer shipped it: the app's own logo on the exact plate macOS uses for dark icons. It works like Replacicon: it never edits the app bundle, it sets a Finder custom icon on it.

Targets macOS 26 and 27. Distributed outside the App Store (Developer ID, notarized, Sparkle, Homebrew cask, page on magicelklabs.com).

## Decisions

| Topic | Decision |
|---|---|
| How icons are applied | Finder custom icon (`Icon\r` file with an `'icns'` resource, ID -16455, plus the custom-icon Finder flag), written by a privileged helper. App bundles and signatures are never modified. |
| How light/dark switching works | While macOS shows dark icons, each app carries a custom icon holding its dark icon alone; otherwise Lampblack's icon comes off and the app shows its own (or the user's earlier custom icon). Lampblack runs at login to tell the helper when that changes, and restarts the Dock when a changed app is in it. One icns with an embedded dark set would switch by itself in Finder, but the Dock ignores the dark set (verified facts 7 and 8). |
| How dark icons are made | Automatically and locally from the light icon. No AI, no network. |
| Dark plate | Rendered by macOS itself at runtime, never hard-coded. |
| Who decides | First run: user reviews and applies. Setting: handle newly installed apps automatically (off by default). |
| Apps with an existing custom icon | Skipped by default; user can opt in per app. The existing custom icon becomes the base, and Revert restores it. |
| Native dark detection | `Assets.car` is read with `/usr/bin/assetutil`, which ships with macOS. No private API. |
| Pricing | Open; see Open decisions. |

## Verified facts (tested on macOS 27.3, 2026-11-20/21)

1. A custom icon whose icns carries an embedded dark set in the `0xFDD92FA8` slot switches between Light and Dark in Finder, and `NSWorkspace.icon(forFile:)` returns the matching version per appearance.
2. `NSWorkspace.setIcon(_:forFile:)` re-encodes the image and drops the dark slot. The resource fork has to be written with the raw icns bytes.
3. Apple's own icns files (`CoreTypes.bundle/.../TrashIcon.icns` and others) store the dark set as bare entries (no `icns` header) inside the `0xFDD92FA8` entry. Lampblack uses the same layout.
4. A copy of a real app given a fully transparent icon renders, in Dark, as the bare system plate. It matched macOS's automatic darkening of dosbox exactly (0 differing pixels out of 1,536 sampled), and matched Spyglass's Icon Composer plate within 4/255 (differences only in the glyph shadow).
5. An empty bundle without an executable renders with a "can't open" badge instead, so the plate capture must use a valid app bundle.
6. App Management blocks writes into notarized apps (hardened runtime), even from the root helper, with EPERM. A launchd daemon can't use the user's App Management permission: it's stored in the user's TCC database, and the system tccd can't forward the daemon's request there. Full Disk Access granted to Lampblack.app is stored system-wide and does cover its helper (tested 2026-11-29 on Google Docs, Word, Canva, Tern and VS Code). Replacicon works the same way. A root `chmod +a` on a notarized bundle is refused too, so there's no way around it without Full Disk Access.
7. The Dock shows custom icons (a red test icon on a decoy appeared after a Dock restart), but only their light half: it ignores the `0xFDD92FA8` dark set, even after `lsregister -f`, clearing `com.apple.dock.iconcache` and restarting the Dock. The same icns shipped inside a bundle as `CFBundleIconFile` does switch to dark in the Dock. A custom icon whose light slot holds the dark image shows dark in the Dock only after a Dock restart; it doesn't update live (tested 2026-11-29). Replacicon has no light/dark icons: it sets one image, clears the Dock cache, calls `LSRegisterURL` and relaunches the Dock when a changed app is in the Dock.
8. Whether icons are dark is the "Icon & widget style" in Appearance settings (macOS 26+), separate from Light/Dark mode. It's stored as the global default `AppleIconAppearanceTheme`: absent for Default (light icons), `RegularDark` for Dark set to Always, `RegularAutomatic` for Dark set to Auto (follows Light/Dark mode). Clear and Tinted presumably use the same `Dark`/`Automatic` suffixes [not checked]. `AppleInterfaceThemeChangedNotification` and `NSApp.effectiveAppearance` don't fire for an icon style change. Key-value observing the default works in a bare test app, but inside Lampblack CoreFoundation never generated the notification (no `generateKVONotificationsForIdentifier` call), even though reads returned the new value, so Lampblack checks the value every 2 seconds.

9. Clear and Tinted store `ClearDark` and `TintedDark` when set to Always (checked 2026-11-30 on macOS 27.3). In both, macOS turns every app's own icon, legacy icons included, to glass or tints it, but draws a custom icon exactly as it is. So Lampblack shows its icons only in the `Regular…` family; in Clear and Tinted they come off and macOS draws its own.

## Architecture

```mermaid
flowchart LR
  UI[Lampblack.app<br/>SwiftUI] --> Kit
  Helper[Privileged helper<br/>SMAppService daemon] --> Kit
  Kit[LampblackKit framework] --> Scan[Scanner]
  Kit --> Plate[PlateCapture]
  Kit --> Gen[DarkGenerator]
  Kit --> Icns[IcnsBuilder]
  UI -- XPC: apply / revert / status --> Helper
  Helper --> Writer[CustomIconWriter]
  Helper --> Watch[AppWatcher, FSEvents]
  UI --> Dock[DockRefresher]
  Helper --> Store[(StateStore)]
```

### LampblackKit (shared framework, no UI)

- **Scanner.** Scans `/Applications` and `~/Applications` (top level and one folder deep). Classifies each app as:
  - `nativeDark`: the icon source macOS uses has a dark version. When the app has an `Assets.car` holding its icon name (`CFBundleIconName`, or `CFBundleIcons` for iOS apps), that catalog decides: a rendition with appearance `NSAppearanceNameDarkAqua` or `UIAppearanceDark` (Icon Composer icons compile to these). Otherwise its `CFBundleIconFile` icns decides: a `0xFDD92FA8` dark set. A catalog icon wins over the icns even when they differ (AppCleaner, Scientific Calculator Plus 991), so the light icon is read from the catalog too.
  - `needsDark`: no native dark icon, no custom icon, and macOS leaves its icon light in the Dark style.
  - `alreadyFine`: macOS already gives it a dark version. Since macOS 26 the system makes its own for many icons that ship none (Slack, Visual Studio Code, Bitwarden, most icons on a white plate, free-standing shapes it sets on its dark plate). The scanner asks Icon Services (`ISBundleIcon` with an `ISImageDescriptor` whose `appearance` is Light or Dark, whatever the icon style is set to) for the app's icon at 128, 256 and 512 px, and the app is left alone when, at any of them, the Light and Dark renders differ by a mean of 0.02 or more per pixel (premultiplied RGBA). Icons macOS leaves alone come back identical. Icons with a dark background of their own (Screen Studio, Tor Browser, Cursor) stay `needsDark`: only the system's dark plate counts as dark. When Icon Services draws nothing, the app isn't listed and the next scan asks again. An icon with no plate of its own that macOS leaves light (Sourcetree's full-tile art) is `needsDark` with a review note, since all of it goes on the dark plate.
  - `hasCustomIcon`: has a custom icon not written by Lampblack.
  - `applied`: has a Lampblack custom icon (its `Icon\r` file carries the `com.wodiom.lampblack` xattr).
  - Skips Apple system apps and anything not an `.app` bundle.
  - Remembers the slow part (reading the catalog, generating the dark icon) per app in `~/Library/Caches/com.wodiom.lampblack/scan.plist`, with a 256 px preview of each generated icon. An app is looked at again when its icon file's path, size, modification date or file number changes, which an update does. The whole cache is dropped when the plate key changes. A launch with nothing new shows the list without capturing the plate or generating anything; Apply generates the full icon then.
- **PlateCapture.** Holds a tiny bundled valid app (a "plate host") with a fully transparent icns. Copies it to a temp folder, registers it, renders `NSWorkspace.icon(forFile:)` in `darkAqua` at 16, 32, 64, 128, 256, 512 and 1024 px, and caches the bitmaps as PNG in `plate.plist` beside the scan cache, keyed by OS build (`kern.osversion`) and icon style family (Default and Dark share one; Clear and Tinted get their own). The cache is rebuilt after every macOS update. Also derives the plate mask (alpha) from these renders.
- **DarkGenerator.** Input: the light icon at 1024 px (from the app's icns or `Assets.car`, or the user's existing custom icon when opted in). Steps:
  1. Separate the plate from the logo: estimate the light icon's plate colour from its edge band, and mark as logo every pixel inside the plate mask that differs from it beyond a threshold. Icons with no plate (free-standing shape) take the whole opaque shape as the logo.
  2. Scale the logo to fit the system plate's content area, matching the light icon's logo position and proportions.
  3. Contrast check per logo region against the plate. Regions that are too dark to read (for example a black glyph) are lightened toward white; others keep their colours.
  4. Add a soft drop shadow under the logo matching the Icon Composer default look.
  5. Composite onto the captured plate at every size.
  6. Quality check: logo coverage, contrast and edge artifacts. A failure marks the result `needsReview` (never auto-applied).
- **IcnsBuilder.** Writes `ic07, ic08, ic09, ic10, ic11, ic12, ic13, ic14` from the light source plus a `0xFDD92FA8` entry holding the same types for the dark set (bare entries, as Apple does).

### Privileged helper

- Installed with `SMAppService.daemon`; the user approves it once in System Settings › Login Items, then turns on Full Disk Access for Lampblack (see verified fact 6).
- XPC interface: `apply(app, icns)`, `revert(app)`, `revertAll()`, `status()`, `setAppearance(dark)`. Each side checks the other's code signature: Apple-issued certificate, team `V8K8L3ZSD5`, and the exact identifier (`com.wodiom.lampblack` for the app, `com.wodiom.lampblack.helper` for the helper).
- **Appearance.** The app sends the full icns (light plus dark set) and the helper stores it. It writes only the dark set, as an icon of its own, and only in Dark mode. `setAppearance(dark: false)` takes Lampblack's icons off (restoring the user's earlier custom icon); `setAppearance(dark: true)` writes them back, or marks apps that updated to a new light icon in the meantime `needsNewIcon`. Applying in Light mode only records the app. The last appearance is kept in `appearance` beside `state.json`, so the helper knows it after a restart.
- The helper only writes. It never makes icons: drawing needs the user's session (appearance, Icon Services), which a root daemon doesn't have. The app generates the icns and sends it.
- It refuses anything that isn't a real `.app` folder (not a link) directly in `/Applications` or a user's `~/Applications`, or one folder below, and any data that doesn't parse as an icns.
- **CustomIconWriter.** Writes `<App>.app/Icon\r` with the icns as an `'icns'` resource ID -16455 in the resource fork, sets the `kHasCustomIcon` Finder flag on the bundle and the invisible flag on `Icon\r`, marks `Icon\r` with the `com.wodiom.lampblack` xattr, then touches the bundle. `Icon\r` belongs to the bundle's owner. Revert deletes `Icon\r` and clears the flag, or restores the saved custom icon.
- **AppWatcher.** FSEvents on the Applications folders. In Dark mode, when an applied app loses its custom icon (an app update replaces the bundle), the helper puts the dark icon back if the light icon's fingerprint (a hash of the catalog or icns file) is unchanged. If the update brought a new light icon, the record becomes `needsNewIcon` and the app makes a new dark icon. If the user set their own icon over Lampblack's, theirs wins and the record is dropped. In Light mode there is nothing to put back.
- **StateStore.** In `/Library/Application Support/Lampblack/`: `state.json` with per app the path, bundle ID, light fingerprint, state, and the names of the applied icns and the saved previous custom icon, which sit beside it in `icons/` and `previous/`, named by hash.

### App-side background work

- **Dock refresh.** The app (as the user) deletes the Dock's icon cache in the user cache folder and restarts the Dock once: after an appearance switch, and after Apply or Revert in Dark mode. It does this only when one of the changed apps is in the Dock (kept there or running), because a restart makes the Dock flicker.
- **Running at login.** Once the helper is set up, a login agent starts Lampblack with `--background` (no window, no Dock icon). Every 2 seconds it checks whether macOS shows dark icons (verified fact 8) and calls `setAppearance` when that changes; closing the window keeps it running the same way. In auto mode it also watches the Applications folders, generates and applies new `needsDark` apps (unless `needsReview`) and posts a notification with Undo. It regenerates apps the helper marked `needsNewIcon` on every scan.

## UI

- **First run:** welcome, then helper approval (the app opens System Settings › Login Items and moves on by itself once the helper is allowed), then Full Disk Access (the app opens Privacy & Security › Full Disk Access and moves on once Lampblack can open the system TCC database), then the main window. Without Full Disk Access the app stays on that step.
- **Main window** (layout approved by the owner, 2026-11-28): a sidebar with Ready, Applied, Custom Icons and Already Dark, and a grid of tiles.
  - Ready: each tile shows the icon macOS draws today (small) and Lampblack's dark icon (large), with a checkbox. Checked by default; `needsReview` apps start unchecked, the reason in the checkbox's tooltip. An Apply button at the bottom, gray while nothing is checked. The Dock refreshes after Apply.
  - Applied: Revert per app. Custom Icons: Include builds the dark icon from the user's icon and moves the app to Ready. Already Dark: native dark icons and icons macOS darkens itself, no buttons.
  - Errors show as a red mark on the tile, the reason in its tooltip.
  - No Light/Dark preview toggle: Light mode keeps the app's own icon, so there is nothing to preview.
- **Report Bad Icon** (context menu on Ready, Applied and Already Dark tiles): a sheet with the light icon, Lampblack's dark icon (not for Already Dark) and macOS's own Dark rendering (`SystemDarkening.darkIcon`), "What's wrong" (logo, background, should have been left alone, macOS's version, other), a note, an email, and "Leave it out until its icon changes" (on by default; for Applied it reverts first). Left-out apps are kept in the `leftOutApps` default as path → `AppIconSource.stamp` (`LeftOutApps`); they stay in Ready, unchecked, marked "Reported", and auto mode skips them. They come back when the stamp changes or the user checks them.
  - Reports go to `https://report.wodiom.com/` with `product: "lampblack"`, the shared Wodiom report Worker in `relay/` (`relay/README.md`). It stores the three 256 px PNGs in R2 bucket `wodiom-reports`, served back at `/files/<uuid>/<name>.png`, and files the report in the private repo `Wodiom/reports`: one issue per product and app, titled `Lampblack: Name (bundle ID)`, labelled `lampblack` plus what's wrong; later reports become comments. Sent: icons, kind, note, email, app name, bundle ID and version, Lampblack and macOS versions, icon style, the generator's review note. Never the license key, Mac name or paths. Debug builds read `LAMPBLACK_REPORT_URL` to point at `wrangler dev`.
- **Settings:** "Give new apps dark icons automatically" and Revert All. Lampblack always runs at login once set up (it has to, to switch icons with the appearance), so there is no launch-at-login setting. Check for updates arrives with Sparkle in the release phase.
- No menu bar item in version 1.
- Follows the native-mac-ui-rules and macos-settings-ui conventions.

## Error handling

- Never write inside the app bundle's `Contents`. A failed write leaves the app with its normal icon and shows the error on that row.
- Plate capture failure: no dark icons are produced, and the app shows an error rather than guessing a plate.
- `assetutil` can't read a catalog: the app is listed as couldn't-read, never treated as needing a dark icon.
- Apps on read-only volumes or owned by another user are listed as not supported.

## Testing

1. **Comparison sheet** before building the UI: run DarkGenerator on all 19 eligible apps on the owner's Mac and show light/dark pairs. Owner approves the look.
2. **Unit tests:** IcnsBuilder round-trip (dark slot present and parseable), plate/logo separation on fixture icons, contrast fix.
3. **Integration tests** on throwaway app copies in a temp folder: write, read back through `NSWorkspace.icon(forFile:)` in both appearances, Revert, restore of a previous custom icon, re-apply after replacing the bundle.
4. **Manual release check on macOS 27 and macOS 26 (UTM VM):** apply, switch Light/Dark, check Finder and the Dock, update an app and confirm re-apply, Revert, Revert all.
5. Confirm Dock behaviour on this Mac (needs a moment with the Dock visible; ask the owner first).

## Out of scope for version 1

- Glass or tinted versions of Lampblack's icons for the Clear and Tinted styles (macOS already restyles every app's own icon there).
- A per-app editor.
- AI-generated icons.
- App Store distribution.

## Open decisions

- Pricing (free, paid with Gumroad license, or free core plus Pro).
