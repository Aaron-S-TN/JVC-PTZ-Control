import Foundation

/// JVC-PTZ-Control, the app that this one grew out of. Both can be installed at the same time, each
/// with its own settings.
enum FirstApp {
    private static let settings = ["channels", "selected", "speed", "tenPresets", "firstPreset", "advancedView", "advancedViewSize"]

    /// Copies its cameras and settings, unless this app already has some of its own. Never changes the first app's.
    static func copySettings(to defaults: UserDefaults = .standard, from id: String = "local.jvc-ptz-control") {
        guard defaults.object(forKey: "channels") == nil, let old = defaults.persistentDomain(forName: id),
              old["channels"] != nil else { return }
        for key in settings {
            if let value = old[key] { defaults.set(value, forKey: key) }
        }
    }
}
