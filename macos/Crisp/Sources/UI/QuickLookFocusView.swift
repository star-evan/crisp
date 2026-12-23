import AppKit
import Quartz
import SwiftUI

struct QuickLookFocusView: View {
    @Bindable var vm: CrispViewModel
    let detail: CrispDetail

    @State private var showOCRDrawer: Bool = false
    @State private var pinchBaseScale: CGFloat = 1.0

    var body: some View {
        let item = detail.summary
        let currentIndex = (vm.items.firstIndex(where: { $0.id == item.id }) ?? 0) + 1

        VStack(spacing: 14) {
            // Top Focus Toolbar
            HStack(spacing: 12) {
                if let appIcon = ThumbnailCache.shared.appIcon(bundleID: item.source_bundle_id) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 30, height: 30)
                } else {
                    Image(systemName: "eye")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        Text(item.source_app.isEmpty ? "Clipboard" : item.source_app)
                        if item.kind == .image && item.width > 0 {
                            Text("· \(item.width)×\(item.height)")
                        } else if item.line_count > 1 {
                            Text("· \(item.line_count) lines")
                        }
                        if item.byte_size > 0 {
                            Text("· \(CrispFormatting.formatBytes(item.byte_size))")
                        }
                        Text("· \(CrispFormatting.relativeTime(fromUnixMs: item.last_copied_ms))")
                        Text("· \(currentIndex)/\(vm.items.count)")
                            .foregroundStyle(.tertiary)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                // Image Zoom & Live Text Controls
                if item.kind == .image {
                    HStack(spacing: 4) {
                        Button {
                            vm.imageZoomScale = max(1.0, vm.imageZoomScale - 0.5)
                        } label: {
                            Image(systemName: "minus.magnifyingglass")
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.small)
                        .disabled(vm.imageZoomScale <= 1.01)

                        Button("\(Int(round(vm.imageZoomScale * 100)))%") {
                            vm.imageZoomScale = (vm.imageZoomScale > 1.05) ? 1.0 : 2.0
                        }
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .help("Click to toggle 100% / 200% zoom")

                        Button {
                            vm.imageZoomScale = min(4.0, vm.imageZoomScale + 0.5)
                        } label: {
                            Image(systemName: "plus.magnifyingglass")
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.small)
                        .disabled(vm.imageZoomScale >= 3.99)
                    }

                    if !detail.ocr_text.isEmpty {
                        Button {
                            showOCRDrawer.toggle()
                        } label: {
                            Label("Live Text", systemImage: "text.viewfinder")
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)

                        Button {
                            vm.onCopySecondaryAction?(item)
                        } label: {
                            Label("Copy OCR", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                } else if item.kind == .file {
                    Button("Show in Finder") {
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

                Button {
                    vm.toggleQuickLookZoom()
                } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .help("Exit Focus View (Space / Esc)")
            }

            // Main Expanded Content Stage
            focusStageBody(item: item)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Subtle Footer Navigation Hints
            HStack(spacing: 14) {
                if let toast = vm.toastMessage {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                } else {
                    focusHint("Space / Esc", "Exit Zoom")
                    focusHint("↑ ↓", "Prev / Next Item")
                    if item.kind == .image {
                        focusHint("+ / - / Double-Click", "Zoom Image")
                        if !detail.ocr_text.isEmpty {
                            focusHint("⌥⌘C", "Copy OCR")
                        }
                    }
                    focusHint("↵", "Paste")
                }
                Spacer()
            }
            .padding(.horizontal, 4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
        .padding(22)
    }

    @ViewBuilder
    private func focusStageBody(item: CrispSummary) -> some View {
        switch item.kind {
        case .image:
            HStack(spacing: 12) {
                GeometryReader { geo in
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.black.opacity(0.16))

                        if let nsImg = ThumbnailCache.shared.cachedImage(at: item.image_path ?? item.thumb_path) {
                            if vm.imageZoomScale <= 1.01 {
                                Image(nsImage: nsImg)
                                    .resizable()
                                    .scaledToFit()
                                    .padding(12)
                                    .frame(width: geo.size.width, height: geo.size.height)
                            } else {
                                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                                    Image(nsImage: nsImg)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(
                                            width: max(200, (geo.size.width - 24) * vm.imageZoomScale),
                                            height: max(200, (geo.size.height - 24) * vm.imageZoomScale)
                                        )
                                        .padding(12)
                                }
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
                    .onTapGesture(count: 2) {
                        vm.imageZoomScale = (vm.imageZoomScale > 1.05) ? 1.0 : 2.0
                    }
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                let next = pinchBaseScale * value.magnification
                                vm.imageZoomScale = min(4.0, max(1.0, next))
                            }
                            .onEnded { _ in
                                pinchBaseScale = vm.imageZoomScale
                            }
                    )
                }

                if showOCRDrawer && !detail.ocr_text.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Recognized Live Text", systemImage: "text.viewfinder")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)

                        ScrollView(.vertical, showsIndicators: true) {
                            Text(detail.ocr_text)
                                .font(.system(size: 13.5))
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(14)
                    .frame(width: 310)
                    .frame(maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                            )
                    )
                }
            }

        case .file:
            if let fp = item.file_path, FileManager.default.fileExists(atPath: fp) {
                NativeQLPreviewRepresentable(fileURL: URL(fileURLWithPath: fp))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.questionmark")
                        .font(.system(size: 42, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(item.file_path ?? item.title)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }

        case .color:
            let rgba = item.color_rgba ?? 0x6366F1FF
            let nsColor = NSColor.fromRGBA(rgba)
            VStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(nsColor: nsColor))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .shadow(color: Color(nsColor: nsColor).opacity(0.35), radius: 22, y: 8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.4), lineWidth: 1.5)
                    )
                Text("\(item.title) · \(item.subtitle)")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
            }

        case .text, .code, .link:
            ScrollView(.vertical, showsIndicators: true) {
                let displayedText = (item.is_sensitive && !vm.isSecretRevealed)
                    ? "\(item.preview_lines.first ?? "••••••••••••")\n\nSensitive token hidden. Press ⌘E to reveal or ↵ to paste."
                    : detail.full_text

                Text(displayedText)
                    .font(
                        (item.kind == .code || item.is_sensitive)
                            ? .system(size: 14, weight: .regular, design: .monospaced)
                            : .system(size: 16, weight: .regular)
                    )
                    .lineSpacing(5.5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
            )
        }
    }

    private func focusHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}

/// Embeds macOS Finder's native Quick Look engine (`QLPreviewView`) for inline video playback, multi-page PDFs, and documents.
private struct NativeQLPreviewRepresentable: NSViewRepresentable {
    let fileURL: URL

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        if let qlView = QLPreviewView(frame: container.bounds, style: .normal) {
            qlView.autoresizingMask = [.width, .height]
            qlView.autostarts = true
            qlView.previewItem = fileURL as NSURL
            container.addSubview(qlView)
        }
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let qlView = nsView.subviews.compactMap({ $0 as? QLPreviewView }).first {
            qlView.previewItem = fileURL as NSURL
        }
    }
}
