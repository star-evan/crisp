import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController {
    var onHistoryMutated: (() -> Void)?
    var onPositionChanged: ((CrispPopupPosition) -> Void)?

    init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 660),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Crisp Settings"
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)

        let view = CrispSettingsView(
            onImportMaccy: { [weak self] in
                self?.runMaccyImportDialog()
            },
            onHistoryCleared: { [weak self] in
                self?.onHistoryMutated?()
            },
            onPositionChanged: { [weak self] pos in
                self?.onPositionChanged?(pos)
            }
        )
        win.contentView = NSHostingView(rootView: view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func runMaccyImportDialog(autoTryDefaultPathsFirst: Bool = false) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidateDirs = [
            home.appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy"),
            home.appendingPathComponent("Library/Containers/org.p0deje.Maccy/Data/Library/Application Support"),
            home.appendingPathComponent("Library/Application Support/Maccy")
        ]

        if autoTryDefaultPathsFirst {
            for dir in candidateDirs {
                for dbName in ["Storage.sqlite", "default.store"] {
                    let dbURL = dir.appendingPathComponent(dbName)
                    if FileManager.default.isReadableFile(atPath: dbURL.path),
                       let report = CrispCoreBridge.shared.importMaccy(sqlitePath: dbURL.path) {
                        finishMaccyImport(report: report)
                        return
                    }
                }
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        let openPanel = NSOpenPanel()
        openPanel.title = "Authorize Maccy History Migration"
        openPanel.message = "Click 'Open' to authorize reading Maccy's history folder (or Storage.sqlite)."
        openPanel.prompt = "Import History"
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = true
        openPanel.allowsMultipleSelection = false

        if let firstExisting = candidateDirs.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            openPanel.directoryURL = firstExisting
        } else {
            openPanel.directoryURL = candidateDirs[0]
        }

        guard openPanel.runModal() == .OK, let selectedURL = openPanel.url else { return }

        var targetSQLiteURL = selectedURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: selectedURL.path, isDirectory: &isDir), isDir.boolValue {
            // Find Storage.sqlite or default.store inside selected folder (or Maccy subfolder)
            let candidates = [
                selectedURL.appendingPathComponent("Storage.sqlite"),
                selectedURL.appendingPathComponent("Maccy/Storage.sqlite"),
                selectedURL.appendingPathComponent("default.store"),
                selectedURL.appendingPathComponent("Maccy/default.store")
            ]
            if let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                targetSQLiteURL = found
            }
        }

        if let report = CrispCoreBridge.shared.importMaccy(sqlitePath: targetSQLiteURL.path) {
            finishMaccyImport(report: report)
        } else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could Not Read Maccy Database"
            alert.informativeText = "Please select Maccy's folder or Storage.sqlite inside Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy."
            alert.runModal()
        }
    }

    private func finishMaccyImport(report: CrispImportReport) {
        onHistoryMutated?()
        let imagesResp = CrispCoreBridge.shared.search(query: "", filter: .images, limit: 200)
        for img in imagesResp.items {
            if let path = img.image_path {
                ImageProcessor.recognizeTextAsync(imagePath: path, itemID: img.id) { [weak self] _, _ in
                    Task { @MainActor in
                        self?.onHistoryMutated?()
                    }
                }
            }
        }

        let alert = NSAlert()
        alert.messageText = "Maccy Migration Complete"
        alert.informativeText = "Imported \(report.imported) items (\(report.images_imported) images) and merged \(report.duplicates_merged) duplicates from \(report.scanned) Maccy records."
        alert.runModal()
    }
}

private struct CrispSettingsView: View {
    let onImportMaccy: () -> Void
    let onHistoryCleared: () -> Void
    let onPositionChanged: (CrispPopupPosition) -> Void

    @State private var selectedPreset: HotKeyPreset = GlobalHotKeyManager.shared.currentPreset
    @State private var customHotKey: CustomHotKey? = GlobalHotKeyManager.shared.customHotKey
    @State private var isRecordingShortcut: Bool = false
    @State private var recorderMonitor: Any?
    @State private var popupPosition: CrispPopupPosition = CrispPopupPosition.saved
    @State private var maxItems: Int = (UserDefaults.standard.object(forKey: "CrispMaxItems") as? Int ?? 5_000)
    @State private var autoPaste: Bool = (UserDefaults.standard.object(forKey: "CrispAutoPaste") as? Bool ?? true)
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var axGranted: Bool = PasteService.checkAccessibility(prompt: false)
    @State private var agentInstalled: Bool = false
    @State private var agentStatusNote: String = ""
    @State private var stats: CrispStats? = CrispCoreBridge.shared.stats()
    private var updater = UpdateService.shared

    var body: some View {
        Form {
            Section("Shortcut, Position & Paste") {
                Picker("Preset Shortcut", selection: $selectedPreset) {
                    ForEach(HotKeyPreset.allCases, id: \.rawValue) { preset in
                        Text(preset.displayLabel).tag(preset)
                    }
                }
                .onChange(of: selectedPreset) { _, newValue in
                    customHotKey = nil
                    GlobalHotKeyManager.shared.currentPreset = newValue
                }

                HStack {
                    Text("Custom Shortcut")
                    Spacer()
                    if let custom = customHotKey, !isRecordingShortcut {
                        Text(custom.displayString)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    }
                    Button(isRecordingShortcut ? "Press keys… (Esc to cancel)" : "Record Shortcut…") {
                        toggleShortcutRecording()
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }

                Picker("Popup Position", selection: $popupPosition) {
                    ForEach(CrispPopupPosition.allCases, id: \.rawValue) { pos in
                        Label(pos.title, systemImage: pos.symbolName).tag(pos)
                    }
                }
                .onChange(of: popupPosition) { _, newValue in
                    CrispPopupPosition.saved = newValue
                    onPositionChanged(newValue)
                }

                Toggle("Paste directly into active app on Return", isOn: $autoPaste)
                    .onChange(of: autoPaste) { _, newValue in
                        UserDefaults.standard.set(newValue, forKey: "CrispAutoPaste")
                    }

                Toggle("Launch Crisp at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = (SMAppService.mainApp.status == .enabled)
                        }
                    }

                HStack {
                    Label(
                        axGranted ? "Accessibility Granted" : "Accessibility Required for Auto-Paste",
                        systemImage: axGranted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(axGranted ? .green : .orange)
                    .font(.system(size: 12.5, weight: .medium))

                    Spacer()

                    if !axGranted {
                        Button("Grant Access…") {
                            _ = PasteService.checkAccessibility(prompt: true)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                axGranted = PasteService.checkAccessibility(prompt: false)
                            }
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                }
            }

            Section("AI Agent Integration (CLI + Skill + MCP)") {
                VStack(alignment: .leading, spacing: 5) {
                    Toggle(isOn: Binding(
                        get: { agentInstalled },
                        set: { enabled in
                            runAgentSetup(uninstall: !enabled)
                        }
                    )) {
                        HStack(spacing: 6) {
                            Text("Enable AI Agent Access (CLI + Skill)")
                                .font(.system(size: 13, weight: .medium))
                            if agentInstalled {
                                Text("Active")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color.green.opacity(0.14)))
                            }
                        }
                    }

                    Text("为了更加的方便，舍弃一部分隐私（Agent 有 Skill 可以调用读取你的剪贴板；API Key 与密码仍默认屏蔽）。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MCP Server (for Claude Desktop / MCP clients)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text(agentStatusNote.isEmpty ? "Zero-daemon stdio MCP via `crisp mcp`." : agentStatusNote)
                            .font(.system(size: 11.5))
                            .foregroundStyle(agentStatusNote.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                    }
                    Spacer()
                    Button("Copy MCP JSON") {
                        copyMCPConfigJSON()
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            }

            Section("Software Update (GitHub Releases)") {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { updater.autoCheckEnabled },
                    set: { updater.autoCheckEnabled = $0 }
                ))

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current Version: v\(updater.currentVersion)")
                            .font(.system(size: 13, weight: .medium))
                        updateStatusCaption
                    }
                    Spacer()
                    updateActionButton
                }

                if case .downloading(let progress) = updater.state {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                }

                if case .updateAvailable(_, let notes, _, let htmlURL, _) = updater.state, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(notes)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                        Button("View Release Notes on GitHub") {
                            if let url = URL(string: htmlURL) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11.5))
                    }
                }
            }

            Section("Migrate from Maccy") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Import Maccy History")
                            .font(.system(size: 13, weight: .medium))
                        Text("Preserves texts, links, pins, copy counts, and runs Vision OCR on images.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Import Database…") {
                        onImportMaccy()
                        stats = CrispCoreBridge.shared.stats()
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            }

            Section("Rust Storage Engine") {
                Picker("History Limit", selection: $maxItems) {
                    Text("500 items").tag(500)
                    Text("2,000 items").tag(2_000)
                    Text("5,000 items").tag(5_000)
                    Text("10,000 items").tag(10_000)
                    Text("25,000 items").tag(25_000)
                }
                .onChange(of: maxItems) { _, newValue in
                    UserDefaults.standard.set(newValue, forKey: "CrispMaxItems")
                    CrispCoreBridge.shared.setMaxItems(newValue)
                }

                if let st = stats {
                    LabeledContent("Indexed Items") {
                        Text("\(st.total_items) (\(st.image_items) images, \(st.pinned_items) pinned)")
                            .monospacedDigit()
                    }
                    LabeledContent("Disk Footprint") {
                        Text("SQLite \(CrispFormatting.formatBytes(st.db_bytes)) · CAS \(CrispFormatting.formatBytes(st.cas_bytes))")
                            .monospacedDigit()
                    }
                }

                HStack {
                    Button("Open Storage Folder") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: CrispCoreBridge.shared.dataDir))
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

                    Spacer()

                    Button("Clear Unpinned History", role: .destructive) {
                        _ = CrispCoreBridge.shared.clearUnpinned()
                        stats = CrispCoreBridge.shared.stats()
                        onHistoryCleared()
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            axGranted = PasteService.checkAccessibility(prompt: false)
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            popupPosition = CrispPopupPosition.saved
            customHotKey = GlobalHotKeyManager.shared.customHotKey
            stats = CrispCoreBridge.shared.stats()
            refreshAgentInstallStatus()
        }
        .onDisappear {
            stopRecordingShortcut()
        }
    }

    private func refreshAgentInstallStatus() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cliExists = FileManager.default.fileExists(atPath: home.appendingPathComponent(".local/bin/crisp").path)
        let skillExists = FileManager.default.fileExists(atPath: home.appendingPathComponent(".agents/skills/crisp/SKILL.md").path)
        agentInstalled = cliExists && skillExists
    }

    private func bundledCLIBinaryURL() -> URL {
        if let appExec = Bundle.main.executableURL {
            let sibling = appExec.deletingLastPathComponent().appendingPathComponent("crisp-cli")
            if FileManager.default.isExecutableFile(atPath: sibling.path) {
                return sibling
            }
        }
        return URL(fileURLWithPath: "/Applications/Crisp.app/Contents/MacOS/crisp-cli")
    }

    private func runAgentSetup(uninstall: Bool = false) {
        let cliURL = bundledCLIBinaryURL()
        let proc = Process()
        proc.executableURL = cliURL
        proc.arguments = uninstall ? ["setup", "--uninstall"] : ["setup"]
        do {
            try proc.run()
            proc.waitUntilExit()
            refreshAgentInstallStatus()
            if proc.terminationStatus == 0 {
                agentStatusNote = uninstall
                    ? "Disabled — removed ~/.local/bin/crisp & Agent Skill"
                    : "✓ Enabled ~/.local/bin/crisp & global Agent Skill"
            } else {
                agentStatusNote = "Setup exited with status \(proc.terminationStatus)"
            }
        } catch {
            agentStatusNote = "Failed to run crisp setup: \(error.localizedDescription)"
        }
    }

    @ViewBuilder
    private var updateStatusCaption: some View {
        switch updater.state {
        case .idle:
            Text("Checks public GitHub Releases at github.com/\(UpdateService.repoSlug)")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        case .checking:
            Text("Checking GitHub Releases…")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        case .upToDate(let current):
            Text("✓ Crisp v\(current) is up to date.")
                .font(.system(size: 11.5))
                .foregroundStyle(.green)
        case .updateAvailable(let version, _, _, _, let size):
            let sizeStr = size > 0 ? " (\(CrispFormatting.formatBytes(UInt64(size))))" : ""
            Text("New release v\(version) available\(sizeStr)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        case .downloading(let progress):
            Text("Downloading update… \(Int(round(progress * 100)))%")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.accentColor)
        case .installing:
            Text("Installing and restarting Crisp…")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.accentColor)
        case .failed(let message):
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var updateActionButton: some View {
        switch updater.state {
        case .checking, .downloading, .installing:
            ProgressView()
                .controlSize(.small)
        case .updateAvailable(_, _, let dlURL, let htmlURL, _):
            Button("Download & Install") {
                updater.downloadAndInstall(downloadURLString: dlURL, fallbackHTMLURL: htmlURL)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        default:
            Button("Check Now") {
                Task {
                    await updater.checkForUpdates(userInitiated: true)
                }
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
    }

    private func copyMCPConfigJSON() {
        let cliPath = bundledCLIBinaryURL().path
        let json = """
        {
          "mcpServers": {
            "crisp": {
              "command": "\(cliPath)",
              "args": ["mcp"]
            }
          }
        }
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
        agentStatusNote = "✓ Copied MCP config JSON to clipboard"
    }

    private func toggleShortcutRecording() {
        if isRecordingShortcut {
            stopRecordingShortcut()
            return
        }
        isRecordingShortcut = true
        recorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if Int(event.keyCode) == 53 { // Escape cancels recording
                stopRecordingShortcut()
                return nil
            }
            // Require at least one modifier (Cmd / Option / Ctrl)
            guard !mods.intersection([.command, .option, .control]).isEmpty else {
                return nil
            }
            let display = GlobalHotKeyManager.formatShortcut(
                keyCode: event.keyCode,
                flags: mods,
                characters: event.charactersIgnoringModifiers
            )
            let recorded = CustomHotKey(
                keyCode: UInt32(event.keyCode),
                carbonModifiers: GlobalHotKeyManager.carbonModifiers(from: mods),
                displayString: display
            )
            customHotKey = recorded
            GlobalHotKeyManager.shared.customHotKey = recorded
            stopRecordingShortcut()
            return nil
        }
    }

    private func stopRecordingShortcut() {
        isRecordingShortcut = false
        if let mon = recorderMonitor {
            NSEvent.removeMonitor(mon)
            recorderMonitor = nil
        }
    }
}
