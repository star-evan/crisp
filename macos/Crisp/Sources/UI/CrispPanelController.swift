import AppKit
import Carbon
import SwiftUI

final class CrispPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CrispPanelController: NSObject {
    let panel: CrispPanel
    let viewModel = CrispViewModel()
    private let monitor: ClipboardMonitor
    private var hostingView: NSHostingView<LiquidGlassRootView>!
    private var previousApp: NSRunningApplication?
    private var keyMonitor: Any?

    var onOpenSettings: (() -> Void)?
    var onTriggerMaccyImport: (() -> Void)?

    private static let dualWidth: CGFloat = 908
    private static let singleWidth: CGFloat = 600
    private static let fullHeight: CGFloat = 576
    private static let emptyHeight: CGFloat = 322

    init(monitor: ClipboardMonitor) {
        self.monitor = monitor
        self.panel = CrispPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.dualWidth, height: Self.fullHeight),
            styleMask: [.nonactivatingPanel, .borderless],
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
    }

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // NSGlassEffectView renders its own native per-island refractive rim & soft elevation shadow;
        // disabling legacy outer rectangular window shadow prevents double/boxy shadow artifacts.
        panel.hasShadow = false
    }

    private func bindViewModel() {
        viewModel.onLayoutGeometryChanged = { [weak self] in
            self?.syncPanelFrame(centerOnScreen: false, animated: true)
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
        if viewModel.items.isEmpty {
            return NSSize(width: Self.singleWidth, height: Self.emptyHeight)
        } else if viewModel.showsDualIslands {
            return NSSize(width: Self.dualWidth, height: Self.fullHeight)
        } else {
            return NSSize(width: Self.singleWidth, height: Self.fullHeight)
        }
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

        viewModel.reload(preserveSelection: false)
        syncPanelFrame(centerOnScreen: true, animated: false)

        panel.makeKeyAndOrderFront(nil)
        viewModel.focusToken &+= 1
    }

    func hide() {
        panel.orderOut(nil)
    }

    func reloadResults(preserveSelection: Bool) {
        viewModel.reload(preserveSelection: preserveSelection)
        if panel.isVisible {
            syncPanelFrame(centerOnScreen: false, animated: true)
        }
    }

    private func syncPanelFrame(centerOnScreen: Bool, animated: Bool) {
        let size = desiredSize
        let mouseLoc = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if centerOnScreen, let screen = activeScreen {
            let visible = screen.visibleFrame
            let x = round(visible.midX - size.width / 2.0)
            let topAnchorY = visible.minY + (visible.height * 0.80)
            let y = round(topAnchorY - size.height)
            panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true, animate: animated)
        } else {
            // Keep top-center pinned so switching between empty/single/dual islands feels anchored like Spotlight!
            let cur = panel.frame
            let topY = cur.maxY
            let midX = cur.midX
            let newRect = NSRect(
                x: round(midX - size.width / 2.0),
                y: round(topY - size.height),
                width: size.width,
                height: size.height
            )
            panel.setFrame(newRect, display: true, animate: animated)
        }
        panel.invalidateShadow()
    }

    // MARK: - Keyboard Event Router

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
        let keyCode = Int(event.keyCode)

        // Up / Down arrows
        if keyCode == kVK_DownArrow && (flags.isEmpty || flags == .numericPad || flags == .function) {
            viewModel.moveSelection(delta: 1)
            return true
        }
        if keyCode == kVK_UpArrow && (flags.isEmpty || flags == .numericPad || flags == .function) {
            viewModel.moveSelection(delta: -1)
            return true
        }

        // Ctrl+N / Ctrl+P
        if flags == .control {
            if chars == "n" { viewModel.moveSelection(delta: 1); return true }
            if chars == "p" { viewModel.moveSelection(delta: -1); return true }
        }

        // Return / Shift+Return
        if keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
            if let item = viewModel.selectedSummary {
                executePaste(item: item, mode: flags.contains(.shift) ? .plainTextOnly : .standard)
            }
            return true
        }

        // Escape: clear search first, then close
        if keyCode == kVK_Escape {
            if !viewModel.query.isEmpty {
                viewModel.query = ""
            } else {
                hide()
            }
            return true
        }

        // Tab / Shift+Tab: cycle filter pills
        if keyCode == kVK_Tab {
            viewModel.cycleFilter(delta: flags.contains(.shift) ? -1 : 1)
            return true
        }

        // Cmd + 1...9 -> Quick Paste
        if flags == .command, let digit = Int(chars), (1...9).contains(digit) {
            let idx = digit - 1
            if idx < viewModel.items.count {
                let target = viewModel.items[idx]
                viewModel.selectedID = target.id
                executePaste(item: target, mode: .standard)
            }
            return true
        }

        // Cmd + D -> Pin / Unpin
        if flags == .command && chars == "d" {
            viewModel.togglePinSelected()
            return true
        }

        // Cmd + R -> Reveal in Finder
        if flags == .command && chars == "r" {
            viewModel.revealSelectedInFinder()
            return true
        }

        // Cmd + E -> Reveal masked secret
        if flags == .command && chars == "e" {
            viewModel.isSecretRevealed.toggle()
            return true
        }

        // Cmd + \ -> Toggle Dual-Island Live Stage
        if flags == .command && chars == "\\" {
            withAnimation(.snappy(duration: 0.24)) {
                viewModel.isPreviewVisible.toggle()
            }
            return true
        }

        // Cmd + , -> Preferences
        if flags == .command && chars == "," {
            onOpenSettings?()
            return true
        }

        // Shift + Cmd + C -> Copy Live Text (OCR) or File Path
        if flags == [.command, .shift] && chars == "c" {
            if let item = viewModel.selectedSummary {
                executeCopySecondary(item: item)
            }
            return true
        }

        // Cmd + Delete -> Delete selected item
        if flags == .command && keyCode == kVK_Delete {
            viewModel.deleteSelected()
            return true
        }

        // Option + Cmd + Delete -> Clear all unpinned items
        if flags == [.command, .option] && keyCode == kVK_Delete {
            viewModel.clearUnpinned()
            return true
        }

        return false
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

    @objc private func handlePanelResignedKey() {
        if NSApp.modalWindow == nil {
            hide()
        }
    }
}
