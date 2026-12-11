import AppKit
import Carbon.HIToolbox
import PasteSlipCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: HistoryStore!
    private let watcher = ClipboardWatcher()
    private var paster: Paster!
    private var popup: PopupController!
    private var preferences: PreferencesWindowController!
    private let hotkey = HotKeyManager()
    private var statusController: StatusItemController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateIfAlreadyRunning()
        Settings.registerDefaults()
        PopupAppearance.applyMode()

        let supportDir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PasteSlip", isDirectory: true)
        store = HistoryStore(directory: supportDir, maxItems: Settings.maxItems)
        store.load()

        paster = Paster(watcher: watcher)
        preferences = PreferencesWindowController(store: store)
        popup = PopupController(store: store, paster: paster, preferences: preferences)

        store.startImageTextRecognition { [weak self] id in
            self?.popup.recognitionUpdated(for: id)
        }

        watcher.onCapture = { [weak self] content, sourceApp in
            guard let self else { return }
            self.store.add(content, sourceApp: sourceApp)
            self.popup.reloadIfVisible()
        }
        watcher.start()

        hotkey.onPress = { [weak self] action in
            switch action {
            case .openHistory: self?.popup.toggle(under: nil)
            case .captureDisplay: self?.captureDisplay()
            default: break
            }
        }
        ShortcutSettings.shared.installGlobals = { [weak self] bindings in try self?.hotkey.update(bindings) }
        ShortcutSettings.shared.activateGlobals()
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged),
                                               name: ShortcutSettings.didChange, object: nil)

        statusController = StatusItemController(popup: popup, store: store, preferences: preferences) { [weak self] in
            self?.captureDisplay()
        }
        buildMainMenu()
    }

    private func captureDisplay() {
        ScreenCapturer.captureActiveDisplay { [weak self] in self?.watcher.checkNow() }
    }

    @objc private func shortcutsChanged() {
        buildMainMenu()
        popup.reloadIfVisible()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { popup.show(under: popup.statusButton) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.save()
    }

    /// A hidden main menu still routes key equivalents (⌘A/⌘C/⌘V/⌘X/⌘Z in the
    /// search field would be dead without it — accessory apps get no menu bar).
    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let quit = appMenu.addItem(withTitle: "Quit PasteSlip",
                                   action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        ShortcutSettings.shared.apply(.quit, to: quit)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    private func terminateIfAlreadyRunning() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if !others.isEmpty {
            NSLog("PasteSlip: another instance is running, exiting")
            NSApp.terminate(nil)
        }
    }
}
