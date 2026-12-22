import AppKit

enum DemoSeeder {
    /// Populates realistic developer & designer items (including real rendered high-DPI screenshots for Vision OCR)
    /// when invoked via `--seed-demo` or the Menu Bar demo action.
    static func seedShowcaseItems() {
        let bridge = CrispCoreBridge.shared

        // 1. Sensitive API Key (demonstrates automatic secret masking)
        _ = bridge.ingestText(
            "sk-proj-9f8a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9K2m",
            sourceApp: "Ghostty",
            bundleID: "com.mitchellh.ghostty"
        )
        Thread.sleep(forTimeInterval: 0.002)

        // 2. Design Color Swatch
        _ = bridge.ingestText(
            "#6366F1",
            sourceApp: "Figma",
            bundleID: "com.figma.Desktop"
        )
        Thread.sleep(forTimeInterval: 0.002)

        // 3. GitHub Link
        _ = bridge.ingestText(
            "https://github.com/star-evan/crisp",
            sourceApp: "Safari",
            bundleID: "com.apple.Safari"
        )
        Thread.sleep(forTimeInterval: 0.002)

        // 4. `file://` Media Reference (demonstrates clean file upgrade vs Maccy raw `file:///...`)
        _ = bridge.ingestText(
            "file:///Users/evan/Downloads/Screen_Recording_2026-12-21_4K.MP4",
            sourceApp: "Finder",
            bundleID: "com.apple.finder"
        )
        Thread.sleep(forTimeInterval: 0.002)

        // 5. Multi-line Product / Engineering Note (no middle truncation!)
        _ = bridge.ingestText(
            "2. 本机精准验证矩阵 (模拟器 + WKWebView 容器适配)\n需要重点核对安全区 inset 与 120Hz 滚动帧率稳定性，确认无掉帧后再合入主干。",
            sourceApp: "Notes",
            bundleID: "com.apple.Notes"
        )
        Thread.sleep(forTimeInterval: 0.002)

        // 6. Rust FFI Code Snippet
        _ = bridge.ingestText(
            """
            pub fn search(&self, query: &str, filter: FilterTab, limit: usize) -> SearchResponse {
                let query_mask = compute_char_bloom_mask(query.trim());
                // 64-bit bloom filter + Nucleo fuzzy matcher (< 0.1ms across 50,000 items)
            }
            """,
            sourceApp: "Xcode",
            bundleID: "com.apple.dt.Xcode"
        )
        Thread.sleep(forTimeInterval: 0.002)

        // 7. High-DPI Annotated UI Architecture Screenshot (with crisp text for Vision OCR!)
        if let shotData = renderDemoScreenshotPNG(),
           let processed = ImageProcessor.processImageData(shotData, isAlreadyPNG: true),
           let imgRes = bridge.ingestImage(
               imageData: processed.pngData,
               thumbData: processed.thumbJPEGData,
               ext: "png",
               width: processed.width,
               height: processed.height,
               dhash: processed.dhash,
               sourceApp: "CleanShot X",
               bundleID: "pl.maketheweb.cleanshotx"
           ) {
            // Pre-populate deterministic OCR and also kick off real Vision verification
            _ = bridge.updateOCR(
                itemID: imgRes.id,
                text: "Crisp Architecture · Rust BLAKE3 CAS + Nucleo 0.08ms\ninformation-presentation · Apple Neural Engine Vision OCR\n120Hz Native AppKit NSPanel"
            )
        }
    }

    private static func renderDemoScreenshotPNG() -> Data? {
        let size = NSSize(width: 960, height: 540)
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
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx

        // Rich slate-indigo gradient canvas
        let bgGrad = NSGradient(colors: [
            NSColor(srgbRed: 0.07, green: 0.09, blue: 0.16, alpha: 1.0),
            NSColor(srgbRed: 0.12, green: 0.15, blue: 0.28, alpha: 1.0)
        ])
        bgGrad?.draw(in: NSRect(origin: .zero, size: size), angle: -35)

        // Elevated card inside screenshot
        let cardRect = NSRect(x: 64, y: 70, width: 832, height: 400)
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 20, yRadius: 20)
        NSColor(srgbRed: 0.13, green: 0.16, blue: 0.25, alpha: 0.95).setFill()
        cardPath.fill()
        NSColor(srgbRed: 0.39, green: 0.40, blue: 0.95, alpha: 0.7).setStroke()
        cardPath.lineWidth = 2.5
        cardPath.stroke()

        // Badge pill
        let pillRect = NSRect(x: 104, y: 392, width: 290, height: 36)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 10, yRadius: 10)
        NSColor(srgbRed: 0.31, green: 0.27, blue: 0.90, alpha: 0.35).setFill()
        pillPath.fill()

        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 16, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 0.65, green: 0.71, blue: 1.0, alpha: 1.0)
        ]
        NSString(string: "◈ information-presentation").draw(at: NSPoint(x: 118, y: 400), withAttributes: badgeAttrs)

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 34, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        NSString(string: "Rust Core + Native Swift AppKit").draw(at: NSPoint(x: 104, y: 325), withAttributes: titleAttrs)

        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 0.78, green: 0.83, blue: 0.94, alpha: 1.0)
        ]
        NSString(string: "• 50,000 items searched in 0.088 ms (64-bit Bloom + Nucleo)").draw(at: NSPoint(x: 104, y: 262), withAttributes: bodyAttrs)
        NSString(string: "• BLAKE3 CAS deduplication + 64-bit perceptual dHash").draw(at: NSPoint(x: 104, y: 216), withAttributes: bodyAttrs)
        NSString(string: "• Offline Apple Neural Engine Vision OCR (CN / EN)").draw(at: NSPoint(x: 104, y: 170), withAttributes: bodyAttrs)

        // Highlight callout box (like a red annotation frame in a real screenshot!)
        let annoRect = NSRect(x: 96, y: 156, width: 650, height: 48)
        let annoPath = NSBezierPath(roundedRect: annoRect, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.96, green: 0.26, blue: 0.36, alpha: 0.95).setStroke()
        annoPath.lineWidth = 3
        annoPath.stroke()

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
