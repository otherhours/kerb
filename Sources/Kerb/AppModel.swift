import AppKit
import Foundation
import KerbCore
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

struct FilterCounts: Equatable {
    var all = 0
    var financial = 0
    var uiChat = 0
    var hasPII = 0
    var document = 0
    var image = 0
    var unscanned = 0
    var skipped = 0

    subscript(_ filter: SidebarFilter) -> Int {
        switch filter {
        case .all: return all
        case .financial: return financial
        case .uiChat: return uiChat
        case .hasPII: return hasPII
        case .document: return document
        case .image: return image
        case .unscanned: return unscanned
        case .skipped: return skipped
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
    /// Folders with at least this many discovered images default to lazy, on-demand OCR.
    static let largeFolderOCRThreshold = 500
    private static let ocrConcurrency = 2
    private static let scanCommitInterval: Duration = .milliseconds(250)
    private static let searchDebounceInterval: Duration = .milliseconds(150)

    @Published var folders: [URL] = []
    @Published var customArchiveRoot: URL?
    @Published var customDestinations: [String] = []
    @Published var includeSubfolders = false
    @Published var pruneDevDirectories = true {
        didSet {
            UserDefaults.standard.set(pruneDevDirectories, forKey: pruneDevKey)
        }
    }
    @Published var hideScrubbed = false
    @Published var thumbnailSize: Double = 320
    @Published var showPreviewPane = false

    @Published var items: [ImageItem] = []
    @Published var viewMode: ViewMode = .queue
    @Published var filter: SidebarFilter = .all {
        didSet {
            if filter != oldValue {
                recomputeFilteredItems()
            }
        }
    }
    @Published var sortOrder: SortOrder = .newest {
        didSet {
            if sortOrder != oldValue {
                recomputeFilteredItems()
            }
        }
    }
    @Published var searchQuery = "" {
        didSet {
            scheduleSearchDebounce()
        }
    }
    @Published private(set) var debouncedSearchQuery = ""
    @Published var selection: Set<URL> = []
    @Published var activeURL: URL?

    // Two-stage discovery & OCR progress state
    @Published private(set) var isDiscovering = false
    @Published private(set) var discoveredCheckedEntries = 0
    @Published private(set) var discoveredFoundImages = 0
    @Published private(set) var discoveredSkippedDirs = 0

    @Published private(set) var isScanning = false
    @Published private(set) var isScanPaused = false
    @Published private(set) var isDemandScanning = false
    @Published private(set) var isLargeFolderMode = false
    @Published private(set) var isLazyOCRMode = false
    @Published var dismissedLargeFolderBanner = false
    @Published private(set) var scannedCount = 0
    @Published private(set) var scanTotal = 0
    @Published var sessionHandledCount = 0

    @Published var scrubSheetItem: ImageItem?
    @Published var toastMessage: String?
    @Published var lastError: String?

    @Published private(set) var canUndo = false
    @Published private(set) var undoTitle = "Undo"
    @Published private(set) var skippedRevision = 0
    @Published private(set) var filterCounts = FilterCounts()
    @Published private(set) var cachedFilteredItems: [ImageItem] = []

    private var itemIndexByURL: [URL: Int] = [:]
    private var normalizedSearchByURL: [URL: String] = [:]
    private var visibleURLSet: Set<URL> = []

    private let organizer = FileOrganizer()
    private let skipStore = SkipStore()
    private let cache = ScanCache()

    private var loadGeneration = 0
    private var userRequestedFullScan = false
    private var discoveryTask: Task<Void, Never>?
    private var backgroundScanTask: Task<Void, Never>?
    private var demandWorkerTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?
    private var scanBufferFlushTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    private var queuedDemandURLs: [URL] = []
    private var queuedDemandSet: Set<URL> = []
    private var inFlightOCR: Set<URL> = []
    private var pendingScanBuffer: [URL: ScanResult] = [:]

    private let foldersKey = "kerb.savedFolders"
    private let archiveKey = "kerb.archiveRoot"
    private let customDestKey = "kerb.customDestinations"
    private let pruneDevKey = "kerb.pruneDevDirectories"

    init() {
        restorePreferences()
        if !folders.isEmpty {
            reload()
        }
    }

    var customMoveDestinations: [String] {
        customDestinations.filter { $0.caseInsensitiveCompare(FilingDestination.keep.rawValue) != .orderedSame }
    }

    var allDestinations: [QueueDestination] {
        var list = [QueueDestination(name: FilingDestination.keep.rawValue, systemImage: FilingDestination.keep.systemImage, isCustom: false)]
        for name in customMoveDestinations {
            list.append(QueueDestination(name: name, systemImage: "folder.fill", isCustom: true))
        }
        return list
    }

    var totalSkippedInLoadedFolders: Int {
        filterCounts.skipped
    }

    var unscannedCount: Int {
        max(0, scanTotal - scannedCount)
    }

    func isSkipped(_ item: ImageItem) -> Bool {
        _ = skippedRevision
        return skipStore.isSkipped(item.url)
    }

    func isOCRInFlight(_ url: URL) -> Bool {
        inFlightOCR.contains(url) || queuedDemandSet.contains(url)
    }

    var filteredItems: [ImageItem] {
        cachedFilteredItems
    }

    func count(for filter: SidebarFilter) -> Int {
        filterCounts[filter]
    }

    var activeItem: ImageItem? {
        if let url = activeURL,
           visibleURLSet.contains(url),
           let idx = itemIndexByURL[url],
           idx < items.count {
            return items[idx]
        }
        return cachedFilteredItems.first
    }

    var activeIndex: Int? {
        guard let item = activeItem else { return nil }
        return cachedFilteredItems.firstIndex(where: { $0.url == item.url })
    }

    var activeOrFirstSelected: ImageItem? {
        if viewMode == .queue, let item = activeItem {
            return item
        }
        if let first = cachedFilteredItems.first(where: { selection.contains($0.url) }) {
            return first
        }
        return activeItem
    }

    var actionTargetItems: [ImageItem] {
        if viewMode == .queue {
            return activeItem.map { [$0] } ?? []
        }
        let selected = cachedFilteredItems.filter { selection.contains($0.url) }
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
        showToast("Keep folder set to \(url.lastPathComponent)/Keep")
    }

    func clearArchiveRoot() {
        customArchiveRoot = nil
        persistPreferences()
        showToast("Keeping into <source folder>/Keep")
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
        showToast("Added subfolder → \(cleaned)")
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
        UserDefaults.standard.set(pruneDevDirectories, forKey: pruneDevKey)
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
        if UserDefaults.standard.object(forKey: pruneDevKey) != nil {
            pruneDevDirectories = UserDefaults.standard.bool(forKey: pruneDevKey)
        } else {
            pruneDevDirectories = true
        }
    }

    // MARK: - Streaming Reload, Priority & Lazy OCR

    func reload(forceRescan: Bool = false) {
        cancelAllWork()
        loadGeneration += 1
        let generation = loadGeneration

        let roots = folders
        let includeSubs = includeSubfolders
        let hide = hideScrubbed
        let prune = pruneDevDirectories

        items.removeAll()
        itemIndexByURL.removeAll()
        normalizedSearchByURL.removeAll()
        pendingScanBuffer.removeAll()
        queuedDemandURLs.removeAll()
        queuedDemandSet.removeAll()
        inFlightOCR.removeAll()

        scannedCount = 0
        scanTotal = 0
        discoveredCheckedEntries = 0
        discoveredFoundImages = 0
        discoveredSkippedDirs = 0
        isScanning = false
        isScanPaused = false
        isDemandScanning = false
        isLargeFolderMode = false
        isLazyOCRMode = false
        dismissedLargeFolderBanner = false
        userRequestedFullScan = forceRescan

        guard !roots.isEmpty else {
            isDiscovering = false
            selection.removeAll()
            activeURL = nil
            recomputeDerivedState()
            return
        }

        isDiscovering = true
        recomputeDerivedState()

        discoveryTask = Task { [weak self] in
            guard let self else { return }
            let stream = FileOrganizer.enumerateImagesStream(
                in: roots,
                includeSubfolders: includeSubs,
                hideScrubbed: hide,
                pruneDevDirectories: prune
            )

            for await progress in stream {
                if Task.isCancelled || self.loadGeneration != generation { return }

                self.discoveredCheckedEntries = progress.checkedEntries
                self.discoveredFoundImages = progress.foundImages
                self.discoveredSkippedDirs = progress.skippedDirectories

                if !progress.batch.isEmpty {
                    var batch = progress.batch
                    if !forceRescan {
                        let hits = await self.cache.batchLookup(items: batch)
                        if Task.isCancelled || self.loadGeneration != generation { return }
                        for i in batch.indices {
                            if let hit = hits[batch[i].url] {
                                batch[i].scan = hit
                            }
                        }
                    }

                    self.appendDiscoveredBatch(batch)

                    if !forceRescan && !self.userRequestedFullScan && self.items.count >= Self.largeFolderOCRThreshold {
                        self.isLargeFolderMode = true
                        self.isLazyOCRMode = true
                    }

                    self.ensureValidActiveURL()
                    if self.viewMode == .queue, let active = self.activeURL {
                        self.requestOnDemandOCR(for: self.queuePrefetchURLs(around: active), urgent: true)
                    }
                }
            }

            if Task.isCancelled || self.loadGeneration != generation { return }

            self.isDiscovering = false
            self.selection = self.selection.intersection(Set(self.itemIndexByURL.keys))
            self.ensureValidActiveURL()
            self.recomputeDerivedState()

            guard !self.items.isEmpty else { return }

            if forceRescan || self.userRequestedFullScan {
                self.startFullBackgroundScan()
            } else if self.items.count >= Self.largeFolderOCRThreshold {
                self.isLargeFolderMode = true
                self.isLazyOCRMode = true
                if self.viewMode == .queue, let active = self.activeURL {
                    self.requestOnDemandOCR(for: self.queuePrefetchURLs(around: active), urgent: true)
                }
            } else {
                self.isLargeFolderMode = false
                self.isLazyOCRMode = false
                self.startFullBackgroundScan()
            }
        }
    }

    func stopDiscovery() {
        guard isDiscovering else { return }
        discoveryTask?.cancel()
        discoveryTask = nil
        isDiscovering = false
        selection = selection.intersection(Set(itemIndexByURL.keys))
        ensureValidActiveURL()
        recomputeDerivedState()

        if !items.isEmpty {
            isLazyOCRMode = true
            if items.count >= Self.largeFolderOCRThreshold {
                isLargeFolderMode = true
            }
            if viewMode == .queue, let active = activeURL {
                requestOnDemandOCR(for: queuePrefetchURLs(around: active), urgent: true)
            }
        }
        showToast("Stopped folder scan — showing \(items.count) image(s) found so far")
    }

    func startFullBackgroundScan() {
        guard !items.isEmpty else { return }
        demandWorkerTask?.cancel()
        demandWorkerTask = nil
        isDemandScanning = false

        backgroundScanTask?.cancel()
        userRequestedFullScan = true
        isLazyOCRMode = false
        isScanPaused = false

        let queueOrder = buildPrioritizedUnscannedQueue()
        guard !queueOrder.isEmpty else {
            isScanning = false
            return
        }

        isScanning = true
        let generation = loadGeneration

        backgroundScanTask = Task { [weak self] in
            guard let self else { return }
            let remaining = queueOrder
            var nextIndex = 0

            await withTaskGroup(of: Void.self) { group in
                let workers = Self.ocrConcurrency
                for _ in 0..<workers {
                    group.addTask { [weak self] in
                        while true {
                            guard let self else { return }
                            let nextTarget = await MainActor.run { () -> (url: URL, urgent: Bool)? in
                                guard !Task.isCancelled, self.loadGeneration == generation, !self.isScanPaused else {
                                    return nil
                                }
                                // Visible/active demand items always preempt background order.
                                while let demandURL = self.popNextDemandURL() {
                                    guard self.needsScan(url: demandURL), !self.inFlightOCR.contains(demandURL) else {
                                        continue
                                    }
                                    self.inFlightOCR.insert(demandURL)
                                    return (demandURL, true)
                                }
                                while nextIndex < remaining.count {
                                    let candidate = remaining[nextIndex]
                                    nextIndex += 1
                                    guard self.needsScan(url: candidate), !self.inFlightOCR.contains(candidate) else {
                                        continue
                                    }
                                    self.inFlightOCR.insert(candidate)
                                    return (candidate, false)
                                }
                                return nil
                            }
                            guard let target = nextTarget else { return }
                            await self.performOCR(for: target.url, generation: generation, commitImmediately: target.urgent)
                        }
                    }
                }
            }

            await self.finishBackgroundScan(generation: generation)
        }
    }

    func pauseBackgroundScan() {
        guard isScanning else { return }
        isScanPaused = true
        isScanning = false
        backgroundScanTask?.cancel()
        backgroundScanTask = nil
        flushPendingScanBuffer()
        Task { await cache.flush() }
    }

    func resumeBackgroundScan() {
        isScanPaused = false
        startFullBackgroundScan()
    }

    func clearSearch() {
        searchDebounceTask?.cancel()
        searchQuery = ""
        debouncedSearchQuery = ""
        recomputeFilteredItems()
    }

    func queuePrefetchURLs(around url: URL, lookahead: Int = 2) -> [URL] {
        var result = [url]
        guard lookahead > 0, let idx = cachedFilteredItems.firstIndex(where: { $0.url == url }) else {
            return result
        }
        let upper = min(cachedFilteredItems.count, idx + 1 + lookahead)
        if idx + 1 < upper {
            for next in (idx + 1)..<upper {
                result.append(cachedFilteredItems[next].url)
            }
        }
        return result
    }

    func requestOnDemandOCR(for urls: [URL], urgent: Bool = false) {
        let candidates = urls.filter { needsScan(url: $0) && !inFlightOCR.contains($0) }
        guard !candidates.isEmpty else { return }

        if urgent {
            for url in candidates.reversed() {
                if queuedDemandSet.contains(url) {
                    queuedDemandURLs.removeAll { $0 == url }
                } else {
                    queuedDemandSet.insert(url)
                }
                queuedDemandURLs.insert(url, at: 0)
            }
        } else {
            for url in candidates where !queuedDemandSet.contains(url) {
                queuedDemandSet.insert(url)
                queuedDemandURLs.append(url)
            }
        }

        // Background workers automatically drain queuedDemandURLs first.
        if isScanning { return }
        startDemandWorkerIfNeeded()
    }

    func cancelDemandOCR(for url: URL) {
        guard queuedDemandSet.remove(url) != nil else { return }
        queuedDemandURLs.removeAll { $0 == url }
    }

    private func startDemandWorkerIfNeeded() {
        guard demandWorkerTask == nil, !queuedDemandURLs.isEmpty else { return }
        let generation = loadGeneration
        isDemandScanning = true

        demandWorkerTask = Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                let workers = min(Self.ocrConcurrency, max(1, self.queuedDemandURLs.count))
                for _ in 0..<workers {
                    group.addTask { [weak self] in
                        while true {
                            guard let self else { return }
                            let url = await MainActor.run { () -> URL? in
                                guard !Task.isCancelled, self.loadGeneration == generation else { return nil }
                                while let next = self.popNextDemandURL() {
                                    guard self.needsScan(url: next), !self.inFlightOCR.contains(next) else {
                                        continue
                                    }
                                    self.inFlightOCR.insert(next)
                                    return next
                                }
                                return nil
                            }
                            guard let url else { return }
                            let isUrgent = await MainActor.run { url == self.activeURL }
                            await self.performOCR(for: url, generation: generation, commitImmediately: isUrgent)
                        }
                    }
                }
            }

            guard self.loadGeneration == generation else { return }
            self.flushPendingScanBuffer()
            self.demandWorkerTask = nil
            self.isDemandScanning = false
            await self.cache.flush()

            // Pick up any items queued right as the previous worker wrapped up.
            if !self.isScanning && !self.queuedDemandURLs.isEmpty {
                self.startDemandWorkerIfNeeded()
            }
        }
    }

    private func performOCR(for url: URL, generation: Int, commitImmediately: Bool) async {
        let meta = itemIndexByURL[url].flatMap { idx -> (Int64, Date)? in
            guard idx < items.count else { return nil }
            return (items[idx].fileSize, items[idx].modifiedAt)
        }

        let result = await Task.detached(priority: commitImmediately ? .userInitiated : .utility) { () -> ScanResult? in
            try? PIIScrubber.scanImage(url: url)
        }.value

        if let result, let meta {
            await cache.store(url: url, fileSize: meta.0, modifiedAt: meta.1, result: result)
            await cache.flushIfNeeded(threshold: 25)
        }

        guard loadGeneration == generation else { return }
        inFlightOCR.remove(url)
        guard !Task.isCancelled, let result else { return }

        if commitImmediately || url == activeURL {
            pendingScanBuffer.removeValue(forKey: url)
            if applyScanResult(result, for: url) {
                recomputeDerivedState()
            }
        } else {
            pendingScanBuffer[url] = result
            scheduleScanBufferFlush()
        }
    }

    private func finishBackgroundScan(generation: Int) async {
        await cache.flush()
        guard loadGeneration == generation else { return }
        flushPendingScanBuffer()
        backgroundScanTask = nil
        isScanning = false
    }

    private func popNextDemandURL() -> URL? {
        guard !queuedDemandURLs.isEmpty else { return nil }
        let next = queuedDemandURLs.removeFirst()
        queuedDemandSet.remove(next)
        return next
    }

    private func needsScan(url: URL) -> Bool {
        guard let idx = itemIndexByURL[url], idx < items.count else { return false }
        return items[idx].scan == nil
    }

    private func buildPrioritizedUnscannedQueue() -> [URL] {
        var result: [URL] = []
        result.reserveCapacity(unscannedCount)
        var added: Set<URL> = []

        func push(_ url: URL) {
            guard needsScan(url: url), added.insert(url).inserted else { return }
            result.append(url)
        }

        if let active = activeURL {
            push(active)
        }
        for item in cachedFilteredItems {
            push(item.url)
        }
        for item in items {
            push(item.url)
        }
        return result
    }

    private func scheduleScanBufferFlush() {
        guard scanBufferFlushTask == nil else { return }
        let generation = loadGeneration
        scanBufferFlushTask = Task { [weak self] in
            try? await Task.sleep(for: Self.scanCommitInterval)
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            self.scanBufferFlushTask = nil
            self.flushPendingScanBuffer()
        }
    }

    private func flushPendingScanBuffer() {
        scanBufferFlushTask?.cancel()
        scanBufferFlushTask = nil
        guard !pendingScanBuffer.isEmpty else { return }
        let buffer = pendingScanBuffer
        pendingScanBuffer.removeAll()
        var changed = false
        for (url, result) in buffer {
            if applyScanResult(result, for: url) {
                changed = true
            }
        }
        if changed {
            recomputeDerivedState()
        }
    }

    private func applyScanResult(_ result: ScanResult, for url: URL) -> Bool {
        guard let idx = itemIndexByURL[url], idx < items.count else { return false }
        let wasUnscanned = items[idx].scan == nil
        items[idx].scan = result
        normalizedSearchByURL[url] = makeSearchText(for: items[idx])
        if wasUnscanned {
            scannedCount += 1
        }
        return true
    }

    private func appendDiscoveredBatch(_ batch: [ImageItem]) {
        items.reserveCapacity(items.count + batch.count)
        for item in batch {
            guard itemIndexByURL[item.url] == nil else { continue }
            itemIndexByURL[item.url] = items.count
            items.append(item)
            normalizedSearchByURL[item.url] = makeSearchText(for: item)
            if item.scan != nil {
                scannedCount += 1
            }
        }
        scanTotal = items.count
        recomputeDerivedState()
    }

    private func makeSearchText(for item: ImageItem) -> String {
        guard let scan = item.scan else {
            return item.fileName.lowercased()
        }
        return "\(item.fileName.lowercased())\n\(scan.bucket.label.lowercased())\n\(scan.ocrText.lowercased())"
    }

    private func cancelAllWork() {
        discoveryTask?.cancel()
        discoveryTask = nil
        backgroundScanTask?.cancel()
        backgroundScanTask = nil
        demandWorkerTask?.cancel()
        demandWorkerTask = nil
        scanBufferFlushTask?.cancel()
        scanBufferFlushTask = nil
        isDiscovering = false
        isScanning = false
        isDemandScanning = false
        Task { await cache.flush() }
    }

    // MARK: - Derived Filter Counts, Search & Sorting

    private func scheduleSearchDebounce() {
        searchDebounceTask?.cancel()
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            debouncedSearchQuery = ""
            recomputeFilteredItems()
            return
        }
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.searchDebounceInterval)
            guard let self, !Task.isCancelled else { return }
            self.debouncedSearchQuery = trimmed
            self.recomputeFilteredItems()
        }
    }

    private func recomputeDerivedState() {
        _ = skippedRevision
        var counts = FilterCounts()
        let query = debouncedSearchQuery
        var filtered: [ImageItem] = []
        filtered.reserveCapacity(items.count)

        for item in items {
            let itemSkipped = skipStore.isSkipped(item.url)
            if itemSkipped {
                counts.skipped += 1
            } else {
                counts.all += 1
                if let scan = item.scan {
                    switch scan.bucket {
                    case .receipt, .statement: counts.financial += 1
                    case .uiChat: counts.uiChat += 1
                    case .document: counts.document += 1
                    case .image: counts.image += 1
                    }
                    if scan.hasPII {
                        counts.hasPII += 1
                    }
                } else {
                    counts.unscanned += 1
                }
            }

            if matchesActiveFilter(item: item, isSkipped: itemSkipped, query: query) {
                filtered.append(item)
            }
        }

        filterCounts = counts
        sortItems(&filtered)
        cachedFilteredItems = filtered
        visibleURLSet = Set(filtered.map(\.url))
    }

    private func recomputeFilteredItems() {
        _ = skippedRevision
        let query = debouncedSearchQuery
        var filtered: [ImageItem] = []
        filtered.reserveCapacity(items.count)

        for item in items {
            let itemSkipped = skipStore.isSkipped(item.url)
            if matchesActiveFilter(item: item, isSkipped: itemSkipped, query: query) {
                filtered.append(item)
            }
        }

        sortItems(&filtered)
        cachedFilteredItems = filtered
        visibleURLSet = Set(filtered.map(\.url))
    }

    private func matchesActiveFilter(item: ImageItem, isSkipped: Bool, query: String) -> Bool {
        if filter == .skipped {
            guard isSkipped else { return false }
        } else if isSkipped {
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
        return normalizedSearchByURL[item.url]?.contains(query) == true
    }

    private func sortItems(_ list: inout [ImageItem]) {
        switch sortOrder {
        case .newest: list.sort { $0.modifiedAt > $1.modifiedAt }
        case .oldest: list.sort { $0.modifiedAt < $1.modifiedAt }
        case .largest: list.sort { $0.fileSize > $1.fileSize }
        case .name: list.sort { $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending }
        }
    }

    private func ensureValidActiveURL() {
        if let active = activeURL, visibleURLSet.contains(active) {
            return
        }
        activeURL = cachedFilteredItems.first?.url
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
        let list = cachedFilteredItems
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
        selection = Set(cachedFilteredItems.map(\.url))
    }

    func selectUIChat() {
        selection = Set(cachedFilteredItems.filter { $0.scan?.bucket == .uiChat }.map(\.url))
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
        recomputeDerivedState()
        sessionHandledCount += targets.count
        syncUndoState()
        activeURL = nextCandidate
        showToast(targets.count == 1 ? "Skipped permanently" : "Skipped \(targets.count) images permanently")
    }

    func unskip(_ item: ImageItem) {
        let nextCandidate = nextURLAfterRemoving([item.url])
        skipStore.unskip(item.url)
        skippedRevision += 1
        recomputeDerivedState()
        activeURL = nextCandidate
        showToast("Returned \(item.fileName) to Queue")
    }

    func resetAllSkipped() {
        skipStore.resetAll()
        skippedRevision += 1
        filter = .all
        recomputeDerivedState()
        ensureValidActiveURL()
        showToast("Cleared permanent skip list")
    }

    func trashActiveOrSelected() {
        let targets = actionTargetItems
        guard !targets.isEmpty else { return }
        let nextCandidate = nextURLAfterRemoving(targets.map(\.url))

        var removed: Set<URL> = []
        for item in targets {
            do {
                try organizer.moveToTrash(item.url)
                ThumbnailCache.shared.invalidate(for: item.url)
                removed.insert(item.url)
            } catch {
                lastError = "Could not trash \(item.fileName): \(error.localizedDescription)"
            }
        }
        if !removed.isEmpty {
            removeItemsLocally(removed)
        }
        sessionHandledCount += removed.count
        syncUndoState()
        activeURL = nextCandidate
        if !removed.isEmpty {
            showToast("Moved \(removed.count) image(s) to Trash")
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
            if let idx = itemIndexByURL.removeValue(forKey: item.url), idx < items.count {
                let updated = ImageItem(
                    url: newURL,
                    sourceRoot: item.sourceRoot,
                    fileSize: item.fileSize,
                    modifiedAt: item.modifiedAt,
                    createdAt: item.createdAt,
                    scan: item.scan
                )
                items[idx] = updated
                itemIndexByURL[newURL] = idx
                normalizedSearchByURL.removeValue(forKey: item.url)
                normalizedSearchByURL[newURL] = makeSearchText(for: updated)
                if let buffered = pendingScanBuffer.removeValue(forKey: item.url) {
                    pendingScanBuffer[newURL] = buffered
                }
                cancelDemandOCR(for: item.url)
                recomputeDerivedState()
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

    func keepActiveOrSelected() {
        fileActiveOrSelected(into: .keep)
    }

    func fileActiveOrSelected(intoFolderNamed folderName: String) {
        let targets = actionTargetItems
        guard !targets.isEmpty else { return }
        let nextCandidate = nextURLAfterRemoving(targets.map(\.url))

        var removed: Set<URL> = []
        for item in targets {
            let root = customArchiveRoot ?? item.sourceRoot
            do {
                try organizer.file(item.url, intoFolderNamed: folderName, archiveRoot: root)
                ThumbnailCache.shared.invalidate(for: item.url)
                removed.insert(item.url)
            } catch {
                lastError = "Could not move \(item.fileName): \(error.localizedDescription)"
            }
        }
        if !removed.isEmpty {
            removeItemsLocally(removed)
        }
        sessionHandledCount += removed.count
        syncUndoState()
        activeURL = nextCandidate
        if !removed.isEmpty {
            showToast(folderName == FilingDestination.keep.rawValue
                ? "Kept \(removed.count) image(s) → Keep/"
                : "Moved \(removed.count) image(s) → \(folderName)/")
        }
    }

    func fileActiveOrSelected(into destination: FilingDestination) {
        fileActiveOrSelected(intoFolderNamed: destination.rawValue)
    }

    func undoLastAction() {
        let pendingUndo = organizer.nextUndoRecord
        do {
            guard let record = try organizer.undoLast() else { return }
            syncUndoState()
            if record.kind == .skip {
                skipStore.unskip(record.originalURL)
                skippedRevision += 1
                recomputeDerivedState()
                sessionHandledCount = max(0, sessionHandledCount - 1)
                activeURL = record.originalURL.standardizedFileURL
                showToast(record.actionDescription)
            } else {
                sessionHandledCount = max(0, sessionHandledCount - 1)
                showToast(record.actionDescription)

                let restoredURL = record.movedURL.standardizedFileURL
                var carriedScan: ScanResult?
                if let previousURL = pendingUndo?.movedURL.standardizedFileURL,
                   previousURL != restoredURL,
                   let idx = itemIndexByURL[previousURL], idx < items.count {
                    let previousItem = items[idx]
                    carriedScan = previousItem.scan
                    ThumbnailCache.shared.invalidate(for: previousURL)
                    removeItemsLocally([previousURL])
                    if let carriedScan {
                        Task {
                            await cache.remove(url: previousURL)
                            await cache.store(
                                url: restoredURL,
                                fileSize: previousItem.fileSize,
                                modifiedAt: previousItem.modifiedAt,
                                result: carriedScan
                            )
                            await cache.flush()
                        }
                    }
                }

                insertOrRefreshFileInPlace(url: restoredURL, scanOverride: carriedScan)
                activeURL = restoredURL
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
        let targetName = "\(source.stem).scrubbed.png"
        let uniqueDst = FileOrganizer().uniqueDestinationURL(in: saveDir, fileName: targetName)

        do {
            try PIIScrubber.saveCleanPNG(redactedImage, to: uniqueDst)
            scrubSheetItem = nil
            if trashOriginal {
                try organizer.moveToTrash(source.url)
                ThumbnailCache.shared.invalidate(for: source.url)
                removeItemsLocally([source.url])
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
            insertOrRefreshFileInPlace(url: uniqueDst.standardizedFileURL, scanOverride: nil)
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

    private func insertOrRefreshFileInPlace(url: URL, scanOverride: ScanResult?) {
        let std = url.standardizedFileURL
        guard SupportedImages.isSupported(url: std) else { return }
        let stem = std.deletingPathExtension().lastPathComponent
        if hideScrubbed && stem.hasSuffix(".scrubbed") { return }
        guard let sourceRoot = matchingSourceRoot(for: std) else { return }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
        guard let vals = try? std.resourceValues(forKeys: keys), vals.isRegularFile == true else { return }

        let modified = vals.contentModificationDate ?? .distantPast
        let created = vals.creationDate ?? modified
        let newItem = ImageItem(
            url: std,
            sourceRoot: sourceRoot,
            fileSize: Int64(vals.fileSize ?? 0),
            modifiedAt: modified,
            createdAt: created,
            scan: scanOverride
        )

        if let existingIdx = itemIndexByURL[std], existingIdx < items.count {
            let wasScanned = items[existingIdx].scan != nil
            items[existingIdx] = newItem
            normalizedSearchByURL[std] = makeSearchText(for: newItem)
            if wasScanned && newItem.scan == nil {
                scannedCount = max(0, scannedCount - 1)
            } else if !wasScanned && newItem.scan != nil {
                scannedCount += 1
            }
        } else {
            itemIndexByURL[std] = items.count
            items.append(newItem)
            normalizedSearchByURL[std] = makeSearchText(for: newItem)
            if newItem.scan != nil {
                scannedCount += 1
            }
            scanTotal = items.count
        }
        recomputeDerivedState()

        if newItem.scan == nil {
            let generation = loadGeneration
            Task { [weak self] in
                guard let self else { return }
                if let hit = await self.cache.lookup(url: std, fileSize: newItem.fileSize, modifiedAt: newItem.modifiedAt) {
                    guard self.loadGeneration == generation else { return }
                    if self.applyScanResult(hit, for: std) {
                        self.recomputeDerivedState()
                    }
                } else {
                    guard self.loadGeneration == generation else { return }
                    if self.viewMode == .queue && self.activeURL == std {
                        self.requestOnDemandOCR(for: [std], urgent: true)
                    } else if !self.isLazyOCRMode && !self.isScanPaused {
                        self.requestOnDemandOCR(for: [std], urgent: false)
                    }
                }
            }
        }
    }

    private func matchingSourceRoot(for fileURL: URL) -> URL? {
        let parent = fileURL.deletingLastPathComponent().standardizedFileURL
        // Prefer the deepest matching root when nested folders are added.
        let sortedRoots = folders.map(\.standardizedFileURL).sorted { $0.path.count > $1.path.count }
        for root in sortedRoots {
            if includeSubfolders {
                if parent == root || parent.path.hasPrefix(root.path + "/") {
                    return root
                }
            } else if parent == root {
                return root
            }
        }
        return nil
    }

    private func removeItemsLocally(_ urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        for url in urls {
            normalizedSearchByURL.removeValue(forKey: url)
            pendingScanBuffer.removeValue(forKey: url)
            cancelDemandOCR(for: url)
            selection.remove(url)
        }

        var kept: [ImageItem] = []
        kept.reserveCapacity(items.count)
        var newIndexMap: [URL: Int] = [:]
        newIndexMap.reserveCapacity(items.count)
        var newScannedCount = 0

        for item in items {
            if urls.contains(item.url) {
                continue
            }
            newIndexMap[item.url] = kept.count
            kept.append(item)
            if item.scan != nil {
                newScannedCount += 1
            }
        }

        items = kept
        itemIndexByURL = newIndexMap
        scannedCount = newScannedCount
        scanTotal = kept.count
        recomputeDerivedState()
    }

    private func nextURLAfterRemoving(_ urls: [URL]) -> URL? {
        let removing = Set(urls)
        let list = cachedFilteredItems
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
