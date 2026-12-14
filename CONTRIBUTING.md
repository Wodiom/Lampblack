# Contributing to Lampblack

## Reporting a bug

[Open an issue](https://github.com/Wodiom/Lampblack/issues/new/choose) and include your Lampblack and macOS versions, what happened, and the steps that lead to it. If an icon came out wrong, name the app and attach a screenshot. For license or purchase questions, email support@wodiom.com instead.

## Building

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) on macOS 26 or later. The Xcode project is generated from `project.yml`:

```sh
xcodegen
open Lampblack.xcodeproj
```

## Pull requests

Pull requests that fix bugs are welcome. Keep each one to a single fix and say what was broken and how you checked it. For larger changes or new features, open an issue first so we can talk about it.

## License

Lampblack is licensed under the PolyForm Shield License 1.0.0. By sending a pull request you agree that your contribution is licensed under the same terms. See [LICENSE](LICENSE).
