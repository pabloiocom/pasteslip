import AppKit
import PasteSlipCore

/// The borderless, non-activating dropdown panel.
/// Non-activating is the trick: the app you were in keeps focus, so ⌘V lands
/// where you expect.
final class ClipPanel: NSPanel {
    weak var popup: PopupController?

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        performShortcut(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        // AppKit doesn't route every Option-only combination through menu
        // equivalents. Handle those key-downs before the search field types.
        if event.type == .keyDown, performShortcut(event) { return }
        super.sendEvent(event)
    }

    private func performShortcut(_ event: NSEvent) -> Bool {
        let shortcuts = ShortcutSettings.shared
        if let index = shortcuts.quickIndex(for: event) {
            popup?.choose(quickIndex: index)
            return true
        }
        if let letter = shortcuts.pinnedLetter(for: event), popup?.choosePinned(letter: letter) == true {
            return true
        }
        switch shortcuts.command(for: event) {
        case .markItem: popup?.toggleMarkedItem()
        case .pasteIntoChat:
            if !event.isARepeat { popup?.pasteSelectedIntoChat() }
        case .editImage: popup?.editSelectedImage()
        case .copyImageText: popup?.copySelectedImageText()
        case .togglePin: popup?.togglePinSelected()
        case .preferences: popup?.openPreferences()
        case .quit: NSApp.terminate(nil)
        case .deleteItem: popup?.deleteSelected()
        case .clearAll: popup?.confirmClearAll()
        default: return false
        }
        return true
    }
}

/// Table view whose selection follows the mouse, like a real menu.
final class HoverTableView: NSTableView {
    var menuForRow: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        return menuForRow?(index) ?? super.menu(for: event)
    }

    /// Focus must stay on the search field at all times — a stray click (e.g.
    /// on an empty row) must not steal typing/Return/Escape handling.
    override var acceptsFirstResponder: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hovered = row(at: point)
        guard hovered >= 0, hovered != selectedRow else { return }
        if delegate?.tableView?(self, shouldSelectRow: hovered) ?? true {
            selectRowIndexes([hovered], byExtendingSelection: false)
        }
    }
}

@MainActor
final class PopupController: NSObject {
    private enum Row {
        case item(ClipItem, quickIndex: Int?)
        case empty(String)
    }

    /// The popup is two lists: scrolling history on top, pins fixed in the
    /// bottom third. Selection is single and walks across both.
    private enum Pane {
        case history, pins
    }

    private let store: HistoryStore
    private let paster: Paster
    private let preferences: PreferencesWindowController

    private let panel: ClipPanel
    private let effect = PopupMaterialView(frame: .zero)
    private let titleLabel = NSTextField(labelWithString: "PasteSlip")
    private let searchField = NSSearchField()
    private let tableView = HoverTableView()
    private let scrollView = NSScrollView()

    private let pinContainer = NSView()
    private let pinCaption = NSTextField(labelWithString: "")
    private let pinDivider = NSBox()
    private let pinTableView = HoverTableView()
    private let pinScrollView = NSScrollView()
    private var pinHeightConstraint: NSLayoutConstraint!

    private let previewPanel = ImagePreviewPanel()
    private var previewToken: UUID?

    private var historyRows: [Row] = []
    private var pinRows: [Row] = []
    private var activePane: Pane = .history
    private var isSyncingSelection = false
    private var thumbCache: [UUID: NSImage] = [:]
    private var previewCache: [UUID: NSImage] = [:]
    private var previousApp: NSRunningApplication?
    private var chatDestination: ChatDestination?
    private var lastHiddenAt = Date.distantPast

    /// Set by StatusItemController so the hotkey can also drop from the icon.
    weak var statusButton: NSStatusBarButton?

    private var editor: ScreenshotEditorController?
    private var selection = ClipSelection()
    private var combining = false
    private let selectionBar = SelectionBar()
    private var selectionBarHeight: NSLayoutConstraint!
    private lazy var combineButton = headerButton(symbol: "checklist", label: "Select multiple clips",
                                                  action: #selector(toggleCombineMode))
    private let panelWidth: CGFloat = 460
    private let headerHeight: CGFloat = 46
    /// The "PINNED" divider row above the pinned strip.
    private let pinHeaderHeight: CGFloat = 22
    /// Padding below the list — the only chrome under the panes.
    private var bottomInset: CGFloat { combining ? 49 : 8 }
    private var standardRowHeight = PopupAppearance.spacing.rowHeight

    init(store: HistoryStore, paster: Paster, preferences: PreferencesWindowController) {
        self.store = store
        self.paster = paster
        self.preferences = preferences
        self.panel = ClipPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 400),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()
        panel.popup = self
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(appearanceChanged),
                                               name: PopupAppearance.didChange, object: nil)
    }

    @objc private func appearanceChanged() {
        let height = PopupAppearance.spacing.rowHeight
        if standardRowHeight != height {
            standardRowHeight = height
            reloadIfVisible()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var isVisible: Bool { panel.isVisible }

    // MARK: - UI construction

    private func buildUI() {
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .utilityWindow
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self

        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        searchField.placeholderString = "Search clips and images"
        searchField.font = .systemFont(ofSize: 14)
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let preferencesButton = headerButton(symbol: "gearshape", label: "Preferences",
                                             action: #selector(openPreferences))
        let moreButton = headerButton(symbol: "ellipsis.circle", label: "More actions",
                                      action: #selector(showMoreActions(_:)))
        let actions = NSStackView(views: [combineButton, preferencesButton, moreButton])
        actions.spacing = 2
        actions.translatesAutoresizingMaskIntoConstraints = false

        configure(table: tableView, in: scrollView)
        configure(table: pinTableView, in: pinScrollView)

        tableView.menuForRow = { [weak self] row in self?.clipMenu(pane: .history, row: row) }
        pinTableView.menuForRow = { [weak self] row in self?.clipMenu(pane: .pins, row: row) }
        selectionBar.isHidden = true
        selectionBar.translatesAutoresizingMaskIntoConstraints = false
        selectionBar.stopCombining = { [weak self] in self?.toggleCombineMode() }
        selectionBar.clipTogether = { [weak self] in self?.clipMarkedItemsTogether() }
        selectionBar.remove = { [weak self] id in self?.mark(id) }
        effect.addSubview(selectionBar)
        selectionBarHeight = selectionBar.heightAnchor.constraint(equalToConstant: 0)

        // The pinned strip: a hairline labelled PINNED, then the pins.
        pinContainer.translatesAutoresizingMaskIntoConstraints = false
        pinCaption.attributedStringValue = NSAttributedString(
            string: "PINNED",
            attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.tertiaryLabelColor,
                .kern: 0.8,
            ]
        )
        pinCaption.translatesAutoresizingMaskIntoConstraints = false
        pinDivider.boxType = .separator
        pinDivider.translatesAutoresizingMaskIntoConstraints = false

        pinContainer.addSubview(pinCaption)
        pinContainer.addSubview(pinDivider)
        pinContainer.addSubview(pinScrollView)

        effect.addSubview(titleLabel)
        effect.addSubview(searchField)
        effect.addSubview(actions)
        effect.addSubview(scrollView)
        effect.addSubview(pinContainer)

        pinHeightConstraint = pinContainer.heightAnchor.constraint(equalToConstant: 0)

        // With nothing pinned the strip collapses to zero; the header inset
        // has to yield rather than demand a negative-height scroll view.
        let pinScrollTop = pinScrollView.topAnchor.constraint(
            equalTo: pinContainer.topAnchor, constant: pinHeaderHeight
        )
        pinScrollTop.priority = .defaultHigh

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 14),
            titleLabel.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),

            searchField.topAnchor.constraint(equalTo: effect.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 10),
            actions.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 6),
            actions.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            actions.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),
            searchField.heightAnchor.constraint(equalToConstant: 28),

            scrollView.topAnchor.constraint(equalTo: effect.topAnchor, constant: headerHeight),
            scrollView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: pinContainer.topAnchor),

            pinContainer.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            pinContainer.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            pinContainer.bottomAnchor.constraint(equalTo: selectionBar.topAnchor, constant: -8),
            selectionBar.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            selectionBar.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            selectionBar.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            selectionBarHeight,
            pinHeightConstraint,

            pinCaption.leadingAnchor.constraint(equalTo: pinContainer.leadingAnchor, constant: 14),
            pinCaption.topAnchor.constraint(equalTo: pinContainer.topAnchor, constant: 7),

            pinDivider.leadingAnchor.constraint(equalTo: pinCaption.trailingAnchor, constant: 8),
            pinDivider.trailingAnchor.constraint(equalTo: pinContainer.trailingAnchor, constant: -12),
            pinDivider.centerYAnchor.constraint(equalTo: pinCaption.centerYAnchor),

            pinScrollTop,
            pinScrollView.topAnchor.constraint(greaterThanOrEqualTo: pinContainer.topAnchor),
            pinScrollView.leadingAnchor.constraint(equalTo: pinContainer.leadingAnchor),
            pinScrollView.trailingAnchor.constraint(equalTo: pinContainer.trailingAnchor),
            pinScrollView.bottomAnchor.constraint(equalTo: pinContainer.bottomAnchor),
        ])

        // A scrolled row moves under the preview; the preview follows it.
        for pane in [scrollView, pinScrollView] {
            pane.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(paneScrolled),
                name: NSView.boundsDidChangeNotification, object: pane.contentView
            )
        }
    }

    private func headerButton(symbol: String, label: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
        let button = NSButton(image: image, target: self, action: action)
        button.bezelStyle = .toolbar
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = label
        button.setAccessibilityLabel(label)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 26),
            button.heightAnchor.constraint(equalToConstant: 28),
        ])
        return button
    }

    private func configure(table: HoverTableView, in scroll: NSScrollView) {
        table.headerView = nil
        table.rowSizeStyle = .custom
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.backgroundColor = .clear
        table.allowsMultipleSelection = false
        table.style = .inset
        table.target = self
        table.action = #selector(rowClicked(_:))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
    }

    // MARK: - Rows

    private func rebuildRows(query: String) {
        selection.retainExisting(in: store.items)
        updateSelectionBar()
        let results = store.search(query)
        let unpinned = results.filter { !$0.pinned }
        let pinned = results.filter { $0.pinned }

        var history: [Row] = unpinned.enumerated().map { offset, item in
            .item(item, quickIndex: offset < 9 ? offset : nil)
        }
        if history.isEmpty, pinned.isEmpty {
            history.append(.empty(store.items.isEmpty ? "Copy something to get started" : "No matches"))
        }

        historyRows = history
        pinRows = pinned.map { .item($0, quickIndex: nil) }

        tableView.reloadData()
        pinTableView.reloadData()
    }

    private func height(of row: Row) -> CGFloat {
        switch row {
        case .item(let item, _): return item.kind == .image || item.kind == .combined ? standardRowHeight + 28 : standardRowHeight
        case .empty: return 36
        }
    }

    /// Sizes both panes for `screen` and applies the pinned strip's height.
    @discardableResult
    private func applyPanes(on screen: NSScreen?) -> PopupLayout.Panes {
        let cap = (screen?.visibleFrame.height ?? 800) * 0.85
        let panes = PopupLayout.panes(
            historyContent: PopupLayout.insetTableHeight(rowHeights: historyRows.map(height(of:))),
            pinContent: PopupLayout.insetTableHeight(rowHeights: pinRows.map(height(of:))),
            headerHeight: headerHeight,
            dividerHeight: pinHeaderHeight,
            chrome: bottomInset,
            minRow: standardRowHeight,
            maxPanelHeight: cap
        )
        pinContainer.isHidden = panes.pinHeight <= 0
        pinHeightConstraint.constant = panes.pinHeight
        return panes
    }

    // MARK: - Show / hide

    func toggle(under button: NSStatusBarButton?) {
        if panel.isVisible {
            hide()
        } else {
            // A click on the status item first resigns key (which hides us),
            // then fires the button action — without this guard the panel
            // would instantly reopen.
            guard Date().timeIntervalSince(lastHiddenAt) > 0.25 else { return }
            show(under: button ?? statusButton)
        }
    }

    func show(under button: NSStatusBarButton?) {
        paster.cancelPendingPaste()
        if let editor {
            editor.showWindow(nil)
            return
        }
        previousApp = NSWorkspace.shared.frontmostApplication
        // Remember the original field before the popup's search field takes focus.
        let hasImages = store.items.contains { $0.kind == .image || $0.supportsChatPaste }
        chatDestination = hasImages ? paster.chatDestination(previousApp) : nil
        combining = false
        selection = ClipSelection()
        searchField.stringValue = ""
        rebuildRows(query: "")
        selectFirstItemRow()

        // One target screen for everything — height cap, anchor, and clamps —
        // or multi-monitor setups get a panel sized for one screen and placed
        // on another.
        let targetScreen: NSScreen?
        if let button, let buttonScreen = button.window?.screen {
            targetScreen = buttonScreen
        } else {
            targetScreen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
                ?? NSScreen.main
        }
        let visible = targetScreen?.visibleFrame ?? .zero
        let height = applyPanes(on: targetScreen).panelHeight

        // A status item macOS has not placed yet — or has hidden because the
        // menu bar is full — reports an off-screen frame. Anchoring to that
        // drops the popup in a corner, so fall back to the screen placement.
        let anchor: NSRect? = {
            guard let frame = button?.window?.frame,
                  let screenFrame = targetScreen?.frame,
                  screenFrame.intersects(frame)
            else { return nil }
            return frame
        }()

        var origin: NSPoint
        if let anchor {
            origin = NSPoint(x: anchor.minX, y: anchor.minY - height - 5)
        } else {
            origin = NSPoint(
                x: visible.midX - panelWidth / 2,
                y: visible.maxY - height - 8
            )
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - panelWidth - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - height)

        panel.setFrame(NSRect(x: origin.x, y: origin.y, width: panelWidth, height: height), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        updatePreview()
    }

    /// `stampReopenGuard` is set only when the hide came from losing key
    /// status (click-away, status-item click) — that is the one case where a
    /// follow-up toggle() must not instantly reopen. Explicit hides (Esc,
    /// choosing an item, hotkey toggle) leave reopening free.
    func hide(stampReopenGuard: Bool = false) {
        guard panel.isVisible else { return }
        if stampReopenGuard { lastHiddenAt = Date() }
        previewPanel.hide()
        previewToken = nil
        panel.orderOut(nil)
        chatDestination = nil
        thumbCache.removeAll()
        previewCache.removeAll()
    }

    /// Called on background clipboard captures: refresh, but keep the user's
    /// selection where it was instead of yanking it back to the top.
    func reloadIfVisible() {
        guard panel.isVisible else { return }
        let keepID = selectedItem?.id
        refilter(searchField.stringValue, keeping: keepID)
    }

    // MARK: - Data

    private func refilter(_ query: String, keeping id: UUID? = nil) {
        rebuildRows(query: query)
        if let id, let found = locate(id) {
            select(pane: found.pane, row: found.row)
        } else {
            selectFirstItemRow()
        }

        // Menus grow and shrink with their content; keep the top edge fixed.
        let panes = applyPanes(on: panel.screen)
        if panel.isVisible {
            var frame = panel.frame
            frame.origin.y += frame.height - panes.panelHeight
            frame.size.height = panes.panelHeight
            if let vis = panel.screen?.visibleFrame {
                frame.origin.y = min(max(frame.origin.y, vis.minY + 8), vis.maxY - panes.panelHeight)
            }
            panel.setFrame(frame, display: true)
        }
        updatePreview()
    }

    private func rows(in pane: Pane) -> [Row] {
        pane == .history ? historyRows : pinRows
    }

    private func table(for pane: Pane) -> HoverTableView {
        pane == .history ? tableView : pinTableView
    }

    private func scroll(for pane: Pane) -> NSScrollView {
        pane == .history ? scrollView : pinScrollView
    }

    private func locate(_ id: UUID) -> (pane: Pane, row: Int)? {
        for pane in [Pane.history, .pins] {
            if let row = rows(in: pane).firstIndex(where: {
                if case .item(let item, _) = $0 { return item.id == id } else { return false }
            }) {
                return (pane, row)
            }
        }
        return nil
    }

    /// One selection across two tables: selecting here always clears there.
    private func select(pane: Pane, row: Int) {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        activePane = pane
        let other = table(for: pane == .history ? .pins : .history)
        other.deselectAll(nil)
        let target = table(for: pane)
        target.selectRowIndexes([row], byExtendingSelection: false)
        target.scrollRowToVisible(row)
    }

    private func clearSelection() {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        tableView.deselectAll(nil)
        pinTableView.deselectAll(nil)
        activePane = .history
    }

    /// Select the first matching clip, preferring history over pins.
    private func selectFirstItemRow() {
        for pane in [Pane.history, .pins] {
            if let first = rows(in: pane).firstIndex(where: {
                if case .item = $0 { return true } else { return false }
            }) {
                select(pane: pane, row: first)
                return
            }
        }
        clearSelection()
    }

    private var selectedRowContent: Row? {
        let row = table(for: activePane).selectedRow
        let paneRows = rows(in: activePane)
        guard row >= 0, row < paneRows.count else { return nil }
        return paneRows[row]
    }

    private var selectedItem: ClipItem? {
        if case .item(let item, _)? = selectedRowContent { return item }
        return nil
    }

    // MARK: - Actions

    @objc private func rowClicked(_ sender: Any?) {
        guard let clicked = sender as? NSTableView else { return }
        let clickedPane: Pane = clicked === pinTableView ? .pins : .history
        let row = clicked.clickedRow
        let paneRows = rows(in: clickedPane)
        guard row >= 0, row < paneRows.count else { return }
        guard case .item(let item, _) = paneRows[row] else { return }
        if combining || NSApp.currentEvent?.modifierFlags.contains(.command) == true {
            mark(item.id)
        } else {
            choose(item: item)
        }
    }

    func chooseSelected() {
        if combining {
            clipMarkedItemsTogether()
        } else if let item = selectedItem {
            choose(item: item)
        }
    }

    private func pinShortcutMenu(for row: Int) -> NSMenu? {
        guard pinRows.indices.contains(row), case .item(let clip, _) = pinRows[row] else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let heading = menu.addItem(withTitle: "Shortcut Letter", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        for letter in HistoryStore.shortcutLetterPool.map(String.init) {
            let item = menu.addItem(withTitle: letter.uppercased(),
                                    action: #selector(changePinLetter(_:)), keyEquivalent: "")
            item.representedObject = clip.id
            item.target = self
            item.state = clip.shortcutLetter == letter ? .on : .off
            item.isEnabled = item.state == .on || store.item(withShortcutLetter: letter) == nil
        }
        return menu
    }

    @objc private func changePinLetter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              store.setShortcutLetter(sender.title, for: id) else { return }
        refilter(searchField.stringValue, keeping: id)
    }

    @objc private func showMoreActions(_ sender: NSButton) {
        let menu = NSMenu()
        let about = menu.addItem(withTitle: "About PasteSlip",
                                 action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        let clear = menu.addItem(withTitle: "Clear All History…",
                                 action: #selector(confirmClearAll), keyEquivalent: "")
        clear.target = self
        ShortcutSettings.shared.apply(.clearAll, to: clear)
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit PasteSlip",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        ShortcutSettings.shared.apply(.quit, to: quit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY - 4), in: sender)
        if panel.isKeyWindow { panel.makeFirstResponder(searchField) }
    }

    @objc private func showAbout() {
        hide()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    func choose(quickIndex: Int) {
        for row in historyRows {
            if case .item(let item, let qi) = row, qi == quickIndex {
                choose(item: item)
                return
            }
        }
    }

    /// Returns true when a pinned item carries that shortcut letter.
    @discardableResult
    func choosePinned(letter: String) -> Bool {
        guard let item = store.item(withShortcutLetter: letter) else { return false }
        choose(item: item)
        return true
    }

    private func choose(item: ClipItem) {
        if combining {
            mark(item.id)
            return
        }
        if item.supportsChatPaste, Paster.shouldPasteAsChat(previousApp) {
            performChatAction(for: item.id)
            return
        }
        paste([item])
    }

    func togglePinSelected() {
        guard let item = selectedItem else { return }
        store.togglePin(item.id)
        // The item just crossed panes; follow it there.
        refilter(searchField.stringValue, keeping: item.id)
    }

    func deleteSelected() {
        let pane = activePane
        let previousRow = table(for: pane).selectedRow
        guard let item = selectedItem else { return }
        guard store.delete(item.id) else {
            showDeletionFailure()
            restorePanel(keeping: item.id)
            return
        }
        thumbCache[item.id] = nil
        previewCache[item.id] = nil
        rebuildRows(query: searchField.stringValue)

        // Land on the neighbour that took its place, in the same pane if it
        // still has items — otherwise fall back to the first item anywhere.
        let itemRows = rows(in: pane).indices.filter {
            if case .item = rows(in: pane)[$0] { return true } else { return false }
        }
        if let target = itemRows.last(where: { $0 <= previousRow }) ?? itemRows.first {
            select(pane: pane, row: target)
        } else {
            selectFirstItemRow()
        }

        let panes = applyPanes(on: panel.screen)
        if panel.isVisible {
            var frame = panel.frame
            frame.origin.y += frame.height - panes.panelHeight
            frame.size.height = panes.panelHeight
            panel.setFrame(frame, display: true)
        }
        updatePreview()
    }

    @objc func openPreferences() {
        hide()
        preferences.show()
    }

    func showDeletionFailure() {
        let alert = NSAlert()
        alert.messageText = "Couldn’t delete clips"
        alert.informativeText = "Your history is unchanged. Check available disk space and try again."
        alert.runModal()
    }

    @objc func confirmClearAll() {
        hide()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Clear all clipboard history?"
        alert.informativeText = "This deletes every item, including pinned ones. This cannot be undone."
        alert.alertStyle = .warning
        // Cancel is the default (Return); the destructive action needs intent.
        alert.addButton(withTitle: "Cancel")
        let clearButton = alert.addButton(withTitle: "Clear All")
        clearButton.hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn {
            guard store.clearAll() else { return showDeletionFailure() }
            thumbCache.removeAll()
            previewCache.removeAll()
        }
    }

    /// ↑/↓ walk one list: history rows first, then the pinned strip, wrapping.
    private func moveSelection(by delta: Int) {
        var selectable: [(pane: Pane, row: Int)] = []
        for pane in [Pane.history, .pins] {
            let paneRows = rows(in: pane)
            selectable += paneRows.indices
                .filter { isSelectable(paneRows[$0]) }
                .map { (pane, $0) }
        }
        guard !selectable.isEmpty else { return }

        let current = table(for: activePane).selectedRow
        let position = selectable.firstIndex { $0.pane == activePane && $0.row == current } ?? -1
        var next = position + delta
        if next < 0 { next = selectable.count - 1 }
        if next >= selectable.count { next = 0 }
        let target = selectable[next]
        select(pane: target.pane, row: target.row)
        updatePreview()
    }

    private func isSelectable(_ row: Row) -> Bool {
        if case .item = row { return true }
        return false
    }

    // MARK: - Images

    /// Row thumbnails are downsampled to 280px max edge so holding dozens of
    /// full-page Retina screenshots stays instant and uses minimal memory.
    private static let thumbnailMaxPixelSize = 280
    /// Hover previews are capped at 1200px (2× Retina for the 525×575pt panel).
    nonisolated private static let previewMaxPixelSize = 1200

    private func cacheThumb(_ image: NSImage, for id: UUID) {
        if thumbCache.count > 120 { thumbCache.removeAll() }
        thumbCache[id] = image
    }

    private func cachePreview(_ image: NSImage, for id: UUID) {
        if previewCache.count > 12 { previewCache.removeAll() }
        previewCache[id] = image
    }

    private func thumbnail(for item: ClipItem) -> NSImage? {
        guard item.kind == .image, let url = store.imageURL(for: item) else { return nil }
        if let cached = thumbCache[item.id] { return cached }
        guard let cg = ClipboardImage.makeThumbnail(from: url, maxPixelSize: Self.thumbnailMaxPixelSize) else {
            return nil
        }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cacheThumb(image, for: item.id)
        return image
    }

    private func previewURL(for item: ClipItem) -> URL? {
        switch item.kind {
        case .image: return store.imageURL(for: item)
        case .file: return item.previewableFilePath.map { URL(fileURLWithPath: $0) }
        case .text, .combined: return nil
        }
    }

    /// Hovering (or arrowing onto) an image row opens the preview beside the
    /// popup. Decoding and downsampling happen off the main thread so huge
    /// full-page screenshots never stutter the list or bloat memory; a stale
    /// load is dropped when the selection moved on.
    private func updatePreview() {
        guard !combining, Settings.previewImagesOnHover, panel.isVisible,
              let item = selectedItem, item.hasVisualPreview,
              let url = previewURL(for: item)
        else {
            previewToken = nil
            previewPanel.hide()
            return
        }

        let key = item.id
        previewToken = key

        if let cached = previewCache[key] {
            showPreview(cached, for: item)
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image: NSImage?
            if ClipboardImage.isAnimated(at: url) {
                image = NSImage(contentsOf: url)
            } else if let cg = ClipboardImage.makeThumbnail(from: url, maxPixelSize: Self.previewMaxPixelSize) {
                image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            } else {
                image = NSImage(contentsOf: url)
            }
            DispatchQueue.main.async {
                guard let self, let image, self.previewToken == key, self.panel.isVisible,
                      let item = self.selectedItem, item.id == key else { return }
                self.cachePreview(image, for: key)
                self.showPreview(image, for: item)
            }
        }
    }

    private func showPreview(_ image: NSImage, for item: ClipItem) {
        guard let anchor = selectedRowScreenRect() else {
            previewPanel.hide()
            return
        }
        previewPanel.show(
            image: image,
            caption: caption(for: item, image: image),
            key: item.id,
            anchor: anchor,
            popup: panel.frame,
            screen: panel.screen
        )
    }

    private func caption(for item: ClipItem, image: NSImage) -> String {
        switch item.kind {
        case .image:
            return ClipItem.previewCaption(title: item.label ?? "Image",
                                           bytes: item.byteSize,
                                           sourceApp: item.sourceApp)
        case .file:
            let path = item.previewableFilePath ?? item.text
            let name = (path as NSString).lastPathComponent
            let dims = ClipboardImage.pixelSize(at: URL(fileURLWithPath: path))
            let pixels = dims.map { "\($0.width)×\($0.height)" }
                ?? "\(Int(image.size.width.rounded()))×\(Int(image.size.height.rounded()))"
            let bytes = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int
            return ClipItem.previewCaption(title: "\(name)  ·  \(pixels)",
                                           bytes: bytes,
                                           sourceApp: item.sourceApp)
        case .text, .combined:
            return ""
        }
    }

    /// The selected row in screen coordinates, or nil when it is scrolled out
    /// of its pane (the preview has nothing to point at then).
    private func selectedRowScreenRect() -> NSRect? {
        let paneTable = table(for: activePane)
        let row = paneTable.selectedRow
        guard row >= 0 else { return nil }
        effect.layoutSubtreeIfNeeded()
        let rowRect = paneTable.rect(ofRow: row)
        let visible = scroll(for: activePane).documentVisibleRect
        guard rowRect.intersects(visible) else { return nil }
        let inWindow = paneTable.convert(rowRect.intersection(visible), to: nil)
        return panel.convertToScreen(inWindow)
    }

    @objc private func paneScrolled() {
        guard previewPanel.isVisible else { return }
        guard let anchor = selectedRowScreenRect() else {
            previewPanel.hide()
            return
        }
        previewPanel.reposition(anchor: anchor, popup: panel.frame, screen: panel.screen)
    }
}

// MARK: - Table view

extension PopupController: NSTableViewDataSource, NSTableViewDelegate {
    private func pane(of tableView: NSTableView) -> Pane {
        tableView === pinTableView ? .pins : .history
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows(in: pane(of: tableView)).count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = tableView.makeView(withIdentifier: PaletteSelectionRow.reuseID, owner: self) as? PaletteSelectionRow
            ?? PaletteSelectionRow(frame: .zero)
        view.identifier = PaletteSelectionRow.reuseID
        return view
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let paneRows = rows(in: pane(of: tableView))
        guard row < paneRows.count else { return standardRowHeight }
        return height(of: paneRows[row])
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        let paneRows = rows(in: pane(of: tableView))
        guard row < paneRows.count else { return false }
        return isSelectable(paneRows[row])
    }

    /// Hover and clicks land in one table at a time; the other must let go so
    /// there is never more than one highlighted row on screen.
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection,
              let changed = notification.object as? NSTableView,
              changed.selectedRow >= 0
        else { return }

        isSyncingSelection = true
        activePane = pane(of: changed)
        table(for: activePane == .history ? .pins : .history).deselectAll(nil)
        isSyncingSelection = false
        updatePreview()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let paneRows = rows(in: pane(of: tableView))
        guard row < paneRows.count else { return nil }
        switch paneRows[row] {
        case .item(let item, let quickIndex):
            let cell = menuRowCell(for: tableView)
            let shortcut: String?
            if let quickIndex {
                shortcut = ShortcutSettings.shared.display(for: .quickPaste, suffix: String(quickIndex + 1))
            } else if let letter = item.shortcutLetter {
                shortcut = ShortcutSettings.shared.display(for: .pinnedPaste, suffix: letter.uppercased())
            } else {
                shortcut = nil
            }
            let text = store.recognizedText(for: item.id)
            let query = searchField.stringValue
            var detail: String?
            if item.kind == .image {
                if let text {
                    // Keep separate lines of a screenshot legible in a single-row preview.
                    detail = store.recognizedLine(for: item.id, matching: query)
                        ?? String(text.prefix(180).prefix(while: { !$0.isNewline }))
                } else if store.imageTextStatus(for: item.id) == .pending {
                    detail = "Reading text…"
                }
            }
            var title = item.preview
            var imageItem = item
            if let parts = item.parts {
                title = "\(parts.count) clips together"
                imageItem = parts.first(where: { $0.kind == .image }) ?? item
                // The thumbnail already identifies the image. Reserve the subtitle for
                // the selected text and keep the full sequence in the row's tooltip.
                if imageItem.kind == .image, !item.text.isEmpty {
                    detail = ClipItem.collapse(String(item.text.prefix(200)).replacingOccurrences(of: "\n", with: "  ·  "))
                } else {
                    detail = item.preview
                }
            }
            let chatTitle = !combining && item.supportsChatPaste
                ? (chatDestination != nil ? "Paste into chat" : "Copy in parts…") : nil
            cell.configure(item: item, title: title, subtitle: detail,
                           shortcut: combining ? nil : shortcut, image: thumbnail(for: imageItem),
                           combining: combining, number: selection.ids.firstIndex(of: item.id).map { $0 + 1 },
                           hasText: text != nil, chatTitle: chatTitle)
            cell.edit = { [weak self] in self?.editImage(item) }
            cell.copyText = { [weak self] in self?.copyImageText(item) }
            if chatTitle != nil {
                cell.chatAction = { [weak self, id = item.id] in self?.performChatAction(for: id) }
            }
            return cell
        case .empty(let message):
            let cell = menuRowCell(for: tableView)
            cell.configure(item: nil, title: message)
            return cell
        }
    }

    private func menuRowCell(for tableView: NSTableView) -> MenuRowCell {
        tableView.makeView(withIdentifier: MenuRowCell.identifier, owner: self) as? MenuRowCell
            ?? {
                let view = MenuRowCell(frame: .zero)
                view.identifier = MenuRowCell.identifier
                return view
            }()
    }
}

// MARK: - Search field

extension PopupController: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        refilter(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Holding Return to join clips must never paste the new row.
            if NSApp.currentEvent?.type != .keyDown || NSApp.currentEvent?.isARepeat != true {
                chooseSelected()
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if !searchField.stringValue.isEmpty {
                searchField.stringValue = ""
                refilter("")
            } else if combining {
                toggleCombineMode()
            } else {
                hide()
            }
            return true
        default:
            return false
        }
    }
}

// MARK: - Window delegate

extension PopupController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        hide(stampReopenGuard: true)
    }
}

// MARK: - Ordered multi-clip paste and contextual image actions

extension PopupController {
    func recognitionUpdated(for id: UUID) {
        guard panel.isVisible else { return }
        if !searchField.stringValue.isEmpty {
            reloadIfVisible()
        } else if let location = locate(id) {
            table(for: location.pane).reloadData(forRowIndexes: [location.row], columnIndexes: [0])
        }
    }

    private func updateSelectionBar() {
        let shortcut = ShortcutSettings.shared.display(for: .markItem)
        combineButton.toolTip = combining ? "Cancel selection" : "Select multiple clips  \(shortcut)"
        combineButton.contentTintColor = combining ? PopupAppearance.selectionColor : .secondaryLabelColor
        combineButton.setAccessibilityValue(combining ? "On" : "Off")
        selectionBar.isHidden = !combining
        selectionBarHeight.constant = combining ? 41 : 0
        if combining { selectionBar.update(selection.items(in: store.items)) }
    }

    @objc func toggleCombineMode() {
        combining.toggle()
        selection = ClipSelection()
        refilter(searchField.stringValue, keeping: selectedItem?.id)
        panel.makeFirstResponder(searchField)
    }

    func toggleMarkedItem() {
        if let item = selectedItem { mark(item.id) }
    }

    private func mark(_ id: UUID) {
        guard let item = store.items.first(where: { $0.id == id }) else { return }
        if let firstID = selection.ids.first, let first = store.items.first(where: { $0.id == firstID }),
           (first.flattened.first?.kind == .file) != (item.flattened.first?.kind == .file) {
            showFailure(CombinedPaste.Failure.mixedFiles)
            return
        }
        combining = true
        selection.toggle(id)
        refilter(searchField.stringValue, keeping: id)
        panel.makeFirstResponder(searchField)
    }

    private func clipMarkedItemsTogether() {
        let clips = selection.items(in: store.items)
        guard clips.count >= 2, clips.count == selection.ids.count else {
            NSSound.beep()
            reloadIfVisible()
            return
        }
        do {
            // Validate rich data first. A failed save leaves the selection and
            // the clipboard intact. A failed copy still leaves a usable row.
            let prepared = try CombinedPaste(items: clips, store: store)
            let result = try store.clipTogether(clips)
            combining = false
            selection = ClipSelection()
            searchField.stringValue = ""
            refilter("", keeping: result.id)
            panel.makeFirstResponder(searchField)
            do {
                try paster.copy(prepared)
            } catch {
                showFailure(NSError(domain: "PasteSlip", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Saved in history. Select the new clip to retry copying it."
                ]))
            }
        } catch { showFailure(error) }
    }

    private func paste(_ clips: [ClipItem]) {
        do {
            try paster.paste(clips, from: store, previousApp: previousApp)
            hide()
            if clips.count == 1 { store.touch(clips[0].id) }
        } catch { showFailure(error) }
    }

    func pasteSelectedIntoChat() {
        guard !combining, let item = selectedItem, item.supportsChatPaste else { NSSound.beep(); return }
        performChatAction(for: item.id)
    }

    private func performChatAction(for id: UUID) {
        guard !combining, let item = store.items.first(where: { $0.id == id }), item.supportsChatPaste else { return }
        guard let chatDestination else {
            // Without direct paste, each menu choice copies only the requested
            // part and returns focus to the destination for a manual paste.
            guard let found = locate(id) else { return }
            select(pane: found.pane, row: found.row)
            let target = table(for: found.pane)
            let rect = target.rect(ofRow: found.row)
            let menu = NSMenu()
            addCopyParts(of: item, to: menu)
            menu.popUp(positioning: menu.items.first, at: NSPoint(x: rect.midX, y: rect.midY), in: target)
            return
        }
        do {
            try paster.pasteIntoChat(item, from: store, destination: chatDestination) { [weak self] error in
                // A cancelled sequence may mean the user switched destinations.
                // Never activate PasteSlip or reclaim focus from their new window.
                guard let self else { return }
                NSSound.beep()
                NSAccessibility.post(element: self.panel, notification: .announcementRequested, userInfo: [
                    .announcement: error.localizedDescription,
                    .priority: NSAccessibilityPriorityLevel.high.rawValue
                ])
            }
            hide()
            store.touch(id)
        } catch { showFailure(error) }
    }

    private func addCopyParts(of item: ClipItem, to menu: NSMenu) {
        func add(_ title: String, imageNumber: Int) {
            let option = menu.addItem(withTitle: title, action: #selector(copyChatPart(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = item.id
            option.tag = imageNumber
        }
        if !item.text.isEmpty { add("Copy text", imageNumber: 0) }
        var imageNumber = 0
        for part in item.flattened where part.kind == .image {
            imageNumber += 1
            add("Copy image \(imageNumber)", imageNumber: imageNumber)
        }
    }

    @objc private func copyChatPart(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let item = store.items.first(where: { $0.id == id }), item.supportsChatPaste else { return }
        do {
            let index = sender.tag == 0 ? nil : sender.tag - 1
            try paster.copyChatPart(item, imageIndex: index, from: store)
            hide()
            store.touch(id)
        } catch { showFailure(error) }
    }

    @objc private func chatFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { performChatAction(for: id) }
    }

    private func showFailure(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
        restorePanel(keeping: selectedItem?.id)
    }

    private func restorePanel(keeping id: UUID?) {
        refilter(searchField.stringValue, keeping: id)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        reloadIfVisible()
    }

    private func clipMenu(pane: Pane, row: Int) -> NSMenu? {
        let clips = rows(in: pane)
        guard clips.indices.contains(row), case .item(let item, _) = clips[row] else { return nil }
        select(pane: pane, row: row)
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ shortcut: ShortcutAction) {
            let option = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            option.target = self
            option.representedObject = item.id
            ShortcutSettings.shared.apply(shortcut, to: option)
        }
        add(selection.ids.contains(item.id) ? "Remove from Selection" : "Add to Selection",
            #selector(markFromMenu(_:)), .markItem)
        if !combining, item.supportsChatPaste {
            menu.addItem(.separator())
            if chatDestination != nil {
                add("Paste into chat", #selector(chatFromMenu(_:)), .pasteIntoChat)
            }
            addCopyParts(of: item, to: menu)
        }
        if item.kind == .image {
            add("Crop or Redact…", #selector(editFromMenu(_:)), .editImage)
            if store.recognizedText(for: item.id) != nil {
                add("Copy Text from Image", #selector(copyFromMenu(_:)), .copyImageText)
            }
        }
        if pane == .pins, let letters = pinShortcutMenu(for: row) {
            let entry = menu.addItem(withTitle: "Shortcut Letter", action: nil, keyEquivalent: "")
            entry.submenu = letters
        }
        return menu
    }

    @objc private func markFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { mark(id) }
    }

    @objc private func editFromMenu(_ sender: NSMenuItem) {
        if let item = store.items.first(where: { $0.id == sender.representedObject as? UUID }) { editImage(item) }
    }

    @objc private func copyFromMenu(_ sender: NSMenuItem) {
        if let item = store.items.first(where: { $0.id == sender.representedObject as? UUID }) { copyImageText(item) }
    }

    func copySelectedImageText() {
        if let item = selectedItem { copyImageText(item) }
    }

    private func copyImageText(_ item: ClipItem) {
        guard let text = store.recognizedText(for: item.id) else { NSSound.beep(); return }
        do {
            try paster.copyText(text)
            hide()
        } catch { showFailure(error) }
    }

    func editSelectedImage() {
        if let item = selectedItem, item.kind == .image { editImage(item) }
    }

    private func editImage(_ item: ClipItem) {
        guard editor == nil, let data = store.imageData(for: item), let image = NSImage(data: data)
        else { showFailure(CombinedPaste.Failure.missingImage); return }
        hide()
        let controller = ScreenshotEditorController(image: image, onApply: { [weak self] png in
            guard let self else { return }
            self.editor = nil
            do {
                let edited = try self.store.addEditedImage(png, original: item.id)
                self.selection.replace(item.id, with: edited.id)
                self.searchField.stringValue = ""
                self.restorePanel(keeping: edited.id)
            } catch { self.showFailure(error) }
        }, onCancel: { [weak self] in
            self?.editor = nil
            self?.restorePanel(keeping: item.id)
        })
        editor = controller
        controller.showWindow(nil)
    }
}
