import Foundation

// Opening the app normally shows the window. See CommandLineTools for the other modes.
let arguments = CommandLine.arguments
if arguments.contains("--check") || arguments.contains("--drive") {
    exit(CommandLineTools.run(arguments))
}
PTZControlApp.main()
