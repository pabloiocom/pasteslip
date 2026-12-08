import Foundation
import ServiceManagement

enum Settings {
    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: [
            "pasteDirectly": true,
            "maxItems": 500,
            "previewImagesOnHover": true,
        ])
    }

    static var pasteDirectly: Bool {
        get { defaults.bool(forKey: "pasteDirectly") }
        set { defaults.set(newValue, forKey: "pasteDirectly") }
    }

    /// Highlighting an image row opens a full preview beside the popup.
    static var previewImagesOnHover: Bool {
        get { defaults.bool(forKey: "previewImagesOnHover") }
        set { defaults.set(newValue, forKey: "previewImagesOnHover") }
    }

    static var maxItems: Int {
        get { defaults.integer(forKey: "maxItems") }
        set { defaults.set(newValue, forKey: "maxItems") }
    }

    /// Launch at login only works when running from a real .app bundle.
    static var launchAtLoginAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            guard launchAtLoginAvailable else { return }
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("PasteSlip: launch-at-login change failed: \(error)")
            }
        }
    }
}
