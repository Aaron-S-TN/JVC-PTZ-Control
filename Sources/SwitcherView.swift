import SwiftUI

/// The ATEM switcher's keys, to the right of the camera controls: what's on air (program), what's
/// next (preview), and how to get from one to the other.
struct SwitcherPanel: View {
    @EnvironmentObject private var switcher: SwitcherStore

    var body: some View {
        if switcher.showsPanel { SwitcherKeys() }
    }
}

private struct SwitcherKeys: View {
    @EnvironmentObject private var switcher: SwitcherStore

    private static let rateChoices = [8, 12, 15, 20, 25, 30, 45, 60, 90, 120]
    private static let sourceHeight: CGFloat = 34

    private var state: SwitcherState { switcher.state ?? SwitcherState() }

    var body: some View {
        VStack(spacing: 8) {
            SwitcherScreen()
            Group {
                bus("PROGRAM", current: state.program, isLive: true, action: switcher.setProgram)
                bus("PREVIEW", current: state.preview, isLive: false, action: switcher.setPreview)
                HStack(spacing: 8) {
                    Button("CUT") { switcher.cut() }
                        .buttonStyle(KeyStyle(height: 44))
                        .help("Swap preview and program at once. Key: Space")
                    Button("AUTO") { switcher.auto() }
                        .buttonStyle(KeyStyle(live: state.inTransition, height: 44))
                        .help("Swap preview and program with the transition chosen below. Key: Return")
                }
                styles
                layers
                outputs
            }
            .disabled(!switcher.isConnected)
        }
        .frame(width: 320, height: 470, alignment: .top)
    }

    // MARK: Program and preview

    private var sources: [SwitcherSource] {
        guard switcher.isConnected else {
            // Keep the panel's shape while there's no switcher to ask.
            return (1...4).map { SwitcherSource(id: $0, name: "Input \($0)", shortName: "\($0)", kind: .external) }
        }
        return state.sources.filter { $0.kind != .mediaPlayerKey }
    }

    private func bus(_ title: String, current: Int?, isLive: Bool, action: @escaping (Int) -> Void) -> some View {
        let columns = max(5, (sources.count + 1) / 2)
        return VStack(alignment: .leading, spacing: 4) {
            caption(title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                ForEach(sources) { source in
                    let isOn = source.id == current
                    Button { action(source.id) } label: {
                        Text(source.shortName.isEmpty ? "\(source.id)" : source.shortName).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .buttonStyle(KeyStyle(lit: isOn && !isLive, live: isOn && isLive, height: SwitcherKeys.sourceHeight))
                    .help(isLive ? "Put \(source.name) on air now" : "Make \(source.name) next")
                    .accessibilityLabel("\(title.capitalized) \(source.name)")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .frame(height: SwitcherKeys.sourceHeight * 2 + 6, alignment: .top)
        }
    }

    // MARK: Transitions, keys, recording and streaming

    private var styles: some View {
        HStack(spacing: 6) {
            ForEach(switcher.isConnected ? state.styles : TransitionStyle.allCases) { style in
                Button(style.title) { switcher.setStyle(style) }
                    .buttonStyle(KeyStyle(lit: state.style == style, height: SwitcherKeys.sourceHeight))
                    .help("Use this transition for AUTO")
            }
            let rate = state.style.flatMap { state.rates[$0] }
            Menu {
                ForEach(SwitcherKeys.rateChoices, id: \.self) { frames in
                    Button { switcher.setRate(frames) } label: {
                        if frames == rate { Label("\(frames) frames", systemImage: "checkmark") } else { Text("\(frames) frames") }
                    }
                }
            } label: {
                VStack(spacing: 0) {
                    Text("RATE").font(.system(size: 9))
                    Text(rate.map { "\($0) fr" } ?? "--").font(.system(size: 11, weight: .semibold))
                }
                .lineLimit(1)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(KeyStyle(height: SwitcherKeys.sourceHeight))
            .disabled(rate == nil)
            .help("How long AUTO takes, in video frames")
        }
    }

    private var layers: some View {
        HStack(alignment: .top, spacing: 12) {
            group("NEXT TRANSITION") {
                layer("BKGD", .background, "CUT and AUTO change the picture")
                layer("KEY 1", .key1, "CUT and AUTO turn key 1 on or off")
                    .disabled(state.key == nil)
            }
            group("ON AIR") {
                Button("KEY 1") { switcher.toggleKey() }
                    .buttonStyle(KeyStyle(live: state.key?.isOnAir == true, height: SwitcherKeys.sourceHeight))
                    .disabled(state.key == nil)
                    .help("Turn key 1 on or off")
                Button("DSK 1") { switcher.toggleDownstreamKey() }
                    .buttonStyle(KeyStyle(live: state.downstreamKey?.isOnAir == true, height: SwitcherKeys.sourceHeight))
                    .disabled(state.downstreamKey == nil)
                    .help("Fade the downstream key in or out")
            }
            group("BLACK") {
                Button("FTB") { switcher.fadeToBlack() }
                    .buttonStyle(KeyStyle(live: state.isBlack || state.isFadingToBlack, height: SwitcherKeys.sourceHeight))
                    .help("Fade everything to black, or back")
            }
            .frame(width: 54)
        }
    }

    private func group<Keys: View>(_ title: String, @ViewBuilder keys: () -> Keys) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            caption(title)
            HStack(spacing: 6, content: keys)
        }
    }

    private func layer(_ title: String, _ layer: TransitionLayers, _ help: String) -> some View {
        Button(title) { switcher.toggleLayer(layer) }
            .buttonStyle(KeyStyle(lit: switcher.isConnected && state.layers.contains(layer), height: SwitcherKeys.sourceHeight))
            .help(help)
    }

    private var outputs: some View {
        VStack(alignment: .leading, spacing: 4) {
            caption("HOLD 1 SECOND TO START OR STOP")
            HStack(spacing: 8) {
                output("REC", state.recording, "recording", switcher.toggleRecording)
                output("STREAM", state.streaming, "streaming", switcher.toggleStreaming)
            }
        }
    }

    private func output(_ title: String, _ output: SwitcherState.Output?, _ name: String, _ toggle: @escaping () -> Void) -> some View {
        let activity = output?.activity ?? .off
        let text: String
        switch activity {
        case .off: text = title
        case .starting: text = "\(title) starting"
        case .on: text = "\(title) \(output?.time ?? "")"
        case .stopping: text = "\(title) stopping"
        }
        return HoldKey(title: text, holdSeconds: 1, live: activity != .off, fontSize: 12,
                       onPress: { switcher.show("Hold to \(activity == .off ? "start" : "stop") \(name)") },
                       onHold: toggle)
            .disabled(output == nil)
            .help("Hold for 1 second to start or stop \(name)")
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundColor(PanelColor.label).lineLimit(1)
    }
}

/// The small screen at the top of the switcher panel.
private struct SwitcherScreen: View {
    @EnvironmentObject private var switcher: SwitcherStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(switcher.state?.product ?? "Switcher").font(.system(size: 12, weight: .bold))
                Spacer()
                Text(statusText).font(.system(size: 11, weight: .medium))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Text(detail)
                .font(.system(size: switcher.isConnected ? 12 : 10, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .foregroundColor(PanelColor.screenText)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 8).fill(PanelColor.screen))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PanelColor.edge))
    }

    private var statusText: String {
        switch switcher.status {
        case .connected: return "Connected"
        case .connecting: return "Connecting\u{2026}"
        case .unreachable: return "Not connected"
        }
    }

    private var detail: String {
        if case .unreachable(let reason) = switcher.status { return reason }
        guard let state = switcher.state else { return switcher.config.host }
        if let notice = switcher.notice { return notice }
        if state.isBlack { return "Faded to black. Click FTB to bring the picture back." }
        if let problem = state.recording?.problem, state.recording?.activity != .off { return problem }
        if let problem = state.streaming?.problem { return problem }
        if !state.layers.contains(.background) { return "CUT and AUTO will only change key 1. Click BKGD to switch cameras." }
        return "Live: \(state.name(of: state.program) ?? "--")   Next: \(state.name(of: state.preview) ?? "--")"
    }
}

/// Shows and hides the switcher panel. It isn't there until a switcher is set up, so the
/// controller looks the same as before without one.
struct SwitcherToggle: View {
    @EnvironmentObject private var switcher: SwitcherStore

    var body: some View {
        if switcher.config.isSetUp {
            Button { switcher.setPanel(!switcher.wantsPanel) } label: {
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text("SWITCHER")
                }
            }
            .buttonStyle(KeyStyle(lit: switcher.wantsPanel))
            .help("Show or hide the ATEM switcher's keys")
        }
    }

    private var color: Color {
        switch switcher.status {
        case .connected: return PanelColor.connected
        case .connecting: return .yellow
        case .unreachable: return .red
        }
    }
}

// MARK: Which camera is live

/// Outlines a camera's key or picture in red while it's on air, and in green while it's next.
struct TallyOutline: ViewModifier {
    let camera: Int
    let radius: CGFloat
    @EnvironmentObject private var switcher: SwitcherStore

    func body(content: Content) -> some View {
        let tally = switcher.tally(camera: camera)
        content
            .overlay {
                if let tally = tally {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(tally == .live ? PanelColor.tallyLive : PanelColor.connected, lineWidth: 3)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityValue(tally == .live ? "Live" : tally == .next ? "Next" : "")
    }
}

/// Says so in words when the camera under the joystick is on air.
struct TallyTag: View {
    let camera: Int
    @EnvironmentObject private var switcher: SwitcherStore

    var body: some View {
        if let tally = switcher.tally(camera: camera) {
            Text(tally == .live ? "LIVE" : "NEXT")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(tally == .live ? PanelColor.live : PanelColor.lit))
        }
    }
}
