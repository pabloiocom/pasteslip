import AppKit
import PasteSlipCore

/// The order badge is independent of the mint keyboard focus. A clip keeps
/// its number when the user filters the list or switches to the pins.
final class MenuRowCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("MenuRowCell")
    let shortcutLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let thumbnail = NSImageView()
    private let symbol = NSImageView()
    private let position = NSTextField(labelWithString: "")
    private let editButton = NSButton()
    private let textButton = NSButton()
    private let chatButton = NSButton()
    var edit: (() -> Void)?
    var copyText: (() -> Void)?
    var chatAction: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let labels = NSStackView(views: [titleLabel, subtitle])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        labels.setHuggingPriority(.init(1), for: .horizontal)
        labels.setContentHuggingPriority(.init(1), for: .horizontal)
        labels.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        labels.setClippingResistancePriority(.init(1), for: .horizontal)
        for label in [titleLabel, subtitle] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        titleLabel.font = .systemFont(ofSize: 13)
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        symbol.contentTintColor = .secondaryLabelColor
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.wantsLayer = true
        thumbnail.layer?.cornerRadius = 4
        thumbnail.layer?.masksToBounds = true
        position.alignment = .center
        position.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        position.wantsLayer = true
        position.layer?.cornerRadius = 8
        position.layer?.masksToBounds = true
        shortcutLabel.font = .systemFont(ofSize: 12, weight: .medium)
        shortcutLabel.alignment = .right
        shortcutLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        configureButton(editButton, symbol: "crop", action: #selector(startEditing))
        configureButton(textButton, symbol: "text.viewfinder", action: #selector(copyRecognizedText))
        chatButton.controlSize = .small
        chatButton.bezelStyle = .rounded
        chatButton.target = self
        chatButton.action = #selector(performChatAction)
        chatButton.setContentHuggingPriority(.required, for: .horizontal)
        chatButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = NSStackView(views: [position, symbol, thumbnail, labels, textButton, editButton, chatButton, shortcutLabel])
        stack.orientation = .horizontal
        stack.distribution = .fill
        stack.spacing = 9
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbol.widthAnchor.constraint(equalToConstant: 17),
            symbol.heightAnchor.constraint(equalToConstant: 17),
            position.widthAnchor.constraint(equalToConstant: 20),
            position.heightAnchor.constraint(equalToConstant: 16),
            thumbnail.widthAnchor.constraint(equalToConstant: 66),
            thumbnail.heightAnchor.constraint(equalToConstant: 42),
            titleLabel.widthAnchor.constraint(equalTo: labels.widthAnchor),
            subtitle.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configureButton(_ button: NSButton, symbol: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    @objc private func startEditing() { edit?() }
    @objc private func copyRecognizedText() { copyText?() }
    @objc private func performChatAction() { chatAction?() }

    func configure(item: ClipItem?, title: String, subtitle detail: String? = nil,
                   shortcut: String? = nil, image: NSImage? = nil,
                   combining: Bool = false, number: Int? = nil, hasText: Bool = false,
                   chatTitle: String? = nil) {
        titleLabel.stringValue = title
        titleLabel.textColor = item == nil ? .secondaryLabelColor : .labelColor
        subtitle.stringValue = detail ?? ""
        subtitle.isHidden = detail == nil
        thumbnail.image = image
        thumbnail.isHidden = image == nil
        shortcutLabel.stringValue = shortcut ?? ""
        shortcutLabel.isHidden = shortcut == nil
        shortcutLabel.textColor = .secondaryLabelColor
        editButton.isHidden = item?.kind != .image
        textButton.isHidden = !hasText
        chatButton.isHidden = combining || chatTitle == nil
        if let chatTitle {
            chatButton.title = chatTitle
            chatButton.setAccessibilityLabel(chatTitle)
            chatButton.toolTip = chatTitle + "  " + ShortcutSettings.shared.display(for: .pasteIntoChat)
        }
        for (button, action) in [(editButton, ShortcutAction.editImage), (textButton, .copyImageText)] {
            button.toolTip = action.title + "  " + ShortcutSettings.shared.display(for: action)
            button.setAccessibilityLabel(action.title)
        }
        position.isHidden = number == nil
        position.stringValue = number.map(String.init) ?? ""
        position.textColor = .white
        position.layer?.backgroundColor = NSColor(srgbRed: 0.06, green: 0.32, blue: 0.24, alpha: 1).cgColor
        position.setAccessibilityLabel(number.map { "Selected, position \($0)" })
        let symbolName = item.flatMap { item -> String? in
            guard number == nil else { return nil }
            if combining { return "circle" }
            guard image == nil else { return nil }
            switch item.kind {
            case .combined: return "square.stack"
            case .file: return "doc"
            case .image: return "photo"
            case .text:
                return item.text.hasPrefix("https://") || item.text.hasPrefix("http://") ? "link" : nil
            }
        }
        symbol.image = symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        symbol.isHidden = symbol.image == nil
        toolTip = item.map { clip in
            if let parts = clip.parts {
                let lines = parts.enumerated().map { "\($0.offset + 1).  \($0.element.preview.prefix(180))" }
                return String(lines.joined(separator: "\n").prefix(1500))
            }
            return clip.kind == .text ? String(clip.text.prefix(1500)) : clip.preview
        }
        edit = nil
        copyText = nil
        chatAction = nil
    }
}
