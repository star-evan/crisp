import Foundation
import CCrispCore

enum CrispItemKind: String, Codable {
    case text
    case code
    case link
    case color
    case image
    case file
}

enum CrispFilterTab: UInt8, CaseIterable {
    case all = 0
    case images = 1
    case text = 2
    case files = 3
    case linksColors = 4
    case pinned = 5

    var title: String {
        switch self {
        case .all: return "All"
        case .images: return "Images"
        case .text: return "Text & Code"
        case .files: return "Files"
        case .linksColors: return "Links & Colors"
        case .pinned: return "Pinned"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .images: return "photo"
        case .text: return "text.alignleft"
        case .files: return "folder"
        case .linksColors: return "paintpalette"
        case .pinned: return "pin.fill"
        }
    }
}

struct CrispSummary: Codable, Identifiable, Equatable {
    let id: Int64
    let kind: CrispItemKind
    let title: String
    let subtitle: String
    let preview_lines: [String]
    let badge: String
    let source_app: String
    let source_bundle_id: String
    let byte_size: UInt64
    let width: UInt32
    let height: UInt32
    let color_rgba: UInt32?
    let thumb_path: String?
    let image_path: String?
    let file_path: String?
    let ocr_snippet: String?
    let is_pinned: Bool
    let is_sensitive: Bool
    let copy_count: UInt32
    let last_copied_ms: Int64
    let char_count: UInt32
    let line_count: UInt32
    let score: UInt32
}

struct CrispSearchResponse: Codable {
    let items: [CrispSummary]
    let total_matched: Int
    let elapsed_micros: UInt64
}

struct CrispDetail: Codable {
    let summary: CrispSummary
    let full_text: String
    let ocr_text: String
    let content_hash: String
    let first_copied_ms: Int64
    let extra_files: [String]
}

struct CrispIngestResult: Codable {
    let id: Int64
    let is_duplicate: Bool
    let needs_ocr: Bool
    let image_path: String?
}

struct CrispStats: Codable {
    let total_items: Int
    let pinned_items: Int
    let image_items: Int
    let file_items: Int
    let cas_bytes: UInt64
    let db_bytes: UInt64
    let last_search_micros: UInt64
}

struct CrispImportReport: Codable {
    let scanned: Int
    let imported: Int
    let duplicates_merged: Int
    let images_imported: Int
}

/// Thread-safe Swift wrapper around the Rust `CrispEngine` static library.
final class CrispCoreBridge: @unchecked Sendable {
    static let shared: CrispCoreBridge = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dirURL: URL
        if let customDir = ProcessInfo.processInfo.environment["CRISP_DATA_DIR"], !customDir.isEmpty {
            dirURL = URL(fileURLWithPath: customDir)
        } else {
            dirURL = appSupport.appendingPathComponent("Crisp", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        return CrispCoreBridge(dataDir: dirURL.path)
    }()

    let dataDir: String
    private var handle: OpaquePointer?
    private let decoder = JSONDecoder()

    init(dataDir: String) {
        self.dataDir = dataDir
        self.handle = dataDir.withCString { ptr in
            crisp_engine_open(ptr)
        }
    }

    deinit {
        if let h = handle {
            crisp_engine_close(h)
        }
    }

    func setMaxItems(_ limit: Int) {
        guard let h = handle else { return }
        crisp_engine_set_max_items(h, limit)
    }

    @discardableResult
    func ingestText(_ text: String, sourceApp: String, bundleID: String) -> CrispIngestResult? {
        guard let h = handle else { return nil }
        let rawPtr = text.withCString { tPtr in
            sourceApp.withCString { aPtr in
                bundleID.withCString { bPtr in
                    crisp_engine_ingest_text(h, tPtr, aPtr, bPtr)
                }
            }
        }
        return decodeAndFree(rawPtr)
    }

    @discardableResult
    func ingestFiles(_ paths: [String], sourceApp: String, bundleID: String) -> CrispIngestResult? {
        guard let h = handle, !paths.isEmpty else { return nil }
        let joined = paths.joined(separator: "\n")
        let rawPtr = joined.withCString { pPtr in
            sourceApp.withCString { aPtr in
                bundleID.withCString { bPtr in
                    crisp_engine_ingest_files(h, pPtr, aPtr, bPtr)
                }
            }
        }
        return decodeAndFree(rawPtr)
    }

    @discardableResult
    func ingestImage(
        imageData: Data,
        thumbData: Data,
        ext: String,
        width: UInt32,
        height: UInt32,
        dhash: UInt64,
        sourceApp: String,
        bundleID: String
    ) -> CrispIngestResult? {
        guard let h = handle, !imageData.isEmpty else { return nil }
        let rawPtr: UnsafeMutablePointer<CChar>? = imageData.withUnsafeBytes { imgBuf in
            thumbData.withUnsafeBytes { thumbBuf in
                let imgPtr = imgBuf.bindMemory(to: UInt8.self).baseAddress
                let thumbPtr = thumbBuf.bindMemory(to: UInt8.self).baseAddress
                return ext.withCString { extPtr in
                    sourceApp.withCString { appPtr in
                        bundleID.withCString { bidPtr in
                            crisp_engine_ingest_image(
                                h,
                                imgPtr,
                                imageData.count,
                                thumbPtr,
                                thumbData.count,
                                extPtr,
                                width,
                                height,
                                dhash,
                                appPtr,
                                bidPtr
                            )
                        }
                    }
                }
            }
        }
        return decodeAndFree(rawPtr)
    }

    func updateOCR(itemID: Int64, text: String) -> Bool {
        guard let h = handle else { return false }
        return text.withCString { ptr in
            crisp_engine_update_ocr(h, itemID, ptr)
        }
    }

    func search(query: String, filter: CrispFilterTab, limit: Int = 120) -> CrispSearchResponse {
        guard let h = handle else {
            return CrispSearchResponse(items: [], total_matched: 0, elapsed_micros: 0)
        }
        let rawPtr = query.withCString { qPtr in
            crisp_engine_search(h, qPtr, filter.rawValue, limit)
        }
        return decodeAndFree(rawPtr) ?? CrispSearchResponse(items: [], total_matched: 0, elapsed_micros: 0)
    }

    func getDetail(itemID: Int64) -> CrispDetail? {
        guard let h = handle else { return nil }
        return decodeAndFree(crisp_engine_get_detail(h, itemID))
    }

    @discardableResult
    func touch(itemID: Int64) -> Bool {
        guard let h = handle else { return false }
        return crisp_engine_touch(h, itemID)
    }

    @discardableResult
    func togglePin(itemID: Int64) -> Bool {
        guard let h = handle else { return false }
        return crisp_engine_toggle_pin(h, itemID)
    }

    @discardableResult
    func delete(itemID: Int64) -> Bool {
        guard let h = handle else { return false }
        return crisp_engine_delete(h, itemID)
    }

    @discardableResult
    func clearUnpinned() -> Int {
        guard let h = handle else { return 0 }
        return crisp_engine_clear_unpinned(h)
    }

    func stats() -> CrispStats? {
        guard let h = handle else { return nil }
        return decodeAndFree(crisp_engine_stats(h))
    }

    func importMaccy(sqlitePath: String) -> CrispImportReport? {
        guard let h = handle else { return nil }
        let rawPtr = sqlitePath.withCString { ptr in
            crisp_engine_import_maccy(h, ptr)
        }
        return decodeAndFree(rawPtr)
    }

    private func decodeAndFree<T: Decodable>(_ ptr: UnsafeMutablePointer<CChar>?) -> T? {
        guard let ptr = ptr else { return nil }
        defer { crisp_string_free(ptr) }
        let len = strlen(ptr)
        let data = Data(bytes: ptr, count: len)
        return try? decoder.decode(T.self, from: data)
    }
}
