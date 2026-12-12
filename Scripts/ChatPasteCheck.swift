import AppKit
import PasteSlipCore

/// Models a composer that consumes either text or one image per paste event.
/// Uses the real AppKit pasteboard, data provider and queue. No live keystrokes.
@MainActor
enum ChatPasteCheck {
    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    static func run(store: HistoryStore, saved: ClipItem, otherImage: ClipItem) throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: board)
        let paster = Paster(watcher: watcher, pasteboard: board)
        var captures = 0
        watcher.onCapture = { _, _ in captures += 1 }
        let group = try store.clipTogether([saved, otherImage])
        func prepare() throws -> CombinedPaste { try CombinedPaste(items: [group], store: store) }
        let expected = try prepare()
        guard group.supportsChatPaste, !otherImage.supportsChatPaste,
              expected.images.count == 2, expected.images[0] != expected.images[1],
              expected.chatParts == [.text(saved.text), .image(expected.images[0]), .image(expected.images[1])]
        else { throw Failure(message: "Wrong chat parts or order") }

        // An ordinary cell must lose every chat action when AppKit reuses it.
        let cell = MenuRowCell(frame: NSRect(x: 0, y: 0, width: 420, height: 56))
        let title = "Paste into chat"
        cell.configure(item: group, title: group.preview, chatTitle: title)
        let buttons = cell.subviews.compactMap { $0 as? NSStackView }
            .flatMap { $0.arrangedSubviews }.compactMap { $0 as? NSButton }
        guard let action = buttons.first(where: { $0.accessibilityLabel() == title }),
              !action.isHidden, action.toolTip?.contains(ShortcutSettings.shared.display(for: .pasteIntoChat)) == true
        else { throw Failure(message: "Missing accessible chat action or keyboard hint") }
        var clicks = 0
        cell.chatAction = { clicks += 1 }
        action.performClick(nil)
        cell.configure(item: otherImage, title: otherImage.preview)
        guard clicks == 1, action.isHidden, cell.chatAction == nil else {
            throw Failure(message: "Chat action leaked to another row")
        }

        func wait(_ seconds: TimeInterval) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        var events: [CombinedPaste.ChatPart] = []
        var failures: [Error] = []
        var requests = 0
        func receive() {
            if let text = board.string(forType: .string) {
                events.append(.text(text))
            } else if let png = board.data(forType: .png) {
                events.append(.image(png))
                // Asking for a fallback on the same paste must not advance twice.
                _ = board.data(forType: .tiff)
            }
            watcher.checkNow()
        }
        func failed(_ error: Error) { failures.append(error) }
        paster.beginChatPaste(expected, isCurrent: { true }, sendPaste: {
            requests += 1
            if requests == 1 {
                // A fixed delay between writes would skip this slow reader.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { receive() }
            } else {
                receive()
            }
            return true
        }, onFailure: failed)
        wait(0.55)
        guard requests == 1, events.isEmpty else { throw Failure(message: "Advanced before data was requested") }
        wait(1.75)
        guard events == expected.chatParts, requests == 3, failures.isEmpty, captures == 0,
              board.string(forType: .string) == saved.text, board.data(forType: .rtfd) != nil,
              board.string(forType: .html)?.contains(expected.images[1].base64EncodedString()) == true
        else { throw Failure(message: "Chat receiver got \(events.count) parts from \(requests) events, \(failures.count) errors, \(captures) recaptures") }

        // Focus changes cancel every unsent part, even in the middle of a group.
        var focused = true
        requests = 0
        paster.beginChatPaste(try prepare(), isCurrent: { focused }, sendPaste: {
            requests += 1
            receive()
            focused = false
            return true
        }, onFailure: failed)
        wait(0.85)
        guard requests == 1, board.data(forType: .rtfd) != nil, failures.count == 1 else {
            throw Failure(message: "Failed to stop on focus loss and restore the group")
        }

        requests = 0
        failures.removeAll()
        paster.beginChatPaste(try prepare(), isCurrent: { true }, sendPaste: {
            requests += 1
            receive()
            board.clearContents()
            board.setString("New user copy", forType: .string)
            return true
        }, onFailure: failed)
        wait(0.85)
        watcher.checkNow()
        guard requests == 1, board.string(forType: .string) == "New user copy", captures == 1 else {
            throw Failure(message: "A new clipboard revision was lost")
        }

        let revision = board.changeCount
        paster.beginChatPaste(try prepare(), isCurrent: { true }, sendPaste: {
            requests += 1
            return true
        }, onFailure: failed)
        paster.cancelPendingPaste()
        wait(0.25)
        guard requests == 1, board.changeCount == revision else { throw Failure(message: "Cancelled paste ran") }

        // No consumer means no second event and no retry.
        requests = 0
        paster.beginChatPaste(try prepare(), isCurrent: { true }, sendPaste: {
            requests += 1
            return true
        }, onFailure: failed)
        wait(3.55)
        guard requests == 1, failures.count == 1, board.data(forType: .rtfd) != nil else {
            throw Failure(message: "Unread payload did not time out safely")
        }

        try paster.copyChatPart(group, imageIndex: nil, from: store)
        guard board.string(forType: .string) == saved.text, board.data(forType: .png) == nil else {
            throw Failure(message: "Manual copy did not isolate text")
        }
        for (index, image) in expected.images.enumerated() {
            try paster.copyChatPart(group, imageIndex: index, from: store)
            guard board.data(forType: .png) == image, board.string(forType: .string) == nil else {
                throw Failure(message: "Manual copy did not isolate image \(index)")
            }
        }
        let last = board.changeCount
        do {
            try paster.copyChatPart(group, imageIndex: 2, from: store)
            throw Failure(message: "Invalid image index accepted")
        } catch CombinedPaste.Failure.writeFailed {}
        guard board.changeCount == last else { throw Failure(message: "Invalid index changed clipboard") }
        print("PASS • chat draft, two ordered PNGs, slow reader, restoration, focus loss, newer copy, cancellation, timeout, manual parts")
    }
}
