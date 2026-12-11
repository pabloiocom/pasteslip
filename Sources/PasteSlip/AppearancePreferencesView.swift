import AppKit

final class AppearancePreferencesView: NSView {
    private let mode = NSSegmentedControl(labels: PopupAppearance.Mode.allCases.map(\.rawValue),
                                          trackingMode: .selectOne, target: nil, action: nil)
    private let spacing = NSSegmentedControl(labels: PopupAppearance.Spacing.allCases.map(\.rawValue),
                                             trackingMode: .selectOne, target: nil, action: nil)
    private let tint = NSColorWell()
    private let selection = NSColorWell()
    private let resetTint = NSButton(title: "Remove Tint", target: nil, action: nil)
    private let resetSelection = NSButton(title: "Use System Color", target: nil, action: nil)
    private let preview = PopupMaterialView(frame: .zero)
    private let sample = PaletteSelectionRow(frame: .zero)
    private var sampleHeight: NSLayoutConstraint!

    override init(frame: NSRect) {
        super.init(frame: frame)
        mode.target = self
        mode.action = #selector(changeAppearanceMode)
        mode.setAccessibilityLabel("Appearance")
        spacing.target = self
        spacing.action = #selector(changeSpacing)
        spacing.setAccessibilityLabel("Row spacing")
        let tintRow = colorControls(tint, reset: resetTint, label: "Popup tint")
        let selectionRow = colorControls(selection, reset: resetSelection, label: "Selection color")

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Appearance"), mode],
            [NSTextField(labelWithString: "Row spacing"), spacing],
            [NSTextField(labelWithString: "Popup tint"), tintRow],
            [NSTextField(labelWithString: "Selection color"), selectionRow],
        ])
        grid.rowSpacing = 9
        grid.columnSpacing = 14
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.yPlacement = .center
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        buildPreview()
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: centerXAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            preview.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 16),
            preview.leadingAnchor.constraint(equalTo: grid.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
        ])
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: PopupAppearance.didChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func colorControls(_ well: NSColorWell, reset: NSButton, label: String) -> NSStackView {
        well.colorWellStyle = .expanded
        if #available(macOS 14, *) { well.supportsAlpha = false }
        well.setAccessibilityLabel(label)
        well.widthAnchor.constraint(equalToConstant: 62).isActive = true
        well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        well.target = self
        well.action = #selector(changeColor(_:))
        reset.target = self
        reset.action = #selector(resetColor(_:))
        reset.controlSize = .small
        let row = NSStackView(views: [well, reset])
        row.spacing = 8
        return row
    }

    private func buildPreview() {
        preview.material = .menu
        preview.blendingMode = .withinWindow
        preview.state = .active
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 8
        preview.layer?.masksToBounds = true
        preview.translatesAutoresizingMaskIntoConstraints = false
        addSubview(preview)

        let normal = NSTextField(labelWithString: "Example clip")
        let selected = NSTextField(labelWithString: "Selected clip")
        sample.isSelected = true
        sample.selectionHighlightStyle = .regular
        sample.isEmphasized = true
        for view in [normal, selected, sample] { view.translatesAutoresizingMaskIntoConstraints = false }
        preview.addSubview(normal)
        preview.addSubview(sample)
        sample.addSubview(selected)
        sampleHeight = sample.heightAnchor.constraint(equalToConstant: 28)
        NSLayoutConstraint.activate([
            normal.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 14),
            normal.topAnchor.constraint(equalTo: preview.topAnchor, constant: 4),
            normal.heightAnchor.constraint(equalTo: sample.heightAnchor),
            sample.topAnchor.constraint(equalTo: normal.bottomAnchor),
            sample.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 4),
            sample.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -4),
            sample.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -4),
            selected.centerYAnchor.constraint(equalTo: sample.centerYAnchor),
            selected.leadingAnchor.constraint(equalTo: sample.leadingAnchor, constant: 10),
            sampleHeight,
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if sampleHeight != nil { refresh() }
    }

    @objc private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let tintColor = PopupAppearance.color(for: .tint)
            let selectionColor = PopupAppearance.color(for: .selection)
            tint.color = tintColor ?? NSColor.windowBackgroundColor
            selection.color = selectionColor ?? NSColor.selectedContentBackgroundColor
            resetTint.isEnabled = tintColor != nil
            resetSelection.isEnabled = selectionColor != nil
            mode.selectedSegment = PopupAppearance.Mode.allCases.firstIndex(of: PopupAppearance.mode) ?? 0
            spacing.selectedSegment = PopupAppearance.Spacing.allCases.firstIndex(of: PopupAppearance.spacing) ?? 1
            sample.selectionColor = selection.color.usingColorSpace(.sRGB)
            sampleHeight.constant = PopupAppearance.spacing.rowHeight
        }
    }

    @objc private func changeAppearanceMode() { PopupAppearance.mode = PopupAppearance.Mode.allCases[mode.selectedSegment] }
    @objc private func changeSpacing() { PopupAppearance.spacing = PopupAppearance.Spacing.allCases[spacing.selectedSegment] }

    @objc private func changeColor(_ sender: NSColorWell) {
        PopupAppearance.setColor(sender.color, for: sender === tint ? .tint : .selection)
    }

    @objc private func resetColor(_ sender: NSButton) {
        let isTint = sender === resetTint
        (isTint ? tint : selection).deactivate()
        PopupAppearance.setColor(nil, for: isTint ? .tint : .selection)
    }
}
