import AppKit
import PasteSlipCore

/// Shown only while gathering clips. The menu exposes the complete selection
/// in selection order, including choices no longer visible in the current search.
final class SelectionBar: NSView {
    private let summary = NSButton()
    private let submit = NSButton()
    private let cancel = NSButton()
    private let rule = NSBox()
    private var clips: [ClipItem] = []
    var remove: ((UUID) -> Void)?
    var clipTogether: (() -> Void)?
    var stopCombining: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        rule.boxType = .separator
        summary.isBordered = false
        summary.font = .systemFont(ofSize: 12, weight: .medium)
        summary.alignment = .left
        summary.target = self
        summary.action = #selector(showClips)
        summary.imagePosition = .imageTrailing
        summary.imageHugsTitle = true
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cancel.title = "Cancel"
        cancel.isBordered = false
        cancel.font = .systemFont(ofSize: 12)
        cancel.target = self
        cancel.action = #selector(cancelSelection)
        submit.bezelStyle = .rounded
        submit.isBordered = false
        submit.wantsLayer = true
        submit.layer?.cornerRadius = 8
        submit.font = .systemFont(ofSize: 13, weight: .semibold)
        submit.target = self
        submit.action = #selector(combineSelection)
        for view in [summary, cancel, submit, rule] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            summary.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            summary.trailingAnchor.constraint(equalTo: cancel.leadingAnchor, constant: -12),
            cancel.trailingAnchor.constraint(equalTo: submit.leadingAnchor, constant: -12),
            submit.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            submit.widthAnchor.constraint(greaterThanOrEqualToConstant: 132),
            submit.heightAnchor.constraint(equalToConstant: 29),
            submit.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
            summary.centerYAnchor.constraint(equalTo: submit.centerYAnchor),
            cancel.centerYAnchor.constraint(equalTo: submit.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ items: [ClipItem]) {
        clips = items
        let key = ShortcutSettings.shared.display(for: .markItem)
        summary.title = clips.isEmpty ? "Click clips in order or press \(key)" : clips.count == 1 ? "1 selected · Pick one more " : "Review \(clips.count) clips "
        summary.isEnabled = !clips.isEmpty
        summary.image = clips.isEmpty ? nil : NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        let ready = clips.count >= 2
        submit.isEnabled = ready
        submit.attributedTitle = NSAttributedString(string: "  Clip together  ↩  ", attributes: [
            .foregroundColor: ready ? NSColor.black : NSColor.secondaryLabelColor,
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
        ])
        submit.setAccessibilityLabel("Clip together")
        submit.toolTip = ready ? "Save and copy one clip in selection order" : "Select at least two clips"
        submit.layer?.backgroundColor = (ready ? PopupAppearance.selectionColor : NSColor.quaternaryLabelColor).cgColor
    }

    @objc private func showClips() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Select a clip to remove it", action: nil, keyEquivalent: "")
        for (index, item) in clips.enumerated() {
            let name = String(item.preview.prefix(44))
            let row = menu.addItem(withTitle: "\(index + 1).  \(name)", action: #selector(removeClip(_:)), keyEquivalent: "")
            row.representedObject = item.id
            row.target = self
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: summary.bounds.maxY), in: summary)
    }

    @objc private func removeClip(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { remove?(id) }
    }
    @objc private func combineSelection() { clipTogether?() }
    @objc private func cancelSelection() { stopCombining?() }
}
