import AppKit
import PasteSlipCore

/// Native Preferences window for PasteSlip settings.
final class PreferencesWindowController: NSWindowController {
    private let store: HistoryStore
    private let tabs = NSSegmentedControl(labels: ["General", "Appearance", "Shortcuts"],
                                          trackingMode: .selectOne, target: nil, action: nil)
    private let body = NSView()
    private lazy var panes = [generalPane(), AppearancePreferencesView(frame: .zero),
                              ShortcutPreferencesView(frame: .zero)]
    private var pasteDirectlyCheckbox: NSButton!
    private var launchAtLoginCheckbox: NSButton!
    private var previewImagesCheckbox: NSButton!
    private var historySizePopup: NSPopUpButton!

    static let historySizes = [100, 500, 1000, 5000]

    init(store: HistoryStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 230),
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
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(selectPane)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tabs)
        content.addSubview(body)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            tabs.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            body.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 12),
            body.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            body.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
        selectPane()
    }

    @objc private func selectPane() {
        let index = tabs.selectedSegment
        guard let window, panes.indices.contains(index) else { return }
        body.subviews.forEach { $0.removeFromSuperview() }
        let pane = panes[index]
        pane.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(pane)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            pane.topAnchor.constraint(equalTo: body.topAnchor),
            pane.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])

        // Keep the tab strip in place as the content changes height.
        let heights: [CGFloat] = [230, 270, 510]
        let oldFrame = window.frame
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 520, height: heights[index]))
        frame.origin = NSPoint(x: oldFrame.minX, y: oldFrame.maxY - frame.height)
        if let visible = window.screen?.visibleFrame {
            frame.size.height = min(frame.height, visible.height)
            frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        }
        window.setFrame(frame, display: window.isVisible)
    }

    private func generalPane() -> NSView {
        let content = NSView()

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

        let stack = NSStackView(views: [pasteDirectlyCheckbox, launchAtLoginCheckbox,
                                        previewImagesCheckbox, sizeRow])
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
        return content
    }

    func show() {
        refreshFromSettings()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible == false { window?.center() }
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
