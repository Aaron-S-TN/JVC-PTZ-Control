import SwiftUI
import AppKit
import Combine

let appName = "Camera Control Desk"
let mainWindowTitle = appName

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = ControllerStore()
    private var keyboard: KeyboardControl?
    private var advancedViewChange: AnyCancellable?
    private var switcherChange: AnyCancellable?
    private static let sizeKey = "advancedViewSize"

    func applicationDidFinishLaunching(_ notification: Notification) {
        keyboard = KeyboardControl(store: store)
        advancedViewChange = store.$advancedView.sink { [weak self] on in
            if on { DispatchQueue.main.async { self?.placeAdvancedView() } }
        }
        switcherChange = Publishers.CombineLatest(store.switcher.$config, store.switcher.$wantsPanel)
            .map { $0.isSetUp && $1 }
            .removeDuplicates()
            .sink { [weak self] on in
                if on { DispatchQueue.main.async { self?.keepOnScreen(tries: 50) } }
            }
        NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self, self.store.advancedView, let window = note.object as? NSWindow,
                  window.title == mainWindowTitle, !window.styleMask.contains(.fullScreen) else { return }
            UserDefaults.standard.set(NSStringFromSize(window.frame.size), forKey: AppDelegate.sizeKey)
        }
        store.start()
    }

    /// Gives the window the size that the person last chose for the advanced view, all of it on the screen.
    private func placeAdvancedView() {
        guard store.advancedView else { return }
        // SwiftUI lets the window grow only once it has drawn the advanced view, so wait for that.
        guard let window = NSApp.windows.first(where: { $0.title == mainWindowTitle }),
              window.contentMaxSize.height > window.contentMinSize.height else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.placeAdvancedView() }
            return
        }
        guard !window.styleMask.contains(.fullScreen), let area = window.screen?.visibleFrame else { return }
        let saved = UserDefaults.standard.string(forKey: AppDelegate.sizeKey).map(NSSizeFromString)
        let wanted = saved ?? NSSize(width: 990, height: 920)
        let smallest = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
        var frame = window.frame
        let top = frame.maxY
        frame.size.width = max(min(wanted.width, area.width), smallest.width)
        frame.size.height = max(min(wanted.height, area.height), smallest.height)
        // Keep the top edge where it is, unless that puts part of the window off the screen.
        frame.origin.x = max(min(frame.minX, area.maxX - frame.width), area.minX)
        frame.origin.y = min(max(top - frame.height, area.minY), area.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    /// The switcher's keys make the window wider, which can push them past the edge of the screen.
    private func keepOnScreen(tries: Int) {
        guard let window = NSApp.windows.first(where: { $0.title == mainWindowTitle }),
              !window.styleMask.contains(.fullScreen), let area = window.screen?.visibleFrame else { return }
        var frame = window.frame
        frame.origin.x = max(min(frame.minX, area.maxX - frame.width), area.minX)
        if frame != window.frame {
            window.setFrame(frame, display: true)
        } else if tries > 0 {
            // SwiftUI widens the window only once it has drawn the keys, so keep looking for a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.keepOnScreen(tries: tries - 1) }
        }
    }

    /// Never leave a camera moving when the person switches to another app.
    func applicationDidResignActive(_ notification: Notification) {
        store.releaseControls()
        keyboard?.releaseKeys()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        store.releaseControls()
        store.cameraIP.close()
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
                .environmentObject(delegate.store.switcher)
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
                Divider()
                CameraIPCommand(store: delegate.store)
            }
            CommandGroup(before: .toolbar) { ViewToggles(store: delegate.store, switcher: delegate.store.switcher) }
        }

        Window(CameraIPView.windowTitle, id: CameraIPView.windowID) {
            CameraIPView()
                .environmentObject(delegate.store)
                .environmentObject(delegate.store.cameraIP)
        }
        .defaultSize(width: 1040, height: 660)
    }
}

/// In the Camera menu. It's a view of its own because only a view can open a window.
private struct CameraIPCommand: View {
    let store: ControllerStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("\(CameraIPView.windowTitle)\u{2026}") {
            // Mouse control hides the pointer, which this window needs.
            store.releaseControls()
            openWindow(id: CameraIPView.windowID)
        }
        .keyboardShortcut("i", modifiers: [.command, .shift])
    }
}

/// In the View menu. It's a view of its own so that its checkmarks keep up.
private struct ViewToggles: View {
    @ObservedObject var store: ControllerStore
    @ObservedObject var switcher: SwitcherStore

    var body: some View {
        Toggle("Advanced View", isOn: Binding(get: { store.advancedView }, set: { store.setAdvancedView($0) }))
            .keyboardShortcut("v", modifiers: [.command, .shift])
        Toggle("Switcher", isOn: Binding(get: { switcher.showsPanel }, set: { switcher.setPanel($0) }))
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(!switcher.config.isSetUp)
        Toggle("Switcher Program and Preview", isOn: Binding(get: { switcher.config.showsPreview }, set: { on in
            var config = switcher.config
            config.showsPreview = on
            switcher.apply(config)
        }))
        .disabled(!switcher.showsPanel)
        Divider()
    }
}
