import AppKit
import ApplicationServices

enum PasteMode {
    case standard
    case plainTextOnly
    case copyOCROrPathOnly
}

enum PasteService {
    /// Copies the selected item to `NSPasteboard.general` and optionally synthesizes `⌘V` into the target app.
    @MainActor
    static func activatePaste(
        summary: CrispSummary,
        mode: PasteMode,
        previousApp: NSRunningApplication?,
        monitor: ClipboardMonitor,
        autoPaste: Bool
    ) -> String {
        let detail = CrispCoreBridge.shared.getDetail(itemID: summary.id)
        let pb = NSPasteboard.general
        pb.clearContents()

        var statusToast = "Copied to Clipboard"

        switch mode {
        case .copyOCROrPathOnly:
            if summary.kind == .image {
                let ocr = detail?.ocr_text ?? ""
                if !ocr.isEmpty {
                    pb.setString(ocr, forType: .string)
                    statusToast = "Copied OCR Text (\(ocr.count) chars)"
                } else if let imgPath = summary.image_path {
                    pb.setString(imgPath, forType: .string)
                    statusToast = "Copied Image Path"
                }
            } else if let fp = summary.file_path {
                pb.setString(fp, forType: .string)
                statusToast = "Copied File Path"
            } else {
                pb.setString(detail?.full_text ?? summary.title, forType: .string)
                statusToast = "Copied Plain Text"
            }
            monitor.markSelfWrite(pb.changeCount)
            CrispCoreBridge.shared.touch(itemID: summary.id)
            return statusToast

        case .plainTextOnly:
            if summary.kind == .image, let ocr = detail?.ocr_text, !ocr.isEmpty {
                pb.setString(ocr, forType: .string)
            } else if let fp = summary.file_path {
                pb.setString(fp, forType: .string)
            } else {
                pb.setString(detail?.full_text ?? summary.title, forType: .string)
            }

        case .standard:
            switch summary.kind {
            case .image:
                if let path = summary.image_path,
                   let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    pb.setData(data, forType: .png)
                } else if let path = summary.image_path,
                          let img = NSImage(contentsOfFile: path),
                          let tiff = img.tiffRepresentation {
                    pb.setData(tiff, forType: .tiff)
                }
            case .file:
                let paths = (detail?.extra_files.isEmpty == false)
                    ? detail!.extra_files
                    : (summary.file_path.map { [$0] } ?? [])
                let existingURLs = paths
                    .map { URL(fileURLWithPath: $0) }
                    .filter { FileManager.default.fileExists(atPath: $0.path) }
                if !existingURLs.isEmpty {
                    pb.writeObjects(existingURLs as [NSURL])
                } else {
                    pb.setString(paths.joined(separator: "\n"), forType: .string)
                }
            case .text, .code, .link, .color:
                pb.setString(detail?.full_text ?? summary.title, forType: .string)
            }
        }

        monitor.markSelfWrite(pb.changeCount)
        CrispCoreBridge.shared.touch(itemID: summary.id)

        if let targetApp = previousApp, !targetApp.isTerminated {
            targetApp.activate()
        }

        if autoPaste && AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) {
                synthesizeCmdV()
            }
            return "Pasted"
        }

        return statusToast
    }

    static func checkAccessibility(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private static func synthesizeCmdV() {
        guard let src = CGEventSource(stateID: .combinedSessionState) else { return }
        // Virtual key 0x09 = 'v' on ANSI/ISO macOS keyboards
        guard let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
