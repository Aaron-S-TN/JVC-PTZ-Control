import SwiftUI

/// A window of its own: every JVC camera on the network, even one on another subnet, and its
/// network settings.
struct CameraIPView: View {
    static let windowID = "cameraIP"
    static let windowTitle = "Camera IP Addresses"

    @EnvironmentObject private var store: CameraIPStore
    @EnvironmentObject private var controller: ControllerStore
    @State private var selection: FoundCamera.ID? = nil

    private var selectedCamera: FoundCamera? {
        guard let id = selection else { return nil }
        return store.cameras.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            cameraTable
            Divider()
            Group {
                if let camera = selectedCamera {
                    SettingsPanel(camera: camera)
                        .id(camera.id)   // fresh form for each camera
                } else {
                    Text(store.cameras.isEmpty ? " " : "Select a camera to see and change its network settings.")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 290)
            if let status = store.status {
                Divider()
                StatusBar(message: status) { store.status = nil }
            }
        }
        .frame(minWidth: 860, minHeight: 600)
        .preferredColorScheme(.dark)
        .onAppear { store.search() }
        .onDisappear { store.close() }
        .onChange(of: store.selectedInterface) { _ in
            // Start the search after the menu has finished updating.
            DispatchQueue.main.async { store.search() }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Text("Search on")
            Picker("Search on", selection: $store.selectedInterface) {
                Text("All networks").tag(CameraIPStore.allInterfaces)
                ForEach(store.interfaces) { iface in
                    Text(verbatim: "\(iface.name) \u{2013} \(iface.ip)").tag(iface.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .help("Which of this Mac's network connections to search on")
            Button {
                store.search()
            } label: {
                Label("Search", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(store.isSearching)
            .help("Search the network for cameras (\u{2318}R)")
            if store.isSearching {
                ProgressView().controlSize(.small)
                Text("Searching\u{2026}").foregroundColor(.secondary)
            }
            Spacer()
            if !store.cameras.isEmpty {
                Text(store.cameras.count == 1 ? "1 camera" : "\(store.cameras.count) cameras")
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var cameraTable: some View {
        Table(store.cameras, selection: $selection) {
            TableColumn("IP Address") { cam in
                HStack(spacing: 4) {
                    Text(cam.ipText).monospacedDigit()
                    if store.blinkingID == cam.deviceID {
                        Image(systemName: "lightbulb.fill").foregroundColor(.yellow).help("Blinking")
                    }
                }
            }
            TableColumn("CAM Key") { cam in Text(controller.keyNames(at: cam.ip)) }
                .width(min: 60, ideal: 70, max: 120)
            TableColumn("Mode") { cam in Text(cam.modeText) }
                .width(min: 50, ideal: 60, max: 80)
            TableColumn("Netmask") { cam in Text(cam.netmaskText).monospacedDigit() }
            TableColumn("Gateway") { cam in Text(cam.gatewayText).monospacedDigit() }
            TableColumn("MAC Address") { cam in Text(cam.macText).font(.system(.body, design: .monospaced)) }
            TableColumn("Model") { cam in Text(cam.modelText) }
            TableColumn("Firmware") { cam in Text(cam.versionText) }
        }
        .overlay {
            if store.cameras.isEmpty {
                VStack(spacing: 8) {
                    if store.isSearching {
                        ProgressView()
                        Text("Searching for cameras\u{2026}").foregroundColor(.secondary)
                    } else {
                        Image(systemName: "video.slash").font(.system(size: 28)).foregroundColor(.secondary)
                        Text("No cameras found").font(.headline)
                        Text("Click Search to look again.").foregroundColor(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Settings for one camera

private struct SettingsPanel: View {
    @EnvironmentObject private var store: CameraIPStore
    @EnvironmentObject private var controller: ControllerStore
    let camera: FoundCamera

    @State private var draft: NetSettings
    @State private var dnsEdited = false
    @State private var confirmingChange = false
    @State private var confirmingRestart = false

    init(camera: FoundCamera) {
        self.camera = camera
        _draft = State(initialValue: camera.currentSettings)
    }

    private var cleaned: NetSettings { draft.trimmed() }
    private var errors: [String] { cleaned.errors() }
    private var warnings: [String] { cleaned.warnings(otherCameras: store.cameras.filter { $0.id != camera.id }) }
    private var changed: Bool { cleaned != camera.currentSettings }
    private var canApply: Bool { changed && errors.isEmpty && camera.mac != nil && !store.isApplying }
    private var isBlinking: Bool { store.blinkingID == camera.deviceID }

    // When DNS simply matches the gateway, keep it matching while the gateway is edited.
    private var gatewayBinding: Binding<String> {
        Binding(get: { draft.gateway }, set: { newValue in
            let follow = !dnsEdited && draft.dns == draft.gateway
            draft.gateway = newValue
            if follow { draft.dns = newValue }
        })
    }

    private var dnsBinding: Binding<String> {
        Binding(get: { draft.dns }, set: { newValue in
            draft.dns = newValue
            dnsEdited = true
        })
    }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            settingsForm.frame(width: 400, alignment: .leading)
            Divider()
            cameraInfo
            Spacer(minLength: 0)
        }
        .padding(16)
        .alert("Change this camera's network settings?", isPresented: $confirmingChange) {
            Button("Change Settings") { store.apply(cleaned, to: camera) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmText)
        }
        .alert("Restart this camera?", isPresented: $confirmingRestart) {
            Button("Restart") { store.reboot(camera) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(liveWarning + "The camera at \(camera.ipText) (MAC \(camera.macText)) will restart. It usually takes a minute or two to come back.")
        }
    }

    private var settingsForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Network Settings").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Mode").gridColumnAlignment(.trailing)
                    Picker("Mode", selection: $draft.dhcp) {
                        Text("Static").tag(false)
                        Text("DHCP").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                }
                GridRow {
                    Text("IP Address")
                    addressField("192.168.1.50", text: $draft.ip)
                }
                GridRow {
                    Text("Netmask")
                    addressField("255.255.255.0", text: $draft.netmask)
                }
                GridRow {
                    Text("Gateway")
                    addressField("192.168.1.1", text: gatewayBinding)
                }
                GridRow {
                    Text("DNS")
                    addressField("192.168.1.1", text: dnsBinding)
                }
            }
            if draft.dhcp {
                Text("The camera will get its address from your router. The values above are sent along as they are.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            problems
            Spacer(minLength: 0)
            HStack {
                Button("Revert") {
                    draft = camera.currentSettings
                    dnsEdited = false
                }
                .disabled(!changed || store.isApplying)
                Spacer()
                if store.isApplying {
                    ProgressView().controlSize(.small)
                }
                Button("Apply\u{2026}") { confirmingChange = true }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canApply)
            }
        }
    }

    private func addressField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.roundedBorder)
            .font(.body.monospacedDigit())
            .autocorrectionDisabled()
            .frame(width: 170)
    }

    @ViewBuilder private var problems: some View {
        if camera.mac == nil {
            Label("This camera didn't report its MAC address, so changes can't be sent to it.", systemImage: "exclamationmark.octagon")
                .foregroundColor(.red).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        if changed {
            ForEach(errors, id: \.self) { text in
                Label(text, systemImage: "xmark.circle")
                    .foregroundColor(.red).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(warnings, id: \.self) { text in
                Label(text, systemImage: "exclamationmark.triangle")
                    .foregroundColor(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var cameraInfo: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Camera").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("CAM Key").foregroundColor(.secondary).gridColumnAlignment(.trailing)
                    HStack(spacing: 10) {
                        let names = controller.keyNames(at: camera.ip)
                        Text(names.isEmpty ? "None" : names)
                        if let ip = camera.ip { useMenu(ip) }
                    }
                }
                GridRow {
                    Text("Model").foregroundColor(.secondary)
                    Text(camera.modelText)
                }
                GridRow {
                    Text("Firmware").foregroundColor(.secondary)
                    Text(camera.versionText)
                }
                GridRow {
                    Text("MAC Address").foregroundColor(.secondary)
                    Text(camera.macText).font(.system(.body, design: .monospaced))
                }
                GridRow {
                    Text("Device ID").foregroundColor(.secondary)
                    Text(camera.deviceID).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                }
                GridRow {
                    Text("Uptime").foregroundColor(.secondary)
                    Text(camera.uptime.isEmpty ? "?" : camera.uptime)
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 0)
            HStack {
                Button(isBlinking ? "Stop Blinking" : "Blink") { store.toggleBlink(camera) }
                    .help("Flash the camera's light so you can tell which one it is")
                Button("Restart\u{2026}") { confirmingRestart = true }
                if let ip = camera.ip, let url = URL(string: "http://\(ip)/") {
                    Link("Open Web Page", destination: url)
                        .help("Open the camera's own settings page in your browser. This only works if this Mac is on the camera's subnet.")
                }
            }
        }
    }

    private func useMenu(_ ip: String) -> some View {
        Menu("Use as") {
            ForEach(controller.channels.indices, id: \.self) { index in
                let host = controller.channels[index].host
                Button("CAM\(index + 1)" + (host.isEmpty ? "" : " (now \(host))")) { controller.use(ip, for: index) }
                    .disabled(host == ip)
            }
        }
        .fixedSize()
        .help("Control this camera with one of the CAM keys")
    }

    /// This window may be open during an event, so say so before touching the camera that's on air.
    private var liveWarning: String {
        controller.isLive(at: camera.ip) ? "This camera is live right now.\n\n" : ""
    }

    private var confirmText: String {
        var lines: [String] = [liveWarning + "Camera MAC \(camera.macText), now at \(camera.ipText).", ""]
        if cleaned.dhcp {
            lines.append("New mode: DHCP (your router assigns the address)")
        } else {
            lines.append("New IP address: \(cleaned.ip)")
            lines.append("Netmask: \(cleaned.netmask)")
            lines.append("Gateway: \(cleaned.gateway)")
            lines.append("DNS: \(cleaned.dns)")
        }
        if !warnings.isEmpty {
            lines.append("")
            lines.append(contentsOf: warnings)
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Status bar

private struct StatusBar: View {
    let message: StatusMessage
    let dismiss: () -> Void

    private var icon: String {
        switch message.kind {
        case .info: return "info.circle"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch message.kind {
        case .info: return .accentColor
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundColor(color)
            Text(message.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer()
            Button(action: dismiss) {
                Image(systemName: "xmark").foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(color.opacity(0.08))
    }
}
