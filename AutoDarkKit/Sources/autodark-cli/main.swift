import AutoDarkKit
import Foundation

/// Developer tool for trying AutoDark's pieces on app copies. Not shipped to users.
let usage = """
usage:
  autodark-cli apply <icon.icns> <App.app>   set a custom icon (light + embedded dark set)
  autodark-cli revert <App.app>              remove the custom icon
  autodark-cli info <icon.icns>              list entries, including the dark set
  autodark-cli sheet <out.png> <App.app>...  draw light / macOS dark / AutoDark dark per app; writes nothing to apps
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
