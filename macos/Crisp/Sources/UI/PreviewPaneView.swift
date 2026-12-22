import AppKit

/// Right-hand high-resolution inspector solving Maccy's unreadably tiny image & truncated text UX.
final class PreviewPaneView: NSView {
    var onPasteRequested: (() -> Void)?
    var onCopySecondaryRequested: (() -> Void)?
    var onTogglePinRequested: (() -> Void)?
    var onRevealInFinderRequested: (() -> Void)?

    private let headerTitle = NSTextField(labelWithString: "")
    private let headerMeta = NSTextField(labelWithString: "")
    private let pinButton = NSButton()
    private let secondaryActionButton = NSButton()
    private let primaryPasteButton = NSButton()

    private let stageContainer = NSView()

    // Image & File Media Stage
    private let mediaStageView = NSView()
    private let largeImageView = NSImageView()
    private let ocrHeaderLabel = NSTextField(labelWithString: "APPLE VISION OCR TEXT")
    private let ocrScrollView = NSScrollView()
    private let ocrTextView = NSTextView()

    // Text / Code Stage
    private let textScrollView = NSScrollView()
    private let bodyTextView = NSTextView()
    private let revealSecretButton = NSButton()

    // Color Stage
    private let colorHeroView = NSView()
    private let colorSpecsStack = NSStackView()

    // Empty Stage
    private let emptyLabel = NSTextField(labelWithString: "Select an item to preview")

    private var currentDetail: CrispDetail?
    private var isSecretRevealed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        headerTitle.translatesAutoresizingMaskIntoConstraints = false
        headerTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        headerTitle.textColor = .labelColor
        headerTitle.lineBreakMode = .byTruncatingMiddle

        headerMeta.translatesAutoresizingMaskIntoConstraints = false
        headerMeta.font = .systemFont(ofSize: 11, weight: .regular)
        headerMeta.textColor = .secondaryLabelColor
        headerMeta.lineBreakMode = .byTruncatingTail

        pinButton.translatesAutoresizingMaskIntoConstraints = false
        pinButton.bezelStyle = .texturedRounded
        pinButton.isBordered = true
        pinButton.controlSize = .small
        pinButton.font = .systemFont(ofSize: 11, weight: .medium)
        pinButton.target = self
        pinButton.action = #selector(handleTogglePin)

        secondaryActionButton.translatesAutoresizingMaskIntoConstraints = false
        secondaryActionButton.bezelStyle = .texturedRounded
        secondaryActionButton.controlSize = .small
        secondaryActionButton.font = .systemFont(ofSize: 11, weight: .medium)
        secondaryActionButton.target = self
        secondaryActionButton.action = #selector(handleSecondaryAction)

        primaryPasteButton.translatesAutoresizingMaskIntoConstraints = false
        primaryPasteButton.bezelStyle = .rounded
        primaryPasteButton.controlSize = .small
        primaryPasteButton.keyEquivalent = ""
        primaryPasteButton.title = "Paste ↩"
        primaryPasteButton.font = .systemFont(ofSize: 11, weight: .semibold)
        primaryPasteButton.target = self
        primaryPasteButton.action = #selector(handlePrimaryPaste)

        stageContainer.translatesAutoresizingMaskIntoConstraints = false

        setupMediaStage()
        setupTextStage()
        setupColorStage()

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = .systemFont(ofSize: 13, weight: .medium)
        emptyLabel.textColor = .tertiaryLabelColor
        stageContainer.addSubview(emptyLabel)

        addSubview(divider)
        addSubview(headerTitle)
        addSubview(headerMeta)
        addSubview(pinButton)
        addSubview(secondaryActionButton)
        addSubview(primaryPasteButton)
        addSubview(stageContainer)

        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            headerTitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            headerTitle.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            headerTitle.trailingAnchor.constraint(lessThanOrEqualTo: pinButton.leadingAnchor, constant: -8),

            headerMeta.leadingAnchor.constraint(equalTo: headerTitle.leadingAnchor),
            headerMeta.topAnchor.constraint(equalTo: headerTitle.bottomAnchor, constant: 2),
            headerMeta.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            primaryPasteButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            primaryPasteButton.centerYAnchor.constraint(equalTo: headerTitle.centerYAnchor),

            secondaryActionButton.trailingAnchor.constraint(equalTo: primaryPasteButton.leadingAnchor, constant: -6),
            secondaryActionButton.centerYAnchor.constraint(equalTo: headerTitle.centerYAnchor),

            pinButton.trailingAnchor.constraint(equalTo: secondaryActionButton.leadingAnchor, constant: -6),
            pinButton.centerYAnchor.constraint(equalTo: headerTitle.centerYAnchor),

            stageContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stageContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stageContainer.topAnchor.constraint(equalTo: headerMeta.bottomAnchor, constant: 10),
            stageContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),

            emptyLabel.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor)
        ])
    }

    private func setupMediaStage() {
        mediaStageView.translatesAutoresizingMaskIntoConstraints = false
        mediaStageView.isHidden = true

        let imageBackdrop = NSView()
        imageBackdrop.translatesAutoresizingMaskIntoConstraints = false
        imageBackdrop.wantsLayer = true
        imageBackdrop.layer?.cornerRadius = 10
        imageBackdrop.layer?.masksToBounds = true
        imageBackdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        imageBackdrop.layer?.borderWidth = 1
        imageBackdrop.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor

        largeImageView.translatesAutoresizingMaskIntoConstraints = false
        largeImageView.imageScaling = .scaleProportionallyUpOrDown
        largeImageView.imageAlignment = .alignCenter
        largeImageView.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        largeImageView.setContentCompressionResistancePriority(.init(1), for: .vertical)
        largeImageView.setContentHuggingPriority(.init(1), for: .horizontal)
        largeImageView.setContentHuggingPriority(.init(1), for: .vertical)
        imageBackdrop.addSubview(largeImageView)

        ocrHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        ocrHeaderLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .bold)
        ocrHeaderLabel.textColor = .secondaryLabelColor

        ocrScrollView.translatesAutoresizingMaskIntoConstraints = false
        ocrScrollView.hasVerticalScroller = true
        ocrScrollView.drawsBackground = true
        ocrScrollView.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.35)
        ocrScrollView.wantsLayer = true
        ocrScrollView.layer?.cornerRadius = 8
        ocrScrollView.layer?.borderWidth = 1
        ocrScrollView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.3).cgColor

        ocrTextView.isEditable = false
        ocrTextView.isSelectable = true
        ocrTextView.drawsBackground = false
        ocrTextView.font = .systemFont(ofSize: 12, weight: .regular)
        ocrTextView.textColor = .labelColor
        ocrTextView.textContainerInset = NSSize(width: 8, height: 8)
        ocrTextView.autoresizingMask = [.width]
        ocrScrollView.documentView = ocrTextView

        mediaStageView.addSubview(imageBackdrop)
        mediaStageView.addSubview(ocrHeaderLabel)
        mediaStageView.addSubview(ocrScrollView)
        stageContainer.addSubview(mediaStageView)

        NSLayoutConstraint.activate([
            mediaStageView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            mediaStageView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            mediaStageView.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            mediaStageView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            imageBackdrop.leadingAnchor.constraint(equalTo: mediaStageView.leadingAnchor),
            imageBackdrop.trailingAnchor.constraint(equalTo: mediaStageView.trailingAnchor),
            imageBackdrop.topAnchor.constraint(equalTo: mediaStageView.topAnchor),
            imageBackdrop.heightAnchor.constraint(equalTo: mediaStageView.heightAnchor, multiplier: 0.54),

            largeImageView.leadingAnchor.constraint(equalTo: imageBackdrop.leadingAnchor, constant: 8),
            largeImageView.trailingAnchor.constraint(equalTo: imageBackdrop.trailingAnchor, constant: -8),
            largeImageView.topAnchor.constraint(equalTo: imageBackdrop.topAnchor, constant: 8),
            largeImageView.bottomAnchor.constraint(equalTo: imageBackdrop.bottomAnchor, constant: -8),

            ocrHeaderLabel.leadingAnchor.constraint(equalTo: mediaStageView.leadingAnchor, constant: 2),
            ocrHeaderLabel.topAnchor.constraint(equalTo: imageBackdrop.bottomAnchor, constant: 10),

            ocrScrollView.leadingAnchor.constraint(equalTo: mediaStageView.leadingAnchor),
            ocrScrollView.trailingAnchor.constraint(equalTo: mediaStageView.trailingAnchor),
            ocrScrollView.topAnchor.constraint(equalTo: ocrHeaderLabel.bottomAnchor, constant: 4),
            ocrScrollView.bottomAnchor.constraint(equalTo: mediaStageView.bottomAnchor)
        ])
    }

    private func setupTextStage() {
        textScrollView.translatesAutoresizingMaskIntoConstraints = false
        textScrollView.hasVerticalScroller = true
        textScrollView.drawsBackground = true
        textScrollView.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.35)
        textScrollView.wantsLayer = true
        textScrollView.layer?.cornerRadius = 10
        textScrollView.layer?.borderWidth = 1
        textScrollView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        textScrollView.isHidden = true

        bodyTextView.isEditable = false
        bodyTextView.isSelectable = true
        bodyTextView.drawsBackground = false
        bodyTextView.textContainerInset = NSSize(width: 12, height: 12)
        bodyTextView.autoresizingMask = [.width]
        textScrollView.documentView = bodyTextView

        revealSecretButton.translatesAutoresizingMaskIntoConstraints = false
        revealSecretButton.bezelStyle = .texturedRounded
        revealSecretButton.controlSize = .small
        revealSecretButton.title = "Reveal Secret (⌘E)"
        revealSecretButton.target = self
        revealSecretButton.action = #selector(toggleSecretReveal)
        revealSecretButton.isHidden = true

        stageContainer.addSubview(textScrollView)
        stageContainer.addSubview(revealSecretButton)

        NSLayoutConstraint.activate([
            textScrollView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            textScrollView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            textScrollView.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            textScrollView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            revealSecretButton.trailingAnchor.constraint(equalTo: textScrollView.trailingAnchor, constant: -12),
            revealSecretButton.topAnchor.constraint(equalTo: textScrollView.topAnchor, constant: 12)
        ])
    }

    private func setupColorStage() {
        colorHeroView.translatesAutoresizingMaskIntoConstraints = false
        colorHeroView.wantsLayer = true
        colorHeroView.layer?.cornerRadius = 12
        colorHeroView.layer?.borderWidth = 1
        colorHeroView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        colorHeroView.isHidden = true

        colorSpecsStack.translatesAutoresizingMaskIntoConstraints = false
        colorSpecsStack.orientation = .vertical
        colorSpecsStack.alignment = .leading
        colorSpecsStack.spacing = 8
        colorSpecsStack.isHidden = true

        stageContainer.addSubview(colorHeroView)
        stageContainer.addSubview(colorSpecsStack)

        NSLayoutConstraint.activate([
            colorHeroView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            colorHeroView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            colorHeroView.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            colorHeroView.heightAnchor.constraint(equalToConstant: 140),

            colorSpecsStack.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor, constant: 4),
            colorSpecsStack.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            colorSpecsStack.topAnchor.constraint(equalTo: colorHeroView.bottomAnchor, constant: 14)
        ])
    }

    func toggleSecret() {
        guard let detail = currentDetail, detail.summary.is_sensitive else { return }
        isSecretRevealed.toggle()
        renderDetail(detail)
    }

    func display(summary: CrispSummary?) {
        isSecretRevealed = false
        guard let summary = summary,
              let detail = CrispCoreBridge.shared.getDetail(itemID: summary.id) else {
            currentDetail = nil
            showEmpty()
            return
        }
        currentDetail = detail
        renderDetail(detail)
    }

    private func showEmpty() {
        headerTitle.stringValue = "Crisp Inspector"
        headerMeta.stringValue = "No selection"
        pinButton.isHidden = true
        secondaryActionButton.isHidden = true
        primaryPasteButton.isHidden = true
        mediaStageView.isHidden = true
        textScrollView.isHidden = true
        revealSecretButton.isHidden = true
        colorHeroView.isHidden = true
        colorSpecsStack.isHidden = true
        emptyLabel.isHidden = false
    }

    private func renderDetail(_ detail: CrispDetail) {
        let item = detail.summary
        emptyLabel.isHidden = true
        pinButton.isHidden = false
        primaryPasteButton.isHidden = false

        headerTitle.stringValue = item.title
        let sourceText = item.source_app.isEmpty ? "System Clipboard" : item.source_app
        headerMeta.stringValue = "\(sourceText) · Copied \(item.copy_count)× · \(CrispFormatting.relativeTime(fromUnixMs: item.last_copied_ms))"
        pinButton.title = item.is_pinned ? "Unpin" : "Pin"

        mediaStageView.isHidden = true
        textScrollView.isHidden = true
        revealSecretButton.isHidden = true
        colorHeroView.isHidden = true
        colorSpecsStack.isHidden = true

        switch item.kind {
        case .image:
            mediaStageView.isHidden = false
            secondaryActionButton.isHidden = false
            secondaryActionButton.title = detail.ocr_text.isEmpty ? "Reveal" : "Copy OCR"

            // Load full crisp image (not downsampled 30px!)
            largeImageView.image = ThumbnailCache.shared.cachedImage(at: item.image_path ?? item.thumb_path)
            ocrHeaderLabel.stringValue = detail.ocr_text.isEmpty
                ? "APPLE VISION OCR (NO TEXT DETECTED)"
                : "APPLE VISION OCR (\(detail.ocr_text.count) CHARS · ⇧⌘C TO COPY)"
            ocrTextView.string = detail.ocr_text.isEmpty
                ? "No recognizable text in this image."
                : detail.ocr_text

        case .file:
            mediaStageView.isHidden = false
            secondaryActionButton.isHidden = false
            secondaryActionButton.title = "Finder ⌘R"

            largeImageView.image = nil
            if let fp = item.file_path {
                // If it's a direct image file on disk, display crisp full-res NSImage; otherwise high-res QuickLook!
                let ext = URL(fileURLWithPath: fp).pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "webp", "heic", "gif", "tiff"].contains(ext),
                   let fullImg = ThumbnailCache.shared.cachedImage(at: fp) {
                    largeImageView.image = fullImg
                } else {
                    ThumbnailCache.shared.loadQuickLookThumbnail(
                        forFile: fp,
                        size: CGSize(width: 640, height: 480)
                    ) { [weak self] img in
                        self?.largeImageView.image = img
                    }
                }
            }

            ocrHeaderLabel.stringValue = "FILE LOCATION & METADATA (⇧⌘C TO COPY PATH)"
            let pathsText = detail.extra_files.isEmpty
                ? (item.file_path ?? "")
                : detail.extra_files.joined(separator: "\n")
            ocrTextView.string = "\(pathsText)\n\nSize: \(CrispFormatting.formatBytes(item.byte_size)) · Type: \(item.badge)"

        case .color:
            colorHeroView.isHidden = false
            colorSpecsStack.isHidden = false
            secondaryActionButton.isHidden = true

            colorSpecsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            if let rgba = item.color_rgba {
                let color = NSColor.fromRGBA(rgba)
                colorHeroView.layer?.backgroundColor = color.cgColor
                let r = (rgba >> 24) & 0xFF
                let g = (rgba >> 16) & 0xFF
                let b = (rgba >> 8) & 0xFF
                let hex = String(format: "#%02X%02X%02X", r, g, b)
                let rgb = "rgb(\(r), \(g), \(b))"
                let swiftColor = String(
                    format: "NSColor(srgbRed: %.3f, green: %.3f, blue: %.3f, alpha: 1.0)",
                    Double(r) / 255.0,
                    Double(g) / 255.0,
                    Double(b) / 255.0
                )
                for line in ["HEX:    \(hex)", "RGB:    \(rgb)", "Swift:  \(swiftColor)"] {
                    let lbl = NSTextField(labelWithString: line)
                    lbl.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
                    lbl.isSelectable = true
                    colorSpecsStack.addArrangedSubview(lbl)
                }
            }

        case .text, .code, .link:
            textScrollView.isHidden = false
            secondaryActionButton.isHidden = false
            secondaryActionButton.title = "Copy Plain"

            if item.is_sensitive {
                revealSecretButton.isHidden = false
                revealSecretButton.title = isSecretRevealed ? "Hide Secret (⌘E)" : "Reveal Secret (⌘E)"
            }

            let isMono = (item.kind == .code || item.is_sensitive)
            bodyTextView.font = isMono
                ? .monospacedSystemFont(ofSize: 12, weight: .regular)
                : .systemFont(ofSize: 13, weight: .regular)
            bodyTextView.textColor = .labelColor

            if item.is_sensitive && !isSecretRevealed {
                bodyTextView.string = "\(item.preview_lines.first ?? "••••••••••••")\n\n[Sensitive credential masked in preview. Press ↩ to paste directly or ⌘E to reveal.]"
            } else {
                bodyTextView.string = detail.full_text
            }
        }
    }

    @objc private func handlePrimaryPaste() {
        onPasteRequested?()
    }

    @objc private func handleSecondaryAction() {
        guard let item = currentDetail?.summary else { return }
        if item.kind == .file {
            onRevealInFinderRequested?()
        } else if item.kind == .image && (currentDetail?.ocr_text.isEmpty ?? true) {
            onRevealInFinderRequested?()
        } else {
            onCopySecondaryRequested?()
        }
    }

    @objc private func handleTogglePin() {
        onTogglePinRequested?()
    }

    @objc private func toggleSecretReveal() {
        toggleSecret()
    }
}
