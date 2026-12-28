import SwiftUI

enum PanelColor {
    static let panel = Color(red: 0.13, green: 0.14, blue: 0.16)
    static let key = Color(red: 0.24, green: 0.26, blue: 0.29)
    static let keyPressed = Color(red: 0.34, green: 0.36, blue: 0.40)
    static let lit = Color(red: 0.16, green: 0.62, blue: 0.33)
    static let armed = Color(red: 0.80, green: 0.42, blue: 0.10)
    static let live = Color(red: 0.82, green: 0.12, blue: 0.14)
    static let tallyLive = Color(red: 1, green: 0.22, blue: 0.22)
    static let connected = Color(red: 0.4, green: 1, blue: 0.5)
    static let screen = Color(red: 0.04, green: 0.06, blue: 0.09)
    static let screenText = Color(red: 0.45, green: 0.88, blue: 0.95)
    static let label = Color(white: 0.72)
    static let edge = Color(white: 1, opacity: 0.14)
}

/// The face of a key on the panel. `lit` matches the green backlight on the RM-LP5G. `live` is the
/// red of a switcher's keys for whatever is on air.
struct KeyFace: ViewModifier {
    var lit = false
    var armed = false
    var live = false
    var pressed = false
    var height: CGFloat = 40
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let fill = live ? PanelColor.live : armed ? PanelColor.armed : lit ? PanelColor.lit : pressed ? PanelColor.keyPressed : PanelColor.key
        content
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(RoundedRectangle(cornerRadius: 7).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(PanelColor.edge))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

struct KeyStyle: ButtonStyle {
    var lit = false
    var armed = false
    var live = false
    var height: CGFloat = 40

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .modifier(KeyFace(lit: lit, armed: armed, live: live, pressed: configuration.isPressed, height: height))
    }
}

/// A key that does one thing when clicked and another when held down.
struct HoldKey: View {
    let title: String
    let holdSeconds: Double
    var armed = false
    var live = false
    var fontSize: CGFloat = 15
    let onPress: () -> Void
    let onHold: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    // Resets by itself if macOS cancels the click, so a hold can't carry on by mistake.
    @GestureState private var isDown = false
    @State private var progress = 0.0
    @State private var held = false
    @State private var timer: DispatchWorkItem?

    var body: some View {
        Text(title)
            .font(.system(size: fontSize, weight: .semibold))
            .lineLimit(1)
            .modifier(KeyFace(armed: armed, live: live, pressed: isDown))
            .overlay(alignment: .bottomLeading) {
                GeometryReader { area in
                    Rectangle()
                        .fill(PanelColor.lit)
                        .frame(width: area.size.width * progress, height: 4)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .allowsHitTesting(false)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, down, _ in down = true }
                    .onEnded { value in
                        let stayedClose = abs(value.translation.width) < 30 && abs(value.translation.height) < 30
                        if isEnabled && !held && stayedClose { onPress() }
                    }
            )
            .onChange(of: isDown) { down in down ? begin() : cancel() }
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onPress() }
            .accessibilityAction(named: "Hold") { onHold() }
    }

    private func begin() {
        guard isEnabled else { return }
        held = false
        withAnimation(.linear(duration: holdSeconds)) { progress = 1 }
        let timer = DispatchWorkItem {
            held = true
            withAnimation(.none) { progress = 0 }
            onHold()
        }
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds, execute: timer)
    }

    private func cancel() {
        timer?.cancel()
        timer = nil
        withAnimation(.none) { progress = 0 }
    }
}

/// Drag to move the camera. It springs back to the center, and stops the camera, when let go.
struct Joystick: View {
    let onMove: (_ x: Double, _ y: Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @GestureState private var offset = CGSize.zero
    private let size: CGFloat = 190
    private let travel: CGFloat = 62

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.08))
            Circle().strokeBorder(PanelColor.edge, lineWidth: 2)
            ForEach(0..<4) { turn in
                Image(systemName: "chevron.compact.up")
                    .font(.system(size: 20))
                    .foregroundColor(PanelColor.label)
                    .offset(y: -size / 2 + 16)
                    .rotationEffect(.degrees(Double(turn) * 90))
            }
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.42), Color(white: 0.2)], center: .topLeading,
                                     startRadius: 5, endRadius: 90))
                .overlay(Circle().strokeBorder(PanelColor.edge))
                .frame(width: 84, height: 84)
                .shadow(radius: 6, y: 3)
                .offset(offset)
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: offset == .zero)
        }
        .frame(width: size, height: size)
        .opacity(isEnabled ? 1 : 0.4)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($offset) { value, offset, _ in
                    let distance = hypot(value.translation.width, value.translation.height)
                    let scale = distance > travel ? travel / distance : 1
                    offset = CGSize(width: value.translation.width * scale, height: value.translation.height * scale)
                }
        )
        // `offset` returns to zero when the drag ends or macOS cancels it, so the stop always goes out.
        .onChange(of: offset) { offset in
            onMove(Double(offset.width / travel), Double(-offset.height / travel))
        }
        // The camera's menu can be opened on the RM-LP5G while the joystick is held here. The menu
        // arrows then replace the joystick before it springs back, so send the stop from here.
        .onDisappear { onMove(0, 0) }
        .accessibilityElement()
        .accessibilityLabel("Joystick")
        .accessibilityHint("Drag to pan and tilt, or use the arrow keys")
    }
}

/// A key that rocks both ways and springs back, like the zoom key on the RM-LP5G. The
/// farther it's pushed, the faster the camera goes.
struct Rocker: View {
    let title: String
    /// The label at the negative end: the bottom, or the left when horizontal.
    let low: String
    let high: String
    let vertical: Bool
    let onMove: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @GestureState private var position = 0.0
    private let length: CGFloat = 130
    private let width: CGFloat = 38
    private let travel: CGFloat = 42

    var body: some View {
        Group {
            if vertical {
                VStack(spacing: 5) {
                    label(high)
                    track
                    label(low)
                }
            } else {
                HStack(spacing: 7) {
                    label(low)
                    track
                    label(high)
                }
            }
        }
        .opacity(isEnabled ? 1 : 0.4)
        .onChange(of: position) { onMove($0) }
        .accessibilityElement()
        .accessibilityLabel(title)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundColor(PanelColor.label)
    }

    private var track: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.08))
            RoundedRectangle(cornerRadius: 9).strokeBorder(PanelColor.edge)
            RoundedRectangle(cornerRadius: 7)
                .fill(position == 0 ? PanelColor.key : PanelColor.keyPressed)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(PanelColor.edge))
                .frame(width: vertical ? width - 8 : 44, height: vertical ? 44 : width - 8)
                .offset(x: vertical ? 0 : travel * position, y: vertical ? -travel * position : 0)
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: position == 0)
        }
        .frame(width: vertical ? width : length, height: vertical ? length : width)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($position) { value, position, _ in
                    let distance = vertical ? -value.translation.height : value.translation.width
                    position = Double(min(max(distance / travel, -1), 1))
                }
        )
    }
}

/// A knob with its small display. Drag up or right to turn it up, or use the - and + buttons.
struct Knob: View {
    let title: String
    let value: String
    /// How far round the pointer is, from 0 to 1.
    let turn: Double
    let pointsPerStep: CGFloat
    let onStep: (Int) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var dragStart: CGPoint?
    @State private var stepsTaken = 0

    var body: some View {
        HStack(spacing: 8) {
            stepButton("minus", -1)
            ZStack {
                Circle().fill(Color(white: 0.08))
                Circle().strokeBorder(PanelColor.edge, lineWidth: 1.5)
                Capsule()
                    .fill(isEnabled ? Color.white : PanelColor.label)
                    .frame(width: 3, height: 12)
                    .offset(y: -13)
                    .rotationEffect(.degrees(-135 + 270 * min(max(turn, 0), 1)))
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        if dragStart != drag.startLocation {
                            dragStart = drag.startLocation
                            stepsTaken = 0
                        }
                        let steps = Int((drag.translation.width - drag.translation.height) / pointsPerStep)
                        if steps != stepsTaken {
                            onStep(steps - stepsTaken)
                            stepsTaken = steps
                        }
                    }
                    .onEnded { _ in dragStart = nil }
            )
            stepButton("plus", 1)
            VStack(spacing: 1) {
                Text(title).font(.system(size: 10, weight: .medium)).opacity(0.75)
                Text(value).font(.system(size: 15, weight: .semibold, design: .monospaced))
            }
            .foregroundColor(PanelColor.screenText)
            .lineLimit(1)
            .frame(width: 84, height: 42)
            .background(RoundedRectangle(cornerRadius: 5).fill(PanelColor.screen))
        }
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(1)
            case .decrement: onStep(-1)
            @unknown default: break
            }
        }
    }

    private func stepButton(_ symbol: String, _ step: Int) -> some View {
        Button { onStep(step) } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(PanelColor.label)
                .frame(width: 18, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
