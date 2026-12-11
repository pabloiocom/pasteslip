import AppKit
import PasteSlipCore

@MainActor
final class ScreenshotEditorController: NSWindowController, NSWindowDelegate {
    private let canvas: ScreenshotEditorCanvas
    private let tools = NSSegmentedControl()
    private let undoButton = NSButton()
    private let dimensions = NSTextField(labelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let applyButton = NSButton()
    private var onApply: ((Data) -> Void)?
    private var onCancel: (() -> Void)?
    private var exporting = false
    private var errorText: String?

    init(image: NSImage, onApply: @escaping (Data) -> Void, onCancel: @escaping () -> Void) {
        let largestBitmap = image.representations.compactMap { $0 as? NSBitmapImageRep }.max {
            Double($0.pixelsWide) * Double($0.pixelsHigh) < Double($1.pixelsWide) * Double($1.pixelsHigh)
        }
        let source = largestBitmap?.cgImage ?? image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        canvas = ScreenshotEditorCanvas(source: source)
        self.onApply = onApply
        self.onCancel = onCancel

        let window = ScreenshotEditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 510),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true
        )
        super.init(window: window)
        window.title = "Edit Screenshot"
        window.contentMinSize = NSSize(width: 440, height: 270)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.editorCanvas = canvas
        configureWindow(window)
        canvas.onChange = { [weak self] in
            self?.errorText = nil
            self?.refresh()
        }
        refresh()
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(sender)
        window?.makeFirstResponder(canvas)
    }

    private func configureWindow(_ window: NSWindow) {
        let content = ScreenshotEditorBackground(frame: window.contentLayoutRect)
        window.contentView = content
        tools.segmentCount = 2
        tools.trackingMode = .selectOne
        tools.segmentStyle = .rounded
        tools.selectedSegmentBezelColor = PopupAppearance.selectionColor
        for (index, label, symbol) in [(0, "Crop", "crop"), (1, "Redact", "rectangle.fill")] {
            tools.setLabel(label, forSegment: index)
            tools.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), forSegment: index)
            tools.setWidth(index == 0 ? 72 : 85, forSegment: index)
        }
        tools.setToolTip("Crop to a rectangle (C)", forSegment: 0)
        tools.setToolTip("Cover a rectangle with solid black (R)", forSegment: 1)
        tools.setAccessibilityIdentifier("screenshot-editor-tools")
        tools.target = self
        tools.action = #selector(selectTool)

        undoButton.title = "Undo"
        undoButton.bezelStyle = .rounded
        undoButton.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil)
        undoButton.imagePosition = .imageLeading
        undoButton.toolTip = "Undo the last edit (⌘Z)"
        undoButton.keyEquivalent = "z"
        undoButton.keyEquivalentModifierMask = .command
        undoButton.target = self
        undoButton.action = #selector(undoEdit)
        undoButton.setAccessibilityIdentifier("screenshot-editor-undo")

        dimensions.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        dimensions.textColor = .secondaryLabelColor
        dimensions.setContentHuggingPriority(.required, for: .horizontal)
        let toolbar = NSStackView(views: [tools, undoButton, NSView(), dimensions])
        toolbar.alignment = .centerY
        toolbar.spacing = 12

        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.maximumNumberOfLines = 2
        hint.toolTip = "Arrow keys move a selection. Shift and arrows resize it. Option takes larger steps. Space confirms the selection."
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelEditor))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.keyEquivalentModifierMask = []
        cancelButton.setAccessibilityIdentifier("screenshot-editor-cancel")

        applyButton.title = "Apply"
        applyButton.bezelStyle = .rounded
        applyButton.bezelColor = PopupAppearance.selectionColor
        applyButton.target = self
        applyButton.action = #selector(applyEdits)
        applyButton.keyEquivalent = "\r"
        applyButton.keyEquivalentModifierMask = []
        applyButton.setAccessibilityIdentifier("screenshot-editor-apply")
        let footer = NSStackView(views: [hint, NSView(), cancelButton, applyButton])
        footer.alignment = .centerY
        footer.spacing = 10

        let topRule = NSBox()
        topRule.boxType = .separator
        let bottomRule = NSBox()
        bottomRule.boxType = .separator
        for view in [toolbar, topRule, canvas, bottomRule, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            toolbar.topAnchor.constraint(equalTo: content.topAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 52),
            topRule.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            topRule.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topRule.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: topRule.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomRule.topAnchor.constraint(equalTo: canvas.bottomAnchor),
            bottomRule.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomRule.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footer.topAnchor.constraint(equalTo: bottomRule.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 52),
            applyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72)
        ])
        window.initialFirstResponder = canvas
    }

    private func refresh() {
        let pixels = canvas.visiblePixels
        dimensions.stringValue = canvas.source == nil ? "" : "\(Int(pixels.width)) × \(Int(pixels.height)) px"
        tools.selectedSegment = canvas.tool.rawValue
        tools.isEnabled = !exporting && canvas.source != nil
        canvas.isEditingEnabled = tools.isEnabled
        undoButton.isEnabled = !exporting && canvas.canApply
        applyButton.isEnabled = !exporting && canvas.canApply
        if let errorText {
            hint.stringValue = errorText
        } else if canvas.source == nil {
            hint.stringValue = "This image could not be opened."
        } else if exporting {
            hint.stringValue = "Preparing PNG…"
        } else if canvas.keyboardSelecting {
            hint.stringValue = "Arrows move. ⇧ arrows resize. Space confirms."
        } else {
            hint.stringValue = canvas.tool == .crop ? "Drag around the area to keep." : "Drag over details to cover them."
        }
    }

    @objc private func selectTool() {
        guard let tool = ScreenshotEditorCanvas.Tool(rawValue: tools.selectedSegment) else { return }
        canvas.tool = tool
        window?.makeFirstResponder(canvas)
    }

    @objc private func undoEdit() {
        canvas.undo()
        window?.makeFirstResponder(canvas)
    }

    @objc private func cancelEditor() { window?.close() }

    @objc private func applyEdits() {
        guard !exporting, onApply != nil, let source = canvas.source, canvas.canApply else { return }
        canvas.commitSelection()
        let edits = canvas.edits
        guard edits.canUndo else { return }
        exporting = true
        refresh()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let png = edits.flattenedPNG(from: source)
            DispatchQueue.main.async { [weak self] in self?.finishExport(png) }
        }
    }

    private func finishExport(_ data: Data?) {
        guard let apply = onApply else { return }
        exporting = false
        guard let data else {
            errorText = "Couldn’t prepare this image. Try a smaller crop."
            refresh()
            return
        }
        onApply = nil
        onCancel = nil
        window?.close()
        apply(data)
    }

    func windowWillClose(_ notification: Notification) {
        let cancel = onCancel
        onApply = nil
        onCancel = nil
        cancel?()
    }
}

@MainActor
private final class ScreenshotEditorBackground: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}

@MainActor
private final class ScreenshotEditorWindow: NSWindow {
    weak var editorCanvas: ScreenshotEditorCanvas?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z",
           let canvas = editorCanvas, canvas.isEditingEnabled && canvas.canApply {
            canvas.undo()
            return true
        }
        if event.keyCode == 53, flags.isEmpty, editorCanvas?.cancelSelection() == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}
