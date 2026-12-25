<div align="center">

# Lampblack

Dark icons for the Mac apps that don't ship one, for anyone who runs macOS 26 with the Dark icon style.

<img src="https://wodiom.com/lampblack/assets/lampblack-og.jpg" alt="Lampblack: dark icons for the Mac apps macOS leaves bright" width="760">

**[Download](https://github.com/Wodiom/Lampblack/releases/latest)** · [Website](https://wodiom.com/lampblack/?utm_source=github&utm_medium=readme&utm_campaign=lampblack)

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple)](https://wodiom.com/lampblack/?utm_source=github&utm_medium=readme&utm_campaign=lampblack)
[![Latest release](https://img.shields.io/github/v/release/Wodiom/Lampblack)](https://github.com/Wodiom/Lampblack/releases/latest)
[![License: PolyForm Shield 1.0.0](https://img.shields.io/badge/license-PolyForm%20Shield%201.0.0-blue)](LICENSE)

</div>

https://github.com/user-attachments/assets/4e485c49-517d-4aa4-805e-af3d6ae744c5

When you set macOS to dark icons, apps without a dark version stay bright or get a flat automatic tint. Lampblack finds those apps and makes each one a dark icon that looks like the developer drew it: the app's own logo on the same plate macOS uses for its dark icons. When you switch back to light icons, the apps get their own icons back.

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask magicelk235/magicelklabs/lampblack
```

Or download [Lampblack.dmg](https://github.com/Wodiom/Lampblack/releases/latest/download/Lampblack.dmg), open it and drag Lampblack into Applications.

## Requirements

- macOS 26 or later, on Apple Silicon or Intel.
- Full Disk Access. macOS blocks writes to notarized apps without it, even for a privileged helper. Lampblack walks you through granting it on first run.
- A one-time admin password to install the helper that writes the icons.

## Features

- Lists the apps macOS leaves bright and shows each one's current icon next to the dark icon it would get. Nothing changes until you press Apply.
- Makes the dark icons on your Mac from each app's light icon, on the plate macOS draws for its own dark icons.
- Uses the dark icons only in the Dark style. In any other icon style, every app shows its own.
- Puts an icon back when an app update drops it.
- Reverts one app or all of them.
- Lets you use your own icon: right-click an app and choose Use Your Own Icon, or drop an image on it.
- Makes a before and after picture of your Dock to share. You pick which apps are in it.
- Can take care of newly installed apps on its own. This is off by default.

<p align="center"><img src="https://github.com/user-attachments/assets/2cbe0b07-2c78-4386-b281-c242e6d09fc6" alt="Lampblack listing apps with their current icon next to the dark icon they would get" width="820"></p>

## How it works

<p align="center"><img src="https://github.com/user-attachments/assets/cc469509-8a51-4a11-a919-fd78e4fd9894" alt="An app's light icon, its logo taken off the plate, and the logo on the dark plate" width="660"></p>

- Lampblack scans your Applications folder and lists the apps with no dark icon. It reads each app's asset catalog with `assetutil`, which ships with macOS.
- Dark icons are made on your Mac from the app's light icon. The plate is drawn by macOS itself, so it matches your system.
- Icons are applied as Finder custom icons, the same thing you get by pasting an icon in Get Info. App bundles and their signatures are never changed, and Revert puts back whatever icon the app had before, including an earlier custom icon.
- Lampblack runs at login and swaps icons when the "Icon & widget style" in Appearance settings changes. It restarts the Dock when an app in the Dock changed. Clear and Tinted styles draw custom icons as they are, so Lampblack steps aside there and lets macOS draw its own.

## Pricing

Lampblack costs $9, once. Buy it from the link in the app or on the [website](https://wodiom.com/lampblack/?utm_source=github&utm_medium=readme&utm_campaign=lampblack#pricing), then paste the license key from your Polar receipt into Lampblack. A license covers three Macs.

## Privacy and security

Lampblack does its work on your Mac. See [PRIVACY.md](PRIVACY.md). To report a security vulnerability, see [SECURITY.md](SECURITY.md).

## Source layout

| Folder | Contents |
|---|---|
| `App/` | The SwiftUI app |
| `Helper/` | The privileged helper that writes custom icons |
| `LampblackKit/` | Scanning, icon rendering and applying, as a Swift package |

## Feedback

Found a bug or an icon that came out wrong? [Open an issue](https://github.com/Wodiom/Lampblack/issues) or email support@wodiom.com. See [CONTRIBUTING.md](CONTRIBUTING.md) if you want to send a fix.

## License

PolyForm Shield 1.0.0: free to use and modify, but you can't use it to build a competing product. See [LICENSE](LICENSE).
