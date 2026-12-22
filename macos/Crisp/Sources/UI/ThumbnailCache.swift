import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let imageCache = NSCache<NSString, NSImage>()
    private let appIconCache = NSCache<NSString, NSImage>()

    private init() {
        imageCache.countLimit = 250
        appIconCache.countLimit = 120
    }

    func cachedImage(at path: String?) -> NSImage? {
        guard let path = path, !path.isEmpty else { return nil }
        let key = path as NSString
        if let hit = imageCache.object(forKey: key) {
            return hit
        }
        guard FileManager.default.fileExists(atPath: path),
              let img = NSImage(contentsOfFile: path) else {
            return nil
        }
        imageCache.setObject(img, forKey: key)
        return img
    }

    func appIcon(bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty else { return nil }
        let key = bundleID as NSString
        if let hit = appIconCache.object(forKey: key) {
            return hit
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 16, height: 16)
        appIconCache.setObject(icon, forKey: key)
        return icon
    }

    func loadQuickLookThumbnail(
        forFile path: String,
        size: CGSize,
        completion: @escaping @MainActor (NSImage?) -> Void
    ) {
        let cacheKeyStr = "\(path)#\(Int(size.width))x\(Int(size.height))"
        if let hit = imageCache.object(forKey: cacheKeyStr as NSString) {
            completion(hit)
            return
        }

        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            let contentType = UTType(filenameExtension: url.pathExtension) ?? .data
            let fallback = NSWorkspace.shared.icon(for: contentType)
            completion(fallback)
            return
        }

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let req = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
            representationTypes: .all
        )

        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            let resultImage: NSImage
            if let nsImg = rep?.nsImage {
                resultImage = nsImg
            } else {
                resultImage = NSWorkspace.shared.icon(forFile: path)
            }
            Task { @MainActor in
                self?.imageCache.setObject(resultImage, forKey: cacheKeyStr as NSString)
                completion(resultImage)
            }
        }
    }
}

extension NSColor {
    static func fromRGBA(_ rgba: UInt32) -> NSColor {
        let r = CGFloat((rgba >> 24) & 0xFF) / 255.0
        let g = CGFloat((rgba >> 16) & 0xFF) / 255.0
        let b = CGFloat((rgba >> 8) & 0xFF) / 255.0
        let a = CGFloat(rgba & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

enum CrispFormatting {
    static func relativeTime(fromUnixMs ms: Int64) -> String {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let diffSec = max(0, (nowMs - ms) / 1000)
        if diffSec < 10 { return "now" }
        if diffSec < 60 { return "\(diffSec)s" }
        let mins = diffSec / 60
        if mins < 60 { return "\(mins)m" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 30 { return "\(days)d" }
        return "\(days / 30)mo"
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let b = Double(bytes)
        if b >= 1024 * 1024 * 1024 {
            return String(format: "%.2f GB", b / (1024 * 1024 * 1024))
        } else if b >= 1024 * 1024 {
            return String(format: "%.1f MB", b / (1024 * 1024))
        } else if b >= 1024 {
            return String(format: "%.1f KB", b / 1024)
        } else {
            return "\(bytes) B"
        }
    }
}
