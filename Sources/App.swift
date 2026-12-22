import SwiftUI
import AppKit

let mainWindowTitle = "JVC-PTZ-Control"

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = ControllerStore()
    private var keyboard: KeyboardControl?

    func applicationDidFinishLaunching(_ notification: Notification) {
        keyboard = KeyboardControl(store: store)
        // The advanced view makes the window grow downward, so move it up if that hides the controls.
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, window.title == mainWindowTitle,
                  !window.inLiveResize, !window.styleMask.contains(.fullScreen),
                  let area = window.screen?.visibleFrame, window.frame.minY < area.minY else { return }
            window.setFrameOrigin(NSPoint(x: window.frame.minX, y: min(area.minY, area.maxY - window.frame.height)))
        }
        store.start()
    }

    /// Never leave a camera moving when the person switches to another app.
    func applicationDidResignActive(_ notification: Notification) {
        store.releaseControls()
        keyboard?.releaseKeys()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        store.releaseControls()
        // Leave time for the stop messages to go out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

struct PTZControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window(mainWindowTitle, id: "main") {
            ControllerView()
                .environmentObject(delegate.store)
                .environmentObject(delegate.store.video)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Camera Setup\u{2026}") { delegate.store.showingSetup = true }
                    .keyboardShortcut(",")
            }
            CommandMenu("Camera") {
                ForEach(0..<ControllerStore.channelCount, id: \.self) { index in
                    Button("Select CAM\(index + 1)") { delegate.store.select(index) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Divider()
                Button("Go to Home Position") { delegate.store.goHome() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
            }
            CommandGroup(before: .toolbar) { AdvancedViewToggle(store: delegate.store) }
        }
    }
}

/// In the View menu. It's a view of its own so that its checkmark keeps up.
private struct AdvancedViewToggle: View {
    @ObservedObject var store: ControllerStore

    var body: some View {
        Toggle("Advanced View", isOn: Binding(get: { store.advancedView }, set: { store.setAdvancedView($0) }))
            .keyboardShortcut("v", modifiers: [.command, .shift])
        Divider()
    }
}
