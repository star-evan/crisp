import AppKit
import Carbon
import SwiftUI

final class CrispPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class CrispPanelController: NSObject {
    let panel: CrispPanel
    let viewModel = CrispViewModel()
    private let monitor: ClipboardMonitor
    private var hostingView: NSHostingView<LiquidGlassRootView>!
    private var previousApp: NSRunningApplication?
    private var keyMonitor: Any?
    private var isApplyingProgrammaticFrame = false
    private var savedPreZoomFrame: NSRect?

    var onOpenSettings: (() -> Void)?
    var onTriggerMaccyImport: (() -> Void)?
    var statusItemFrameProvider: (() -> NSRect?)?

    private static let dualWidth: CGFloat = 908
    private static let singleWidth: CGFloat = 600
    private static let fullHeight: CGFloat = 576
    private static let emptyHeight: CGFloat = 322

    init(monitor: ClipboardMonitor) {
        self.monitor = monitor
        self.panel = CrispPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.dualWidth, height: Self.fullHeight),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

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
            selector: #selector(handlePanelResignedKey),
            name: NSWindow.didResignKeyNotification,
            object: panel
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePanelResignedKey),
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
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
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
        viewModel.onZoomStateChanged = { [weak self] zoomed in
            self?.applyZoomWindowTransition(zoomed: zoomed)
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
        if panel.isVisible && NSApp.isActive && panel.isKeyWindow {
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

        savedPreZoomFrame = nil
        viewModel.resetTransientStateOnOpen()
        viewModel.popupPosition = CrispPopupPosition.saved
        viewModel.reload(preserveSelection: false)
        syncPanelFrame(repositionToAnchor: true, animated: false)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            self?.panel.makeKey()
            self?.viewModel.focusToken &+= 1
        }
    }

    func hide() {
        savedPreZoomFrame = nil
        if viewModel.isQuickLookZoomed {
            viewModel.isQuickLookZoomed = false
        }
        panel.orderOut(nil)
    }

    private func applyZoomWindowTransition(zoomed: Bool) {
        if zoomed {
            savedPreZoomFrame = panel.frame
            panel.makeFirstResponder(nil)

            let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
            guard let visible = screen?.visibleFrame else { return }
            let targetW = min(1240, round(visible.width * 0.84))
            let targetH = min(840, round(visible.height * 0.85))
            let focusRect = NSRect(
                x: round(visible.midX - targetW / 2.0),
                y: round(visible.midY - targetH / 2.0),
                width: targetW,
                height: targetH
            )
            isApplyingProgrammaticFrame = true
            panel.setFrame(focusRect, display: true, animate: false)
            isApplyingProgrammaticFrame = false
        } else {
            isApplyingProgrammaticFrame = true
            if let restore = savedPreZoomFrame {
                panel.setFrame(restore, display: true, animate: false)
                savedPreZoomFrame = nil
            } else {
                syncPanelFrame(repositionToAnchor: false, animated: false)
            }
            isApplyingProgrammaticFrame = false
            DispatchQueue.main.async { [weak self] in
                self?.viewModel.focusToken &+= 1
            }
        }
    }

    func setPopupPosition(_ position: CrispPopupPosition) {
        viewModel.popupPosition = position
    }

    func reloadResults(preserveSelection: Bool) {
        viewModel.reload(preserveSelection: preserveSelection)
    }

    private func syncPanelFrame(repositionToAnchor: Bool, animated: Bool) {
        let size = desiredSize
        let mouseLoc = NSEvent.mouseLocation
        let mode = viewModel.popupPosition

        // When using a user-dragged custom anchor, find the screen containing that saved point first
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
                // True Top-Right Corner of the active screen (accounting for 22pt transparent shadow padding so glass sits 12pt from screen edge & 10pt below menu bar)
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

    /// LiquidGlassRootView has a 22pt outer transparent shadow margin, so allow +/-12pt overhang
    /// so the visible glass card can sit snugly 10-12pt from any screen corner.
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
            let anotherCrispWindowIsKey = NSApp.windows.contains(where: { $0 !== self.panel && $0.isVisible && $0.isKeyWindow })
            guard !anotherCrispWindowIsKey && NSApp.modalWindow == nil else { return event }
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
        // Strip .numericPad, .function (always set on macOS arrow keys!), and .capsLock!
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = Int(event.keyCode)

        // Let Chinese/CJK IME candidate bar handle arrow/enter/esc while actively composing pinyin
        let composing = isComposingMarkedText

        // Dedicated Quick Look Focus Zoom keyboard shortcuts
        if viewModel.isQuickLookZoomed {
            if keyCode == kVK_Space && (mods.isEmpty || mods == .shift) {
                viewModel.toggleQuickLookZoom()
                return true
            }
            if keyCode == kVK_Escape && mods.isEmpty {
                viewModel.toggleQuickLookZoom()
                return true
            }
            if (keyCode == kVK_DownArrow || keyCode == kVK_RightArrow) && mods.isEmpty {
                viewModel.moveSelection(delta: 1)
                return true
            }
            if (keyCode == kVK_UpArrow || keyCode == kVK_LeftArrow) && mods.isEmpty {
                viewModel.moveSelection(delta: -1)
                return true
            }
            if (keyCode == kVK_ANSI_Equal || keyCode == kVK_ANSI_KeypadPlus) && (mods.isEmpty || mods == .command || mods == .shift) {
                viewModel.imageZoomScale = min(4.0, viewModel.imageZoomScale + 0.5)
                return true
            }
            if (keyCode == kVK_ANSI_Minus || keyCode == kVK_ANSI_KeypadMinus) && (mods.isEmpty || mods == .command) {
                viewModel.imageZoomScale = max(1.0, viewModel.imageZoomScale - 0.5)
                return true
            }
            if (keyCode == kVK_ANSI_0 || keyCode == kVK_ANSI_Keypad0) && (mods.isEmpty || mods == .command) {
                viewModel.imageZoomScale = 1.0
                return true
            }
        } else if !composing && keyCode == kVK_Space {
            // Space opens Quick Look Focus Zoom when query is empty, after arrow/click list selection, or with Shift+Space
            if mods == .shift || (mods.isEmpty && (viewModel.query.isEmpty || viewModel.isNavigatingList)) {
                viewModel.toggleQuickLookZoom()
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

        // Cmd + 1...9 -> Hardware keycode quick paste (works even under Chinese Pinyin IME!)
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

        // Option + Cmd + C -> Copy Live Text (OCR) or File Path (avoids clashing with Shift+Cmd+C global hotkey!)
        if mods == [.command, .option] && keyCode == kVK_ANSI_C {
            if let item = viewModel.selectedSummary {
                executeCopySecondary(item: item)
            }
            return true
        }

        // Cmd + Delete (or Forward Delete) -> Delete selected item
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
        // Persist user-dragged position whenever physically dragged with the mouse (only in normal unzoomed state)
        guard !isApplyingProgrammaticFrame,
              !viewModel.isQuickLookZoomed,
              panel.isVisible,
              (NSEvent.pressedMouseButtons & 1) != 0 else {
            return
        }
        let cur = panel.frame
        CrispPopupPosition.savedCustomTopLeft = NSPoint(x: cur.minX, y: cur.maxY)
        if viewModel.popupPosition != .custom {
            CrispPopupPosition.saved = .custom
            // Update viewModel without re-triggering programmatic snap
            isApplyingProgrammaticFrame = true
            viewModel.popupPosition = .custom
            isApplyingProgrammaticFrame = false
        }
    }

    @objc private func handlePanelResignedKey() {
        // Don't hide if Settings window or a modal NSOpenPanel is open inside Crisp
        if NSApp.modalWindow != nil { return }
        if NSApp.windows.contains(where: { $0 !== panel && $0.isVisible && $0.isKeyWindow }) {
            return
        }
        if !panel.isKeyWindow {
            hide()
        }
    }
}
