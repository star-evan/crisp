import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Vision

struct ProcessedClipboardImage {
    let pngData: Data
    let thumbJPEGData: Data
    let width: UInt32
    let height: UInt32
    let dhash: UInt64
}

enum ImageProcessor {
    private static let ocrQueue = DispatchQueue(
        label: "dev.star-evan.crisp.vision-ocr",
        qos: .utility,
        attributes: .concurrent
    )

    /// Hardware-accelerated ImageIO pipeline:
    /// - Converts bulky macOS TIFF screenshots into compact PNGs (saving ~75% disk vs raw TIFF in SQLite)
    /// - Generates a crisp 480px Retina JPEG thumbnail via ImageIO downsampling
    /// - Computes a 64-bit perceptual difference hash (dHash) in a 72-byte stack grayscale buffer
    static func processImageData(_ rawData: Data, isAlreadyPNG: Bool) -> ProcessedClipboardImage? {
        let cfData = rawData as CFData
        guard let source = CGImageSourceCreateWithData(cfData, nil),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }

        var width: UInt32 = 0
        var height: UInt32 = 0
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            if let w = props[kCGImagePropertyPixelWidth] as? Int { width = UInt32(max(0, w)) }
            if let h = props[kCGImagePropertyPixelHeight] as? Int { height = UInt32(max(0, h)) }
        }

        // Create crisp Retina thumbnail directly at decode time via ImageIO
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 520
        ]
        guard let thumbCG = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }

        if width == 0 || height == 0 {
            width = UInt32(thumbCG.width)
            height = UInt32(thumbCG.height)
        }

        let dhash = computeDHash(from: thumbCG)
        let thumbJPEG = encodeJPEG(thumbCG, quality: 0.84) ?? Data()

        let pngData: Data
        if isAlreadyPNG {
            pngData = rawData
        } else if let fullCG = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let encoded = encodePNG(fullCG) {
            pngData = encoded
        } else {
            pngData = rawData
        }

        return ProcessedClipboardImage(
            pngData: pngData,
            thumbJPEGData: thumbJPEG,
            width: width,
            height: height,
            dhash: dhash
        )
    }

    /// Computes a 64-bit horizontal gradient perceptual hash from a 9x8 grayscale sample.
    static func computeDHash(from cgImage: CGImage) -> UInt64 {
        let w = 9
        let h = 8
        var pixels = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()

        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return 0
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var hash: UInt64 = 0
        var bit: UInt64 = 0
        for y in 0..<h {
            let rowOffset = y * w
            for x in 0..<(w - 1) {
                if pixels[rowOffset + x] > pixels[rowOffset + x + 1] {
                    hash |= (1 << bit)
                }
                bit += 1
            }
        }
        return hash
    }

    /// Runs offline bilingual (Chinese + English) OCR on Apple Neural Engine via Vision.framework.
    static func recognizeTextAsync(
        imagePath: String,
        itemID: Int64,
        onComplete: (@Sendable (Int64, String) -> Void)? = nil
    ) {
        ocrQueue.async {
            let url = URL(fileURLWithPath: imagePath)
            let handler = VNImageRequestHandler(url: url, options: [:])
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

            do {
                try handler.perform([request])
                guard let observations = request.results, !observations.isEmpty else { return }
                var lines: [String] = []
                lines.reserveCapacity(min(observations.count, 40))
                for obs in observations.prefix(60) {
                    if let top = obs.topCandidates(1).first {
                        let cleaned = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            lines.append(cleaned)
                        }
                    }
                }
                let joined = lines.joined(separator: "\n")
                guard !joined.isEmpty else { return }

                _ = CrispCoreBridge.shared.updateOCR(itemID: itemID, text: joined)
                onComplete?(itemID, joined)
            } catch {
                // Non-fatal: screenshot stays searchable by source app & dimensions
            }
        }
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, image, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
