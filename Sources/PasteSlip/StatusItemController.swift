import AppKit
import PasteSlipCore

@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let popup: PopupController
    private let store: HistoryStore
    private let preferences: PreferencesWindowController
    private let onCaptureDisplay: () -> Void

    init(popup: PopupController, store: HistoryStore, preferences: PreferencesWindowController,
         onCaptureDisplay: @escaping () -> Void) {
        self.popup = popup
        self.store = store
        self.preferences = preferences
        self.onCaptureDisplay = onCaptureDisplay
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "PasteSlip")
                ?? NSImage(systemSymbolName: "paperclip", accessibilityDescription: "PasteSlip")
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            popup.statusButton = button
        }
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            popup.toggle(under: statusItem.button)
        }
    }

    private func showMenu() {
        let menu = NSMenu()

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let title = NSMenuItem(title: "PasteSlip \(version)", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open Clipboard History", action: #selector(openPopup), keyEquivalent: "")
        openItem.target = self
        ShortcutSettings.shared.apply(.openHistory, to: openItem)
        menu.addItem(openItem)

        let captureItem = NSMenuItem(title: "Capture Active Display", action: #selector(captureDisplay), keyEquivalent: "")
        captureItem.target = self
        ShortcutSettings.shared.apply(.captureDisplay, to: captureItem)
        menu.addItem(captureItem)

        let prefsItem = NSMenuItem(title: "Preferences…", action: #selector(openPreferences), keyEquivalent: "")
        prefsItem.target = self
        ShortcutSettings.shared.apply(.preferences, to: prefsItem)
        menu.addItem(prefsItem)
        menu.addItem(.separator())

        let clearUnpinned = NSMenuItem(title: "Clear Unpinned History", action: #selector(clearUnpinnedHistory), keyEquivalent: "")
        clearUnpinned.target = self
        menu.addItem(clearUnpinned)

        let clearAll = NSMenuItem(title: "Clear All History…", action: #selector(clearAllHistory), keyEquivalent: "")
        clearAll.target = self
        ShortcutSettings.shared.apply(.clearAll, to: clearAll)
        menu.addItem(clearAll)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit PasteSlip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        ShortcutSettings.shared.apply(.quit, to: quit)
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openPopup() {
        popup.show(under: statusItem.button)
    }

    @objc private func captureDisplay() {
        onCaptureDisplay()
    }

    @objc private func openPreferences() {
        preferences.show()
    }

    @objc private func clearUnpinnedHistory() {
        if !store.clearUnpinned() { popup.showDeletionFailure() }
    }

    @objc private func clearAllHistory() {
        popup.confirmClearAll()
    }
}
