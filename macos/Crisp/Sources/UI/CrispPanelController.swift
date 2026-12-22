import AppKit
import Carbon

final class CrispPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CrispPanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSTextFieldDelegate {
    let panel: CrispPanel
    private let monitor: ClipboardMonitor
    var onOpenSettings: (() -> Void)?

    private let rootEffectView = NSVisualEffectView()
    private let searchField = NSTextField()
    private let telemetryLabel = NSTextField(labelWithString: "0.05 ms")
    private let togglePreviewButton = NSButton()
    private let filterStack = NSStackView()
    private var filterButtons: [NSButton] = []

    private let listContainer = NSView()
    private let tableScrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyStateLabel = NSTextField(labelWithString: "No matching clipboard items")
    private let previewPane = PreviewPaneView()
    private let footerLabel = NSTextField(labelWithString: "")

    private var items: [CrispSummary] = []
    private var currentFilter: CrispFilterTab = .all
    private var previousApp: NSRunningApplication?
    private var keyMonitor: Any?
    private var isPreviewVisible: Bool {
        didSet {
            UserDefaults.standard.set(isPreviewVisible, forKey: "CrispPreviewVisible")
            applyLayoutMode(animated: true)
        }
    }

    private var listWidthConstraint: NSLayoutConstraint!
    private var previewWidthConstraint: NSLayoutConstraint!

    private static let dualPaneWidth: CGFloat = 900
    private static let compactWidth: CGFloat = 430
    private static let panelHeight: CGFloat = 560

    init(monitor: ClipboardMonitor) {
        self.monitor = monitor
        let savedPreview = UserDefaults.standard.object(forKey: "CrispPreviewVisible") as? Bool ?? true
        self.isPreviewVisible = savedPreview

        let initialWidth = savedPreview ? Self.dualPaneWidth : Self.compactWidth
        self.panel = CrispPanel(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: Self.panelHeight),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        configurePanel()
        buildHierarchy()
        installKeyboardMonitor()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleClipboardIngested),
            name: ClipboardMonitor.didIngestNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePanelResignedKey),
            name: NSWindow.didResignKeyNotification,
            object: panel
        )
    }

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
    }

    private func buildHierarchy() {
        rootEffectView.frame = NSRect(
            x: 0,
            y: 0,
            width: isPreviewVisible ? Self.dualPaneWidth : Self.compactWidth,
            height: Self.panelHeight
        )
        rootEffectView.autoresizingMask = [.width, .height]
        rootEffectView.material = .popover
        rootEffectView.blendingMode = .behindWindow
        rootEffectView.state = .active
        rootEffectView.wantsLayer = true
        rootEffectView.layer?.cornerRadius = 14
        rootEffectView.layer?.masksToBounds = true
        rootEffectView.layer?.borderWidth = 1
        rootEffectView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        panel.contentView = rootEffectView

        // Top Search Pill Container
        let searchPill = NSView()
        searchPill.translatesAutoresizingMaskIntoConstraints = false
        searchPill.wantsLayer = true
        searchPill.layer?.cornerRadius = 9
        searchPill.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.65).cgColor
        searchPill.layer?.borderWidth = 1
        searchPill.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor

        let searchIcon = NSImageView()
        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderAttributedString = NSAttributedString(
            string: "Search text, code, files, or text inside screenshots…",
            attributes: [
                .foregroundColor: NSColor.secondaryLabelColor,
                .font: NSFont.systemFont(ofSize: 14, weight: .regular)
            ]
        )
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 14, weight: .regular)
        searchField.textColor = .labelColor
        searchField.delegate = self

        telemetryLabel.translatesAutoresizingMaskIntoConstraints = false
        telemetryLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        telemetryLabel.textColor = .secondaryLabelColor
        telemetryLabel.alignment = .right

        togglePreviewButton.translatesAutoresizingMaskIntoConstraints = false
        togglePreviewButton.bezelStyle = .texturedRounded
        togglePreviewButton.isBordered = false
        togglePreviewButton.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Toggle Preview")
        togglePreviewButton.contentTintColor = isPreviewVisible ? .controlAccentColor : .secondaryLabelColor
        togglePreviewButton.toolTip = "Toggle Inspector Preview (⌘\\)"
        togglePreviewButton.target = self
        togglePreviewButton.action = #selector(togglePreviewPane)

        // Filter Pills Bar
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterStack.orientation = .horizontal
        filterStack.spacing = 6
        filterStack.alignment = .centerY

        for tab in CrispFilterTab.allCases {
            let btn = NSButton()
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.bezelStyle = .recessed
            btn.setButtonType(.pushOnPushOff)
            btn.controlSize = .small
            btn.font = .systemFont(ofSize: 11, weight: .medium)
            btn.title = tab.title
            btn.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
            btn.imagePosition = .imageLeading
            btn.tag = Int(tab.rawValue)
            btn.target = self
            btn.action = #selector(handleFilterButton(_:))
            filterButtons.append(btn)
            filterStack.addArrangedSubview(btn)
        }
        updateFilterButtonStates()

        let topSeparator = NSBox()
        topSeparator.boxType = .separator
        topSeparator.translatesAutoresizingMaskIntoConstraints = false

        // Left Virtualized Table
        listContainer.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: ClipboardCellView.identifier)
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleRowDoubleClick)

        tableScrollView.translatesAutoresizingMaskIntoConstraints = false
        tableScrollView.drawsBackground = false
        tableScrollView.hasVerticalScroller = true
        tableScrollView.autohidesScrollers = true
        tableScrollView.documentView = tableView

        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateLabel.font = .systemFont(ofSize: 13, weight: .medium)
        emptyStateLabel.textColor = .tertiaryLabelColor
        emptyStateLabel.isHidden = true

        listContainer.addSubview(tableScrollView)
        listContainer.addSubview(emptyStateLabel)

        // Right Preview Pane
        previewPane.translatesAutoresizingMaskIntoConstraints = false
        previewPane.onPasteRequested = { [weak self] in
            self?.pasteSelected(mode: .standard)
        }
        previewPane.onCopySecondaryRequested = { [weak self] in
            self?.copySecondarySelected()
        }
        previewPane.onTogglePinRequested = { [weak self] in
            self?.togglePinSelected()
        }
        previewPane.onRevealInFinderRequested = { [weak self] in
            self?.revealSelectedInFinder()
        }

        // Bottom Keyboard Hint Footer
        let bottomSeparator = NSBox()
        bottomSeparator.boxType = .separator
        bottomSeparator.translatesAutoresizingMaskIntoConstraints = false

        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        footerLabel.font = .systemFont(ofSize: 11, weight: .regular)
        footerLabel.textColor = .tertiaryLabelColor
        footerLabel.lineBreakMode = .byTruncatingTail
        resetFooterHints()

        rootEffectView.addSubview(searchPill)
        searchPill.addSubview(searchIcon)
        searchPill.addSubview(searchField)
        searchPill.addSubview(telemetryLabel)
        rootEffectView.addSubview(togglePreviewButton)
        rootEffectView.addSubview(filterStack)
        rootEffectView.addSubview(topSeparator)
        rootEffectView.addSubview(listContainer)
        rootEffectView.addSubview(previewPane)
        rootEffectView.addSubview(bottomSeparator)
        rootEffectView.addSubview(footerLabel)

        listWidthConstraint = listContainer.widthAnchor.constraint(equalToConstant: 420)
        previewWidthConstraint = previewPane.widthAnchor.constraint(
            equalToConstant: isPreviewVisible ? (Self.dualPaneWidth - 420) : 0
        )
        previewPane.isHidden = !isPreviewVisible

        let heightPin = rootEffectView.heightAnchor.constraint(equalToConstant: Self.panelHeight)
        heightPin.priority = .required

        NSLayoutConstraint.activate([
            heightPin,
            searchPill.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor, constant: 12),
            searchPill.trailingAnchor.constraint(equalTo: togglePreviewButton.leadingAnchor, constant: -8),
            searchPill.topAnchor.constraint(equalTo: rootEffectView.topAnchor, constant: 10),
            searchPill.heightAnchor.constraint(equalToConstant: 32),

            searchIcon.leadingAnchor.constraint(equalTo: searchPill.leadingAnchor, constant: 10),
            searchIcon.centerYAnchor.constraint(equalTo: searchPill.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 16),
            searchIcon.heightAnchor.constraint(equalToConstant: 16),

            togglePreviewButton.trailingAnchor.constraint(equalTo: rootEffectView.trailingAnchor, constant: -12),
            togglePreviewButton.centerYAnchor.constraint(equalTo: searchPill.centerYAnchor),
            togglePreviewButton.widthAnchor.constraint(equalToConstant: 26),
            togglePreviewButton.heightAnchor.constraint(equalToConstant: 24),

            telemetryLabel.trailingAnchor.constraint(equalTo: searchPill.trailingAnchor, constant: -10),
            telemetryLabel.centerYAnchor.constraint(equalTo: searchPill.centerYAnchor),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: telemetryLabel.leadingAnchor, constant: -8),
            searchField.centerYAnchor.constraint(equalTo: searchPill.centerYAnchor),

            filterStack.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor, constant: 14),
            filterStack.topAnchor.constraint(equalTo: searchPill.bottomAnchor, constant: 8),
            filterStack.heightAnchor.constraint(equalToConstant: 22),

            topSeparator.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor),
            topSeparator.trailingAnchor.constraint(equalTo: rootEffectView.trailingAnchor),
            topSeparator.topAnchor.constraint(equalTo: filterStack.bottomAnchor, constant: 8),

            listContainer.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor),
            listContainer.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            listContainer.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            listWidthConstraint,

            tableScrollView.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor),
            tableScrollView.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor),
            tableScrollView.topAnchor.constraint(equalTo: listContainer.topAnchor, constant: 4),
            tableScrollView.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor, constant: -4),

            emptyStateLabel.centerXAnchor.constraint(equalTo: listContainer.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: listContainer.centerYAnchor),

            previewPane.leadingAnchor.constraint(equalTo: listContainer.trailingAnchor),
            previewPane.trailingAnchor.constraint(equalTo: rootEffectView.trailingAnchor),
            previewPane.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            previewPane.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            previewWidthConstraint,

            bottomSeparator.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: rootEffectView.trailingAnchor),
            bottomSeparator.bottomAnchor.constraint(equalTo: rootEffectView.bottomAnchor, constant: -28),

            footerLabel.leadingAnchor.constraint(equalTo: rootEffectView.leadingAnchor, constant: 16),
            footerLabel.trailingAnchor.constraint(equalTo: rootEffectView.trailingAnchor, constant: -16),
            footerLabel.centerYAnchor.constraint(equalTo: rootEffectView.bottomAnchor, constant: -14)
        ])
    }

    // MARK: - Show / Hide / Toggle

    func toggle() {
        if panel.isVisible && panel.isKeyWindow {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        reloadResults(preserveSelection: false)
        centerPanelOnActiveScreen()

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        if let editor = searchField.currentEditor() {
            editor.selectedRange = NSRange(location: 0, length: searchField.stringValue.count)
        }
    }

    func hide() {
        panel.orderOut(nil)
    }

    private func centerPanelOnActiveScreen() {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let targetScreen = screen else { return }

        let visible = targetScreen.visibleFrame
        let width = isPreviewVisible ? Self.dualPaneWidth : Self.compactWidth
        let x = visible.midX - (width / 2.0)
        let y = visible.minY + (visible.height * 0.56) - (Self.panelHeight / 2.0)
        panel.setFrame(NSRect(x: round(x), y: round(y), width: width, height: Self.panelHeight), display: true)
    }

    private func applyLayoutMode(animated: Bool) {
        togglePreviewButton.contentTintColor = isPreviewVisible ? .controlAccentColor : .secondaryLabelColor
        let targetWidth = isPreviewVisible ? Self.dualPaneWidth : Self.compactWidth
        let listW: CGFloat = isPreviewVisible ? 420 : Self.compactWidth
        listWidthConstraint.constant = listW
        previewWidthConstraint.constant = isPreviewVisible ? (Self.dualPaneWidth - 420) : 0
        previewPane.isHidden = !isPreviewVisible

        var frame = panel.frame
        let centerX = frame.midX
        frame.size.width = targetWidth
        frame.origin.x = round(centerX - targetWidth / 2.0)
        panel.setFrame(frame, display: true, animate: animated)
    }

    // MARK: - Search & Data Reload

    func reloadResults(preserveSelection: Bool) {
        let prevSelectedID: Int64? = preserveSelection ? selectedItem?.id : nil
        let query = searchField.stringValue
        let resp = CrispCoreBridge.shared.search(query: query, filter: currentFilter, limit: 150)
        items = resp.items

        let ms = Double(resp.elapsed_micros) / 1000.0
        telemetryLabel.stringValue = String(format: "%.2f ms · %d", ms, resp.total_matched)
        emptyStateLabel.isHidden = !items.isEmpty

        tableView.reloadData()

        if items.isEmpty {
            previewPane.display(summary: nil)
            return
        }

        var targetRow = 0
        if let prevID = prevSelectedID,
           let idx = items.firstIndex(where: { $0.id == prevID }) {
            targetRow = idx
        }

        tableView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
        tableView.scrollRowToVisible(targetRow)
        previewPane.display(summary: items[targetRow])
    }

    private var selectedItem: CrispSummary? {
        let row = tableView.selectedRow
        guard row >= 0 && row < items.count else { return nil }
        return items[row]
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < items.count else { return 60 }
        return ClipboardCellView.rowHeight(for: items[row])
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        CrispTableRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < items.count else { return nil }
        let cell: ClipboardCellView
        if let reused = tableView.makeView(withIdentifier: ClipboardCellView.identifier, owner: self) as? ClipboardCellView {
            cell = reused
        } else {
            cell = ClipboardCellView(frame: .zero)
            cell.identifier = ClipboardCellView.identifier
        }
        cell.configure(with: items[row], rowIndex: row)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        previewPane.display(summary: selectedItem)
    }

    // MARK: - NSTextFieldDelegate (Search Box Command Interception)

    func controlTextDidChange(_ obj: Notification) {
        reloadResults(preserveSelection: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(delta: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(delta: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            pasteSelected(mode: flags.contains(.shift) ? .plainTextOnly : .standard)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if !searchField.stringValue.isEmpty {
                searchField.stringValue = ""
                reloadResults(preserveSelection: false)
            } else {
                hide()
            }
            return true
        case #selector(NSResponder.insertTab(_:)):
            cycleFilter(delta: 1)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            cycleFilter(delta: -1)
            return true
        default:
            return false
        }
    }

    // MARK: - Keyboard Shortcuts Inside Panel

    private func installKeyboardMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.panel.isKeyWindow else { return event }
            if self.handleKeyEvent(event) {
                return nil
            }
            return event
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Ctrl+N / Ctrl+P Vim/Emacs navigation
        if flags == .control {
            if chars == "n" { moveSelection(delta: 1); return true }
            if chars == "p" { moveSelection(delta: -1); return true }
        }

        // Shift + Return -> Paste Plain Text
        if flags == .shift && (event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter)) {
            pasteSelected(mode: .plainTextOnly)
            return true
        }

        // Cmd + 1...9 -> Quick Paste Row
        if flags == .command, let digit = Int(chars), (1...9).contains(digit) {
            let idx = digit - 1
            if idx < items.count {
                tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
                pasteSelected(mode: .standard)
            }
            return true
        }

        // Cmd + D -> Toggle Pin
        if flags == .command && chars == "d" {
            togglePinSelected()
            return true
        }

        // Cmd + R -> Reveal in Finder
        if flags == .command && chars == "r" {
            revealSelectedInFinder()
            return true
        }

        // Cmd + E -> Reveal masked secret
        if flags == .command && chars == "e" {
            previewPane.toggleSecret()
            return true
        }

        // Cmd + \ -> Toggle Dual-Pane Inspector
        if flags == .command && chars == "\\" {
            isPreviewVisible.toggle()
            return true
        }

        // Cmd + , -> Preferences / Maccy Import
        if flags == .command && chars == "," {
            onOpenSettings?()
            return true
        }

        // Shift + Cmd + C -> Copy OCR text or File Path
        if flags == [.command, .shift] && chars == "c" {
            copySecondarySelected()
            return true
        }

        // Cmd + Delete -> Delete selected item
        if flags == .command && event.keyCode == UInt16(kVK_Delete) {
            deleteSelected()
            return true
        }

        // Option + Cmd + Delete -> Clear all unpinned items
        if flags == [.command, .option] && event.keyCode == UInt16(kVK_Delete) {
            let removed = CrispCoreBridge.shared.clearUnpinned()
            flashFooterToast("Cleared \(removed) unpinned items")
            reloadResults(preserveSelection: false)
            return true
        }

        return false
    }

    // MARK: - Actions

    private func moveSelection(delta: Int) {
        guard !items.isEmpty else { return }
        let cur = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
        let next = max(0, min(items.count - 1, cur + delta))
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }

    private func cycleFilter(delta: Int) {
        let all = CrispFilterTab.allCases
        let idx = all.firstIndex(of: currentFilter) ?? 0
        let nextIdx = (idx + delta + all.count) % all.count
        currentFilter = all[nextIdx]
        updateFilterButtonStates()
        reloadResults(preserveSelection: false)
    }

    private func updateFilterButtonStates() {
        for btn in filterButtons {
            let active = (btn.tag == Int(currentFilter.rawValue))
            btn.state = active ? .on : .off
            btn.contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
        }
    }

    private func pasteSelected(mode: PasteMode) {
        guard let item = selectedItem else { return }
        let autoPaste = UserDefaults.standard.object(forKey: "CrispAutoPaste") as? Bool ?? true
        hide()
        _ = PasteService.activatePaste(
            summary: item,
            mode: mode,
            previousApp: previousApp,
            monitor: monitor,
            autoPaste: autoPaste
        )
    }

    private func copySecondarySelected() {
        guard let item = selectedItem else { return }
        let msg = PasteService.activatePaste(
            summary: item,
            mode: .copyOCROrPathOnly,
            previousApp: nil,
            monitor: monitor,
            autoPaste: false
        )
        flashFooterToast("✓ \(msg)")
    }

    private func togglePinSelected() {
        guard let item = selectedItem else { return }
        let pinned = CrispCoreBridge.shared.togglePin(itemID: item.id)
        flashFooterToast(pinned ? "📌 Pinned item" : "Unpinned item")
        reloadResults(preserveSelection: true)
    }

    private func deleteSelected() {
        guard let item = selectedItem else { return }
        let oldRow = tableView.selectedRow
        _ = CrispCoreBridge.shared.delete(itemID: item.id)
        reloadResults(preserveSelection: false)
        if !items.isEmpty {
            let nextRow = min(oldRow, items.count - 1)
            tableView.selectRowIndexes(IndexSet(integer: nextRow), byExtendingSelection: false)
        }
        flashFooterToast("Deleted item")
    }

    private func revealSelectedInFinder() {
        guard let item = selectedItem else { return }
        if let fp = item.file_path ?? item.image_path,
           FileManager.default.fileExists(atPath: fp) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: fp)])
        }
    }

    private func resetFooterHints() {
        footerLabel.stringValue = "↩ Paste   ⇧↩ Plain   ⌘1-9 Quick   ⇧⌘C Copy OCR/Path   ⌘D Pin   ⌘⌫ Delete   ⇥ Filter   ⌘\\ Layout   ⌘, Settings"
        footerLabel.textColor = .secondaryLabelColor
    }

    func flashFooterToast(_ text: String) {
        footerLabel.stringValue = text
        footerLabel.textColor = .controlAccentColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            self?.resetFooterHints()
        }
    }

    /// Renders a pixel-accurate PNG snapshot of the live panel for visual inspection & README docs.
    func exportSnapshotPNG(to outputPath: String) -> Bool {
        reloadResults(preserveSelection: false)
        rootEffectView.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        rootEffectView.layoutSubtreeIfNeeded()
        let bounds = rootEffectView.bounds
        guard let rep = rootEffectView.bitmapImageRepForCachingDisplay(in: bounds) else {
            return false
        }
        rootEffectView.cacheDisplay(in: bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try pngData.write(to: URL(fileURLWithPath: outputPath))
            return true
        } catch {
            return false
        }
    }

    @objc private func handleFilterButton(_ sender: NSButton) {
        currentFilter = CrispFilterTab(rawValue: UInt8(sender.tag)) ?? .all
        updateFilterButtonStates()
        reloadResults(preserveSelection: false)
        panel.makeFirstResponder(searchField)
    }

    @objc private func togglePreviewPane() {
        isPreviewVisible.toggle()
    }

    @objc private func handleRowDoubleClick() {
        guard tableView.clickedRow >= 0 && tableView.clickedRow < items.count else { return }
        tableView.selectRowIndexes(IndexSet(integer: tableView.clickedRow), byExtendingSelection: false)
        pasteSelected(mode: .standard)
    }

    @objc private func handleClipboardIngested() {
        if panel.isVisible {
            reloadResults(preserveSelection: true)
        }
    }

    @objc private func handlePanelResignedKey() {
        // Keep visible if Settings open panel is modal, otherwise dismiss cleanly like Spotlight/Maccy
        if NSApp.modalWindow == nil {
            hide()
        }
    }
}
