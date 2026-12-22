import AppKit
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController: NSWindowController {
    var onHistoryMutated: (() -> Void)?

    private let hotKeyPopup = NSPopUpButton()
    private let retentionPopup = NSPopUpButton()
    private let autoPasteCheckbox = NSButton(checkboxWithTitle: "Automatically paste (⌘V) into active app on Return", target: nil, action: nil)
    private let accessibilityLabel = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(wrappingLabelWithString: "")

    private let retentionOptions = [500, 2_000, 5_000, 10_000, 25_000]

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Crisp Preferences"
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        buildContent(in: win)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        refreshStats()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildContent(in win: NSWindow) {
        let root = NSView(frame: win.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        win.contentView = root

        let titleLabel = NSTextField(labelWithString: "Crisp — Rust + Native Swift Clipboard")
        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)

        let subLabel = NSTextField(labelWithString: "Sub-millisecond Nucleo fuzzy search · BLAKE3 CAS image deduplication · Apple Vision OCR")
        subLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        subLabel.textColor = .secondaryLabelColor

        // Hotkey Picker
        let hkLabel = NSTextField(labelWithString: "Global Shortcut:")
        hkLabel.font = .systemFont(ofSize: 12.5, weight: .medium)

        for preset in HotKeyPreset.allCases {
            hotKeyPopup.addItem(withTitle: preset.displayLabel)
        }
        if let idx = HotKeyPreset.allCases.firstIndex(of: GlobalHotKeyManager.shared.currentPreset) {
            hotKeyPopup.selectItem(at: idx)
        }
        hotKeyPopup.target = self
        hotKeyPopup.action = #selector(handleHotKeyChange)

        // Retention Picker
        let retLabel = NSTextField(labelWithString: "History Capacity:")
        retLabel.font = .systemFont(ofSize: 12.5, weight: .medium)

        let savedRetention = UserDefaults.standard.object(forKey: "CrispMaxItems") as? Int ?? 5_000
        for count in retentionOptions {
            retentionPopup.addItem(withTitle: "\(count) items")
        }
        if let idx = retentionOptions.firstIndex(of: savedRetention) {
            retentionPopup.selectItem(at: idx)
        } else {
            retentionPopup.selectItem(at: 2)
        }
        retentionPopup.target = self
        retentionPopup.action = #selector(handleRetentionChange)

        // Auto-paste & Accessibility
        let autoPaste = UserDefaults.standard.object(forKey: "CrispAutoPaste") as? Bool ?? true
        autoPasteCheckbox.state = autoPaste ? .on : .off
        autoPasteCheckbox.target = self
        autoPasteCheckbox.action = #selector(handleAutoPasteToggle)

        accessibilityLabel.font = .systemFont(ofSize: 11.5, weight: .medium)

        let grantAXButton = NSButton(title: "Request Accessibility Permission…", target: self, action: #selector(requestAccessibility))
        grantAXButton.bezelStyle = .rounded
        grantAXButton.controlSize = .small

        // Maccy Migration Section
        let maccyBox = NSBox()
        maccyBox.title = "Migrate from Maccy"
        maccyBox.titleFont = .systemFont(ofSize: 12, weight: .semibold)

        let maccyStack = NSStackView()
        maccyStack.translatesAutoresizingMaskIntoConstraints = false
        maccyStack.orientation = .horizontal
        maccyStack.spacing = 12
        maccyStack.alignment = .centerY

        let maccyDesc = NSTextField(wrappingLabelWithString: "Import your existing Maccy history (texts, links, pins, and images) in one click.")
        maccyDesc.font = .systemFont(ofSize: 11.5)
        maccyDesc.textColor = .secondaryLabelColor

        let importBtn = NSButton(title: "Import Maccy Database…", target: self, action: #selector(importFromMaccy))
        importBtn.bezelStyle = .rounded
        importBtn.setContentHuggingPriority(.required, for: .horizontal)

        maccyStack.addArrangedSubview(maccyDesc)
        maccyStack.addArrangedSubview(importBtn)
        maccyBox.contentView?.addSubview(maccyStack)
        if let cv = maccyBox.contentView {
            NSLayoutConstraint.activate([
                maccyStack.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 10),
                maccyStack.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -10),
                maccyStack.topAnchor.constraint(equalTo: cv.topAnchor, constant: 8),
                maccyStack.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -8)
            ])
        }

        // Engine Diagnostics
        statsLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        statsLabel.textColor = .secondaryLabelColor

        let openDirBtn = NSButton(title: "Open Storage Folder", target: self, action: #selector(openDataFolder))
        openDirBtn.bezelStyle = .rounded
        openDirBtn.controlSize = .small

        let clearBtn = NSButton(title: "Clear Unpinned History…", target: self, action: #selector(confirmClearHistory))
        clearBtn.bezelStyle = .rounded
        clearBtn.controlSize = .small

        let formGrid = NSGridView(views: [
            [hkLabel, hotKeyPopup],
            [retLabel, retentionPopup]
        ])
        formGrid.rowSpacing = 10
        formGrid.columnSpacing = 14
        formGrid.column(at: 0).xPlacement = .trailing

        let axRow = NSStackView(views: [accessibilityLabel, grantAXButton])
        axRow.orientation = .horizontal
        axRow.spacing = 10

        let bottomActions = NSStackView(views: [openDirBtn, clearBtn])
        bottomActions.orientation = .horizontal
        bottomActions.spacing = 10

        let mainStack = NSStackView(views: [
            titleLabel,
            subLabel,
            formGrid,
            autoPasteCheckbox,
            axRow,
            maccyBox,
            statsLabel,
            bottomActions
        ])
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 13

        root.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            mainStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            mainStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            maccyBox.widthAnchor.constraint(equalTo: mainStack.widthAnchor)
        ])

        refreshStats()
    }

    func refreshStats() {
        let trusted = PasteService.checkAccessibility(prompt: false)
        accessibilityLabel.stringValue = trusted
            ? "● Accessibility: Granted (Auto-Paste ready)"
            : "○ Accessibility: Not granted (Copies to clipboard only)"
        accessibilityLabel.textColor = trusted ? .systemGreen : .systemOrange

        if let st = CrispCoreBridge.shared.stats() {
            statsLabel.stringValue = """
            Rust Engine: \(st.total_items) items (\(st.image_items) images, \(st.file_items) files, \(st.pinned_items) pinned)
            Storage:     SQLite \(CrispFormatting.formatBytes(st.db_bytes)) · BLAKE3 CAS \(CrispFormatting.formatBytes(st.cas_bytes)) · Last Search \(st.last_search_micros) µs
            """
        }
    }

    @objc private func handleHotKeyChange() {
        let idx = hotKeyPopup.indexOfSelectedItem
        guard idx >= 0 && idx < HotKeyPreset.allCases.count else { return }
        GlobalHotKeyManager.shared.currentPreset = HotKeyPreset.allCases[idx]
    }

    @objc private func handleRetentionChange() {
        let idx = retentionPopup.indexOfSelectedItem
        guard idx >= 0 && idx < retentionOptions.count else { return }
        let val = retentionOptions[idx]
        UserDefaults.standard.set(val, forKey: "CrispMaxItems")
        CrispCoreBridge.shared.setMaxItems(val)
    }

    @objc private func handleAutoPasteToggle() {
        UserDefaults.standard.set(autoPasteCheckbox.state == .on, forKey: "CrispAutoPaste")
    }

    @objc private func requestAccessibility() {
        _ = PasteService.checkAccessibility(prompt: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshStats()
        }
    }

    @objc private func importFromMaccy() {
        let openPanel = NSOpenPanel()
        openPanel.title = "Select Maccy Storage.sqlite Database"
        openPanel.message = "Choose Maccy's Storage.sqlite file (usually inside Application Support/Maccy)."
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = false
        openPanel.allowsMultipleSelection = false

        let home = FileManager.default.homeDirectoryForCurrentUser
        let containerPath = home.appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy")
        let directPath = home.appendingPathComponent("Library/Application Support/Maccy")
        if FileManager.default.fileExists(atPath: containerPath.path) {
            openPanel.directoryURL = containerPath
        } else if FileManager.default.fileExists(atPath: directPath.path) {
            openPanel.directoryURL = directPath
        }

        guard openPanel.runModal() == .OK, let url = openPanel.url else { return }
        if let report = CrispCoreBridge.shared.importMaccy(sqlitePath: url.path) {
            refreshStats()
            onHistoryMutated?()

            // Run background Vision OCR on newly imported images that don't have OCR text yet
            let imagesResp = CrispCoreBridge.shared.search(query: "", filter: .images, limit: 100)
            for img in imagesResp.items {
                if let path = img.image_path {
                    ImageProcessor.recognizeTextAsync(imagePath: path, itemID: img.id)
                }
            }

            let alert = NSAlert()
            alert.messageText = "Maccy Import Complete"
            alert.informativeText = "Scanned \(report.scanned) Maccy records.\nImported \(report.imported) new items (\(report.images_imported) images) and merged \(report.duplicates_merged) duplicates."
            alert.runModal()
        } else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could Not Read Maccy Database"
            alert.informativeText = "Please make sure you selected Maccy's Storage.sqlite file."
            alert.runModal()
        }
    }

    @objc private func openDataFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: CrispCoreBridge.shared.dataDir))
    }

    @objc private func confirmClearHistory() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear Unpinned Clipboard History?"
        alert.informativeText = "Pinned items will be preserved. Unreferenced image files in BLAKE3 CAS will be reclaimed."
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            _ = CrispCoreBridge.shared.clearUnpinned()
            refreshStats()
            onHistoryMutated?()
        }
    }
}
