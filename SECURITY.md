# Security Policy

## Supported Versions

Lampblack is a rolling release. Only the latest published version gets security
fixes. Lampblack updates itself once you've allowed it to check for updates; if
you're on an older version, update before reporting.

| Version        | Supported          |
| -------------- | ------------------ |
| Latest release | :white_check_mark: |
| Older builds   | :x:                |

## Reporting a Vulnerability

Please don't open a public GitHub issue for a security vulnerability. Report it
privately by email to support@wodiom.com with the subject line
`SECURITY: lampblack`.

Include:

- What the vulnerability is and what an attacker could do with it.
- Steps to reproduce, with a proof of concept if you have one.
- Your Lampblack version, your macOS version, and your Mac's architecture.

## What to Expect

You'll get an acknowledgement within 5 business days, then an assessment. If
the issue is confirmed, you'll get a timeline for the fix, and most fixes ship
in the next release. You'll be credited in the release notes unless you'd
rather stay anonymous.

Please allow a reasonable window for a fix to ship before you disclose anything
publicly.

## Scope Notes

Lampblack is an unsandboxed Mac app, built with the hardened runtime, signed
with a Developer ID, notarized, and distributed directly rather than through the
App Store. It updates itself with Sparkle from GitHub Releases. Updates are
signed with Lampblack's update key, and once you've allowed update checks they
install in the background.

Lampblack comes with a helper that runs as root. It is a launch daemon inside
the app, which you approve once in System Settings › Login Items, and it keeps
running. The app talks to it over XPC, and each side checks the other's code
signature: a certificate issued by Apple, our team ID, and the exact identifier
(`com.wodiom.lampblack` for the app, `com.wodiom.lampblack.helper` for the
helper).

The helper only sets and removes custom icons. It accepts a real `.app` folder,
not a link, that sits directly in `/Applications` or a user's `~/Applications`,
or one folder below, and icon data that parses as an icns file. In that app it
writes one hidden `Icon` file and sets the custom icon flag. It keeps its
records, the icons it applied and any custom icon it replaced in
`/Library/Application Support/Lampblack/`, and it watches the Applications
folders to put an icon back after an app updates.

Lampblack holds Full Disk Access, which macOS requires before anything can set
a custom icon on a notarized app. The grant covers the helper too. Lampblack
uses it only to set icons.

The app starts at login and stays running in the background. It reads the icons
of the apps in the Applications folders, runs macOS's `assetutil` on their asset
catalogs, and restarts the Dock after an icon changes for an app that's in it.
It sends your license key to Polar over HTTPS and keeps it in a file in your
Library folder, not in the keychain.

These are in scope:

- The helper and its XPC interface, and anything that lets another process use
  it to write files as root.
- The helper's checks on which apps and which icon data it accepts, including a
  path or link that gets it to write outside an app in the Applications folders.
- Abuse of Lampblack's Full Disk Access by another app, through Lampblack or its
  helper.
- An app whose icon or asset catalog is crafted to crash Lampblack or its
  helper, or to run code in them, when they read it.
- The helper's records and the icon files it writes, including who owns them and
  who can change them.
- The update path from GitHub, and the checks on what gets installed.
- Where the license key is stored, and how it's sent to Polar.

Bugs in macOS or Sparkle themselves belong upstream. Tell us as well if
Lampblack ships an affected version.

Don't put your license key or other private data in a report; redact it.
