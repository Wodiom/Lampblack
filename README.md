# Lampblack

Dark icons for the Mac apps that don't ship one.

When you set macOS to dark icons, apps without a dark version stay bright or get a flat automatic tint. Lampblack finds those apps and makes each one a dark icon that looks like the developer drew it: the app's own logo on the same plate macOS uses for its dark icons. When you switch back to light icons, the apps get their own icons back.

## How it works

- Lampblack scans your Applications folder and lists the apps with no dark icon. It reads each app's asset catalog with `assetutil`, which ships with macOS.
- Dark icons are made on your Mac from the app's light icon. The plate is drawn by macOS itself, so it matches your system.
- Icons are applied as Finder custom icons, the same thing you get by pasting an icon in Get Info. App bundles and their signatures are never changed, and Revert puts back whatever icon the app had before, including an earlier custom icon.
- Lampblack runs at login and swaps icons when the "Icon & widget style" in Appearance settings changes. It restarts the Dock when an app in the Dock changed. Clear and Tinted styles draw custom icons as they are, so Lampblack steps aside there and lets macOS draw its own.
- An optional setting handles newly installed apps automatically. It's off by default.

## Requirements

- macOS 26 or later.
- Full Disk Access. macOS blocks writes to notarized apps without it, even for a privileged helper. Lampblack walks you through granting it on first run.
- A one-time admin password to install the helper that writes the icons.

## Pricing

Lampblack costs $9, once. Buy it from the link in the app, then paste the license key from your Polar receipt into Lampblack.

## Building

The Xcode project is generated from `project.yml`:

```sh
xcodegen
open Lampblack.xcodeproj
```

| Folder | Contents |
|---|---|
| `App/` | The SwiftUI app |
| `Helper/` | The privileged helper that writes custom icons |
| `LampblackKit/` | Scanning, icon rendering and applying, as a Swift package |
| `docs/` | Design and plan |

## Privacy

Lampblack does its work on your Mac. See [PRIVACY.md](PRIVACY.md).

## License

Licensed under the PolyForm Shield License 1.0.0. See [LICENSE](LICENSE).
