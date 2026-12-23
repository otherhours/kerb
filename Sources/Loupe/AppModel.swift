import AppKit
import Foundation
import LoupeCore
import SwiftUI

enum ViewMode: String, CaseIterable, Identifiable {
    case queue
    case grid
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
    case skipped

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "Queue"
        case .financial: return "Receipts & Statements"
        case .uiChat: return "UI / Chat"
        case .hasPII: return "Contains PII"
        case .document: return "Documents"
        case .image: return "Other Images"
        case .unscanned: return "Unscanned"
        case .skipped: return "Skipped"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "tray.full"
        case .financial: return "receipt"
        case .uiChat: return "macwindow"
        case .hasPII: return "exclamationmark.shield"
        case .document: return "doc.plaintext"
        case .image: return "photo"
        case .unscanned: return "clock"
        case .skipped: return "forward.end"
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

struct QueueDestination: Identifiable, Hashable {
    let name: String
    let systemImage: String
    let isCustom: Bool
    var id: String { name }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var folders: [URL] = []
    @Published var customArchiveRoot: URL?
    @Published var customDestinations: [String] = []
    @Published var includeSubfolders = false
    @Published var hideScrubbed = false
    @Published var autoRenameOnFile = false
    @Published var thumbnailSize: Double = 320
    @Published var showPreviewPane = false

    @Published var items: [ImageItem] = []
    @Published var viewMode: ViewMode = .queue
    @Published var filter: SidebarFilter = .all
    @Published var sortOrder: SortOrder = .newest
    @Published var searchQuery = ""
    @Published var selection: Set<URL> = []
    @Published var activeURL: URL?

    @Published var isScanning = false
    @Published var scannedCount = 0
    @Published var scanTotal = 0
    @Published var sessionHandledCount = 0

    @Published var scrubSheetItem: ImageItem?
    @Published var toastMessage: String?
    @Published var lastError: String?

    @Published private(set) var canUndo = false
    @Published private(set) var undoTitle = "Undo"
    @Published private(set) var skippedRevision = 0

    private let organizer = FileOrganizer()
    private let skipStore = SkipStore()
    private let cache = ScanCache()
    private var scanTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    private let foldersKey = "loupe.savedFolders"
    private let archiveKey = "loupe.archiveRoot"
    private let customDestKey = "loupe.customDestinations"
    private let autoRenameKey = "loupe.autoRenameOnFile"

    init() {
        restorePreferences()
        if !folders.isEmpty {
            reload()
        }
    }

    var allDestinations: [QueueDestination] {
        var list = FilingDestination.allCases.map {
            QueueDestination(name: $0.rawValue, systemImage: $0.systemImage, isCustom: false)
        }
        for name in customDestinations {
            if !list.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                list.append(QueueDestination(name: name, systemImage: "folder.fill", isCustom: true))
            }
        }
        return list
    }

    var totalSkippedInLoadedFolders: Int {
        _ = skippedRevision
        return items.filter { skipStore.isSkipped($0.url) }.count
    }

    func isSkipped(_ item: ImageItem) -> Bool {
        _ = skippedRevision
        return skipStore.isSkipped(item.url)
    }

    var filteredItems: [ImageItem] {
        _ = skippedRevision
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = items.filter { item in
            let itemSkipped = skipStore.isSkipped(item.url)
            if filter == .skipped {
                guard itemSkipped else { return false }
            } else if itemSkipped {
                // Permanently skipped items stay out of the queue and regular views.
                return false
            }

            switch filter {
            case .all, .skipped:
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
        _ = skippedRevision
        if filter == .skipped {
            return items.filter { skipStore.isSkipped($0.url) }.count
        }
        let active = items.filter { !skipStore.isSkipped($0.url) }
        switch filter {
        case .all: return active.count
        case .financial: return active.filter { $0.scan?.bucket == .receipt || $0.scan?.bucket == .statement }.count
        case .uiChat: return active.filter { $0.scan?.bucket == .uiChat }.count
        case .hasPII: return active.filter { $0.scan?.hasPII == true }.count
        case .document: return active.filter { $0.scan?.bucket == .document }.count
        case .image: return active.filter { $0.scan?.bucket == .image }.count
        case .unscanned: return active.filter { $0.scan == nil }.count
        case .skipped: return 0
        }
    }

    var activeItem: ImageItem? {
        let visible = filteredItems
        guard !visible.isEmpty else { return nil }
        if let url = activeURL, let match = visible.first(where: { $0.url == url }) {
            return match
        }
        return visible.first
    }

    var activeIndex: Int? {
        guard let item = activeItem else { return nil }
        return filteredItems.firstIndex(where: { $0.url == item.url })
    }

    var activeOrFirstSelected: ImageItem? {
        if viewMode == .queue, let item = activeItem {
            return item
        }
        if let first = filteredItems.first(where: { selection.contains($0.url) }) {
            return first
        }
        return activeItem
    }

    var actionTargetItems: [ImageItem] {
        if viewMode == .queue {
            return activeItem.map { [$0] } ?? []
        }
        let selected = filteredItems.filter { selection.contains($0.url) }
        if !selected.isEmpty {
            return selected
        }
        return activeItem.map { [$0] } ?? []
    }

    // MARK: - Folders, Custom Actions & Preferences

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
        showToast("Filing into \(url.lastPathComponent)/<Action>")
    }

    func clearArchiveRoot() {
        customArchiveRoot = nil
        persistPreferences()
        showToast("Filing into subfolders of each source folder")
    }

    func addCustomDestination(_ rawName: String) {
        let cleaned = rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !cleaned.isEmpty else { return }
        if allDestinations.contains(where: { $0.name.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            showToast("“\(cleaned)” already exists")
            return
        }
        customDestinations.append(cleaned)
        persistPreferences()
        showToast("Added action → \(cleaned)")
    }

    func removeCustomDestination(_ name: String) {
        customDestinations.removeAll { $0 == name }
        persistPreferences()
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
        UserDefaults.standard.set(customDestinations, forKey: customDestKey)
        UserDefaults.standard.set(autoRenameOnFile, forKey: autoRenameKey)
    }

    func saveAutoRenamePreference() {
        persistPreferences()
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
        if let saved = UserDefaults.standard.stringArray(forKey: customDestKey) {
            customDestinations = saved
        }
        autoRenameOnFile = UserDefaults.standard.bool(forKey: autoRenameKey)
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
        ensureValidActiveURL()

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

    private func ensureValidActiveURL() {
        let visible = filteredItems
        if let active = activeURL, visible.contains(where: { $0.url == active }) {
            return
        }
        activeURL = visible.first?.url
    }

    // MARK: - Navigation & Selection

    func toggleViewMode() {
        if viewMode == .queue {
            viewMode = .grid
        } else {
            ensureValidActiveURL()
            viewMode = .queue
        }
    }

    func openInQueue(_ item: ImageItem) {
        activeURL = item.url
        selection = [item.url]
        viewMode = .queue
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

    // MARK: - Queue Actions (Skip, File, Trash, Scrub, Undo)

    func skipActiveOrSelected() {
        let targets = actionTargetItems
        guard !targets.isEmpty else { return }
        let nextCandidate = nextURLAfterRemoving(targets.map(\.url))

        for item in targets {
            skipStore.skip(item.url)
            organizer.recordSkip(item.url)
            selection.remove(item.url)
        }
        skippedRevision += 1
        sessionHandledCount += targets.count
        syncUndoState()
        activeURL = nextCandidate
        showToast(targets.count == 1 ? "Skipped permanently" : "Skipped \(targets.count) images permanently")
    }

    func unskip(_ item: ImageItem) {
        let nextCandidate = nextURLAfterRemoving([item.url])
        skipStore.unskip(item.url)
        skippedRevision += 1
        activeURL = nextCandidate
        showToast("Returned \(item.fileName) to Queue")
    }

    func resetAllSkipped() {
        skipStore.resetAll()
        skippedRevision += 1
        filter = .all
        ensureValidActiveURL()
        showToast("Cleared permanent skip list")
    }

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
        sessionHandledCount += moved
        syncUndoState()
        activeURL = nextCandidate
        if moved > 0 {
            showToast("Moved \(moved) image(s) to Trash")
        }
    }

    func suggestedStem(for item: ImageItem) -> String {
        guard let scan = item.scan else { return item.stem }
        return SmartNamer.suggestStem(
            ocrText: scan.ocrText,
            bucket: scan.bucket,
            originalFileName: item.fileName,
            fallbackDate: item.createdAt
        )
    }

    func renameItem(_ item: ImageItem, toStem newStem: String) {
        let safe = SmartNamer.sanitizeFileName(newStem)
        guard !safe.isEmpty else { return }
        do {
            let record = try organizer.rename(item.url, toStem: safe)
            guard record.movedURL != item.url else { return }
            ThumbnailCache.shared.invalidate(for: item.url)
            syncUndoState()
            let newURL = record.movedURL.standardizedFileURL
            if let scan = item.scan {
                Task {
                    await cache.remove(url: item.url)
                    await cache.store(url: newURL, fileSize: item.fileSize, modifiedAt: item.modifiedAt, result: scan)
                    await cache.flush()
                }
            }
            if let idx = items.firstIndex(where: { $0.url == item.url }) {
                items[idx] = ImageItem(
                    url: newURL,
                    sourceRoot: item.sourceRoot,
                    fileSize: item.fileSize,
                    modifiedAt: item.modifiedAt,
                    createdAt: item.createdAt,
                    scan: item.scan
                )
            }
            if selection.remove(item.url) != nil {
                selection.insert(newURL)
            }
            if activeURL == item.url {
                activeURL = newURL
            }
            showToast("Renamed → \(newURL.lastPathComponent)")
        } catch {
            lastError = "Could not rename \(item.fileName): \(error.localizedDescription)"
        }
    }

    func fileActiveOrSelected(intoFolderNamed folderName: String) {
        let targets = actionTargetItems
        guard !targets.isEmpty else { return }
        let nextCandidate = nextURLAfterRemoving(targets.map(\.url))

        var moved = 0
        for item in targets {
            let root = customArchiveRoot ?? item.sourceRoot
            let newStem = autoRenameOnFile ? suggestedStem(for: item) : nil
            do {
                try organizer.file(item.url, intoFolderNamed: folderName, archiveRoot: root, renamedStem: newStem)
                ThumbnailCache.shared.invalidate(for: item.url)
                removeItemLocally(item.url)
                moved += 1
            } catch {
                lastError = "Could not move \(item.fileName): \(error.localizedDescription)"
            }
        }
        sessionHandledCount += moved
        syncUndoState()
        activeURL = nextCandidate
        if moved > 0 {
            showToast("Filed \(moved) image(s) → \(folderName)")
        }
    }

    func fileActiveOrSelected(into destination: FilingDestination) {
        fileActiveOrSelected(intoFolderNamed: destination.rawValue)
    }

    func fileByShortcutIndex(_ index: Int) {
        let dests = allDestinations
        guard index >= 0, index < dests.count else { return }
        fileActiveOrSelected(intoFolderNamed: dests[index].name)
    }

    func undoLastAction() {
        do {
            guard let record = try organizer.undoLast() else { return }
            syncUndoState()
            if record.kind == .skip {
                skipStore.unskip(record.originalURL)
                skippedRevision += 1
                sessionHandledCount = max(0, sessionHandledCount - 1)
                activeURL = record.originalURL.standardizedFileURL
                showToast(record.actionDescription)
            } else {
                sessionHandledCount = max(0, sessionHandledCount - 1)
                showToast(record.actionDescription)
                reload()
                activeURL = record.movedURL.standardizedFileURL
            }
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
        filingFolder: String? = nil,
        trashOriginal: Bool = false
    ) {
        let nextCandidate = nextURLAfterRemoving([source.url])
        let saveDir: URL
        if let folderName = filingFolder {
            let root = customArchiveRoot ?? source.sourceRoot
            saveDir = root.appendingPathComponent(folderName, isDirectory: true)
        } else {
            saveDir = source.url.deletingLastPathComponent()
        }
        let targetStem: String
        if autoRenameOnFile {
            let base = suggestedStem(for: source)
            targetStem = base.hasSuffix(".scrubbed") ? base : "\(base).scrubbed"
        } else {
            targetStem = "\(source.stem).scrubbed"
        }
        let targetName = "\(targetStem).png"
        let uniqueDst = FileOrganizer().uniqueDestinationURL(in: saveDir, fileName: targetName)

        do {
            try PIIScrubber.saveCleanPNG(redactedImage, to: uniqueDst)
            scrubSheetItem = nil
            if trashOriginal {
                try organizer.moveToTrash(source.url)
                ThumbnailCache.shared.invalidate(for: source.url)
                removeItemLocally(source.url)
                sessionHandledCount += 1
                syncUndoState()
                activeURL = nextCandidate
                if let folderName = filingFolder {
                    showToast("Scrubbed → \(folderName) & trashed original")
                } else {
                    showToast("Saved \(uniqueDst.lastPathComponent) & trashed original")
                }
            } else {
                if let folderName = filingFolder {
                    showToast("Saved scrubbed copy → \(folderName)")
                } else {
                    showToast("Saved \(uniqueDst.lastPathComponent)")
                }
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
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }
}
