import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var monitor: ClipboardMonitor!
    private var panelController: CrispPanelController!
    private lazy var settingsController: SettingsWindowController = {
        let ctrl = SettingsWindowController()
        ctrl.onHistoryMutated = { [weak self] in
            self?.panelController.reloadResults(preserveSelection: false)
        }
        ctrl.onPositionChanged = { [weak self] pos in
            self?.panelController.setPopupPosition(pos)
        }
        return ctrl
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments

        let savedMax = UserDefaults.standard.object(forKey: "CrispMaxItems") as? Int ?? 5_000
        CrispCoreBridge.shared.setMaxItems(savedMax)

        if args.contains("--seed-demo") {
            DemoSeeder.seedShowcaseItems()
        }

        monitor = ClipboardMonitor()
        panelController = CrispPanelController(monitor: monitor)
        panelController.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        panelController.onTriggerMaccyImport = { [weak self] in
            self?.settingsController.runMaccyImportDialog()
        }
        panelController.statusItemFrameProvider = { [weak self] in
            guard let btn = self?.statusItem?.button, let win = btn.window else { return nil }
            let rectInWin = btn.convert(btn.bounds, to: nil)
            return win.convertToScreen(rectInWin)
        }

        // Optional headless/CI UI snapshot export (`Crisp --seed-demo --snapshot /path/to/preview.png`)
        if let snapIdx = args.firstIndex(of: "--snapshot"), snapIdx + 1 < args.count {
            let outputPath = args[snapIdx + 1]
            _ = panelController.exportSnapshotPNG(to: outputPath)
            NSApp.terminate(nil)
            return
        }

        setupStatusBarItem()
        monitor.start()

        GlobalHotKeyManager.shared.onTrigger = { [weak self] in
            self?.panelController.toggle()
        }
        GlobalHotKeyManager.shared.install()
        UpdateService.shared.checkInBackgroundIfDue()

        if args.contains("--import-maccy") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.settingsController.runMaccyImportDialog(autoTryDefaultPathsFirst: true)
                self?.panelController.show()
            }
        } else if args.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.panelController.show()
            }
        }
    }

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Crisp Clipboard")
            img?.isTemplate = true
            button.image = img
            button.toolTip = "Crisp Clipboard (\(GlobalHotKeyManager.shared.activeShortGlyph))"
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let hk = GlobalHotKeyManager.shared.activeShortGlyph

        let openItem = NSMenuItem(title: "Open Crisp (\(hk))", action: #selector(togglePanel), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        if let st = CrispCoreBridge.shared.stats() {
            let statItem = NSMenuItem(
                title: "\(st.total_items) items · \(st.image_items) images · CAS \(CrispFormatting.formatBytes(st.cas_bytes))",
                action: nil,
                keyEquivalent: ""
            )
            statItem.isEnabled = false
            menu.addItem(statItem)
        }

        menu.addItem(.separator())

        // Popup Position Submenu
        let posRoot = NSMenuItem(title: "Popup Position", action: nil, keyEquivalent: "")
        let posSub = NSMenu()
        let activePos = CrispPopupPosition.saved
        for pos in CrispPopupPosition.allCases {
            let item = NSMenuItem(title: pos.title, action: #selector(selectPopupPosition(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = pos.rawValue
            item.state = (pos == activePos) ? .on : .off
            item.image = NSImage(systemSymbolName: pos.symbolName, accessibilityDescription: pos.title)
            posSub.addItem(item)
        }
        posRoot.submenu = posSub
        menu.addItem(posRoot)

        let seedItem = NSMenuItem(title: "Load Showcase Samples", action: #selector(loadDemoSamples), keyEquivalent: "")
        seedItem.target = self
        menu.addItem(seedItem)

        let prefsItem = NSMenuItem(title: "Preferences & Maccy Import…", action: #selector(openSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let updateTitle: String
        if case .updateAvailable(let ver, _, _, _, _) = UpdateService.shared.state {
            updateTitle = "Update Available (v\(ver))…"
        } else {
            updateTitle = "Check for Updates…"
        }
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(checkForUpdatesFromMenu), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let clearItem = NSMenuItem(title: "Clear Unpinned History", action: #selector(clearHistory), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Crisp", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            panelController.toggle()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusItem.menu = buildStatusMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            panelController.toggle()
        }
    }

    @objc private func togglePanel() {
        panelController.toggle()
    }

    @objc private func selectPopupPosition(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let pos = CrispPopupPosition(rawValue: raw) else { return }
        CrispPopupPosition.saved = pos
        panelController.setPopupPosition(pos)
        panelController.show()
    }

    @objc private func loadDemoSamples() {
        DemoSeeder.seedShowcaseItems()
        panelController.show()
    }

    @objc private func openSettings() {
        settingsController.present()
    }

    @objc private func checkForUpdatesFromMenu() {
        settingsController.present()
        Task {
            await UpdateService.shared.checkForUpdates(userInitiated: true)
        }
    }

    @objc private func clearHistory() {
        _ = CrispCoreBridge.shared.clearUnpinned()
        panelController.reloadResults(preserveSelection: false)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
