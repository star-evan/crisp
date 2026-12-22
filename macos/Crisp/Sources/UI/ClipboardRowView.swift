import AppKit

/// Custom floating card-style selection row that preserves true image/swatch colors instead of Maccy's solid blue wash.
final class CrispTableRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let cardRect = bounds.insetBy(dx: 6, dy: 2)
        let path = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)

        NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        path.fill()

        NSColor.controlAccentColor.withAlphaComponent(0.55).setStroke()
        path.lineWidth = 1.2
        path.stroke()

        // Crisp left accent bar
        let barRect = NSRect(x: cardRect.minX + 2.5, y: cardRect.minY + 10, width: 3, height: max(12, cardRect.height - 20))
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5)
        NSColor.controlAccentColor.setFill()
        barPath.fill()
    }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }
}

/// High-density, multi-modal clipboard cell view supporting large Retina image cards, QuickLook file previews, color swatches, and 2-line code/text.
final class ClipboardCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("ClipboardCellView")

    private let mediaContainer = NSView()
    private let thumbImageView = NSImageView()
    private let colorSwatchView = NSView()
    private let kindIconView = NSImageView()

    private let primaryLabel = NSTextField(wrappingLabelWithString: "")
    private let secondaryLabel = NSTextField(labelWithString: "")
    private let metaIconView = NSImageView()
    private let metaLabel = NSTextField(labelWithString: "")
    private let badgeField = NSTextField(labelWithString: "")
    private let shortcutField = NSTextField(labelWithString: "")

    private var mediaWidthConstraint: NSLayoutConstraint!
    private var mediaHeightConstraint: NSLayoutConstraint!
    private var textLeadingToMedia: NSLayoutConstraint!
    private var textLeadingToEdge: NSLayoutConstraint!
    private var currentItemID: Int64 = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func rowHeight(for item: CrispSummary) -> CGFloat {
        switch item.kind {
        case .image:
            return 90
        case .file:
            return 70
        case .color:
            return 58
        case .text, .code, .link:
            return item.preview_lines.count > 1 ? 68 : 56
        }
    }

    private func setupViews() {
        wantsLayer = true

        mediaContainer.translatesAutoresizingMaskIntoConstraints = false
        mediaContainer.wantsLayer = true
        mediaContainer.layer?.cornerRadius = 8
        mediaContainer.layer?.masksToBounds = true
        mediaContainer.layer?.borderWidth = 1
        mediaContainer.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbImageView.imageScaling = .scaleProportionallyUpOrDown
        thumbImageView.wantsLayer = true
        thumbImageView.layer?.contentsGravity = .resizeAspectFill

        colorSwatchView.translatesAutoresizingMaskIntoConstraints = false
        colorSwatchView.wantsLayer = true
        colorSwatchView.layer?.cornerRadius = 7

        kindIconView.translatesAutoresizingMaskIntoConstraints = false
        kindIconView.imageScaling = .scaleProportionallyDown
        kindIconView.contentTintColor = .secondaryLabelColor

        mediaContainer.addSubview(thumbImageView)
        mediaContainer.addSubview(colorSwatchView)
        mediaContainer.addSubview(kindIconView)

        primaryLabel.translatesAutoresizingMaskIntoConstraints = false
        primaryLabel.maximumNumberOfLines = 2
        primaryLabel.lineBreakMode = .byTruncatingTail
        primaryLabel.cell?.truncatesLastVisibleLine = true
        primaryLabel.textColor = .labelColor

        secondaryLabel.translatesAutoresizingMaskIntoConstraints = false
        secondaryLabel.maximumNumberOfLines = 1
        secondaryLabel.lineBreakMode = .byTruncatingMiddle
        secondaryLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        secondaryLabel.textColor = .secondaryLabelColor

        metaIconView.translatesAutoresizingMaskIntoConstraints = false
        metaIconView.imageScaling = .scaleProportionallyUpOrDown

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .systemFont(ofSize: 11, weight: .medium)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail

        badgeField.translatesAutoresizingMaskIntoConstraints = false
        badgeField.font = .monospacedSystemFont(ofSize: 10, weight: .semibold)
        badgeField.textColor = .secondaryLabelColor
        badgeField.wantsLayer = true
        badgeField.layer?.cornerRadius = 4.5
        badgeField.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        badgeField.alignment = .center

        shortcutField.translatesAutoresizingMaskIntoConstraints = false
        shortcutField.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        shortcutField.textColor = .secondaryLabelColor
        shortcutField.alignment = .right

        addSubview(mediaContainer)
        addSubview(primaryLabel)
        addSubview(secondaryLabel)
        addSubview(metaIconView)
        addSubview(metaLabel)
        addSubview(badgeField)
        addSubview(shortcutField)

        mediaWidthConstraint = mediaContainer.widthAnchor.constraint(equalToConstant: 124)
        mediaHeightConstraint = mediaContainer.heightAnchor.constraint(equalToConstant: 70)
        textLeadingToMedia = primaryLabel.leadingAnchor.constraint(equalTo: mediaContainer.trailingAnchor, constant: 11)
        textLeadingToEdge = primaryLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)

        NSLayoutConstraint.activate([
            mediaContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            mediaContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            mediaWidthConstraint,
            mediaHeightConstraint,

            thumbImageView.leadingAnchor.constraint(equalTo: mediaContainer.leadingAnchor),
            thumbImageView.trailingAnchor.constraint(equalTo: mediaContainer.trailingAnchor),
            thumbImageView.topAnchor.constraint(equalTo: mediaContainer.topAnchor),
            thumbImageView.bottomAnchor.constraint(equalTo: mediaContainer.bottomAnchor),

            colorSwatchView.leadingAnchor.constraint(equalTo: mediaContainer.leadingAnchor),
            colorSwatchView.trailingAnchor.constraint(equalTo: mediaContainer.trailingAnchor),
            colorSwatchView.topAnchor.constraint(equalTo: mediaContainer.topAnchor),
            colorSwatchView.bottomAnchor.constraint(equalTo: mediaContainer.bottomAnchor),

            kindIconView.centerXAnchor.constraint(equalTo: mediaContainer.centerXAnchor),
            kindIconView.centerYAnchor.constraint(equalTo: mediaContainer.centerYAnchor),
            kindIconView.widthAnchor.constraint(equalToConstant: 20),
            kindIconView.heightAnchor.constraint(equalToConstant: 20),

            shortcutField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            shortcutField.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            shortcutField.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),

            primaryLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            primaryLabel.trailingAnchor.constraint(equalTo: shortcutField.leadingAnchor, constant: -6),

            secondaryLabel.leadingAnchor.constraint(equalTo: primaryLabel.leadingAnchor),
            secondaryLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            secondaryLabel.topAnchor.constraint(equalTo: primaryLabel.bottomAnchor, constant: 2),

            metaIconView.leadingAnchor.constraint(equalTo: primaryLabel.leadingAnchor),
            metaIconView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            metaIconView.widthAnchor.constraint(equalToConstant: 15),
            metaIconView.heightAnchor.constraint(equalToConstant: 15),

            metaLabel.leadingAnchor.constraint(equalTo: metaIconView.trailingAnchor, constant: 5),
            metaLabel.centerYAnchor.constraint(equalTo: metaIconView.centerYAnchor),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeField.leadingAnchor, constant: -6),

            badgeField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            badgeField.centerYAnchor.constraint(equalTo: metaIconView.centerYAnchor)
        ])
    }

    func configure(with item: CrispSummary, rowIndex: Int) {
        currentItemID = item.id
        shortcutField.stringValue = rowIndex < 9 ? "⌘\(rowIndex + 1)" : ""

        // App icon + metadata line
        if let appIcon = ThumbnailCache.shared.appIcon(bundleID: item.source_bundle_id) {
            metaIconView.image = appIcon
            metaIconView.contentTintColor = nil
        } else {
            metaIconView.image = NSImage(systemSymbolName: symbolForKind(item.kind), accessibilityDescription: nil)
            metaIconView.contentTintColor = .secondaryLabelColor
        }

        var metaParts: [String] = []
        if item.is_pinned { metaParts.append("📌 Pinned") }
        if !item.source_app.isEmpty { metaParts.append(item.source_app) }
        metaParts.append(CrispFormatting.relativeTime(fromUnixMs: item.last_copied_ms))
        if item.copy_count > 1 { metaParts.append("×\(item.copy_count)") }
        metaLabel.stringValue = metaParts.joined(separator: " · ")

        let badgeText = item.is_sensitive ? "🔒 Secret" : item.badge
        badgeField.stringValue = badgeText.isEmpty ? "" : " \(badgeText) "
        badgeField.isHidden = badgeText.isEmpty

        // Reset media container visibility
        thumbImageView.isHidden = true
        colorSwatchView.isHidden = true
        kindIconView.isHidden = true
        thumbImageView.image = nil

        switch item.kind {
        case .image:
            showMedia(width: 126, height: 70)
            mediaContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
            thumbImageView.isHidden = false
            if let img = ThumbnailCache.shared.cachedImage(at: item.thumb_path ?? item.image_path) {
                thumbImageView.image = img
                thumbImageView.layer?.contents = img
            }

            primaryLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
            primaryLabel.maximumNumberOfLines = 1
            let dim = (item.width > 0 && item.height > 0) ? "\(item.width)×\(item.height)" : "Image"
            primaryLabel.stringValue = "\(dim) · \(CrispFormatting.formatBytes(item.byte_size))"

            secondaryLabel.isHidden = false
            if let ocrHit = item.ocr_snippet, !ocrHit.isEmpty {
                secondaryLabel.stringValue = "🔍 \(ocrHit)"
                secondaryLabel.textColor = .controlAccentColor
            } else if let firstPreview = item.preview_lines.first,
                      !firstPreview.isEmpty,
                      firstPreview != item.subtitle {
                secondaryLabel.stringValue = "“\(firstPreview)”"
                secondaryLabel.textColor = .secondaryLabelColor
            } else {
                secondaryLabel.stringValue = item.source_app.isEmpty ? "Screenshot / Image" : "From \(item.source_app)"
                secondaryLabel.textColor = .tertiaryLabelColor
            }

        case .file:
            showMedia(width: 50, height: 50)
            mediaContainer.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.25).cgColor
            thumbImageView.isHidden = false
            primaryLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
            primaryLabel.maximumNumberOfLines = 1
            primaryLabel.stringValue = item.title

            secondaryLabel.isHidden = false
            secondaryLabel.textColor = .secondaryLabelColor
            secondaryLabel.stringValue = item.subtitle

            if let fp = item.file_path {
                let expectedID = item.id
                ThumbnailCache.shared.loadQuickLookThumbnail(
                    forFile: fp,
                    size: CGSize(width: 96, height: 96)
                ) { [weak self] img in
                    guard let self = self, self.currentItemID == expectedID else { return }
                    self.thumbImageView.image = img
                }
            }

        case .color:
            showMedia(width: 36, height: 36)
            colorSwatchView.isHidden = false
            if let rgba = item.color_rgba {
                colorSwatchView.layer?.backgroundColor = NSColor.fromRGBA(rgba).cgColor
            }
            primaryLabel.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
            primaryLabel.maximumNumberOfLines = 1
            primaryLabel.stringValue = item.title

            secondaryLabel.isHidden = true

        case .code:
            hideMedia()
            secondaryLabel.isHidden = true
            primaryLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            primaryLabel.maximumNumberOfLines = 2
            primaryLabel.stringValue = item.preview_lines.prefix(2).joined(separator: "\n")

        case .link:
            showMedia(width: 32, height: 32)
            mediaContainer.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
            kindIconView.isHidden = false
            kindIconView.image = NSImage(systemSymbolName: "link", accessibilityDescription: "Link")
            kindIconView.contentTintColor = .controlAccentColor

            secondaryLabel.isHidden = true
            primaryLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
            primaryLabel.maximumNumberOfLines = 1
            primaryLabel.stringValue = item.title

        case .text:
            hideMedia()
            secondaryLabel.isHidden = true
            primaryLabel.font = item.is_sensitive
                ? .monospacedSystemFont(ofSize: 12, weight: .medium)
                : .systemFont(ofSize: 12.5, weight: .regular)
            primaryLabel.maximumNumberOfLines = 2
            primaryLabel.stringValue = item.preview_lines.prefix(2).joined(separator: "\n")
        }
    }

    private func showMedia(width: CGFloat, height: CGFloat) {
        mediaContainer.isHidden = false
        mediaWidthConstraint.constant = width
        mediaHeightConstraint.constant = height
        textLeadingToEdge.isActive = false
        textLeadingToMedia.isActive = true
    }

    private func hideMedia() {
        mediaContainer.isHidden = true
        textLeadingToMedia.isActive = false
        textLeadingToEdge.isActive = true
    }

    private func symbolForKind(_ kind: CrispItemKind) -> String {
        switch kind {
        case .image: return "photo"
        case .file: return "doc"
        case .color: return "eyedropper"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .link: return "globe"
        case .text: return "text.alignleft"
        }
    }
}
