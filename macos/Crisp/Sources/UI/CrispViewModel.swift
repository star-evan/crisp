import AppKit
import Observation
import SwiftUI

enum CrispPopupPosition: String, CaseIterable {
    case screenCenter = "center"
    case mouseCursor = "mouse"
    case topRight = "top_right"
    case custom = "custom"

    private static let defaultsKey = "CrispPopupPosition"
    private static let customXKey = "CrispCustomAnchorLeftX"
    private static let customTopYKey = "CrispCustomAnchorTopY"
    private static let hasCustomKey = "CrispHasCustomAnchor"

    static var saved: CrispPopupPosition {
        get {
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let mode = CrispPopupPosition(rawValue: raw) {
                return mode
            }
            return .screenCenter
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    static var savedCustomTopLeft: NSPoint? {
        get {
            guard UserDefaults.standard.bool(forKey: hasCustomKey) else { return nil }
            let x = UserDefaults.standard.double(forKey: customXKey)
            let topY = UserDefaults.standard.double(forKey: customTopYKey)
            return NSPoint(x: x, y: topY)
        }
        set {
            if let pt = newValue {
                UserDefaults.standard.set(true, forKey: hasCustomKey)
                UserDefaults.standard.set(Double(pt.x), forKey: customXKey)
                UserDefaults.standard.set(Double(pt.y), forKey: customTopYKey)
            } else {
                UserDefaults.standard.set(false, forKey: hasCustomKey)
            }
        }
    }

    var title: String {
        switch self {
        case .screenCenter: return "Screen Center"
        case .mouseCursor: return "At Mouse Cursor"
        case .topRight: return "Top-Right Corner"
        case .custom: return "Custom (Dragged)"
        }
    }

    var symbolName: String {
        switch self {
        case .screenCenter: return "viewfinder"
        case .mouseCursor: return "cursorarrow.rays"
        case .topRight: return "uiwindow.split.2x1"
        case .custom: return "hand.draw"
        }
    }
}

@MainActor
@Observable
final class CrispViewModel {
    var query: String = "" {
        didSet {
            if query != oldValue {
                isNavigatingList = false
                reload(preserveSelection: false)
            }
        }
    }

    var currentFilter: CrispFilterTab = .all {
        didSet {
            if currentFilter != oldValue {
                reload(preserveSelection: false)
            }
        }
    }

    var items: [CrispSummary] = []
    var selectedID: Int64? {
        didSet {
            if selectedID != oldValue {
                isSecretRevealed = false
                imageZoomScale = 1.0
                if let id = selectedID {
                    selectedDetail = CrispCoreBridge.shared.getDetail(itemID: id)
                } else {
                    selectedDetail = nil
                }
            }
        }
    }

    var selectedDetail: CrispDetail?
    var totalMatched: Int = 0
    var elapsedMicros: UInt64 = 0
    var isSecretRevealed: Bool = false
    var isQuickLookZoomed: Bool = false
    var imageZoomScale: CGFloat = 1.0
    var isNavigatingList: Bool = false
    var toastMessage: String?
    var focusToken: Int = 0

    var isPreviewVisible: Bool = (UserDefaults.standard.object(forKey: "CrispPreviewVisible") as? Bool ?? true) {
        didSet {
            UserDefaults.standard.set(isPreviewVisible, forKey: "CrispPreviewVisible")
            onLayoutGeometryChanged?()
        }
    }

    var popupPosition: CrispPopupPosition = CrispPopupPosition.saved {
        didSet {
            CrispPopupPosition.saved = popupPosition
            onPopupPositionChanged?(popupPosition)
        }
    }

    var onLayoutGeometryChanged: (() -> Void)?
    var onPopupPositionChanged: ((CrispPopupPosition) -> Void)?
    var onZoomStateChanged: ((Bool) -> Void)?
    var onPasteAction: ((CrispSummary, PasteMode) -> Void)?
    var onCopySecondaryAction: ((CrispSummary) -> Void)?
    var onOpenSettingsAction: (() -> Void)?
    var onImportMaccyAction: (() -> Void)?

    var selectedSummary: CrispSummary? {
        guard let id = selectedID else { return items.first }
        return items.first(where: { $0.id == id }) ?? items.first
    }

    var showsDualIslands: Bool {
        isPreviewVisible
    }

    var searchPlaceholder: String {
        switch currentFilter {
        case .all: return "Search clipboard or text in images…"
        case .images: return "Filter images & Live Text…"
        case .text: return "Filter text & code…"
        case .files: return "Filter files & media…"
        case .linksColors: return "Filter links & colors…"
        case .pinned: return "Filter pinned items…"
        }
    }

    func reload(preserveSelection: Bool) {
        let previousID = preserveSelection ? selectedID : nil

        let resp = CrispCoreBridge.shared.search(query: query, filter: currentFilter, limit: 150)
        items = resp.items
        totalMatched = resp.total_matched
        elapsedMicros = resp.elapsed_micros

        if let prev = previousID, items.contains(where: { $0.id == prev }) {
            selectedID = prev
            selectedDetail = CrispCoreBridge.shared.getDetail(itemID: prev)
        } else {
            selectedID = items.first?.id
            if let firstID = items.first?.id {
                selectedDetail = CrispCoreBridge.shared.getDetail(itemID: firstID)
            } else {
                selectedDetail = nil
            }
        }
    }

    func moveSelection(delta: Int) {
        guard !items.isEmpty else { return }
        isNavigatingList = true
        let curIdx = items.firstIndex(where: { $0.id == selectedID }) ?? 0
        let nextIdx = max(0, min(items.count - 1, curIdx + delta))
        selectedID = items[nextIdx].id
    }

    func toggleQuickLookZoom() {
        if isQuickLookZoomed {
            isQuickLookZoomed = false
            imageZoomScale = 1.0
            onZoomStateChanged?(false)
        } else if selectedDetail != nil {
            isQuickLookZoomed = true
            imageZoomScale = 1.0
            onZoomStateChanged?(true)
        }
    }

    func resetTransientStateOnOpen() {
        if isQuickLookZoomed {
            isQuickLookZoomed = false
        }
        imageZoomScale = 1.0
        isNavigatingList = false
    }

    func cycleFilter(delta: Int) {
        let all = CrispFilterTab.allCases
        let idx = all.firstIndex(of: currentFilter) ?? 0
        let nextIdx = (idx + delta + all.count) % all.count
        currentFilter = all[nextIdx]
    }

    func togglePinSelected() {
        guard let item = selectedSummary else { return }
        let pinned = CrispCoreBridge.shared.togglePin(itemID: item.id)
        flashToast(pinned ? "Pinned to top" : "Unpinned")
        reload(preserveSelection: true)
    }

    func deleteSelected() {
        guard let item = selectedSummary else { return }
        deleteItem(id: item.id)
    }

    func deleteItem(id: Int64) {
        let wasSelected = (selectedSummary?.id == id)
        let oldIdx = items.firstIndex(where: { $0.id == id }) ?? 0
        _ = CrispCoreBridge.shared.delete(itemID: id)
        reload(preserveSelection: !wasSelected)
        if wasSelected && !items.isEmpty {
            let clamped = min(oldIdx, items.count - 1)
            selectedID = items[clamped].id
        }
        flashToast("Removed")
    }

    func clearUnpinned() {
        let count = CrispCoreBridge.shared.clearUnpinned()
        reload(preserveSelection: false)
        flashToast("Cleared \(count) items")
    }

    func revealSelectedInFinder() {
        guard let item = selectedSummary else { return }
        if let path = item.file_path ?? item.image_path,
           FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    func loadShowcaseSamples() {
        DemoSeeder.seedShowcaseItems()
        reload(preserveSelection: false)
        flashToast("Loaded showcase items")
    }

    func flashToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.16)) {
            toastMessage = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self, self.toastMessage == text else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                self.toastMessage = nil
            }
        }
    }
}
