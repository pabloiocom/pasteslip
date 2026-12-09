import AppKit
import CoreGraphics

/// Captures whichever display the mouse cursor is currently on (falling back
/// to the key-window display) directly to the clipboard via macOS's built-in
/// `screencapture -c -D <index>`.
///
/// Works around macOS `⌘⇧3` with "Save to Clipboard" always capturing only the
/// primary display on multi-monitor setups.
enum ScreenCapturer {
    private static let queue = DispatchQueue(label: "com.pabloio.pasteslip.screencapture", qos: .userInitiated)

    /// Resolves the 1-based display index expected by `screencapture -D` for
    /// the screen currently under the mouse cursor.
    static func activeDisplayIndex() -> Int {
        let mouse = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let targetScreen,
              let displayID = targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return 1 }

        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return (NSScreen.screens.firstIndex(of: targetScreen) ?? 0) + 1
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else {
            return (NSScreen.screens.firstIndex(of: targetScreen) ?? 0) + 1
        }
        if let idx = displays.prefix(Int(count)).firstIndex(of: displayID) {
            return idx + 1
        }
        return (NSScreen.screens.firstIndex(of: targetScreen) ?? 0) + 1
    }

    static func captureActiveDisplay(completion: (() -> Void)? = nil) {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            return
        }

        let displayIndex = activeDisplayIndex()
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-c", "-D", "\(displayIndex)"]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    DispatchQueue.main.async { completion?() }
                } else {
                    NSLog("PasteSlip: screencapture exited with status \(process.terminationStatus)")
                }
            } catch {
                NSLog("PasteSlip: failed to run screencapture: \(error)")
            }
        }
    }
}
