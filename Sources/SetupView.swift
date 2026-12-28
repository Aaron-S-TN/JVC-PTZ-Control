import SwiftUI

/// Where each CAM key gets its camera, and where the switcher is. Nothing changes until Save.
struct SetupView: View {
    @EnvironmentObject private var store: ControllerStore
    @EnvironmentObject private var video: VideoStore
    @EnvironmentObject private var switcherStore: SwitcherStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var channels: [ChannelConfig]
    @State private var saved: [ChannelConfig]
    @State private var ports: [String]
    @State private var tenPresets: Bool
    @State private var firstPreset: Int
    @State private var switcher: SwitcherConfig
    @State private var problem: String?

    init(channels: [ChannelConfig], tenPresets: Bool, firstPreset: Int, switcher: SwitcherConfig) {
        _channels = State(initialValue: channels)
        _saved = State(initialValue: channels)
        _ports = State(initialValue: channels.map { String($0.port) })
        _tenPresets = State(initialValue: tenPresets)
        _firstPreset = State(initialValue: firstPreset)
        _switcher = State(initialValue: switcher)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Camera Setup").font(.title2.bold())
            HStack(alignment: .top, spacing: 20) {
                Text("Enter each camera's IP address. A new KY-PZ200N starts at 192.168.0.10. Find Cameras shows every camera on your network and lets you change its address. The other settings already match JVC's defaults, so change them only if you changed them on the camera.")
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Find Cameras\u{2026}") { openWindow(id: CameraIPView.windowID) }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("")
                    Text("Name (optional)")
                    Text("IP Address")
                    Text("Connection")
                    Text("Port")
                    Text("VISCA Address")
                    Text("NDI Video")
                }
                .font(.caption)
                .foregroundColor(.secondary)
                ForEach(channels.indices, id: \.self) { index in row(index) }
            }
            Text(video.isAvailable
                ? "NDI Video is the picture shown in the advanced view. Automatic uses the video from the camera's IP address."
                : "To see live video in the advanced view, install NDI Tools on this Mac.")
                .font(.caption)
                .foregroundColor(.secondary)

            Divider()
            Picker("Preset keys:", selection: $tenPresets) {
                Text("5").tag(false)
                Text("10").tag(true)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            Picker("Key 1 is camera preset:", selection: $firstPreset) {
                Text("1").tag(1)
                Text("0").tag(0)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            Text("If a preset saved on the RM-LP5G comes up under the wrong key here, switch this to 0.")
                .font(.caption)
                .foregroundColor(.secondary)

            Divider()
            switcherSection

            HStack {
                if let problem = problem { Text(problem).foregroundColor(.red) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 940)
        .onChange(of: store.channels) { followCameraIP($0) }
    }

    /// The camera IP screen can point a key somewhere else while this is open, so that Save doesn't undo it.
    private func followCameraIP(_ new: [ChannelConfig]) {
        for index in new.indices where new[index].host != saved[index].host {
            channels[index].host = new[index].host
            channels[index].videoName = new[index].videoName
        }
        saved = new
    }

    // MARK: The switcher

    private var switcherSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Text("ATEM switcher:")
                TextField("IP address", text: $switcher.host)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                    .accessibilityLabel("ATEM switcher IP address")
            }
            HStack(spacing: 14) {
                Text("Switcher input:").foregroundColor(.secondary)
                ForEach(channels.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        Text("CAM\(index + 1)").font(.callout.bold()).fixedSize()
                        Picker("", selection: $switcher.inputs[index]) {
                            Text("None").tag(0)
                            ForEach(switcherInputs(index), id: \.self) { Text("\($0)").tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 66)
                        .accessibilityLabel("CAM\(index + 1) switcher input")
                    }
                }
            }
            Picker("Switcher keys:", selection: $switcher.showsPreview) {
                Text("Straight to air").tag(false)
                Text("Program and preview").tag(true)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            Text("Leave the address empty if you don't have one. Choose the switcher input each camera is plugged into, and its key here gets a red outline while that camera is live.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The switcher's own inputs once it's connected. An ATEM SDI Pro ISO has 4.
    private func switcherInputs(_ index: Int) -> [Int] {
        let found = switcherStore.state?.sources.filter { $0.kind == .external }.map(\.id) ?? Array(1...4)
        let current = switcher.inputs[index]
        return current == 0 || found.contains(current) ? found : found + [current]
    }

    // MARK: The cameras

    private func row(_ index: Int) -> some View {
        GridRow {
            Text("CAM\(index + 1)").bold()
            TextField("", text: $channels[index].name).frame(width: 130)
                .accessibilityLabel("CAM\(index + 1) name")
            TextField("192.168.0.\(10 + index)", text: $channels[index].host).frame(width: 140)
                .accessibilityLabel("CAM\(index + 1) IP address")
            Picker("", selection: connection(index)) {
                ForEach(Transport.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)
            TextField("", text: $ports[index]).frame(width: 64)
                .accessibilityLabel("CAM\(index + 1) port")
            Picker("", selection: $channels[index].address) {
                ForEach(1...7, id: \.self) { Text("\($0)").tag($0) }
            }
            .labelsHidden()
            .frame(width: 60)
            Picker("", selection: $channels[index].videoName) {
                Text("Automatic").tag("")
                ForEach(videoNames(index), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 210, alignment: .leading)
            .accessibilityLabel("CAM\(index + 1) NDI video")
        }
        .textFieldStyle(.roundedBorder)
    }

    /// Everything on the network now, and the current choice even if it's turned off.
    private func videoNames(_ index: Int) -> [String] {
        let current = channels[index].videoName
        let found = video.sources.map(\.name)
        return current.isEmpty || found.contains(current) ? found : [current] + found
    }

    /// Each kind of connection has its own usual port, so changing one changes the other.
    private func connection(_ index: Int) -> Binding<Transport> {
        Binding(get: { channels[index].transport }, set: { transport in
            channels[index].transport = transport
            ports[index] = String(transport.defaultPort)
        })
    }

    private func save() {
        var result = channels
        for index in result.indices {
            result[index].name = result[index].name.trimmingCharacters(in: .whitespaces)
            result[index].host = result[index].host.trimmingCharacters(in: .whitespaces)
            guard result[index].isSetUp else { continue }
            guard ChannelConfig.isValidHost(result[index].host) else {
                problem = "CAM\(index + 1): enter an IP address like 192.168.0.10."
                return
            }
            guard let port = Int(ports[index].trimmingCharacters(in: .whitespaces)), (1...65535).contains(port) else {
                problem = "CAM\(index + 1): the port must be a number from 1 to 65535."
                return
            }
            result[index].port = port
        }
        var newSwitcher = switcher
        newSwitcher.host = newSwitcher.host.trimmingCharacters(in: .whitespaces)
        guard !newSwitcher.isSetUp || ChannelConfig.isValidHost(newSwitcher.host) else {
            problem = "ATEM switcher: enter an IP address like 192.168.0.240."
            return
        }
        store.apply(channels: result, tenPresets: tenPresets, firstPreset: firstPreset)
        store.switcher.apply(newSwitcher)
        dismiss()
    }
}
