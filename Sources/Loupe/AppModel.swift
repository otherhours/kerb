import AppKit
import Foundation
import LoupeCore
import SwiftUI

enum ViewMode: String, CaseIterable, Identifiable {
    case grid
    case loupe
    var id: String { rawValue }
}

enum SidebarFilter: String, CaseIterable, Identifiable {
    case all
    case financial
    case uiChat
    case hasPII
    case document
    case image
    case unscanned

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All Images"
        case .financial: return "Receipts & Statements"
        case .uiChat: return "UI / Chat"
        case .hasPII: return "Contains PII"
        case .document: return "Documents"
        case .image: return "Other Images"
        case .unscanned: return "Unscanned"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .financial: return "receipt"
        case .uiChat: return "macwindow"
        case .hasPII: return "exclamationmark.shield"
        case .document: return "doc.plaintext"
        case .image: return "photo"
        case .unscanned: return "clock"
        }
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case newest
    case oldest
    case largest
    case name

    var id: String { rawValue }

    var label: String {
        switch self {
        case .newest: return "Newest First"
        case .oldest: return "Oldest First"
        case .largest: return "Largest First"
        case .name: return "Name (A–Z)"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var folders: [URL] = []
    @Published var customArchiveRoot: URL?
    @Published var includeSubfolders = false
    @Published var hideScrubbed = false
    @Published var thumbnailSize: Double = 320
    @Published var showPreviewPane = false

    @Published var items: [ImageItem] = []
    @Published var viewMode: ViewMode = .grid
    @Published var filter: SidebarFilter = .all
    @Published var sortOrder: SortOrder = .newest
    @Published var searchQuery = ""
    @Published var selection: Set<URL> = []
    @Published var activeURL: URL?

    @Published var isScanning = false
    @Published var scannedCount = 0
    @Published var scanTotal = 0

    @Published var scrubSheetItem: ImageItem?
    @Published var toastMessage: String?
    @Published var lastError: String?

    @Published private(set) var canUndo = false
    @Published private(set) var undoTitle = "Undo"

    private let organizer = FileOrganizer()
    private let cache = ScanCache()
    private var scanTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    private let foldersKey = "loupe.savedFolders"
    private let archiveKey = "loupe.archiveRoot"

    init() {
        restorePreferences()
        if !folders.isEmpty {
            reload()
        }
    }

    var filteredItems: [ImageItem] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = items.filter { item in
            switch filter {
            case .all:
                break
            case .financial:
                guard let b = item.scan?.bucket, b == .receipt || b == .statement else { return false }
            case .uiChat:
                guard item.scan?.bucket == .uiChat else { return false }
            case .hasPII:
                guard item.scan?.hasPII == true else { return false }
            case .document:
                guard item.scan?.bucket == .document else { return false }
            case .image:
                guard item.scan?.bucket == .image else { return false }
            case .unscanned:
                guard item.scan == nil else { return false }
            }

            guard !query.isEmpty else { return true }
            if item.fileName.lowercased().contains(query) { return true }
            if item.scan?.ocrText.lowercased().contains(query) == true { return true }
            if item.scan?.bucket.label.lowercased().contains(query) == true { return true }
            return false
        }

        switch sortOrder {
        case .newest: return filtered.sorted { $0.modifiedAt > $1.modifiedAt }
        case .oldest: return filtered.sorted { $0.modifiedAt < $1.modifiedAt }
        case .largest: return filtered.sorted { $0.fileSize > $1.fileSize }
        case .name: return filtered.sorted { $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending }
        }
    }

    func count(for filter: SidebarFilter) -> Int {
        switch filter {
        case .all: return items.count
        case .financial: return items.filter { $0.scan?.bucket == .receipt || $0.scan?.bucket == .statement }.count
        case .uiChat: return items.filter { $0.scan?.bucket == .uiChat }.count
        case .hasPII: return items.filter { $0.scan?.hasPII == true }.count
        case .document: return items.filter { $0.scan?.bucket == .document }.count
        case .image: return items.filter { $0.scan?.bucket == .image }.count
        case .unscanned: return items.filter { $0.scan == nil }.count
        }
    }

    var activeItem: ImageItem? {
        guard let url = activeURL else { return filteredItems.first }
        return items.first(where: { $0.url == url }) ?? filteredItems.first
    }

    var activeOrFirstSelected: ImageItem? {
        if viewMode == .loupe, let item = activeItem {
            return item
        }
        if let first = filteredItems.first(where: { selection.contains($0.url) }) {
            return first
        }
        return activeItem
    }

    var actionTargetItems: [ImageItem] {
        if viewMode == .loupe {
            return activeItem.map { [$0] } ?? []
        }
        let selected = filteredItems.filter { selection.contains($0.url) }
        if !selected.isEmpty {
            return selected
        }
        return activeItem.map { [$0] } ?? []
    }

    // MARK: - Folders & Preferences

    func pickFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folder"
        guard panel.runModal() == .OK else { return }
        addFolders(panel.urls)
    }

    func pickArchiveRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Archive Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        customArchiveRoot = url.standardizedFileURL
        persistPreferences()
        showToast("Filing to \(url.lastPathComponent)/{Receipts,Statements,Keep}")
    }

    func clearArchiveRoot() {
        customArchiveRoot = nil
        persistPreferences()
        showToast("Filing into subfolders of each source folder")
    }

    func addFolders(_ urls: [URL]) {
        var changed = false
        for url in urls {
            let std = url.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if !folders.contains(std) {
                folders.append(std)
                changed = true
            }
        }
        if changed {
            persistPreferences()
            reload()
        }
    }

    func removeFolder(_ url: URL) {
        folders.removeAll { $0 == url }
        persistPreferences()
        reload()
    }

    private func persistPreferences() {
        UserDefaults.standard.set(folders.map(\.path), forKey: foldersKey)
        UserDefaults.standard.set(customArchiveRoot?.path, forKey: archiveKey)
    }

    private func restorePreferences() {
        if let paths = UserDefaults.standard.stringArray(forKey: foldersKey) {
            folders = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        if let archivePath = UserDefaults.standard.string(forKey: archiveKey),
           FileManager.default.fileExists(atPath: archivePath) {
            customArchiveRoot = URL(fileURLWithPath: archivePath).standardizedFileURL
        }
    }

    // MARK: - Reload & Offline OCR Scan

    func reload(forceRescan: Bool = false) {
        scanTask?.cancel()
        let roots = folders
        let includeSubs = includeSubfolders
        let hide = hideScrubbed

        let enumerated = FileOrganizer.enumerateImages(
            in: roots,
            includeSubfolders: includeSubs,
            hideScrubbed: hide
        )
        items = enumerated
        let validURLs = Set(enumerated.map(\.url))
        selection = selection.intersection(validURLs)
        if let active = activeURL, !validURLs.contains(active) {
            activeURL = filteredItems.first?.url
        } else if activeURL == nil {
            activeURL = filteredItems.first?.url
        }

        guard !enumerated.isEmpty else {
            isScanning = false
            scannedCount = 0
            scanTotal = 0
            return
        }

        isScanning = true
        scannedCount = 0
        scanTotal = enumerated.count

        let snapshot = enumerated
        scanTask = Task { [weak self] in
            guard let self else { return }
            var toScan: [ImageItem] = []

            for item in snapshot {
                if Task.isCancelled { return }
                if !forceRescan, let cached = await self.cache.lookup(
                    url: item.url,
                    fileSize: item.fileSize,
                    modifiedAt: item.modifiedAt
                ) {
                    self.applyScan(cached, for: item.url)
                    self.scannedCount += 1
                } else {
                    toScan.append(item)
                }
            }

            for item in toScan {
                if Task.isCancelled { break }
                let result = await Task.detached(priority: .utility) { () -> ScanResult? in
                    try? PIIScrubber.scanImage(url: item.url)
                }.value

                if Task.isCancelled { break }
                if let result {
                    await self.cache.store(
                        url: item.url,
                        fileSize: item.fileSize,
                        modifiedAt: item.modifiedAt,
                        result: result
                    )
                    self.applyScan(result, for: item.url)
                }
                self.scannedCount += 1
            }

            await self.cache.flush()
            self.isScanning = false
        }
    }

    private func applyScan(_ result: ScanResult, for url: URL) {
        if let idx = items.firstIndex(where: { $0.url == url }) {
            items[idx].scan = result
        }
    }

    // MARK: - Navigation & Selection

    func toggleViewMode() {
        if viewMode == .grid {
            if activeURL == nil {
                activeURL = activeOrFirstSelected?.url
            }
            if activeURL != nil {
                viewMode = .loupe
            }
        } else {
            viewMode = .grid
        }
    }

    func openInLoupe(_ item: ImageItem) {
        activeURL = item.url
        selection = [item.url]
        viewMode = .loupe
    }

    func step(by offset: Int) {
        let list = filteredItems
        guard !list.isEmpty else { return }
        if let active = activeURL, let idx = list.firstIndex(where: { $0.url == active }) {
            let nextIdx = min(max(0, idx + offset), list.count - 1)
            activeURL = list[nextIdx].url
            selection = [list[nextIdx].url]
        } else {
            activeURL = list[0].url
            selection = [list[0].url]
        }
    }

    func selectAllVisible() {
        selection = Set(filteredItems.map(\.url))
    }

    func selectUIChat() {
        selection = Set(filteredItems.filter { $0.scan?.bucket == .uiChat }.map(\.url))
        if selection.isEmpty {
            showToast("No UI / Chat images in current view")
        } else {
            showToast("Selected \(selection.count) UI / Chat screenshot(s)")
        }
    }

    func clearSelection() {
        selection.removeAll()
    }

    // MARK: - File Actions

    func trashActiveOrSelected() {
        let targets = actionTargetItems
        guard !targets.isEmpty else { return }
        let nextCandidate = nextURLAfterRemoving(targets.map(\.url))

        var moved = 0
        for item in targets {
            do {
                try organizer.moveToTrash(item.url)
                ThumbnailCache.shared.invalidate(for: item.url)
                removeItemLocally(item.url)
                moved += 1
            } catch {
                lastError = "Could not trash \(item.fileName): \(error.localizedDescription)"
            }
        }
        syncUndoState()
        activeURL = nextCandidate
        if moved > 0 {
            showToast("Moved \(moved) image(s) to Trash")
        }
    }

    func fileActiveOrSelected(into destination: FilingDestination) {
        let targets = actionTargetItems
        guard !targets.isEmpty else { return }
        let nextCandidate = nextURLAfterRemoving(targets.map(\.url))

        var moved = 0
        for item in targets {
            let root = customArchiveRoot ?? item.sourceRoot
            do {
                try organizer.file(item.url, into: destination, archiveRoot: root)
                ThumbnailCache.shared.invalidate(for: item.url)
                removeItemLocally(item.url)
                moved += 1
            } catch {
                lastError = "Could not move \(item.fileName): \(error.localizedDescription)"
            }
        }
        syncUndoState()
        activeURL = nextCandidate
        if moved > 0 {
            showToast("Filed \(moved) image(s) → \(destination.rawValue)")
        }
    }

    func undoLastAction() {
        do {
            guard let record = try organizer.undoLast() else { return }
            syncUndoState()
            showToast(record.actionDescription)
            reload()
            activeURL = record.movedURL.standardizedFileURL
        } catch {
            lastError = "Undo failed: \(error.localizedDescription)"
        }
    }

    func openScrubSheet() {
        scrubSheetItem = activeOrFirstSelected
    }

    func saveScrubbed(
        source: ImageItem,
        redactedImage: CGImage,
        trashOriginal: Bool
    ) {
        let dst = source.url
            .deletingLastPathComponent()
            .appendingPathComponent("\(source.stem).scrubbed.png")
        let uniqueDst = FileOrganizer().uniqueDestinationURL(
            in: dst.deletingLastPathComponent(),
            fileName: dst.lastPathComponent
        )
        do {
            try PIIScrubber.saveCleanPNG(redactedImage, to: uniqueDst)
            scrubSheetItem = nil
            if trashOriginal {
                try organizer.moveToTrash(source.url)
                syncUndoState()
                showToast("Saved \(uniqueDst.lastPathComponent) & trashed original")
            } else {
                showToast("Saved \(uniqueDst.lastPathComponent)")
            }
            reload()
        } catch {
            lastError = "Could not save scrubbed PNG: \(error.localizedDescription)"
        }
    }

    func revealInFinder() {
        guard let item = activeOrFirstSelected else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func copyOCRText(_ item: ImageItem) {
        guard let text = item.scan?.ocrText, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Copied OCR text")
    }

    private func removeItemLocally(_ url: URL) {
        items.removeAll { $0.url == url }
        selection.remove(url)
    }

    private func nextURLAfterRemoving(_ urls: [URL]) -> URL? {
        let removing = Set(urls)
        let list = filteredItems
        if let active = activeURL, let idx = list.firstIndex(where: { $0.url == active }) {
            for i in (idx + 1)..<list.count where !removing.contains(list[i].url) {
                return list[i].url
            }
            for i in stride(from: idx - 1, through: 0, by: -1) where !removing.contains(list[i].url) {
                return list[i].url
            }
        }
        return list.first(where: { !removing.contains($0.url) })?.url
    }

    private func syncUndoState() {
        canUndo = organizer.canUndo
        undoTitle = organizer.nextUndoDescription.map { "Undo \($0)" } ?? "Undo"
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }
}
