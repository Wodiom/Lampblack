import Foundation

// The window app arrives with the UI phase; until then the app runs its developer commands.
exit(await DeveloperCommands.run(Array(CommandLine.arguments.dropFirst())))
