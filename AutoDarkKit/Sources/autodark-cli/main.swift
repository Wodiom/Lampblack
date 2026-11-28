import AutoDarkKit
import Foundation

/// Developer tool for trying AutoDark's pieces on app copies. Not shipped to users.
let usage = """
usage:
  autodark-cli apply <icon.icns> <App.app>   set a custom icon (light + embedded dark set)
  autodark-cli revert <App.app>              remove the custom icon
  autodark-cli generate <App.app> <out.icns>  write the icns AutoDark would apply (light + generated dark)
  autodark-cli info <icon.icns>              list entries, including the dark set
  autodark-cli sheet <out.png> <App.app>...  draw light / macOS dark / AutoDark dark per app; writes nothing to apps
  autodark-cli scan [folder...]              group installed apps by what their icon needs; writes nothing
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
    case ("sheet", 3...):
        try Sheet.make(apps: args.dropFirst(2).map { URL(fileURLWithPath: $0) }, output: URL(fileURLWithPath: args[1]))
        print("wrote \(args[1])")
    case ("scan", _):
        let folders = args.count > 1 ? args.dropFirst().map { URL(fileURLWithPath: $0) } : Scanner.defaultFolders
        let results = Scanner(generator: DarkGenerator(plate: try PlateCapture.capture())).scan(folders: folders)
        let groups: [(String, (AppStatus) -> Bool)] = [
            ("Needs a dark icon", { $0 == .needsDark }), ("Has its own dark icon", { $0 == .nativeDark }),
            ("Already fine", { $0 == .alreadyFine }), ("Has your custom icon", { $0 == .hasCustomIcon }),
            ("AutoDark icon applied", { $0 == .applied }), ("Couldn't read", { if case .failed = $0 { true } else { false } }),
        ]
        for (title, matches) in groups {
            let apps = results.filter { matches($0.status) }
            print("\(title) (\(apps.count))")
            for app in apps {
                var line = "  \(app.name)"
                if let review = app.dark?.needsReview { line += "  [needs a look: \(review)]" }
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
