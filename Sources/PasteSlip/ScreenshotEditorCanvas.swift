import AppKit
import PasteSlipCore

@MainActor
final class ScreenshotEditorCanvas: NSView {
    enum Tool: Int { case crop, redact }

    let source: CGImage?
    private(set) var edits: ScreenshotEdits
    var onChange: (() -> Void)?
    var tool: Tool = .crop {
        didSet { discardSelection(); changed() }
    }

    private var displayedImage: NSImage?
    private var dragAnchor: CGPoint?
    private var selection: CGRect?
    private(set) var keyboardSelecting = false
    var canApply: Bool { edits.canUndo || selection != nil }
    var isEditingEnabled = true

    var visiblePixels: CGRect { edits.cropRect }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(source: CGImage?) {
        self.source = source
        edits = ScreenshotEdits(width: source?.width ?? 0, height: source?.height ?? 0)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Screenshot editing area")
        setAccessibilityIdentifier("screenshot-editor-canvas")
        setAccessibilityHelp("Drag to select pixels. With the keyboard, arrow keys move the selection, Shift and arrows resize it, Option takes larger steps, and Space confirms it.")
        refreshBitmap()
    }

    required init?(coder: NSCoder) { nil }

    /// The uncropped source and the flipped view use the same top-left origin.
    var imageFrame: CGRect {
        let room = bounds.insetBy(dx: 14, dy: 14)
        guard room.width > 0, room.height > 0, !visiblePixels.isEmpty else { return .zero }
        let scale = min(room.width / visiblePixels.width, room.height / visiblePixels.height)
        let size = CGSize(width: visiblePixels.width * scale, height: visiblePixels.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func viewRect(_ pixels: CGRect) -> CGRect {
        let frame = imageFrame
        let scale = frame.width / visiblePixels.width
        return CGRect(x: frame.minX + (pixels.minX - visiblePixels.minX) * scale,
                      y: frame.minY + (pixels.minY - visiblePixels.minY) * scale,
                      width: pixels.width * scale, height: pixels.height * scale)
    }

    private func pixelPoint(_ point: CGPoint) -> CGPoint {
        let frame = imageFrame
        let scale = visiblePixels.width / frame.width
        return CGPoint(x: visiblePixels.minX + (min(max(point.x, frame.minX), frame.maxX) - frame.minX) * scale,
                       y: visiblePixels.minY + (min(max(point.y, frame.minY), frame.maxY) - frame.minY) * scale)
    }

    private func refreshBitmap() {
        if let bitmap = source?.cropping(to: visiblePixels) {
            displayedImage = NSImage(cgImage: bitmap, size: visiblePixels.size)
        } else {
            displayedImage = nil
        }
        window?.invalidateCursorRects(for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        let frame = imageFrame
        guard let displayedImage, !frame.isEmpty else { return }

        NSGraphicsContext.saveGraphicsState()
        frame.clip()
        NSColor.white.setFill()
        frame.fill()
        displayedImage.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1,
                            respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSColor.black.setFill()
        for mask in edits.redactions {
            let visible = mask.intersection(visiblePixels)
            if !visible.isNull { viewRect(visible).fill() }
        }

        if let selection, let pixels = edits.pixelRect(for: selection) {
            let region = viewRect(pixels)
            if tool == .redact {
                NSColor.black.setFill()
                region.fill()
            } else {
                let shade = NSBezierPath(rect: frame)
                shade.appendRect(region)
                shade.windingRule = .evenOdd
                NSColor.black.withAlphaComponent(0.48).setFill()
                shade.fill()
            }
            let border = NSBezierPath(rect: region)
            border.lineWidth = 2
            PopupAppearance.selectionColor.setStroke()
            border.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        let outline = NSBezierPath(rect: frame)
        outline.lineWidth = 0.5
        NSColor.separatorColor.setStroke()
        outline.stroke()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEditingEnabled && !imageFrame.isEmpty { addCursorRect(imageFrame, cursor: .crosshair) }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEditingEnabled, source != nil else { return }
        let location = convert(event.locationInWindow, from: nil)
        guard imageFrame.contains(location) else { return }
        window?.makeFirstResponder(self)
        discardSelection()
        dragAnchor = pixelPoint(location)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor = dragAnchor else { return }
        let end = pixelPoint(convert(event.locationInWindow, from: nil))
        selection = CGRect(x: min(anchor.x, end.x), y: min(anchor.y, end.y),
                           width: abs(end.x - anchor.x), height: abs(end.y - anchor.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragAnchor != nil else { return }
        mouseDragged(with: event)
        commitSelection()
    }

    func commitSelection() {
        guard let selection else { dragAnchor = nil; return }
        let previous = visiblePixels
        switch tool {
        case .crop: edits.crop(to: selection)
        case .redact: edits.redact(selection)
        }
        discardSelection()
        if previous != visiblePixels { refreshBitmap() }
        changed()
    }

    func undo() {
        guard isEditingEnabled else { return }
        if keyboardSelecting || dragAnchor != nil { discardSelection(); changed(); return }
        let previous = visiblePixels
        edits.undo()
        if previous != visiblePixels { refreshBitmap() }
        changed()
    }

    /// Esc dismisses an unfinished selection before it dismisses the window.
    @discardableResult
    func cancelSelection() -> Bool {
        guard selection != nil || dragAnchor != nil else { return false }
        discardSelection()
        changed()
        return true
    }

    private func discardSelection() {
        selection = nil
        dragAnchor = nil
        keyboardSelecting = false
    }

    private func changed() {
        needsDisplay = true
        onChange?()
    }

    override func keyDown(with event: NSEvent) {
        guard isEditingEnabled, source != nil else { super.keyDown(with: event); return }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isDisjoint(with: [.command, .control]), (123...126).contains(event.keyCode) {
            adjustSelection(key: event.keyCode, flags: flags)
            return
        }
        guard flags.isEmpty else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 53:
            if !cancelSelection() { window?.performClose(nil) }
        case 49 where keyboardSelecting: commitSelection()
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": tool = .crop
            case "r": tool = .redact
            default: super.keyDown(with: event)
            }
        }
    }

    private func adjustSelection(key: UInt16, flags: NSEvent.ModifierFlags) {
        let image = visiblePixels
        var rect = selection ?? CGRect(x: floor(image.minX + image.width / 3), y: floor(image.minY + image.height / 3),
                                       width: max(1, floor(image.width / 3)), height: max(1, floor(image.height / 3)))
        let step: CGFloat = flags.contains(.option) ? 10 : 1
        let dx: CGFloat = key == 123 ? -step : key == 124 ? step : 0
        let dy: CGFloat = key == 126 ? -step : key == 125 ? step : 0
        if flags.contains(.shift) {
            rect.size.width = min(max(1, rect.width + dx), image.maxX - rect.minX)
            rect.size.height = min(max(1, rect.height + dy), image.maxY - rect.minY)
        } else {
            rect.origin.x = min(max(image.minX, rect.minX + dx), image.maxX - rect.width)
            rect.origin.y = min(max(image.minY, rect.minY + dy), image.maxY - rect.height)
        }
        selection = rect
        keyboardSelecting = true
        changed()
    }
}
