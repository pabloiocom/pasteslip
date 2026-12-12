import AppKit
import ApplicationServices
import PasteSlipCore

extension ClipItem {
    /// A chat accepts an editable message and a list of attachments, not inline images.
    var supportsChatPaste: Bool {
        guard let parts, parts.count > 1 else { return false }
        return parts.contains { $0.kind == .image }
    }
}

extension CombinedPaste {
    enum ChatPart: Equatable {
        case text(String)
        case image(Data)
    }

    var chatParts: [ChatPart] {
        let message: [ChatPart] = plainText.isEmpty ? [] : [.text(plainText)]
        return message + images.map(ChatPart.image)
    }

    func chatPart(imageIndex: Int?) throws -> ChatPart {
        if let index = imageIndex, images.indices.contains(index) { return .image(images[index]) }
        if imageIndex == nil, !plainText.isEmpty { return .text(plainText) }
        throw Failure.writeFailed
    }
}

/// Compare object identities only. Never read a window title, URL, selection or draft.
struct ChatDestination {
    let app: NSRunningApplication
    private let window: AXUIElement?
    private let field: AXUIElement

    init?(_ app: NSRunningApplication) {
        guard app.isActive, !app.isTerminated else { return nil }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.1)
        guard let focused = Self.element(target, kAXFocusedUIElementAttribute) else { return nil }
        self.app = app
        window = Self.element(target, kAXFocusedWindowAttribute)
        field = focused
    }

    func isCurrent() -> Bool {
        guard Settings.pasteDirectly, AXIsProcessTrusted(), let now = ChatDestination(app) else { return false }
        return field == now.field && window == now.window && app.isActive && !app.isTerminated
    }

    private static func element(_ app: AXUIElement, _ name: String) -> AXUIElement? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, name as CFString, &result) == .success,
              let value = result, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}

/// Each paste advertises only one kind of content. Wait for a pasteboard read
/// before advancing, since an image can take longer to import than a message.
/// A read is not proof of upload and can also come from a clipboard manager.
final class ChatPaste {
    enum Failure: LocalizedError {
        case unavailable, interrupted
        var errorDescription: String? {
            switch self {
            case .unavailable: return "Choose a chat input first, or right-click the clip to copy its parts."
            case .interrupted: return "Paste stopped. Check the draft before copying any missing parts."
            }
        }
    }

    private let board: NSPasteboard
    private let watcher: ClipboardWatcher
    private let parts: [CombinedPaste.ChatPart]
    private let isCurrent: () -> Bool
    private let sendPaste: () -> Bool
    private let finish: (Bool, Error?) -> Void
    private var revision: Int
    private var index = 0
    private var provider: PartProvider?
    private var finished = false
    private var read = false

    init(board: NSPasteboard, watcher: ClipboardWatcher, parts: [CombinedPaste.ChatPart],
         isCurrent: @escaping () -> Bool, sendPaste: @escaping () -> Bool,
         finish: @escaping (Bool, Error?) -> Void) {
        self.board = board
        self.watcher = watcher
        self.parts = parts
        self.isCurrent = isCurrent
        self.sendPaste = sendPaste
        self.finish = finish
        revision = board.changeCount
    }

    func start() {
        // Allow the non-activating panel to close before sending the first ⌘V.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.advance() }
    }

    func cancel() { end() }

    private func advance() {
        guard !finished else { return }
        guard index < parts.count, board.changeCount == revision else { end(); return }
        guard isCurrent() else { end(Failure.interrupted); return }
        let item = NSPasteboardItem()
        let types: [NSPasteboard.PasteboardType]
        switch parts[index] {
        case .text: types = [.string]
        case .image: types = [.png, .tiff]
        }
        let step = index
        let source = PartProvider(part: parts[step]) { [weak self] in
            DispatchQueue.main.async { self?.didRead(step) }
        }
        guard item.setDataProvider(source, forTypes: types),
              item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        else { end(Failure.interrupted); return }
        guard board.changeCount == revision else { end(); return }
        read = false
        provider = source
        board.clearContents()
        let wrote = board.writeObjects([item])
        revision = board.changeCount
        watcher.didWrite(board)
        guard wrote else { end(Failure.interrupted); return }
        guard isCurrent(), board.changeCount == revision else { end(); return }
        guard sendPaste() else { end(Failure.interrupted); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.finished, self.index == step, !self.read else { return }
            self.end(Failure.interrupted)
        }
    }

    // NSPasteboard can call its data provider off the main thread. Each
    // provider owns one immutable part and never accesses the live queue.
    private final class PartProvider: NSObject, NSPasteboardItemDataProvider {
        let part: CombinedPaste.ChatPart
        let delivered: () -> Void

        init(part: CombinedPaste.ChatPart, delivered: @escaping () -> Void) {
            self.part = part
            self.delivered = delivered
        }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                        provideDataForType type: NSPasteboard.PasteboardType) {
            let provided: Bool
            switch (part, type) {
            case (.text(let text), .string): provided = item.setString(text, forType: type)
            case (.image(let png), .png): provided = item.setData(png, forType: type)
            case (.image(let png), .tiff):
                guard let tiff = NSImage(data: png)?.tiffRepresentation else { return }
                provided = item.setData(tiff, forType: type)
            default: return
            }
            if provided { delivered() }
        }
    }

    private func didRead(_ step: Int) {
        guard !finished, step == index, !read else { return }
        read = true
        // Let the client finish requesting additional formats for this item.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.finished else { return }
            self.index += 1
            if self.index == self.parts.count { self.end() } else { self.advance() }
        }
    }

    private func end(_ error: Error? = nil) {
        guard !finished else { return }
        finished = true
        let restore = provider != nil && board.changeCount == revision
        provider = nil
        finish(restore, error)
    }
}
