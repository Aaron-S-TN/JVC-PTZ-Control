import AppKit

/// Makes the camera follow the mouse. While it's on, the pointer is hidden and held still, so
/// the mouse can keep moving in one direction without running into the edge of the screen.
/// A left click, Esc, or switching to another app ends it.
final class MouseControl {
    /// How fast the mouse has to move, in points per second, for the camera's top speed.
    private static let fullSpeed = 900.0
    private static let interval = 1.0 / 30
    private static let escapeKey: UInt16 = 53

    private let onMove: (_ x: Double, _ y: Double) -> Void
    private let onEnd: () -> Void
    private var monitor: Any?
    private var timer: DispatchSourceTimer?
    private var travel = CGVector.zero
    private var velocity = CGVector.zero
    private var isMoving = false

    /// `onMove` gets joystick positions, from -1 to 1 with right and up positive.
    init(onMove: @escaping (Double, Double) -> Void, onEnd: @escaping () -> Void) {
        self.onMove = onMove
        self.onEnd = onEnd
    }

    deinit { stop() }

    func start() {
        guard monitor == nil else { return }
        if let window = NSApp.keyWindow {
            window.acceptsMouseMovedEvents = true
            // The click that ends this lands wherever the pointer is, so make sure that's not another app.
            if NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) != window.windowNumber {
                let screenHeight = CGDisplayBounds(CGMainDisplayID()).height
                CGWarpMouseCursorPosition(CGPoint(x: window.frame.midX, y: screenHeight - window.frame.midY))
            }
        }
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()

        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged, .keyDown,
        ]) { [weak self] event in
            guard let self = self else { return event }
            return self.handle(event) ? nil : event
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + MouseControl.interval, repeating: MouseControl.interval)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        guard let monitor = monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        timer?.cancel()
        timer = nil
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        travel = .zero
        velocity = .zero
        if isMoving {
            isMoving = false
            onMove(0, 0)
        }
    }

    /// True when the event was used here and shouldn't reach the window.
    private func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            travel.dx += event.deltaX
            travel.dy += event.deltaY
            return true
        case .leftMouseDown:
            onEnd()
            return true
        case .keyDown where event.keyCode == MouseControl.escapeKey:
            onEnd()
            return true
        case .keyDown:
            return false
        default:
            return true
        }
    }

    private func tick() {
        // Even out the hand's small jerks, but stop within a few ticks of the mouse stopping.
        let smoothing = 0.45
        let scale = 1 / (MouseControl.interval * MouseControl.fullSpeed)
        velocity.dx += (travel.dx * scale - velocity.dx) * smoothing
        velocity.dy += (travel.dy * scale - velocity.dy) * smoothing
        travel = .zero

        if hypot(velocity.dx, velocity.dy) < 0.05 {
            velocity = .zero
            guard isMoving else { return }
            isMoving = false
            onMove(0, 0)
        } else {
            isMoving = true
            onMove(min(max(velocity.dx, -1), 1), min(max(-velocity.dy, -1), 1))
        }
    }
}
