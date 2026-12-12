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
    private var pending: ChatPaste?

    init(watcher: ClipboardWatcher, pasteboard: NSPasteboard = .general) {
        self.watcher = watcher
        self.pasteboard = pasteboard
    }

    func copyText(_ text: String) throws {
        try write([text as NSString])
    }

    // A clipboard write alone never requests Accessibility or sends a keystroke.
    func copy(_ prepared: CombinedPaste) throws {
        if prepared.images.count == 1, let object = prepared.objects.first as? NSPasteboardItem {
            try writeImage(prepared.images[0], in: object)
        } else {
            try write(prepared.objects)
        }
    }

    private func writeImage(_ data: Data, in existing: NSPasteboardItem? = nil) throws {
        let object = existing ?? NSPasteboardItem()
        let provider = LazyTIFFProvider(pngData: data)
        if existing == nil, !object.setData(data, forType: .png) { throw CombinedPaste.Failure.writeFailed }
        guard object.setDataProvider(provider, forTypes: [.tiff]) else { throw CombinedPaste.Failure.writeFailed }
        try write([object])
        activeTIFFProvider = provider
    }

    /// The desktop app has shipped under both identifiers. Browsers and other
    /// editors use the explicit action, without inspecting pages or document titles.
    static func shouldPasteAsChat(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        return app.bundleIdentifier == "com.openai.chat"
            || (app.bundleIdentifier == "com.openai.codex" && app.bundleURL?.lastPathComponent == "ChatGPT.app")
    }

    func chatDestination(_ app: NSRunningApplication?) -> ChatDestination? {
        guard pasteboard.name == .general, Settings.pasteDirectly, AXIsProcessTrusted(),
              let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return ChatDestination(app)
    }

    func cancelPendingPaste() { pending?.cancel() }

    func copyChatPart(_ item: ClipItem, imageIndex: Int?, from store: HistoryStore) throws {
        guard item.supportsChatPaste else { throw CombinedPaste.Failure.writeFailed }
        let prepared = try CombinedPaste(items: [item], store: store)
        switch try prepared.chatPart(imageIndex: imageIndex) {
        case .text(let text): try copyText(text)
        case .image(let data): try writeImage(data)
        }
    }

    func pasteIntoChat(_ item: ClipItem, from store: HistoryStore, destination: ChatDestination,
                       onFailure: @escaping (Error) -> Void) throws {
        guard item.supportsChatPaste, pasteboard.name == .general, Settings.pasteDirectly,
              AXIsProcessTrusted() else { throw ChatPaste.Failure.unavailable }
        // Validate every attachment before making the first clipboard change.
        let prepared = try CombinedPaste(items: [item], store: store)
        beginChatPaste(prepared, isCurrent: destination.isCurrent,
                       sendPaste: { Self.sendCmdV(to: destination.app.processIdentifier) }, onFailure: onFailure)
    }

    /// The integration tests supply a private board and a single-format receiver.
    func beginChatPaste(_ prepared: CombinedPaste, isCurrent: @escaping () -> Bool,
                        sendPaste: @escaping () -> Bool, onFailure: @escaping (Error) -> Void) {
        cancelPendingPaste()
        let session = ChatPaste(board: pasteboard, watcher: watcher, parts: prepared.chatParts,
                                isCurrent: isCurrent, sendPaste: sendPaste) { [weak self] restore, error in
            guard let self else { return }
            self.pending = nil
            if restore {
                do { try self.copy(prepared) } catch { onFailure(error); return }
            }
            if let error { onFailure(error) }
        }
        pending = session
        session.start()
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
                try writeImage(data)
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
        cancelPendingPaste()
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

    @discardableResult
    private static func sendCmdV(to target: pid_t? = nil) -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        if let target {
            down.postToPid(target)
            up.postToPid(target)
        } else {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        return true
    }
}
