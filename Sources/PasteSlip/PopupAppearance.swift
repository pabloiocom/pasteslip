import AppKit

/// Appearance settings shared by the clipboard popup and its Preferences preview.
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

    // The --mint accent from PasteSlip’s site stylesheet (#46DCA8).
    static let selectionColor = NSColor(srgbRed: 70 / 255, green: 220 / 255, blue: 168 / 255, alpha: 1)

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

    static var tintColor: NSColor? {
        get {
            guard let rgb = defaults.array(forKey: "popupTintRGB") as? [Double], rgb.count == 3,
                  rgb.allSatisfy({ (0...1).contains($0) }) else { return nil }
            return NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
        }
        set {
            if let color = newValue {
                guard let rgb = color.usingColorSpace(.sRGB) else { return }
                defaults.set([rgb.redComponent, rgb.greenComponent, rgb.blueComponent], forKey: "popupTintRGB")
            } else {
                defaults.removeObject(forKey: "popupTintRGB")
            }
            notify()
        }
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
        tint.layer?.backgroundColor = PopupAppearance.tintColor?.withAlphaComponent(0.20).cgColor
    }
}

final class PaletteSelectionRow: NSTableRowView {
    static let reuseID = NSUserInterfaceItemIdentifier("PaletteSelectionRow")

    override var isSelected: Bool {
        didSet { updateSelectionAppearance() }
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        isSelected ? .normal : super.interiorBackgroundStyle
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if let cell = subview as? MenuRowCell {
            updateShortcutColor(in: cell)
        }
    }

    private func updateShortcutColor(in cell: MenuRowCell) {
        cell.shortcutLabel.textColor = isSelected ? .labelColor : .secondaryLabelColor
    }

    private func updateSelectionAppearance() {
        // Use dark label text on the mint fill, including in Dark mode.
        appearance = isSelected ? NSAppearance(named: .aqua) : nil
        for case let cell as MenuRowCell in subviews { updateShortcutColor(in: cell) }
        needsDisplay = true
    }

    override func drawSelection(in dirtyRect: NSRect) {
        PopupAppearance.selectionColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
    }
}
