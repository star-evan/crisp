import AppKit
import SwiftUI

struct LiquidGlassRootView: View {
    @Bindable var vm: CrispViewModel
    var isSnapshotRender: Bool = false
    @FocusState private var isSearchFocused: Bool
    @Namespace private var filterNamespace

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            if vm.isQuickLookZoomed, let detail = vm.selectedDetail {
                QuickLookFocusView(vm: vm, detail: detail)
            } else {
                VStack(spacing: 12) {
                    topSearchCapsule

                    if vm.items.isEmpty {
                        emptyStateIsland
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            streamIsland
                                .frame(width: vm.isPreviewVisible ? 390 : 556)

                            if vm.isPreviewVisible {
                                if let detail = vm.selectedDetail {
                                    inspectorIsland(detail: detail)
                                        .frame(maxWidth: .infinity)
                                } else {
                                    Color.clear
                                        .frame(maxWidth: .infinity, maxHeight: 468)
                                }
                            }
                        }
                    }
                }
                .padding(22)
            }
        }
        .onChange(of: vm.focusToken) { _, _ in
            isSearchFocused = true
        }
        .onAppear {
            isSearchFocused = true
        }
    }

    // MARK: - Island 1: OS 27 Spotlight Search & Filter Capsule

    private var topSearchCapsule: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)

            if isSnapshotRender {
                Text(vm.query.isEmpty ? vm.searchPlaceholder : vm.query)
                    .font(.system(size: 15.5, weight: .regular, design: .rounded))
                    .foregroundStyle(vm.query.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(vm.searchPlaceholder, text: $vm.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15.5, weight: .regular, design: .rounded))
                    .lineLimit(1)
                    .focused($isSearchFocused)
            }

            if !vm.query.isEmpty {
                Button {
                    vm.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            // Stationary Fixed-Width Scope Icons (zero overflow, zero horizontal jumping!)
            HStack(spacing: 2) {
                ForEach(CrispFilterTab.allCases, id: \.rawValue) { tab in
                    let isSelected = (vm.currentFilter == tab)
                    Button {
                        vm.currentFilter = tab
                    } label: {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .frame(width: 30, height: 28)
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Color.accentColor.opacity(0.16))
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.75)
                                        )
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(tab.title)
                }
            }
            .fixedSize()

            // Quick Popup Position Switcher (Flat single-level menu, no nested submenu)
            Menu {
                Picker("Popup Position", selection: $vm.popupPosition) {
                    ForEach(CrispPopupPosition.allCases, id: \.rawValue) { pos in
                        Label(pos.title, systemImage: pos.symbolName)
                            .tag(pos)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: vm.popupPosition.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Popup Position: \(vm.popupPosition.title)")

            Button {
                vm.isPreviewVisible.toggle()
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(vm.isPreviewVisible ? Color.accentColor : .secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Toggle Live Preview Island (⌘\\)")
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background {
            if isSnapshotRender {
                Capsule()
                    .fill(.white.opacity(0.76))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.92), lineWidth: 1))
            }
        }
        .glassEffect(.regular.interactive(), in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
    }

    // MARK: - Stationary Full-Height Empty State (Zero Window Jumping on Filter Switch!)

    private var emptyStateHeadline: String {
        if !vm.query.isEmpty {
            return "No Matches for “\(vm.query)”"
        }
        switch vm.currentFilter {
        case .all: return "Clipboard Stream is Ready"
        case .images: return "No Images Yet"
        case .text: return "No Text or Code Yet"
        case .files: return "No Files Yet"
        case .linksColors: return "No Links or Colors Yet"
        case .pinned: return "No Pinned Items"
        }
    }

    private var emptyStateSubtitle: String {
        if !vm.query.isEmpty {
            return "Try another keyword or press Esc to clear search."
        }
        switch vm.currentFilter {
        case .all:
            return "Copy any screenshot, file, color, or snippet — Crisp indexes text inside images automatically."
        case .pinned:
            return "Select any clipboard item and press ⌘D to pin it permanently."
        default:
            return "Press Tab to switch categories, or copy new content."
        }
    }

    private var emptyStateIsland: some View {
        VStack(spacing: 12) {
            Image(systemName: vm.query.isEmpty ? vm.currentFilter.symbolName : "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)

            VStack(spacing: 4) {
                Text(emptyStateHeadline)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)

                Text(emptyStateSubtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            if vm.query.isEmpty && vm.currentFilter == .all {
                HStack(spacing: 10) {
                    Button("Load Showcase Samples") {
                        vm.loadShowcaseSamples()
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 468)
        .padding(.horizontal, 24)
        .background {
            if isSnapshotRender {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.white.opacity(0.76))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(.white.opacity(0.92), lineWidth: 1)
                    )
            }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.13), radius: 16, y: 7)
    }

    // MARK: - Island 2: Left History Stream

    private var streamIsland: some View {
        VStack(spacing: 0) {
            if isSnapshotRender {
                VStack(spacing: 5) {
                    ForEach(Array(vm.items.prefix(6).enumerated()), id: \.element.id) { index, item in
                        LiquidClipboardRow(
                            item: item,
                            rowIndex: index,
                            isSelected: item.id == vm.selectedSummary?.id
                        )
                    }
                }
                .padding(9)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 5) {
                            ForEach(Array(vm.items.enumerated()), id: \.element.id) { index, item in
                                LiquidClipboardRow(
                                    item: item,
                                    rowIndex: index,
                                    isSelected: item.id == vm.selectedSummary?.id,
                                    onDelete: {
                                        vm.deleteItem(id: item.id)
                                    }
                                )
                                .id(item.id)
                                .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                                .onTapGesture {
                                    vm.isNavigatingList = true
                                    vm.selectedID = item.id
                                }
                                .contextMenu {
                                    Button("Paste") {
                                        vm.selectedID = item.id
                                        vm.onPasteAction?(item, .standard)
                                    }
                                    Button("Paste as Plain Text") {
                                        vm.selectedID = item.id
                                        vm.onPasteAction?(item, .plainTextOnly)
                                    }
                                    if item.kind == .image || item.kind == .file {
                                        Button(item.kind == .image ? "Copy Live Text (OCR)" : "Copy File Path") {
                                            vm.selectedID = item.id
                                            vm.onCopySecondaryAction?(item)
                                        }
                                    }
                                    Divider()
                                    Button(item.is_pinned ? "Unpin" : "Pin to Top") {
                                        vm.selectedID = item.id
                                        vm.togglePinSelected()
                                    }
                                    Button("Delete", role: .destructive) {
                                        vm.selectedID = item.id
                                        vm.deleteSelected()
                                    }
                                }
                            }
                        }
                        .padding(9)
                    }
                    .onChange(of: vm.selectedID) { _, newID in
                        if let id = newID {
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(id, anchor: nil)
                            }
                        }
                    }
                }
            }

            // Minimal OS 27 Floating Keycap Bar
            HStack(spacing: 10) {
                if let toast = vm.toastMessage {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .transition(.opacity)
                } else {
                    KeycapHint(keys: "↵", label: "Paste")
                    KeycapHint(keys: "Space", label: "Zoom")
                    KeycapHint(keys: "⌘D", label: "Pin")
                    KeycapHint(keys: "⌘,", label: "Prefs")
                }
                Spacer()
                Text(String(format: "%.2fms", Double(vm.elapsedMicros) / 1000.0))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(height: 468)
        .background {
            if isSnapshotRender {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.white.opacity(0.76))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(.white.opacity(0.92), lineWidth: 1)
                    )
            }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.13), radius: 16, y: 7)
    }

    // MARK: - Island 3: Right Live Preview & OCR Stage

    private func inspectorIsland(detail: CrispDetail) -> some View {
        let item = detail.summary
        return VStack(alignment: .leading, spacing: 12) {
            // Top Floating Inspector Bar
            HStack(spacing: 10) {
                AppBadgeIcon(bundleID: item.source_bundle_id, kind: item.kind, size: 28)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 5) {
                        Text(item.source_app.isEmpty ? "Clipboard" : item.source_app)
                        Text("·")
                        Text(CrispFormatting.relativeTime(fromUnixMs: item.last_copied_ms))
                        if item.copy_count > 1 {
                            Text("· ×\(item.copy_count)")
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                Button {
                    vm.toggleQuickLookZoom()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .help("Focus Zoom (Space)")

                Button {
                    vm.togglePinSelected()
                } label: {
                    Image(systemName: item.is_pinned ? "pin.slash.fill" : "pin")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .help(item.is_pinned ? "Unpin (⌘D)" : "Pin (⌘D)")

                Button {
                    vm.deleteItem(id: item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .help("Delete Item (⌘⌫)")

                if item.kind == .file {
                    Button("Finder") {
                        vm.revealSelectedInFinder()
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }

                Button("Paste ↵") {
                    vm.onPasteAction?(item, .standard)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }

            // Dynamic Content Stage
            inspectorBody(detail: detail)
        }
        .padding(16)
        .frame(height: 468)
        .background {
            if isSnapshotRender {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.white.opacity(0.76))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(.white.opacity(0.92), lineWidth: 1)
                    )
            }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.13), radius: 16, y: 7)
    }

    @ViewBuilder
    private func inspectorBody(detail: CrispDetail) -> some View {
        let item = detail.summary
        switch item.kind {
        case .image:
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.14))
                        .overlay {
                            if let nsImg = ThumbnailCache.shared.cachedImage(at: item.image_path ?? item.thumb_path) {
                                Image(nsImage: nsImg)
                                    .resizable()
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .padding(8)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )

                    if !detail.ocr_text.isEmpty {
                        Button {
                            vm.onCopySecondaryAction?(item)
                        } label: {
                            Label("Copy Live Text", systemImage: "doc.viewfinder")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .environment(\.colorScheme, .dark)
                        .padding(10)
                    }
                }
                .frame(height: detail.ocr_text.isEmpty ? 370 : 238)

                if !detail.ocr_text.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Live Text", systemImage: "text.viewfinder")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("⌥⌘C")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }

                        if isSnapshotRender {
                            Text(detail.ocr_text)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary.opacity(0.9))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        } else {
                            ScrollView(.vertical, showsIndicators: false) {
                                Text(detail.ocr_text)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                            )
                    )
                }
            }

        case .file:
            FileInspectorStage(detail: detail, onCopyPath: {
                vm.onCopySecondaryAction?(item)
            })

        case .color:
            ColorInspectorStage(item: item, onCopyString: { str in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(str, forType: .string)
                vm.flashToast("Copied \(str)")
            })

        case .text, .code, .link:
            ZStack(alignment: .topTrailing) {
                ScrollView(.vertical, showsIndicators: true) {
                    let displayedText = (item.is_sensitive && !vm.isSecretRevealed)
                        ? "\(item.preview_lines.first ?? "••••••••••••")\n\nSensitive token hidden in preview. Press ↵ to paste directly or ⌘E to reveal."
                        : detail.full_text

                    Text(displayedText)
                        .font(
                            (item.kind == .code || item.is_sensitive)
                                ? .system(size: 12.5, weight: .regular, design: .monospaced)
                                : .system(size: 13.5, weight: .regular)
                        )
                        .lineSpacing(3.5)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                        )
                )

                if item.is_sensitive {
                    Button(vm.isSecretRevealed ? "Hide ⌘E" : "Reveal ⌘E") {
                        vm.isSecretRevealed.toggle()
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .padding(10)
                }
            }
        }
    }
}

// MARK: - Concentric Liquid Row Card

private struct LiquidClipboardRow: View {
    let item: CrispSummary
    let rowIndex: Int
    let isSelected: Bool
    var onDelete: (() -> Void)? = nil

    @State private var quickLookImage: NSImage?
    @State private var isHovered = false
    @State private var isDeleteHovered = false

    var body: some View {
        HStack(spacing: 11) {
            leadingVisual

            VStack(alignment: .leading, spacing: 3.5) {
                primaryContent

                HStack(spacing: 5) {
                    if item.is_pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.accentColor)
                    }
                    if !item.source_app.isEmpty {
                        Text(item.source_app)
                            .lineLimit(1)
                    }
                    Text("·")
                    Text(
                        item.kind == .image
                            ? "\(item.width)×\(item.height)"
                            : CrispFormatting.relativeTime(fromUnixMs: item.last_copied_ms)
                    )
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 6) {
                if isHovered, let onDelete = onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(isDeleteHovered ? Color.red : .primary.opacity(0.75))
                            .frame(width: 22, height: 20)
                            .background(
                                Capsule()
                                    .fill(isDeleteHovered ? Color.red.opacity(0.18) : Color.primary.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { isDeleteHovered = $0 }
                    .help("Remove item")
                } else if rowIndex < 9 {
                    Text("⌘\(rowIndex + 1)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .frame(minWidth: 22, minHeight: 20)
                        .padding(.horizontal, 5)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(isSelected ? 0.12 : 0.05))
                        )
                } else {
                    Color.clear.frame(width: 22, height: 20)
                }

                let pillText = item.is_sensitive ? "Secret" : item.badge
                let hideSingleLineCharCount = (item.kind == .text && !item.is_sensitive && item.line_count <= 1)
                if !pillText.isEmpty && item.kind != .image && !hideSingleLineCharCount {
                    Text(pillText)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(0.06))
                        )
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, item.kind == .image ? 8 : 9)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(Color.accentColor.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.9)
                    )
            } else if isHovered {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            }
        }
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                isDeleteHovered = false
            }
        }
        .task(id: item.id) {
            if item.kind == .file, let fp = item.file_path {
                ThumbnailCache.shared.loadQuickLookThumbnail(
                    forFile: fp,
                    size: CGSize(width: 96, height: 96)
                ) { img in
                    quickLookImage = img
                }
            }
        }
    }

    @ViewBuilder
    private var leadingVisual: some View {
        switch item.kind {
        case .image:
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.black.opacity(0.16))
                if let img = ThumbnailCache.shared.cachedImage(at: item.thumb_path ?? item.image_path) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 110, height: 64)
                        .clipped()
                }
            }
            .frame(width: 110, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
            )

        case .file:
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                if let ql = quickLookImage {
                    Image(nsImage: ql)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipped()
                } else {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

        case .color:
            let nsColor = item.color_rgba.map(NSColor.fromRGBA) ?? .controlAccentColor
            Circle()
                .fill(Color(nsColor: nsColor))
                .frame(width: 30, height: 30)
                .shadow(color: Color(nsColor: nsColor).opacity(0.45), radius: 5, y: 2)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: 1))

        case .text, .code, .link:
            AppBadgeIcon(bundleID: item.source_bundle_id, kind: item.kind, size: 30)
        }
    }

    @ViewBuilder
    private var primaryContent: some View {
        switch item.kind {
        case .image:
            if let ocrHit = item.ocr_snippet, !ocrHit.isEmpty {
                Text(ocrHit)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(2)
            } else if let first = item.preview_lines.first, !first.isEmpty, first != item.subtitle {
                Text(first)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            } else {
                Text("\(CrispFormatting.formatBytes(item.byte_size)) Image")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }

        case .file:
            Text(item.title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)

        case .color:
            Text(item.title)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .lineLimit(1)

        case .code:
            Text(item.preview_lines.prefix(2).joined(separator: "\n"))
                .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                .lineLimit(2)

        case .link, .text:
            Text(item.preview_lines.prefix(2).joined(separator: "\n"))
                .font(
                    item.is_sensitive
                        ? .system(size: 12, weight: .medium, design: .monospaced)
                        : .system(size: 12.5, weight: .regular)
                )
                .lineLimit(2)
        }
    }
}

// MARK: - Sub-Components

private struct AppBadgeIcon: View {
    let bundleID: String
    let kind: CrispItemKind
    let size: CGFloat

    var body: some View {
        if let icon = ThumbnailCache.shared.appIcon(bundleID: bundleID) {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: size, height: size)
        }
    }

    private var fallbackSymbol: String {
        switch kind {
        case .image: return "photo"
        case .file: return "folder"
        case .color: return "eyedropper"
        case .code: return "curlybraces"
        case .link: return "safari"
        case .text: return "text.alignleft"
        }
    }
}

private struct KeycapHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )
            Text(label)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.secondary)
        }
    }
}

private struct FileInspectorStage: View {
    let detail: CrispDetail
    let onCopyPath: () -> Void
    @State private var previewImage: NSImage?

    var body: some View {
        let item = detail.summary
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay {
                    if let img = previewImage {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(14)
                    } else {
                        Image(systemName: "doc.viewfinder")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 250)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(item.badge)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))

                    if item.byte_size > 0 {
                        Text(CrispFormatting.formatBytes(item.byte_size))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Copy Path ⌥⌘C", action: onCopyPath)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }

                Text(item.file_path ?? item.title)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(3)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            Spacer(minLength: 0)
        }
        .task(id: item.id) {
            guard let fp = item.file_path else { return }
            let ext = URL(fileURLWithPath: fp).pathExtension.lowercased()
            if ["png", "jpg", "jpeg", "webp", "heic", "gif", "tiff"].contains(ext),
               let direct = ThumbnailCache.shared.cachedImage(at: fp) {
                previewImage = direct
            } else {
                ThumbnailCache.shared.loadQuickLookThumbnail(
                    forFile: fp,
                    size: CGSize(width: 640, height: 480)
                ) { img in
                    previewImage = img
                }
            }
        }
    }
}

private struct ColorInspectorStage: View {
    let item: CrispSummary
    let onCopyString: (String) -> Void

    var body: some View {
        let rgba = item.color_rgba ?? 0x6366F1FF
        let nsColor = NSColor.fromRGBA(rgba)
        let r = (rgba >> 24) & 0xFF
        let g = (rgba >> 16) & 0xFF
        let b = (rgba >> 8) & 0xFF
        let hex = String(format: "#%02X%02X%02X", r, g, b)
        let rgb = "rgb(\(r), \(g), \(b))"
        let swiftUICode = String(
            format: "Color(red: %.3f, green: %.3f, blue: %.3f)",
            Double(r) / 255.0,
            Double(g) / 255.0,
            Double(b) / 255.0
        )

        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(nsColor: nsColor))
                .frame(height: 150)
                .shadow(color: Color(nsColor: nsColor).opacity(0.35), radius: 16, y: 6)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                )

            VStack(spacing: 8) {
                ForEach([("HEX", hex), ("CSS RGB", rgb), ("SwiftUI", swiftUICode)], id: \.0) { label, value in
                    HStack {
                        Text(label)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 65, alignment: .leading)
                        Text(value)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                        Spacer()
                        Button("Copy") {
                            onCopyString(value)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
                }
            }
            Spacer(minLength: 0)
        }
    }
}
