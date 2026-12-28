import SwiftUI

/// The panel, laid out like the RM-LP5G: knobs and zoom on the left, the screen, camera and
/// preset keys in the middle, and the function keys and joystick on the right. The advanced
/// view adds the cameras' live video above it, and an ATEM switcher adds its keys beside it.
struct ControllerView: View {
    @EnvironmentObject private var store: ControllerStore

    var body: some View {
        VStack(spacing: 18) {
            if store.advancedView { VideoWall() }
            HStack(alignment: .top, spacing: 26) {
                knobs
                middle
                right
                SwitcherPanel()
            }
            .fixedSize()
        }
        .padding(24)
        .background(PanelColor.panel)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $store.showingSetup) {
            SetupView(channels: store.channels, tenPresets: store.tenPresets, firstPreset: store.firstPreset,
                      switcher: store.switcher.config)
                .environmentObject(store)
                .environmentObject(store.video)
                .environmentObject(store.switcher)
        }
    }

    // MARK: Left

    private var knobs: some View {
        VStack(alignment: .leading, spacing: 12) {
            let parameters = store.camera.exposure?.knobs ?? [nil, nil, nil]
            ForEach(0..<3, id: \.self) { index in knob(parameters[index], number: index + 1) }
            if store.camera.whiteBalance == .manual {
                knob(.redGain, number: 4)
                knob(.blueGain, number: 5)
            }
            Spacer(minLength: 0)
            Rocker(title: "Zoom", low: "WIDE", high: "TELE", vertical: true) { store.zoom($0) }
                .disabled(!store.isConnected)
                .help("Push toward TELE to zoom in or WIDE to zoom out. Push farther to go faster. Keys: + and -")
                .frame(maxWidth: .infinity)
        }
        .frame(width: 236, height: 470)
    }

    @ViewBuilder private func knob(_ parameter: Parameter?, number: Int) -> some View {
        if let parameter = parameter {
            let value = store.camera.values[parameter]
            let span = Double(parameter.range.upperBound - parameter.range.lowerBound)
            Knob(title: parameter.title,
                 value: value.map { parameter.text($0) } ?? "--",
                 turn: value.map { Double($0 - parameter.range.lowerBound) / span } ?? 0,
                 pointsPerStep: span > 50 ? 1.5 : 9) { store.adjust(parameter, by: $0) }
                .disabled(!store.isConnected || value == nil)
                .help("Drag up or right to raise \(parameter.title), down or left to lower it")
        } else {
            Knob(title: "Knob \(number)", value: "Not used", turn: 0, pointsPerStep: 9) { _ in }
                .disabled(true)
        }
    }

    // MARK: Middle

    private var middle: some View {
        VStack(spacing: 14) {
            ControllerScreen()
            HStack(spacing: 8) {
                ForEach(0..<ControllerStore.channelCount, id: \.self) { index in cameraKey(index) }
            }
            VStack(spacing: 8) {
                presetRow(1...5)
                if store.tenPresets { presetRow(6...10) }
                Text(store.clearing ? "Click the preset to clear" : "PRESETS: click to recall, hold 2 seconds to save")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(store.clearing ? .orange : PanelColor.label)
            }
            .disabled(!store.isConnected)
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 22) {
                focusGroup
                speedGroup
            }
        }
        .frame(width: 440, height: 470)
    }

    private func cameraKey(_ index: Int) -> some View {
        let channel = store.channels[index]
        return Button { store.select(index) } label: {
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    Circle().fill(statusColor(index)).frame(width: 7, height: 7)
                    Text("CAM\(index + 1)")
                }
                if !channel.name.isEmpty {
                    Text(channel.name).font(.system(size: 9)).lineLimit(1).padding(.horizontal, 4)
                }
            }
        }
        .buttonStyle(KeyStyle(lit: store.selected == index))
        .modifier(TallyOutline(camera: index, radius: 7))
        .help(channel.isSetUp ? "\(channel.host). Keys: Command-\(index + 1)" : "Not set up yet")
        .accessibilityLabel("Camera \(index + 1) \(channel.name)")
        .accessibilityAddTraits(store.selected == index ? .isSelected : [])
    }

    private func statusColor(_ index: Int) -> Color {
        guard store.channels[index].isSetUp else { return Color(white: 0.45) }
        switch store.cameras[index].status {
        case .connected: return PanelColor.connected
        case .connecting: return .yellow
        case .unreachable: return .red
        }
    }

    private func presetRow(_ keys: ClosedRange<Int>) -> some View {
        HStack(spacing: 8) {
            ForEach(keys, id: \.self) { key in
                HoldKey(title: "\(key)", holdSeconds: 2, armed: store.clearing,
                        onPress: { store.pressPreset(key) },
                        onHold: { store.holdPreset(key) })
            }
        }
    }

    private var focusGroup: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button("AUTO") { store.toggleAutoFocus() }
                    .buttonStyle(KeyStyle(lit: store.camera.autoFocus == true))
                    .help("Lit when the camera focuses by itself")
                Button("OPT") { store.onePushFocus() }
                    .buttonStyle(KeyStyle())
                    .help("Focus once")
            }
            Rocker(title: "Focus", low: "NEAR", high: "FAR", vertical: false) { store.focus($0) }
                .help("Push to focus nearer or farther. This switches the camera to manual focus. Keys: comma and period")
            caption("FOCUS")
        }
        .disabled(!store.isConnected)
        .frame(width: 214)
    }

    private var speedGroup: some View {
        VStack(spacing: 8) {
            Slider(value: Binding(get: { Double(store.speed) }, set: { store.setSpeed(Int($0.rounded())) }),
                   in: Double(ControllerStore.speeds.lowerBound)...Double(ControllerStore.speeds.upperBound), step: 1)
                .accessibilityLabel("Speed")
                .help("Top speed for pan, tilt, zoom and focus")
            caption("PTZ / FOCUS SPEED: \(store.speed)")
            HStack(spacing: 8) {
                Button("ADVANCED VIEW") { store.setAdvancedView(!store.advancedView) }
                    .buttonStyle(KeyStyle(lit: store.advancedView))
                    .multilineTextAlignment(.center)
                    .help("Show live NDI video from each camera above the controls")
                SwitcherToggle()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundColor(PanelColor.label)
    }

    // MARK: Right

    private var right: some View {
        VStack(spacing: 10) {
            Button("MENU") { store.toggleMenu() }
                .buttonStyle(KeyStyle(lit: store.camera.menuOpen))
                .help("Open or close the menu on the camera's picture")
            HStack(spacing: 8) {
                modeMenu("AE MODE", current: store.camera.exposure?.title) {
                    ForEach(ExposureMode.allCases) { mode in
                        choice(mode.title, chosen: store.camera.exposure == mode) { store.setExposure(mode) }
                    }
                }
                modeMenu("WB MODE", current: store.camera.whiteBalance?.title) {
                    ForEach(WhiteBalanceMode.allCases) { mode in
                        choice(mode.title, chosen: store.camera.whiteBalance == mode) { store.setWhiteBalance(mode) }
                    }
                }
            }
            if store.camera.whiteBalance == .onePush {
                Button("SET WHITE BALANCE") { store.onePushWhiteBalance() }
                    .buttonStyle(KeyStyle())
                    .help("Point the camera at something white first")
            }
            HStack(spacing: 8) {
                Button("HOME") { store.goHome() }
                    .buttonStyle(KeyStyle())
                    .help("Return the camera to its center position")
                Button("RESET") { store.toggleClearing() }
                    .buttonStyle(KeyStyle(armed: store.clearing))
                    .help("Clear a preset: click RESET, then the preset")
            }
            Spacer(minLength: 0)
            if store.camera.menuOpen {
                MenuPad()
            } else {
                Button(store.mouseControlOn ? "CLICK TO STOP" : "MOUSE CONTROL") { store.toggleMouseControl() }
                    .buttonStyle(KeyStyle(lit: store.mouseControlOn))
                    .help("The camera follows the mouse until you click. Key: M")
                Joystick { store.joystick(x: $0, y: $1) }
            }
        }
        .disabled(!store.isConnected)
        .frame(width: 214, height: 470)
    }

    private func modeMenu<Items: View>(_ title: String, current: String?, @ViewBuilder items: () -> Items) -> some View {
        Menu(content: items) {
            VStack(spacing: 2) {
                Text(title)
                Text(current ?? "--").font(.system(size: 10)).lineLimit(1)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(KeyStyle())
    }

    private func choice(_ title: String, chosen: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if chosen { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

/// Takes the joystick's place while the camera's menu is open.
private struct MenuPad: View {
    @EnvironmentObject private var store: ControllerStore

    var body: some View {
        VStack(spacing: 8) {
            arrow("chevron.up", "Up", .up).frame(width: 62)
            HStack(spacing: 8) {
                arrow("chevron.left", "Left", .left)
                Button("OK") { store.menuEnter() }.help("Open or confirm the highlighted item. Key: Return")
                arrow("chevron.right", "Right", .right)
            }
            arrow("chevron.down", "Down", .down).frame(width: 62)
            Button("BACK") { store.menuBack() }.help("Go back one level. Key: Escape")
        }
        .buttonStyle(KeyStyle())
        .frame(height: 190)
    }

    private func arrow(_ symbol: String, _ label: String, _ direction: Direction) -> some View {
        Button { store.menuMove(direction) } label: { Image(systemName: symbol) }
            .accessibilityLabel(label)
    }
}

/// The screen in the middle of the panel.
private struct ControllerScreen: View {
    @EnvironmentObject private var store: ControllerStore

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: 15, weight: .bold))
                TallyTag(camera: store.selected)
                Spacer()
                Text(statusText).font(.system(size: 12, weight: .medium))
            }
            if store.channel.isSetUp {
                Text(verbatim: "\(store.channel.host)  port \(store.channel.port)  \(store.channel.transport.title)")
                    .font(.system(size: 12, design: .monospaced))
                    .opacity(0.8)
            }
            Spacer(minLength: 0)
            bottom
        }
        .foregroundColor(PanelColor.screenText)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 122)
        .background(RoundedRectangle(cornerRadius: 8).fill(PanelColor.screen))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PanelColor.edge))
    }

    private var title: String {
        let name = store.channel.name
        return "CAM\(store.selected + 1)" + (name.isEmpty ? "" : "  \(name)")
    }

    private var statusText: String {
        guard store.channel.isSetUp else { return "Not set up" }
        switch store.camera.status {
        case .connected: return "Connected"
        case .connecting: return "Connecting\u{2026}"
        case .unreachable: return "Not connected"
        }
    }

    @ViewBuilder private var bottom: some View {
        if !store.channel.isSetUp {
            HStack {
                Text("Enter this camera's IP address to use it.").font(.system(size: 12))
                Spacer()
                setupButton
            }
        } else if case .unreachable(let reason) = store.camera.status {
            HStack(alignment: .bottom) {
                Text(reason).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                setupButton
            }
        } else if store.mouseControlOn {
            Text("The camera is following the mouse. Click to stop.")
                .font(.system(size: 15, weight: .semibold))
        } else if let notice = store.notice {
            Text(notice).font(.system(size: 20, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
        } else {
            HStack(spacing: 18) {
                reading("Focus", store.camera.autoFocus.map { $0 ? "Auto" : "Manual" })
                reading("AE", store.camera.exposure?.title)
                reading("WB", store.camera.whiteBalance?.title)
                reading("Zoom", store.camera.zoom.map { "\(Int((Double($0) / Double(Visca.maxZoom) * 100).rounded()))%" })
                reading("Speed", "\(store.speed)")
            }
        }
    }

    private var setupButton: some View {
        Button("Camera Setup\u{2026}") { store.showingSetup = true }
    }

    private func reading(_ name: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 9)).opacity(0.7)
            Text(value ?? "--").font(.system(size: 13, weight: .semibold))
        }
        .lineLimit(1)
        .fixedSize()
    }
}
