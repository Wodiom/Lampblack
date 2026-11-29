import AppKit

// `Lampblack <command>` from a terminal runs a developer command; anything else starts the app.
let arguments = Array(CommandLine.arguments.dropFirst())
if let command = arguments.first, DeveloperCommands.names.contains(command) {
    Task { exit(await DeveloperCommands.run(arguments)) }
    dispatchMain()
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) { _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv) }
}
