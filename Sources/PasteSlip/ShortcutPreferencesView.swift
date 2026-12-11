import AppKit
import PasteSlipCore

private final class ShortcutListDocument: NSView {
    override var isFlipped: Bool { true }
}

final class ShortcutPreferencesView: NSView {
    private let settings = ShortcutSettings.shared
    private let message = NSTextField(wrappingLabelWithString: "Select a shortcut to change it.")
    private let scrollView = NSScrollView()
    private let document = ShortcutListDocument()
    private var buttons: [ShortcutAction: NSButton] = [:]
    private var recordingAction: ShortcutAction?
    private var eventMonitor: Any?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let reset = NSButton(title: "Restore Defaults", target: self, action: #selector(restoreDefaults))
        reset.toolTip = "Restore all keyboard shortcuts to their defaults"
        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        for view in [message, scrollView, reset] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            message.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            message.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            message.topAnchor.constraint(equalTo: topAnchor),
            message.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            scrollView.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: reset.topAnchor, constant: -8),
            reset.trailingAnchor.constraint(equalTo: trailingAnchor),
            reset.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        buildList()
        refreshButtons()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func buildList() {
        var rows: [[NSView]] = []
        var previousGroup: String?
        for action in ShortcutAction.allCases {
            if previousGroup != action.group {
                let heading = NSTextField(labelWithString: action.group)
                heading.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
                heading.textColor = .secondaryLabelColor
                rows.append([heading, NSGridCell.emptyContentView])
                previousGroup = action.group
            }
            let label = NSTextField(labelWithString: action.title)
            let button = NSButton(title: "", target: self, action: #selector(selectShortcut(_:)))
            button.widthAnchor.constraint(equalToConstant: 130).isActive = true
            button.setAccessibilityLabel(action.title)
            button.toolTip = "Record a shortcut for \(action.title)"
            rows.append([label, button])
            buttons[action] = button
        }

        let grid = NSGridView(views: rows)
        grid.rowSpacing = 4
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .leading
        grid.column(at: 1).xPlacement = .trailing
        grid.yPlacement = .center
        grid.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: document.topAnchor, constant: 5),
            grid.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 4),
            grid.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -8),
        ])
        document.setFrameSize(NSSize(width: 440, height: ceil(grid.fittingSize.height) + 10))
        scrollView.documentView = document
    }

    override func layout() {
        super.layout()
        let width = scrollView.contentSize.width
        if width > 0, document.frame.width != width {
            document.setFrameSize(NSSize(width: width, height: document.frame.height))
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let oldWindow = window {
            finishRecording()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification,
                                                      object: oldWindow)
        }
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey),
                                                   name: NSWindow.didResignKeyNotification, object: newWindow)
        }
    }

    @objc private func windowResignedKey() {
        finishRecording()
    }

    @objc private func selectShortcut(_ sender: NSButton) {
        guard let action = buttons.first(where: { $0.value === sender })?.key else { return }
        let wasRecording = recordingAction == action
        finishRecording()
        guard !wasRecording else { return }
        recordingAction = action
        settings.setRecording(true)
        sender.title = "Type shortcut…"
        sender.setAccessibilityValue("Recording")
        switch action {
        case .quickPaste, .quickPasteAlternate:
            showMessage("Hold the new modifiers and press a number from 1 to 9. Escape cancels.")
        case .pinnedPaste:
            showMessage("Hold the new modifiers and press a letter. Escape cancels.")
        default:
            showMessage("Press the new shortcut. Escape cancels.")
        }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, self.window?.isKeyWindow == true else { return event }
            if event.isARepeat { return nil }
            let plainKey = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            if plainKey && event.keyCode == 53 {
                self.finishRecording()
                self.showMessage("Recording canceled.")
            } else if plainKey && event.keyCode == 48 {
                self.finishRecording()
                return event
            } else {
                do {
                    try self.settings.record(event, for: action)
                    self.finishRecording()
                    self.showMessage("\(action.title) is now \(self.settings.display(for: action)).")
                } catch {
                    self.showMessage(error.localizedDescription, isError: true)
                }
            }
            return nil
        }
    }

    private func finishRecording() {
        guard recordingAction != nil else { return }
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        recordingAction = nil
        settings.setRecording(false)
        refreshButtons()
        message.stringValue = "Select a shortcut to change it."
        message.textColor = .secondaryLabelColor
    }

    private func refreshButtons() {
        for (action, button) in buttons {
            let shortcut = settings.display(for: action)
            button.title = shortcut
            button.setAccessibilityValue(shortcut)
        }
    }

    private func showMessage(_ text: String, isError: Bool = false) {
        message.stringValue = text
        message.textColor = isError ? .systemRed : .secondaryLabelColor
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    @objc private func restoreDefaults() {
        finishRecording()
        do {
            try settings.reset()
            refreshButtons()
            showMessage("Default shortcuts restored.")
        } catch {
            showMessage(error.localizedDescription, isError: true)
        }
    }
}
