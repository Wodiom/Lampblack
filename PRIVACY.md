# Privacy

Last updated: 25 December 2026

Lampblack has no account, no analytics and no crash reporting. It makes dark icons on your Mac and doesn't send your apps, icons or files anywhere, unless you report a bad icon.

## What stays on your Mac

- The list of installed apps, their icons and the dark icons Lampblack makes.
- The pictures you make with Share Your Dock, until you copy, save or share them yourself.
- Your settings and the icons it needs for Revert.
- Full Disk Access is used only to write custom icons onto apps you chose. Lampblack doesn't read your documents.

## What leaves your Mac

Lampblack connects to the internet for four things:

1. **License check.** When you enter a license key, Lampblack sends the key and your Mac's name to Polar (polar.sh), the store that sells Lampblack. At each launch it sends the key again to check it is still valid. If it can't reach Polar for a month, it asks you to enter the key again. The name shows up in your Polar customer portal so you can tell your Macs apart and free one up. Polar's privacy policy covers what it does with this: https://polar.sh/legal/privacy
2. **Updates.** Lampblack checks GitHub for a new version once a day, using Sparkle. GitHub sees your IP address and the app version as part of a normal web request. You can turn automatic checks off in Settings.
3. **Bad-icon reports.** Only when you click Send in Report Bad Icon, Lampblack sends the three icons shown in the report window (the app's light icon, Lampblack's dark icon and macOS's dark icon), what you picked as wrong, your note and email if you wrote them, the app's name, bundle ID and version, the Lampblack and macOS versions, and your icon style. They go to report.wodiom.com, which runs on Cloudflare, keeps the images at unlisted addresses and files the report in a private GitHub repository. Your license key, your Mac's name and your files are not sent.
4. **More from Wodiom.** When you open Settings, Lampblack downloads the list of our other apps and their pictures from wodiom.com.

Buy opens Polar's checkout in your browser. The link says it came from Lampblack and which version. When you buy Lampblack, Polar handles the payment and receives your email address and payment details. Lampblack's developer sees your email and order through Polar, and uses them only for the purchase and support.

## Contact

Questions: open an issue or email support@wodiom.com.
