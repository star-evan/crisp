import AppKit
import Carbon
import Quartz
import SwiftUI

final class CrispQLPreviewItem: NSObject, QLPreviewItem, @unchecked Sendable {
    let fileURL: URL
    let itemTitle: String

    init(fileURL: URL, itemTitle: String) {
        self.fileURL = fileURL
        self.itemTitle = itemTitle
        super.init()
    }

    var previewItemURL: URL! { fileURL }
    var previewItemTitle: String! { itemTitle }
}

final class CrispPanel: NSPanel {
    weak var qlController: CrispPanelController?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = qlController
            panel.delegate = qlController
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
        }
    }
}

@MainActor
final class CrispPanelController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let panel: CrispPanel
    let viewModel = CrispViewModel()
    private let monitor: ClipboardMonitor
    private var hostingView: NSHostingView<LiquidGlassRootView>!
    private var previousApp: NSRunningApplication?
    private var keyMonitor: Any?
    private var isApplyingProgrammaticFrame = false
    private var activeQLItem: CrispQLPreviewItem?

    var onOpenSettings: (() -> Void)?
    var onTriggerMaccyImport: (() -> Void)?
    var statusItemFrameProvider: (() -> NSRect?)?

    private static let dualWidth: CGFloat = 908
    private static let singleWidth: CGFloat = 600
    private static let fullHeight: CGFloat = 576

    init(monitor: ClipboardMonitor) {
        self.monitor = monitor
        self.panel = CrispPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.dualWidth, height: Self.fullHeight),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        self.panel.qlController = self

        configurePanel()
        bindViewModel()

        let rootView = LiquidGlassRootView(vm: viewModel)
        let host = NSHostingView(rootView: rootView)
        host.frame = panel.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        self.hostingView = host

        installKeyboardMonitor()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleClipboardIngested),
            name: ClipboardMonitor.didIngestNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppResignedActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePanelDidMove),
            name: NSWindow.didMoveNotification,
            object: panel
        )
    }

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
    }

    private func bindViewModel() {
        viewModel.onLayoutGeometryChanged = { [weak self] in
            self?.syncPanelFrame(repositionToAnchor: false, animated: false)
        }
        viewModel.onPopupPositionChanged = { [weak self] _ in
            guard let self = self, self.panel.isVisible, !self.isApplyingProgrammaticFrame else { return }
            self.syncPanelFrame(repositionToAnchor: true, animated: true)
        }
        viewModel.onToggleQuickLookRequested = { [weak self] in
            self?.toggleSystemQuickLook()
        }
        viewModel.onSelectionChanged = { [weak self] in
            self?.refreshSystemQuickLookIfVisible()
        }
        viewModel.onPasteAction = { [weak self] item, mode in
            self?.executePaste(item: item, mode: mode)
        }
        viewModel.onCopySecondaryAction = { [weak self] item in
            self?.executeCopySecondary(item: item)
        }
        viewModel.onOpenSettingsAction = { [weak self] in
            self?.onOpenSettings?()
        }
        viewModel.onImportMaccyAction = { [weak self] in
            self?.onTriggerMaccyImport?()
        }
    }

    private var desiredSize: NSSize {
        if viewModel.isPreviewVisible {
            return NSSize(width: Self.dualWidth, height: Self.fullHeight)
        } else {
            return NSSize(width: Self.singleWidth, height: Self.fullHeight)
        }
    }

    // MARK: - Show / Hide / Toggle

    func toggle() {
        if panel.isVisible && NSApp.isActive {
            hide()
            if let prev = previousApp, !prev.isTerminated {
                prev.activate()
            }
        } else {
            show()
        }
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if let front = front, front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        viewModel.resetTransientStateOnOpen()
        viewModel.popupPosition = CrispPopupPosition.saved
        viewModel.reload(preserveSelection: false)
        syncPanelFrame(repositionToAnchor: true, animated: false)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeMain()
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            self?.panel.makeMain()
            self?.panel.makeKey()
            self?.viewModel.focusToken &+= 1
        }
    }

    func hide() {
        closeSystemQuickLookIfVisible()
        panel.orderOut(nil)
    }

    func setPopupPosition(_ position: CrispPopupPosition) {
        viewModel.popupPosition = position
    }

    func reloadResults(preserveSelection: Bool) {
        viewModel.reload(preserveSelection: preserveSelection)
    }

    // MARK: - Native macOS Finder Quick Look (`QLPreviewPanel.shared()`)

    private var isSystemQuickLookVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    func toggleSystemQuickLook() {
        if isSystemQuickLookVisible {
            closeSystemQuickLookIfVisible()
            panel.makeKey()
            return
        }

        guard let detail = viewModel.selectedDetail,
              let qlItem = prepareQLPreviewItem(for: detail) else {
            return
        }
        activeQLItem = qlItem
        panel.makeMain()

        guard let ql = QLPreviewPanel.shared() else { return }
        ql.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        ql.updateController()
        ql.dataSource = self
        ql.delegate = self
        ql.reloadData()
        ql.makeKeyAndOrderFront(nil)
    }

    private func refreshSystemQuickLookIfVisible() {
        guard isSystemQuickLookVisible,
              let detail = viewModel.selectedDetail,
              let qlItem = prepareQLPreviewItem(for: detail),
              let ql = QLPreviewPanel.shared() else {
            return
        }
        activeQLItem = qlItem
        ql.reloadData()
        ql.refreshCurrentPreviewItem()
    }

    private func closeSystemQuickLookIfVisible() {
        if isSystemQuickLookVisible {
            QLPreviewPanel.shared()?.orderOut(nil)
        }
    }

    private func prepareQLPreviewItem(for detail: CrispDetail) -> CrispQLPreviewItem? {
        let item = detail.summary
        switch item.kind {
        case .image:
            if let path = item.image_path ?? item.thumb_path,
               FileManager.default.fileExists(atPath: path) {
                return CrispQLPreviewItem(fileURL: URL(fileURLWithPath: path), itemTitle: item.title)
            }
            return nil

        case .file:
            if let path = item.file_path,
               FileManager.default.fileExists(atPath: path) {
                return CrispQLPreviewItem(fileURL: URL(fileURLWithPath: path), itemTitle: item.title)
            }
            return writeTempTextPreview(id: item.id, text: item.file_path ?? item.title, ext: "txt", title: item.title)

        case .color:
            if let url = writeTempColorSwatchPNG(item: item) {
                return CrispQLPreviewItem(fileURL: url, itemTitle: "\(item.title) (\(item.subtitle))")
            }
            return writeTempTextPreview(id: item.id, text: "\(item.title)\n\(item.subtitle)", ext: "txt", title: item.title)

        case .code, .text, .link:
            let content = (item.is_sensitive && !viewModel.isSecretRevealed)
                ? "\(item.preview_lines.first ?? "••••••••••••")\n\n[Sensitive credential masked. Press ⌘E in Crisp to reveal.]"
                : detail.full_text
            let ext = (item.kind == .code && item.badge == "HTML") ? "txt" : Self.qlExtension(for: item)
            return writeTempTextPreview(id: item.id, text: content, ext: ext, title: item.title)
        }
    }

    private static func qlExtension(for item: CrispSummary) -> String {
        guard item.kind == .code else { return "txt" }
        switch item.badge {
        case "JSON": return "json"
        case "Swift": return "swift"
        case "Python": return "py"
        case "Shell": return "sh"
        case "SQL": return "sql"
        default: return "txt"
        }
    }

    private func ensureQLTempDir() -> URL? {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("CrispQuickLook", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    private func writeTempTextPreview(id: Int64, text: String, ext: String, title: String) -> CrispQLPreviewItem? {
        guard let dir = ensureQLTempDir() else { return nil }
        let fileURL = dir.appendingPathComponent("CrispItem_\(id).\(ext)")
        do {
            try text.write(to: fileURL, atomically: true, encoding: .utf8)
            return CrispQLPreviewItem(fileURL: fileURL, itemTitle: title)
        } catch {
            return nil
        }
    }

    private func writeTempColorSwatchPNG(item: CrispSummary) -> URL? {
        guard let dir = ensureQLTempDir() else { return nil }
        let url = dir.appendingPathComponent("CrispColor_\(item.id).png")
        let size = NSSize(width: 640, height: 420)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            let color = item.color_rgba.map(NSColor.fromRGBA) ?? .controlAccentColor
            color.setFill()
            NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? png.write(to: url)
        return url
    }

    // MARK: - QLPreviewPanelDataSource & QLPreviewPanelDelegate

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            activeQLItem == nil ? 0 : 1
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            activeQLItem
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        MainActor.assumeIsolated {
            let f = self.panel.frame
            if viewModel.isPreviewVisible {
                // Spring zoom directly out of the right-hand preview stage
                return NSRect(
                    x: f.minX + 440,
                    y: f.minY + 120,
                    width: max(120, f.width - 480),
                    height: max(120, f.height - 220)
                )
            } else {
                return NSRect(
                    x: f.midX - 90,
                    y: f.midY - 60,
                    width: 180,
                    height: 120
                )
            }
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event = event, event.type == .keyDown else { return false }
        let keyCode = Int(event.keyCode)
        let modsRaw = event.modifierFlags.rawValue
        return MainActor.assumeIsolated {
            let mods = NSEvent.ModifierFlags(rawValue: modsRaw).intersection([.command, .option, .control, .shift])
            if keyCode == kVK_DownArrow && mods.isEmpty {
                viewModel.moveSelection(delta: 1)
                return true
            }
            if keyCode == kVK_UpArrow && mods.isEmpty {
                viewModel.moveSelection(delta: -1)
                return true
            }
            return false
        }
    }

    // MARK: - Positioning

    private func syncPanelFrame(repositionToAnchor: Bool, animated: Bool) {
        let size = desiredSize
        let mouseLoc = NSEvent.mouseLocation
        let mode = viewModel.popupPosition

        let customAnchor = CrispPopupPosition.savedCustomTopLeft
        let activeScreen: NSScreen? = {
            if mode == .custom, let pt = customAnchor,
               let matched = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -40, dy: -40).contains(pt) }) {
                return matched
            }
            return NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
                ?? NSScreen.main
                ?? NSScreen.screens.first
        }()

        guard let screen = activeScreen else { return }
        let visible = screen.visibleFrame

        let targetOrigin: NSPoint
        if repositionToAnchor {
            switch mode {
            case .screenCenter:
                let x = round(visible.midX - size.width / 2.0)
                let topAnchorY = visible.minY + (visible.height * 0.82)
                let y = round(topAnchorY - size.height)
                targetOrigin = clampOrigin(NSPoint(x: x, y: y), size: size, within: visible)

            case .mouseCursor:
                let rawX = round(mouseLoc.x - 36)
                let rawY = round(mouseLoc.y - size.height + 22)
                targetOrigin = clampOrigin(NSPoint(x: rawX, y: rawY), size: size, within: visible)

            case .topRight:
                let rawX = round(visible.maxX - size.width + 10)
                let rawY = round(visible.maxY - size.height + 12)
                targetOrigin = clampOrigin(NSPoint(x: rawX, y: rawY), size: size, within: visible)

            case .custom:
                if let savedTopLeft = customAnchor {
                    let rawX = round(savedTopLeft.x)
                    let rawY = round(savedTopLeft.y - size.height)
                    targetOrigin = clampOrigin(NSPoint(x: rawX, y: rawY), size: size, within: visible)
                } else {
                    let x = round(visible.midX - size.width / 2.0)
                    let y = round(visible.minY + (visible.height * 0.82) - size.height)
                    targetOrigin = clampOrigin(NSPoint(x: x, y: y), size: size, within: visible)
                }
            }
        } else {
            let cur = panel.frame
            let rawOrigin: NSPoint
            switch mode {
            case .screenCenter:
                rawOrigin = NSPoint(
                    x: round(cur.midX - size.width / 2.0),
                    y: round(cur.maxY - size.height)
                )
            case .mouseCursor, .custom:
                rawOrigin = NSPoint(
                    x: round(cur.minX),
                    y: round(cur.maxY - size.height)
                )
            case .topRight:
                rawOrigin = NSPoint(
                    x: round(cur.maxX - size.width),
                    y: round(cur.maxY - size.height)
                )
            }
            targetOrigin = clampOrigin(rawOrigin, size: size, within: visible)
        }

        isApplyingProgrammaticFrame = true
        panel.setFrame(
            NSRect(origin: targetOrigin, size: size),
            display: true,
            animate: animated
        )
        isApplyingProgrammaticFrame = false
        panel.invalidateShadow()
    }

    private func clampOrigin(_ origin: NSPoint, size: NSSize, within visible: NSRect) -> NSPoint {
        let glassPad: CGFloat = 10
        let minX = visible.minX - glassPad
        let maxX = max(minX, visible.maxX - size.width + glassPad)
        let minY = visible.minY - glassPad
        let maxY = max(minY, visible.maxY - size.height + 12)
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    // MARK: - Keyboard Event Router

    private func installKeyboardMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.panel.isVisible else { return event }
            let settingsWindowIsKey = NSApp.windows.contains(where: {
                $0 !== self.panel && !(QLPreviewPanel.sharedPreviewPanelExists() && $0 === QLPreviewPanel.shared()) && $0.isVisible && $0.isKeyWindow
            })
            guard !settingsWindowIsKey && NSApp.modalWindow == nil else { return event }
            if self.handleKeyEvent(event) {
                return nil
            }
            return event
        }
    }

    private var isComposingMarkedText: Bool {
        if let tv = panel.firstResponder as? NSTextView {
            return tv.hasMarkedText()
        }
        return false
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = Int(event.keyCode)
        let composing = isComposingMarkedText

        // When genuine macOS QLPreviewPanel is open:
        if isSystemQuickLookVisible {
            if (keyCode == kVK_Space || keyCode == kVK_Escape) && (mods.isEmpty || mods == .shift) {
                closeSystemQuickLookIfVisible()
                panel.makeKey()
                return true
            }
            if keyCode == kVK_DownArrow && mods.isEmpty {
                viewModel.moveSelection(delta: 1)
                return true
            }
            if keyCode == kVK_UpArrow && mods.isEmpty {
                viewModel.moveSelection(delta: -1)
                return true
            }
            if (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) && (mods.isEmpty || mods == .shift) {
                if let item = viewModel.selectedSummary {
                    executePaste(item: item, mode: mods.contains(.shift) ? .plainTextOnly : .standard)
                }
                return true
            }
        } else if !composing && keyCode == kVK_Space {
            // Space triggers native macOS QLPreviewPanel when search is empty, after arrow/click selection, or with Shift+Space
            if mods == .shift || (mods.isEmpty && (viewModel.query.isEmpty || viewModel.isNavigatingList)) {
                toggleSystemQuickLook()
                return true
            }
        }

        // Down / Up arrows (+ PageDown / PageUp + Cmd+Up/Down)
        if !composing && keyCode == kVK_DownArrow {
            if mods.isEmpty {
                viewModel.moveSelection(delta: 1)
                return true
            } else if mods == .command {
                viewModel.moveSelection(delta: max(1, viewModel.items.count))
                return true
            } else if mods == .option {
                viewModel.moveSelection(delta: 5)
                return true
            }
        }
        if !composing && keyCode == kVK_UpArrow {
            if mods.isEmpty {
                viewModel.moveSelection(delta: -1)
                return true
            } else if mods == .command {
                viewModel.moveSelection(delta: -max(1, viewModel.items.count))
                return true
            } else if mods == .option {
                viewModel.moveSelection(delta: -5)
                return true
            }
        }
        if !composing && keyCode == kVK_PageDown && mods.isEmpty {
            viewModel.moveSelection(delta: 6)
            return true
        }
        if !composing && keyCode == kVK_PageUp && mods.isEmpty {
            viewModel.moveSelection(delta: -6)
            return true
        }

        // Ctrl+N / Ctrl+P / Ctrl+J / Ctrl+K navigation
        if !composing && mods == .control {
            if keyCode == kVK_ANSI_N || keyCode == kVK_ANSI_J {
                viewModel.moveSelection(delta: 1)
                return true
            }
            if keyCode == kVK_ANSI_P || keyCode == kVK_ANSI_K {
                viewModel.moveSelection(delta: -1)
                return true
            }
        }

        // Return / Shift+Return -> Paste
        if !composing && (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) {
            if mods.isEmpty || mods == .shift {
                if let item = viewModel.selectedSummary {
                    executePaste(item: item, mode: mods.contains(.shift) ? .plainTextOnly : .standard)
                }
                return true
            }
        }

        // Escape: clear search first, then close and restore previous app focus
        if !composing && keyCode == kVK_Escape && mods.isEmpty {
            if !viewModel.query.isEmpty {
                viewModel.query = ""
            } else {
                hide()
                if let prev = previousApp, !prev.isTerminated {
                    prev.activate()
                }
            }
            return true
        }

        // Tab / Shift+Tab: cycle filter pills
        if !composing && keyCode == kVK_Tab && (mods.isEmpty || mods == .shift) {
            viewModel.cycleFilter(delta: mods.contains(.shift) ? -1 : 1)
            return true
        }

        // Cmd + 1...9 -> Hardware keycode quick paste
        if mods == .command, let digit = Self.digitForKeyCode(keyCode) {
            let idx = digit - 1
            if idx < viewModel.items.count {
                let target = viewModel.items[idx]
                viewModel.selectedID = target.id
                executePaste(item: target, mode: .standard)
            }
            return true
        }

        // Cmd + D or Cmd + P -> Pin / Unpin
        if mods == .command && (keyCode == kVK_ANSI_D || keyCode == kVK_ANSI_P) {
            viewModel.togglePinSelected()
            return true
        }

        // Cmd + R -> Reveal in Finder
        if mods == .command && keyCode == kVK_ANSI_R {
            viewModel.revealSelectedInFinder()
            return true
        }

        // Cmd + E -> Reveal masked secret
        if mods == .command && keyCode == kVK_ANSI_E {
            viewModel.isSecretRevealed.toggle()
            refreshSystemQuickLookIfVisible()
            return true
        }

        // Cmd + \ -> Toggle Dual-Island Live Stage
        if mods == .command && keyCode == kVK_ANSI_Backslash {
            viewModel.isPreviewVisible.toggle()
            return true
        }

        // Cmd + , -> Preferences
        if mods == .command && keyCode == kVK_ANSI_Comma {
            onOpenSettings?()
            return true
        }

        // Option + Cmd + C -> Copy Live Text (OCR) or File Path
        if mods == [.command, .option] && keyCode == kVK_ANSI_C {
            if let item = viewModel.selectedSummary {
                executeCopySecondary(item: item)
            }
            return true
        }

        // Cmd + Delete -> Delete selected item
        if mods == .command && (keyCode == kVK_Delete || keyCode == kVK_ForwardDelete) {
            viewModel.deleteSelected()
            return true
        }

        // Option + Cmd + Delete -> Clear all unpinned items
        if mods == [.command, .option] && (keyCode == kVK_Delete || keyCode == kVK_ForwardDelete) {
            viewModel.clearUnpinned()
            return true
        }

        return false
    }

    private static func digitForKeyCode(_ keyCode: Int) -> Int? {
        switch keyCode {
        case kVK_ANSI_1, kVK_ANSI_Keypad1: return 1
        case kVK_ANSI_2, kVK_ANSI_Keypad2: return 2
        case kVK_ANSI_3, kVK_ANSI_Keypad3: return 3
        case kVK_ANSI_4, kVK_ANSI_Keypad4: return 4
        case kVK_ANSI_5, kVK_ANSI_Keypad5: return 5
        case kVK_ANSI_6, kVK_ANSI_Keypad6: return 6
        case kVK_ANSI_7, kVK_ANSI_Keypad7: return 7
        case kVK_ANSI_8, kVK_ANSI_Keypad8: return 8
        case kVK_ANSI_9, kVK_ANSI_Keypad9: return 9
        default: return nil
        }
    }

    private func executePaste(item: CrispSummary, mode: PasteMode) {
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

    private func executeCopySecondary(item: CrispSummary) {
        let msg = PasteService.activatePaste(
            summary: item,
            mode: .copyOCROrPathOnly,
            previousApp: nil,
            monitor: monitor,
            autoPaste: false
        )
        viewModel.flashToast(msg)
    }

    /// Renders a high-DPI PNG preview of the multi-island Liquid Glass layout using SwiftUI ImageRenderer.
    func exportSnapshotPNG(to outputPath: String) -> Bool {
        viewModel.reload(preserveSelection: false)
        let size = desiredSize
        let snapshotScene = ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.78, green: 0.84, blue: 0.97),
                    Color(red: 0.86, green: 0.82, blue: 0.96),
                    Color(red: 0.79, green: 0.89, blue: 0.95)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color(red: 0.45, green: 0.48, blue: 0.98).opacity(0.22))
                .frame(width: 360, height: 360)
                .blur(radius: 50)
                .offset(x: -220, y: -120)
            Circle()
                .fill(Color(red: 0.16, green: 0.74, blue: 0.88).opacity(0.20))
                .frame(width: 340, height: 340)
                .blur(radius: 50)
                .offset(x: 240, y: 110)

            LiquidGlassRootView(vm: viewModel, isSnapshotRender: true)
                .frame(width: size.width, height: size.height)
        }
        .frame(width: size.width + 32, height: size.height + 32)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

        let renderer = ImageRenderer(content: snapshotScene)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try pngData.write(to: URL(fileURLWithPath: outputPath))
            return true
        } catch {
            return false
        }
    }

    @objc private func handleClipboardIngested() {
        if panel.isVisible {
            reloadResults(preserveSelection: true)
        }
    }

    @objc private func handlePanelDidMove() {
        guard !isApplyingProgrammaticFrame,
              panel.isVisible,
              (NSEvent.pressedMouseButtons & 1) != 0 else {
            return
        }
        let cur = panel.frame
        CrispPopupPosition.savedCustomTopLeft = NSPoint(x: cur.minX, y: cur.maxY)
        if viewModel.popupPosition != .custom {
            CrispPopupPosition.saved = .custom
            isApplyingProgrammaticFrame = true
            viewModel.popupPosition = .custom
            isApplyingProgrammaticFrame = false
        }
    }

    @objc private func handleAppResignedActive() {
        if NSApp.modalWindow != nil { return }
        hide()
    }
}
