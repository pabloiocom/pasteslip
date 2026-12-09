import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PasteSlipCore

/// Puts an item back on the pasteboard and (optionally) synthesizes ⌘V into
/// the app that was frontmost when the popup opened.
final class Paster {
    /// Supplies uncompressed TIFF lazily only if a receiving app explicitly
    /// asks for `public.tiff`; modern apps read the eager `public.png` payload
    /// immediately with zero decode/re-encode overhead.
    private final class LazyTIFFProvider: NSObject, NSPasteboardItemDataProvider {
        private let pngData: Data

        init(pngData: Data) {
            self.pngData = pngData
        }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            guard type == .tiff,
                  let image = NSImage(data: pngData),
                  let tiff = image.tiffRepresentation
            else { return }
            item.setData(tiff, forType: .tiff)
        }
    }

    private let watcher: ClipboardWatcher
    private var activeTIFFProvider: LazyTIFFProvider?

    init(watcher: ClipboardWatcher) {
        self.watcher = watcher
    }

    func paste(_ item: ClipItem, from store: HistoryStore, previousApp: NSRunningApplication?) {
        let pb = NSPasteboard.general
        watcher.ignoreNextChange = true
        pb.clearContents()
        activeTIFFProvider = nil

        switch item.kind {
        case .text:
            pb.setString(item.text, forType: .string)
        case .file:
            let urls = item.text.split(separator: "\n").map { NSURL(fileURLWithPath: String($0)) }
            pb.writeObjects(urls)
        case .image:
            if let data = store.imageData(for: item) {
                let pbItem = NSPasteboardItem()
                pbItem.setData(data, forType: .png)
                let provider = LazyTIFFProvider(pngData: data)
                activeTIFFProvider = provider
                pbItem.setDataProvider(provider, forTypes: [.tiff])
                pb.writeObjects([pbItem])
            }
        }

        guard Settings.pasteDirectly else { return }
        guard ensureAccessibility() else { return }

        if let previousApp, !previousApp.isActive {
            previousApp.activate()
        }
        // Small delay so the panel is fully dismissed and focus has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            Self.sendCmdV()
        }
    }

    /// Returns true if we may synthesize keystrokes. Prompts the user (once)
    /// via the system Accessibility dialog otherwise.
    @discardableResult
    func ensureAccessibility() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private static func sendCmdV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
