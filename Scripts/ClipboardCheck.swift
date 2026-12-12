import AppKit
import PasteSlipCore

@main
struct ClipboardCheck {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(directory: directory)
        let paster = Paster(watcher: ClipboardWatcher(), pasteboard: board)
        let issue = store.add(.text("Sync failed <E-409> & retry"))
        let url = store.add(.text("https://example.test/issue/23"))
        var selection = ClipSelection()
        selection.toggle(url.id)
        selection.toggle(issue.id)
        store.togglePin(url.id)
        store.add(.text("Unrelated later copy"))
        let chosen = selection.items(in: store.items)
        precondition(chosen.map(\.id) == [url.id, issue.id])
        let bar = SelectionBar(frame: NSRect(x: 0, y: 0, width: 460, height: 41))
        var activations = 0
        bar.clipTogether = { activations += 1 }
        bar.update([])
        guard let submit = bar.subviews.compactMap({ $0 as? NSButton }).first(where: {
            $0.accessibilityLabel() == "Clip together"
        }) else { fatalError("Missing Clip together button") }
        precondition(!submit.isEnabled)
        bar.update([url])
        precondition(!submit.isEnabled)
        bar.update(chosen)
        precondition(submit.isEnabled && submit.attributedTitle.string.contains("Clip together"))
        submit.performClick(nil)
        precondition(activations == 1)
        let textClip = try store.clipTogether(chosen)
        try paster.paste([textClip], from: store, previousApp: nil)
        precondition(board.string(forType: .string) == url.text + "\n" + issue.text)
        selection.toggle(issue.id)
        precondition(selection.ids == [url.id])
        guard let ctx = CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { fatalError("Missing color space") }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 100))
        let input = ctx.makeImage()!
        let original = store.add(.image(data: ClipboardImage.encodePNG(input)!, label: "Private source"))
        var edits = ScreenshotEdits(width: 120, height: 100)
        edits.crop(to: CGRect(x: 10, y: 10, width: 100, height: 80))
        edits.redact(CGRect(x: 30, y: 30, width: 60, height: 40))
        let output = edits.flattenedPNG(from: input)!
        let edited = try store.addEditedImage(output, original: original.id)
        selection.toggle(original.id)
        selection.toggle(issue.id)
        selection.replace(original.id, with: edited.id)
        precondition(selection.ids == [url.id, edited.id, issue.id])
        let ordered = selection.items(in: store.items)
        bar.update(ordered)
        precondition(submit.isEnabled && submit.accessibilityLabel() == "Clip together")
        let prepared = try CombinedPaste(items: ordered, store: store)
        let joined = try store.clipTogether(ordered)
        precondition(joined.flattened.map(\.id) == selection.ids)
        try paster.copy(prepared)
        let imported = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        imported.isRichText = true
        imported.importsGraphics = true
        precondition(imported.readSelection(from: board, type: .rtfd))
        let result = imported.attributedString()
        precondition(result.string == url.text + "\n\u{fffc}\n" + issue.text)
        let attachment = result.attribute(.attachment, at: url.text.utf16.count + 1,
                                          effectiveRange: nil) as? NSTextAttachment
        precondition(attachment?.fileWrapper?.regularFileContents == output)
        let bitmap = NSBitmapImageRep(data: output)!
        precondition(bitmap.pixelsWide == 100 && bitmap.pixelsHigh == 80)
        precondition(bitmap.colorAt(x: 50, y: 40)!.redComponent == 0)
        precondition(bitmap.colorAt(x: 50, y: 40)!.alphaComponent == 1)
        let html = board.string(forType: .html)!
        precondition(html.contains("&lt;E-409&gt; &amp; retry"))
        precondition(html.contains(output.base64EncodedString()))
        precondition(!html.contains("Private source"))
        precondition(board.string(forType: .string) == url.text + "\n" + issue.text)
        let files = store.add(.file(paths: ["/tmp/pasteslip-a"]))
        let more = store.add(.file(paths: ["/tmp/pasteslip-b"]))
        let previous = board.changeCount
        do {
            try paster.paste([files, issue], from: store, previousApp: nil)
            fatalError("Mixed file paste should be rejected")
        } catch CombinedPaste.Failure.mixedFiles { precondition(board.changeCount == previous) }
        let fileClip = try store.clipTogether([files, more])
        try paster.paste([fileClip], from: store, previousApp: nil)
        let received = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        precondition(received?.map(\.path) == [files.text, more.text])
        try paster.paste([edited], from: store, previousApp: nil)
        precondition(board.data(forType: .png) == output && board.string(forType: .string) == nil)
        store.delete(edited.id)
        selection.retainExisting(in: store.items)
        precondition(selection.ids == [url.id, issue.id])

        // The user can discard individual copies, then reuse the grouped clip in another session.
        store.delete(url.id)
        store.delete(issue.id)
        let reopened = HistoryStore(directory: directory)
        reopened.load()
        let saved = reopened.items.first(where: { $0.id == joined.id })!
        try paster.paste([saved], from: reopened, previousApp: nil)
        precondition(board.string(forType: .html) == html)
        precondition(board.string(forType: .string) == url.text + "\n" + issue.text)
        imported.string = ""
        precondition(imported.readSelection(from: board, type: .rtfd))
        let second = imported.attributedString()
        precondition(second.string == url.text + "\n\u{fffc}\n" + issue.text)
        let restored = second.attribute(.attachment, at: url.text.utf16.count + 1,
                                        effectiveRange: nil) as? NSTextAttachment
        precondition(restored?.fileWrapper?.regularFileContents == output)
        let plan = reopened.add(.text("Meet at 8"))
        let extended = try reopened.clipTogether([plan, saved])
        try paster.paste([extended], from: reopened, previousApp: nil)
        precondition(board.string(forType: .string) == plan.text + "\n" + url.text + "\n" + issue.text)
        precondition(board.string(forType: .html) == plan.text + "<br>" + html)
        print("PASS • Clip together, ordered text, rich text view, redacted attachment, HTML escaping, file URLs, single PNG, deletion, relaunch and reuse")
    }
}
