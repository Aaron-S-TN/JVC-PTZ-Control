import Foundation

// Opening the app normally shows the window. See CommandLineTools for the other modes.
let arguments = CommandLine.arguments
if !Set(arguments).isDisjoint(with: ["--check", "--drive", "--video", "--switcher", "--drive-switcher"]) {
    exit(CommandLineTools.run(arguments))
}
PTZControlApp.main()
