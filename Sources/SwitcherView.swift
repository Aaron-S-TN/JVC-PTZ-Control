import SwiftUI

private let smallKey: CGFloat = 34

/// The ATEM switcher's keys, to the right of the camera controls.
struct SwitcherPanel: View {
    @EnvironmentObject private var switcher: SwitcherStore

    var body: some View {
        if switcher.showsPanel {
            VStack(spacing: 8) {
                SwitcherScreen()
                Group {
                    if switcher.config.showsPreview { PreviewKeys() } else { DirectKeys() }
                }
                .disabled(!switcher.isConnected)
            }
            .frame(width: 320, height: 470, alignment: .top)
        }
    }
}

/// Keys that go straight to air, like the ones on the switcher itself in Cut Bus mode.
private struct DirectKeys: View {
    @EnvironmentObject private var switcher: SwitcherStore

    private var state: SwitcherState { switcher.state ?? SwitcherState() }

    private var cameras: [SwitcherSource] {
        guard switcher.isConnected else {
            // Keep the panel's shape while there's no switcher to ask.
            return (1...4).map { SwitcherSource(id: $0, name: "Camera \($0)", shortName: "", kind: .external) }
        }
        return state.sources.filter { $0.kind == .external }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                KeyCaption("ON AIR")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(cameras) { camera in
                        key(camera, height: cameras.count > 4 ? 42 : 78) {
                            VStack(spacing: 2) {
                                Text("\(camera.id)").font(.system(size: cameras.count > 4 ? 15 : 26, weight: .bold))
                                Text(camera.name).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4)
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    source(.mediaPlayer, "STILL")
                    source(.black, "BLACK")
                    Button("FTB") { switcher.fadeToBlack() }
                        .buttonStyle(KeyStyle(live: state.isBlack || state.isFadingToBlack, height: 46))
                        .help("Fade everything to black, or back")
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                KeyCaption("SWITCH WITH")
                HStack(spacing: 8) {
                    way("CUT", usesAuto: false, "The keys above switch at once")
                    way("AUTO", usesAuto: true, "The keys above use the transition below")
                }
                TransitionKeys().padding(.top, 4)
            }
            Spacer(minLength: 0)
            OutputKeys()
        }
    }

    @ViewBuilder private func source(_ kind: SwitcherSource.Kind, _ title: String) -> some View {
        if let source = state.sources.first(where: { $0.kind == kind }) {
            key(source, height: 46) { Text(title) }
        } else {
            Button(title) {}.buttonStyle(KeyStyle(height: 46)).disabled(true)
        }
    }

    /// Red while it's on air, and orange while the picture is on its way there.
    private func key<Label: View>(_ source: SwitcherSource, height: CGFloat, @ViewBuilder label: () -> Label) -> some View {
        let isLive = switcher.isConnected && source.id == state.program
        let isComing = !isLive && (switcher.waiting == source.id || (state.inTransition && source.id == state.preview))
        return Button(action: { switcher.take(source.id) }, label: label)
            .buttonStyle(KeyStyle(armed: isComing, live: isLive, height: height))
            .help("Go straight to \(source.name)")
            .accessibilityLabel(source.name)
            .accessibilityAddTraits(isLive ? .isSelected : [])
    }

    private func way(_ title: String, usesAuto: Bool, _ help: String) -> some View {
        Button(title) { switcher.setUsesAuto(usesAuto) }
            .buttonStyle(KeyStyle(lit: switcher.usesAuto == usesAuto))
            .help(help)
    }
}

/// What's on air (program), what's next (preview), how to get from one to the other, and the rest.
private struct PreviewKeys: View {
    @EnvironmentObject private var switcher: SwitcherStore

    private var state: SwitcherState { switcher.state ?? SwitcherState() }

    var body: some View {
        VStack(spacing: 8) {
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
            TransitionKeys()
            layers
            OutputKeys()
        }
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
            KeyCaption(title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                ForEach(sources) { source in
                    let isOn = source.id == current
                    Button { action(source.id) } label: {
                        Text(source.shortName.isEmpty ? "\(source.id)" : source.shortName).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .buttonStyle(KeyStyle(lit: isOn && !isLive, live: isOn && isLive, height: smallKey))
                    .help(isLive ? "Put \(source.name) on air now" : "Make \(source.name) next")
                    .accessibilityLabel("\(title.capitalized) \(source.name)")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .frame(height: smallKey * 2 + 6, alignment: .top)
        }
    }

    // MARK: Keys and black

    private var layers: some View {
        HStack(alignment: .top, spacing: 12) {
            group("NEXT TRANSITION") {
                layer("BKGD", .background, "CUT and AUTO change the picture")
                layer("KEY 1", .key1, "CUT and AUTO turn key 1 on or off")
                    .disabled(state.key == nil)
            }
            group("ON AIR") {
                Button("KEY 1") { switcher.toggleKey() }
                    .buttonStyle(KeyStyle(live: state.key?.isOnAir == true, height: smallKey))
                    .disabled(state.key == nil)
                    .help("Turn key 1 on or off")
                Button("DSK 1") { switcher.toggleDownstreamKey() }
                    .buttonStyle(KeyStyle(live: state.downstreamKey?.isOnAir == true, height: smallKey))
                    .disabled(state.downstreamKey == nil)
                    .help("Fade the downstream key in or out")
            }
            group("BLACK") {
                Button("FTB") { switcher.fadeToBlack() }
                    .buttonStyle(KeyStyle(live: state.isBlack || state.isFadingToBlack, height: smallKey))
                    .help("Fade everything to black, or back")
            }
            .frame(width: 54)
        }
    }

    private func group<Keys: View>(_ title: String, @ViewBuilder keys: () -> Keys) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            KeyCaption(title)
            HStack(spacing: 6, content: keys)
        }
    }

    private func layer(_ title: String, _ layer: TransitionLayers, _ help: String) -> some View {
        Button(title) { switcher.toggleLayer(layer) }
            .buttonStyle(KeyStyle(lit: switcher.isConnected && state.layers.contains(layer), height: smallKey))
            .help(help)
    }
}

/// The transition that AUTO uses, and how long it takes.
private struct TransitionKeys: View {
    @EnvironmentObject private var switcher: SwitcherStore

    private static let rateChoices = [8, 12, 15, 20, 25, 30, 45, 60, 90, 120]

    private var state: SwitcherState { switcher.state ?? SwitcherState() }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(switcher.isConnected ? state.styles : TransitionStyle.allCases) { style in
                Button(style.title) { switcher.setStyle(style) }
                    .buttonStyle(KeyStyle(lit: state.style == style, height: smallKey))
                    .help("Use this transition for AUTO")
            }
            let rate = state.style.flatMap { state.rates[$0] }
            Menu {
                ForEach(TransitionKeys.rateChoices, id: \.self) { frames in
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
            .buttonStyle(KeyStyle(height: smallKey))
            .disabled(rate == nil)
            .help("How long AUTO takes, in video frames")
        }
    }
}

/// Recording and streaming. These need a hold, so that a stray click can't end either one.
private struct OutputKeys: View {
    @EnvironmentObject private var switcher: SwitcherStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            KeyCaption("HOLD 1 SECOND TO START OR STOP")
            HStack(spacing: 8) {
                output("REC", switcher.state?.recording, "recording", switcher.toggleRecording)
                output("STREAM", switcher.state?.streaming, "streaming", switcher.toggleStreaming)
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
}

private struct KeyCaption: View {
    private let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundColor(PanelColor.label).lineLimit(1)
    }
}

/// The small screen at the top of the switcher panel.
private struct SwitcherScreen: View {
    @EnvironmentObject private var switcher: SwitcherStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(switcher.state?.product ?? "Switcher").font(.system(size: 12, weight: .bold))
                Spacer()
                Text(statusText).font(.system(size: 11, weight: .medium))
            }
            .lineLimit(1)
            Spacer(minLength: 2)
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
        let live = "Live: \(state.name(of: state.program) ?? "--")"
        guard switcher.config.showsPreview else {
            guard let next = switcher.waiting ?? (state.inTransition ? state.preview : nil) else { return live }
            return "\(live)   Going to: \(state.name(of: next) ?? "--")"
        }
        if !state.layers.contains(.background) { return "CUT and AUTO will only change key 1. Click BKGD to switch cameras." }
        return "\(live)   Next: \(state.name(of: state.preview) ?? "--")"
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
