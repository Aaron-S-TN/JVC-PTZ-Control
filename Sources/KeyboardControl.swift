import AppKit

/// Lets the keyboard work the controls while the controller window is in front:
/// arrows for the joystick, + and - for zoom, comma and period for focus, digits for presets,
/// and M for mouse control. With the switcher's program and preview keys showing, Space is CUT and
/// Return is AUTO, as in Blackmagic's own software.
final class KeyboardControl {
    private enum Key: UInt16 {
        case left = 123, right = 124, down = 125, up = 126
        case zoomIn = 24, zoomOut = 27, keypadZoomIn = 69, keypadZoomOut = 78
        case focusNear = 43, focusFar = 47
    }

    private static let returnKeys: Set<UInt16> = [36, 76]
    private static let escapeKey: UInt16 = 53
    private static let spaceKey: UInt16 = 49

    private let store: ControllerStore
    private var held: Set<Key> = []
    private var monitor: Any?

    init(store: ControllerStore) {
        self.store = store
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self = self else { return event }
            return self.handle(event) ? nil : event
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            self?.releaseKeys()
        }
    }

    deinit {
        if let monitor = monitor { NSEvent.removeMonitor(monitor) }
    }

    func releaseKeys() {
        guard !held.isEmpty else { return }
        let released = held
        held = []
        apply(changed: released)
    }

    /// True when the key was used and shouldn't go any further.
    private func handle(_ event: NSEvent) -> Bool {
        if event.type == .flagsChanged {
            // macOS doesn't report a key being let go while Command is down, so stop now.
            if event.modifierFlags.contains(.command) { releaseKeys() }
            return false
        }
        if event.type == .keyUp {
            guard let key = Key(rawValue: event.keyCode), held.remove(key) != nil else { return false }
            apply(changed: [key])
            return true
        }

        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
              let window = event.window, window.title == mainWindowTitle, window.attachedSheet == nil,
              !(window.firstResponder is NSTextView) else { return false }

        if store.camera.menuOpen {
            if KeyboardControl.returnKeys.contains(event.keyCode) {
                store.menuEnter()
                return true
            }
            if event.keyCode == KeyboardControl.escapeKey {
                store.menuBack()
                return true
            }
        }
        if store.switcher.showsPanel && store.switcher.config.showsPreview && store.switcher.isConnected
            && !NSApp.isFullKeyboardAccessEnabled {
            if event.keyCode == KeyboardControl.spaceKey {
                if !event.isARepeat { store.switcher.cut() }
                return true
            }
            if KeyboardControl.returnKeys.contains(event.keyCode) {
                if !event.isARepeat { store.switcher.auto() }
                return true
            }
        }
        if let key = Key(rawValue: event.keyCode) {
            if store.camera.menuOpen, let direction = direction(of: key) {
                store.menuMove(direction)
            } else if !event.isARepeat, held.insert(key).inserted {
                apply(changed: [key])
            }
            return true
        }
        if let text = event.charactersIgnoringModifiers, text.count == 1, let digit = Int(text), text.first!.isASCII {
            let preset = digit == 0 ? 10 : digit
            guard preset <= store.presetCount else { return false }
            if !event.isARepeat { store.pressPreset(preset) }
            return true
        }
        if event.charactersIgnoringModifiers?.lowercased() == "m" {
            if !event.isARepeat { store.toggleMouseControl() }
            return true
        }
        return false
    }

    private func direction(of key: Key) -> Direction? {
        switch key {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        default: return nil
        }
    }

    private func position(_ plus: Set<Key>, _ minus: Set<Key>) -> Double {
        (held.isDisjoint(with: plus) ? 0 : 1) - (held.isDisjoint(with: minus) ? 0 : 1)
    }

    private func apply(changed: Set<Key>) {
        if !changed.isDisjoint(with: [.left, .right, .up, .down]) {
            store.joystick(x: position([.right], [.left]), y: position([.up], [.down]))
        }
        if !changed.isDisjoint(with: [.zoomIn, .zoomOut, .keypadZoomIn, .keypadZoomOut]) {
            store.zoom(position([.zoomIn, .keypadZoomIn], [.zoomOut, .keypadZoomOut]))
        }
        if !changed.isDisjoint(with: [.focusNear, .focusFar]) {
            store.focus(position([.focusFar], [.focusNear]))
        }
    }
}
