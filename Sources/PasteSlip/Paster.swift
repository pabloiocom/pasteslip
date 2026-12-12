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

    private let pasteboard: NSPasteboard

    init(watcher: ClipboardWatcher, pasteboard: NSPasteboard = .general) {
        self.watcher = watcher
        self.pasteboard = pasteboard
    }

    func copyText(_ text: String) throws {
        try write([text as NSString])
    }

    // A clipboard write alone never requests Accessibility or sends a keystroke.
    func copy(_ prepared: CombinedPaste) throws {
        try write(prepared.objects)
    }

    func paste(_ items: [ClipItem], from store: HistoryStore, previousApp: NSRunningApplication?) throws {
        if items.count == 1, let item = items.first {
            switch item.kind {
            case .combined:
                try copy(CombinedPaste(items: [item], store: store))
            case .text:
                try copyText(item.text)
            case .file:
                let urls = item.text.split(separator: "\n").map { NSURL(fileURLWithPath: String($0)) }
                try write(urls)
            case .image:
                guard let data = store.imageData(for: item) else { throw CombinedPaste.Failure.missingImage }
                let object = NSPasteboardItem()
                let provider = LazyTIFFProvider(pngData: data)
                object.setData(data, forType: .png)
                object.setDataProvider(provider, forTypes: [.tiff])
                try write([object])
                activeTIFFProvider = provider
            }
        } else {
            try copy(CombinedPaste(items: items, store: store))
        }

        guard pasteboard.name == .general, Settings.pasteDirectly, ensureAccessibility(),
              let previousApp, !previousApp.isTerminated else { return }
        if !previousApp.isActive { previousApp.activate() }
        let revision = pasteboard.changeCount
        // Never send a stale paste to another app if focus or content changes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard previousApp.isActive, self?.pasteboard.changeCount == revision else { return }
            Self.sendCmdV()
        }
    }

    private func write(_ objects: [NSPasteboardWriting]) throws {
        guard !objects.isEmpty else { throw CombinedPaste.Failure.writeFailed }
        pasteboard.clearContents()
        activeTIFFProvider = nil
        defer { watcher.didWrite(pasteboard) }
        guard pasteboard.writeObjects(objects) else { throw CombinedPaste.Failure.writeFailed }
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
