import LampblackKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Developer tool for trying Lampblack's pieces on app copies. Not shipped to users.
let usage = """
usage:
  lampblack-cli apply <icon.icns> <App.app>   set a custom icon (light + embedded dark set)
  lampblack-cli revert <App.app>              remove the custom icon
  lampblack-cli generate <App.app> <out.icns>  write the icns Lampblack would apply (light + generated dark)
  lampblack-cli info <icon.icns>              list entries, including the dark set
  lampblack-cli sheet <out.png> <App.app>...  draw light / macOS dark / Lampblack dark per app; writes nothing to apps
  lampblack-cli layers <out-folder> <App.app>...  write each app's light icon, lifted logo, dark icon and macOS's dark, plus the plate
  lampblack-cli own-dark <image.png> <out.png>  write the 1024 px dark icon Use Your Own Icon makes from an image put on the dark plate
  lampblack-cli scan [folder...]              group installed apps by what their icon needs; writes nothing
  lampblack-cli decoys [folder]               write fake apps covering each scan case (default ~/Applications/Lampblack Decoys)
  lampblack-cli update-decoy <App.app> [--new-icon]  replace a decoy like an app update does
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    switch (args.first, args.count) {
    case ("apply", 3):
        let previous = try CustomIconWriter.apply(icns: Data(contentsOf: URL(fileURLWithPath: args[1])),
                                                  to: URL(fileURLWithPath: args[2]))
        print(previous == nil ? "applied" : "applied (replaced an existing custom icon)")
    case ("revert", 2):
        try CustomIconWriter.revert(URL(fileURLWithPath: args[1]), restoring: nil)
        print("reverted")
    case ("decoys", 1...2):
        let home = FileManager.default.homeDirectoryForCurrentUser
        try Decoys.make(in: args.count == 2 ? URL(fileURLWithPath: args[1]) : home.appendingPathComponent("Applications/Lampblack Decoys"))
    case ("update-decoy", 2...3):
        guard args.count == 2 || args[2] == "--new-icon" else { fail(usage) }
        try Decoys.update(URL(fileURLWithPath: args[1]), newIcon: args.count == 3)
    case ("sheet", 3...):
        try Sheet.make(apps: args.dropFirst(2).map { URL(fileURLWithPath: $0) }, output: URL(fileURLWithPath: args[1]))
        print("wrote \(args[1])")
    case ("layers", 3...):
        try Layers.write(apps: args.dropFirst(2).map { URL(fileURLWithPath: $0) }, to: URL(fileURLWithPath: args[1]))
    case ("own-dark", 3):
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("can't read \(args[1])") }
        let own = OwnIcon(dark: .init(image: image, onPlate: true), light: nil,
                          darkPlate: try PlateCapture.capture(), lightPlate: try PlateCapture.capture(dark: false))
        guard let dark = try own.darkIcon() else { fail("no dark icon") }
        guard let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { fail("can't write \(args[2])") }
        CGImageDestinationAddImage(out, try dark(1024), nil)
        guard CGImageDestinationFinalize(out) else { fail("can't write \(args[2])") }
        print("wrote \(args[2])")
    case ("scan", _):
        let folders = args.count > 1 ? args.dropFirst().map { URL(fileURLWithPath: $0) } : Scanner.defaultFolders
        let results = try Scanner(plate: { try PlateCapture.capture() }).scan(folders: folders)
        let groups: [(String, (AppStatus) -> Bool)] = [
            ("Needs a dark icon", { $0 == .needsDark }), ("Has its own dark icon", { $0 == .nativeDark }),
            ("Already fine", { $0 == .alreadyFine }), ("Has your custom icon", { $0 == .hasCustomIcon }),
            ("Lampblack icon applied", { $0 == .applied }), ("Couldn't read", { if case .failed = $0 { true } else { false } }),
        ]
        for (title, matches) in groups {
            let apps = results.filter { matches($0.status) }
            print("\(title) (\(apps.count))")
            for app in apps {
                var line = "  \(app.name)"
                if let review = app.needsReview { line += "  [needs a look: \(review)]" }
                if case .failed(let why) = app.status { line += "  [\(why)]" }
                print(line)
            }
        }
    case ("generate", 3):
        let app = URL(fileURLWithPath: args[1])
        let light = try AppIconSource.originalLightIcon(of: app)
        let dark = try DarkGenerator(plate: PlateCapture.capture()).generate(light: light)
        try dark.icns(light: light).write(to: URL(fileURLWithPath: args[2]))
        print(dark.needsReview.map { "wrote \(args[2]) (needs a look: \($0))" } ?? "wrote \(args[2])")
    case ("info", 2):
        let icns = try IcnsFile(data: Data(contentsOf: URL(fileURLWithPath: args[1])))
        print("light:", icns.entries.map(\.type).joined(separator: " "))
        print("dark: ", icns.darkSet.map { $0.entries.map(\.type).joined(separator: " ") } ?? "none")
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error)")
}
