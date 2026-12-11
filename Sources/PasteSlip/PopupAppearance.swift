import AppKit

/// Missing defaults preserve the native menu material, system selection, and original row heights.
enum PopupAppearance {
    enum Mode: String, CaseIterable {
        case system = "System", light = "Light", dark = "Dark"

        var appearance: NSAppearance? {
            switch self {
            case .system: return nil
            case .light: return NSAppearance(named: .aqua)
            case .dark: return NSAppearance(named: .darkAqua)
            }
        }
    }

    enum Spacing: String, CaseIterable {
        case compact = "Compact", standard = "Standard", roomy = "Roomy"

        var rowHeight: CGFloat {
            switch self {
            case .compact: return 24
            case .standard: return 28
            case .roomy: return 34
            }
        }
    }

    enum ColorRole: String {
        case tint = "popupTintRGB", selection = "popupSelectionRGB"
    }

    static let didChange = Notification.Name("PasteSlip.popupAppearanceDidChange")
    private static let defaults = UserDefaults.standard

    static var mode: Mode {
        get { Mode(rawValue: defaults.string(forKey: "popupAppearanceMode") ?? "") ?? .system }
        set {
            defaults.set(newValue.rawValue, forKey: "popupAppearanceMode")
            applyMode()
            notify()
        }
    }

    static func applyMode() { NSApp.appearance = mode.appearance }

    static var spacing: Spacing {
        get { Spacing(rawValue: defaults.string(forKey: "popupRowSpacing") ?? "") ?? .standard }
        set {
            defaults.set(newValue.rawValue, forKey: "popupRowSpacing")
            notify()
        }
    }

    static func color(for role: ColorRole) -> NSColor? {
        guard let rgb = defaults.array(forKey: role.rawValue) as? [Double], rgb.count == 3,
              rgb.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
    }

    static func setColor(_ color: NSColor?, for role: ColorRole) {
        if let color {
            guard let rgb = color.usingColorSpace(.sRGB) else { return }
            defaults.set([rgb.redComponent, rgb.greenComponent, rgb.blueComponent], forKey: role.rawValue)
        } else {
            defaults.removeObject(forKey: role.rawValue)
        }
        notify()
    }

    private static func notify() { NotificationCenter.default.post(name: didChange, object: nil) }
}

/// The translucent wash goes behind all controls so the backdrop keeps its native material.
final class PopupMaterialView: NSVisualEffectView {
    private let tint = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.setAccessibilityElement(false)
        addSubview(tint)
        updateTint()
        NotificationCenter.default.addObserver(self, selector: #selector(updateTint),
                                               name: PopupAppearance.didChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func updateTint() {
        tint.layer?.backgroundColor = PopupAppearance.color(for: .tint)?.withAlphaComponent(0.20).cgColor
    }
}

final class PaletteSelectionRow: NSTableRowView {
    static let reuseID = NSUserInterfaceItemIdentifier("PaletteSelectionRow")

    var selectionColor: NSColor? {
        didSet { updateSelectionAppearance() }
    }

    override var isSelected: Bool {
        didSet { updateSelectionAppearance() }
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        isSelected && selectionColor != nil ? .normal : super.interiorBackgroundStyle
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if let cell = subview as? MenuRowCell {
            updateShortcutColor(in: cell)
        }
    }

    private func updateShortcutColor(in cell: MenuRowCell) {
        // Secondary text can fall below readable contrast on a mid-tone custom fill.
        cell.shortcutLabel.textColor = isSelected && selectionColor != nil ? .labelColor : .secondaryLabelColor
    }

    private func updateSelectionAppearance() {
        // Pick the higher-contrast native label appearance against the user's sRGB selection.
        if isSelected, let rgb = selectionColor {
            func linear(_ channel: CGFloat) -> CGFloat {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
            appearance = NSAppearance(named: luminance > 0.179 ? .aqua : .darkAqua)
        } else {
            appearance = nil
        }
        for case let cell as MenuRowCell in subviews { updateShortcutColor(in: cell) }
        needsDisplay = true
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard let selectionColor else { super.drawSelection(in: dirtyRect); return }
        selectionColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
    }
}
