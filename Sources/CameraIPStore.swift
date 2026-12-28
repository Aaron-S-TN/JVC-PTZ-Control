import Foundation

struct StatusMessage: Equatable {
    enum Kind { case info, success, warning, error }
    var kind: Kind
    var text: String
}

/// Finds the cameras on the network and changes their addresses. Everything here runs on the main
/// thread; replies from the network are moved to the main thread before they touch any state.
final class CameraIPStore: ObservableObject {
    static let allInterfaces = "all"
    static let searchSeconds: Double = 3

    @Published var interfaces: [NetInterface] = []
    @Published var selectedInterface: String = CameraIPStore.allInterfaces
    @Published private(set) var cameras: [FoundCamera] = []
    @Published private(set) var isSearching = false
    @Published private(set) var isApplying = false
    @Published private(set) var blinkingID: String? = nil
    @Published var status: StatusMessage? = nil

    /// Called when cameras answer at a new address after a change made here, with the new address for
    /// each old one. Moves the CAM keys that used the old ones, and returns what to say about it.
    var onMove: ((_ moves: [String: String]) -> [String])?

    private var link: CameraIPLink?
    private var searchToken = 0
    private var seenThisSearch = Set<String>()
    private var pendingChange: PendingChange?
    private var blinkToken = 0

    private struct PendingChange {
        let deviceID: String
        let settings: NetSettings
        let token: Int
    }
    private var changeToken = 0
    /// Where cameras were before a change, by Device ID, until they answer somewhere else. That can
    /// take until the camera has been restarted.
    private var oldAddresses: [String: String] = [:]

    init() {
        interfaces = listInterfaces()
    }

    // MARK: Network link

    private func chosenInterfaces() -> [NetInterface] {
        if selectedInterface == CameraIPStore.allInterfaces { return interfaces }
        return interfaces.filter { $0.id == selectedInterface }
    }

    private func ensureLink() throws -> CameraIPLink {
        let chosen = chosenInterfaces()
        if chosen.isEmpty {
            throw LinkError(message: "This Mac isn't connected to a network. Connect Ethernet or Wi-Fi on the same network as the cameras, then search again.")
        }
        if let existing = link, existing.interfaces == chosen { return existing }
        link?.stop()
        link = nil
        let newLink = try CameraIPLink(interfaces: chosen)
        newLink.onDatagram = { [weak self] text, from in
            DispatchQueue.main.async { self?.handle(text: text, from: from) }
        }
        newLink.start()
        link = newLink
        return newLink
    }

    // MARK: Search

    /// Re-read this Mac's network connections. The list is only replaced when it actually
    /// changed, so the menu that shows it isn't rebuilt while someone is using it.
    func refreshInterfaces() {
        let fresh = listInterfaces()
        if fresh != interfaces { interfaces = fresh }
        if selectedInterface != CameraIPStore.allInterfaces && !interfaces.contains(where: { $0.id == selectedInterface }) {
            selectedInterface = CameraIPStore.allInterfaces
        }
    }

    /// Work waiting for a search to finish, such as checking a camera after a change.
    /// A newer search takes these over, so a search started from the menu or the Search
    /// button can't leave a change unfinished.
    private var afterSearch: [() -> Void] = []

    private func runAfterSearch() {
        let work = afterSearch
        afterSearch = []
        work.forEach { $0() }
    }

    func search(completion: (() -> Void)? = nil) {
        if let completion = completion { afterSearch.append(completion) }
        refreshInterfaces()
        do {
            let l = try ensureLink()
            searchToken += 1
            let token = searchToken
            seenThisSearch = []
            isSearching = true
            if pendingChange == nil && !isApplying { status = nil }
            let message = CameraIP.searchMessage(clientID: l.clientID)
            try l.send(message)
            // Ask twice in case the first packet is lost.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { try? l.send(message) }
            DispatchQueue.main.asyncAfter(deadline: .now() + CameraIPStore.searchSeconds) { [weak self] in
                guard let self = self, self.searchToken == token else { return }
                self.isSearching = false
                // Drop cameras that didn't answer this time.
                self.cameras.removeAll { !self.seenThisSearch.contains($0.deviceID) }
                if self.cameras.isEmpty && self.afterSearch.isEmpty {
                    self.status = StatusMessage(kind: .warning, text: CameraIPStore.noCamerasText)
                }
                let moved = self.moveKeys()
                self.runAfterSearch()
                guard !moved.isEmpty else { return }
                let done = self.status.map { $0.text + " " } ?? ""
                self.status = StatusMessage(kind: self.status?.kind ?? .success, text: done + moved)
            }
        } catch {
            isSearching = false
            status = StatusMessage(kind: .error, text: error.localizedDescription)
            runAfterSearch()
        }
    }

    /// Keeps the CAM keys on their cameras after an address change. Says which ones it moved.
    private func moveKeys() -> String {
        var moves: [String: String] = [:]
        for camera in cameras {
            guard let old = oldAddresses[camera.deviceID], let new = camera.ip, new != old else { continue }
            oldAddresses[camera.deviceID] = nil
            moves[old] = new
        }
        return moves.isEmpty ? "" : (onMove?(moves) ?? []).joined(separator: " ")
    }

    static let noCamerasText =
        "No cameras answered. Check that they're powered on and on the same network switch as this Mac. "
        + "On macOS 15 or later, also check System Settings > Privacy & Security > Local Network."

    private func handle(text: String, from: String) {
        if let cam = CameraIP.camera(fromReply: text, from: from) {
            if let index = cameras.firstIndex(where: { $0.deviceID == cam.deviceID }) {
                if seenThisSearch.contains(cam.deviceID) {
                    cameras[index].merge(cam)     // another message about the same camera
                } else {
                    cameras[index] = cam          // fresh answer replaces last search's details
                }
            } else {
                cameras.append(cam)
            }
            seenThisSearch.insert(cam.deviceID)
            cameras.sort { IPv4.sortKey($0.ip) < IPv4.sortKey($1.ip) }
            return
        }
        if let result = CameraIP.changeResult(text), let pending = pendingChange, let l = link {
            if let dev = result.deviceID, dev != pending.deviceID { return }
            if let cid = result.clientID, cid != l.clientID { return }
            finishChange(token: pending.token, succeeded: result.succeeded)
        }
    }

    // MARK: Change settings

    func apply(_ settings: NetSettings, to camera: FoundCamera) {
        guard let mac = camera.mac else {
            status = StatusMessage(kind: .error, text: "This camera didn't report its MAC address, so the change wasn't sent. The camera expects its own MAC address back with the new settings.")
            return
        }
        do {
            let l = try ensureLink()
            changeToken += 1
            let token = changeToken
            pendingChange = PendingChange(deviceID: camera.deviceID, settings: settings, token: token)
            isApplying = true
            // Two new cameras can share the factory address. A CAM key that uses it may be for the other one.
            let isShared = cameras.contains { $0.ip == camera.ip && $0.deviceID != camera.deviceID }
            let staysPut = !settings.dhcp && settings.ip == camera.ip
            oldAddresses[camera.deviceID] = isShared || staysPut ? nil : camera.ip
            status = StatusMessage(kind: .info, text: "Sending the new settings to the camera\u{2026}")
            try l.send(CameraIP.configNetMessage(deviceID: camera.deviceID, clientID: l.clientID, settings: settings, mac: mac))
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                self?.finishChange(token: token, succeeded: nil)
            }
        } catch {
            pendingChange = nil
            isApplying = false
            status = StatusMessage(kind: .error, text: error.localizedDescription)
        }
    }

    /// succeeded: true = SUCCEED, false = FAILED, nil = no answer in time.
    private func finishChange(token: Int, succeeded: Bool?) {
        guard let pending = pendingChange, pending.token == token else { return }
        pendingChange = nil
        if succeeded == false {
            isApplying = false
            oldAddresses[pending.deviceID] = nil
            status = StatusMessage(kind: .error, text: "The camera answered FAILED and kept its old settings.")
            return
        }
        status = StatusMessage(kind: .info, text: succeeded == true
            ? "The camera accepted the change. Checking that it took\u{2026}"
            : "The camera didn't confirm the change. Checking whether it took\u{2026}")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.search { [weak self] in self?.verify(pending) }
        }
    }

    private func verify(_ pending: PendingChange) {
        isApplying = false
        guard let cam = cameras.first(where: { $0.deviceID == pending.deviceID }) else {
            status = StatusMessage(kind: .warning, text: "The camera didn't answer the follow-up search. It may still be restarting its network. Search again in a minute.")
            return
        }
        if pending.settings.dhcp {
            if cam.dhcp == true {
                status = StatusMessage(kind: .success, text: "Done. The camera is now using DHCP and reports \(cam.ipText).")
            } else {
                status = StatusMessage(kind: .warning, text: "The camera still reports a static address (\(cam.ipText)). Some cameras only apply changes after a restart.")
            }
        } else if cam.ip == pending.settings.ip {
            status = StatusMessage(kind: .success, text: "Done. The camera now reports \(cam.ipText), netmask \(cam.netmaskText), gateway \(cam.gatewayText).")
        } else {
            status = StatusMessage(kind: .warning, text: "The camera still reports \(cam.ipText). Some cameras only apply a new address after a restart. Use Restart to restart it.")
        }
    }

    // MARK: Blink and restart

    func toggleBlink(_ camera: FoundCamera) {
        do {
            let l = try ensureLink()
            if blinkingID == camera.deviceID {
                try l.send(CameraIP.blinkMessage(deviceID: camera.deviceID, clientID: l.clientID, on: false))
                blinkingID = nil
                return
            }
            if let previous = blinkingID {
                try? l.send(CameraIP.blinkMessage(deviceID: previous, clientID: l.clientID, on: false))
            }
            try l.send(CameraIP.blinkMessage(deviceID: camera.deviceID, clientID: l.clientID, on: true))
            blinkingID = camera.deviceID
            blinkToken += 1
            let token = blinkToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard let self = self, self.blinkToken == token, self.blinkingID == camera.deviceID else { return }
                try? self.link?.send(CameraIP.blinkMessage(deviceID: camera.deviceID, clientID: l.clientID, on: false))
                self.blinkingID = nil
            }
        } catch {
            status = StatusMessage(kind: .error, text: error.localizedDescription)
        }
    }

    func reboot(_ camera: FoundCamera) {
        do {
            let l = try ensureLink()
            try l.send(CameraIP.rebootMessage(deviceID: camera.deviceID, clientID: l.clientID))
            status = StatusMessage(kind: .info, text: "Restart sent to \(camera.ipText). Cameras usually take a minute or two to come back. Search again after that.")
        } catch {
            status = StatusMessage(kind: .error, text: error.localizedDescription)
        }
    }

    /// Stops any blinking and frees the network port, when the window closes or the app quits.
    /// The next search opens it again.
    func close() {
        if let id = blinkingID, let l = link {
            try? l.send(CameraIP.blinkMessage(deviceID: id, clientID: l.clientID, on: false))
        }
        blinkingID = nil
        link?.stop()
        link = nil
    }
}
