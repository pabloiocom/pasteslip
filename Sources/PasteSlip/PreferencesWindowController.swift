import AppKit
import PasteSlipCore

/// Native Preferences window for PasteSlip settings.
final class PreferencesWindowController: NSWindowController {
    private let store: HistoryStore
    private var pasteDirectlyCheckbox: NSButton!
    private var launchAtLoginCheckbox: NSButton!
    private var previewImagesCheckbox: NSButton!
    private var historySizePopup: NSPopUpButton!

    static let historySizes = [100, 500, 1000, 5000]

    init(store: HistoryStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 230),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        window.title = "PasteSlip Preferences"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        pasteDirectlyCheckbox = NSButton(checkboxWithTitle: "Paste directly (needs Accessibility)",
                                         target: self, action: #selector(togglePasteDirectly))

        launchAtLoginCheckbox = NSButton(checkboxWithTitle: "Launch at login",
                                        target: self, action: #selector(toggleLaunchAtLogin))
        launchAtLoginCheckbox.isEnabled = Settings.launchAtLoginAvailable

        previewImagesCheckbox = NSButton(checkboxWithTitle: "Preview images on hover",
                                         target: self, action: #selector(togglePreviewImages))

        let sizeLabel = NSTextField(labelWithString: "History size:")
        historySizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for size in Self.historySizes {
            historySizePopup.addItem(withTitle: "\(size) items")
        }
        historySizePopup.target = self
        historySizePopup.action = #selector(changeHistorySize)

        let sizeRow = NSStackView(views: [sizeLabel, historySizePopup])
        sizeRow.orientation = .horizontal
        sizeRow.spacing = 8

        let hotkeyLabel = NSTextField(labelWithString: "Popup: ⇧⌘C  ·  Quick paste: ⇧⌘1–9  ·  Pins: ⇧⌘letter  ·  Active display: ⌥⇧⌘3")
        hotkeyLabel.font = .systemFont(ofSize: 11)
        hotkeyLabel.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [pasteDirectlyCheckbox, launchAtLoginCheckbox,
                                        previewImagesCheckbox, sizeRow, hotkeyLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
        ])
    }

    func show() {
        refreshFromSettings()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func refreshFromSettings() {
        pasteDirectlyCheckbox.state = Settings.pasteDirectly ? .on : .off
        launchAtLoginCheckbox.state = Settings.launchAtLogin ? .on : .off
        previewImagesCheckbox.state = Settings.previewImagesOnHover ? .on : .off
        if let index = Self.historySizes.firstIndex(of: Settings.maxItems) {
            historySizePopup.selectItem(at: index)
        } else {
            historySizePopup.selectItem(at: 1) // 500 default
        }
    }

    @objc private func togglePasteDirectly() {
        Settings.pasteDirectly = pasteDirectlyCheckbox.state == .on
    }

    @objc private func toggleLaunchAtLogin() {
        Settings.launchAtLogin = launchAtLoginCheckbox.state == .on
    }

    @objc private func togglePreviewImages() {
        Settings.previewImagesOnHover = previewImagesCheckbox.state == .on
    }

    @objc private func changeHistorySize() {
        let index = historySizePopup.indexOfSelectedItem
        guard index >= 0, index < Self.historySizes.count else { return }
        let size = Self.historySizes[index]
        Settings.maxItems = size
        store.maxItems = size
    }
}
