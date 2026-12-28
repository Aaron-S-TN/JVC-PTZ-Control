import Foundation

// Opening the app normally shows the window. See CommandLineTools for the other modes.
let arguments = CommandLine.arguments
let modes = ["--check", "--drive", "--video", "--switcher", "--drive-switcher", "--find-cameras", "--drive-camera-ip"]
if !Set(arguments).isDisjoint(with: modes) {
    exit(CommandLineTools.run(arguments))
}
FirstApp.copySettings()
PTZControlApp.main()
