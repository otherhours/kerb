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
    case screenshots
    case throwaways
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
        case .screenshots: return "Screenshots"
        case .throwaways: return "Throwaways"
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
        case .screenshots: return "camera.viewfinder"
        case .throwaways: return "trash.circle"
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
    var screenshots = 0
    var throwaways = 0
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
        case .screenshots: return screenshots
        case .throwaways: return throwaways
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
    /// On-demand OCR is the default for all folders; users can still trigger a full scan explicitly.
    nonisolated static let queueOCRLookahead = 5
    private static let ocrConcurrency = 1
    private static let backgroundSortThreshold = 2_000
    private static let discoveryRefreshInterval: Duration = .milliseconds(500)
    private static let scanCommitInterval: Duration = .milliseconds(250)
    private static let scanCacheFlushThreshold = 100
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
    @Published var throwawayAgeThreshold: ThrowawayAgeThreshold = .threeDays {
        didSet {
            guard throwawayAgeThreshold != oldValue else { return }
            UserDefaults.standard.set(throwawayAgeThreshold.rawValue, forKey: throwawayAgeKey)
            recomputeDerivedState()
        }
    }
    @Published var showSweepSheet = false
    @Published var hideScrubbed = false
    @Published var thumbnailSize: Double = 320
    @Published var showPreviewPane = false
    @Published var showSidebar = true

    private var items: [ImageItem] = []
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
    private var filteredIndexByURL: [URL: Int] = [:]
    private var visibleURLSet: Set<URL> = []

    private let organizer = FileOrganizer()
    private let skipStore = SkipStore()
    private let cache = ScanCache()

    private var loadGeneration = 0
    private var derivedRevision = 0
    private var userRequestedFullScan = false
    private var discoveryTask: Task<Void, Never>?
    private var discoveryRefreshTask: Task<Void, Never>?
    private var sortTask: Task<Void, Never>?
    private var lastDiscoveryRefresh = ContinuousClock.now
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
    private let throwawayAgeKey = "kerb.throwawayAgeDays"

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

    var throwawayCandidates: [ImageItem] {
        _ = skippedRevision
        return ThrowawayEvaluator.candidates(
            in: items,
            skippedPaths: skipStore.allPaths(),
            olderThan: throwawayAgeThreshold
        )
        .sorted { $0.createdAt < $1.createdAt }
    }

    var totalSkippedInLoadedFolders: Int {
        filterCounts.skipped
    }

    var unscannedCount: Int {
        max(0, scanTotal - scannedCount)
    }

    func isSkipped(_ item: ImageItem) -> Bool {
        _ = skippedRevision
        return skipStore.isSkippedPath(item.url.path)
    }

    func flushCache() {
        Task { await cache.flush() }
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
        UserDefaults.standard.set(throwawayAgeThreshold.rawValue, forKey: throwawayAgeKey)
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
        if UserDefaults.standard.object(forKey: throwawayAgeKey) != nil,
           let threshold = ThrowawayAgeThreshold(rawValue: UserDefaults.standard.integer(forKey: throwawayAgeKey)) {
            throwawayAgeThreshold = threshold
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
        filteredIndexByURL.removeAll()
        visibleURLSet.removeAll()
        pendingScanBuffer.removeAll()
        queuedDemandURLs.removeAll()
        queuedDemandSet.removeAll()
        inFlightOCR.removeAll()

        scannedCount = 0
        scanTotal = 0
        discoveredCheckedEntries = 0
        discoveredFoundImages = 0
        discoveredSkippedDirs = 0
        filterCounts = FilterCounts()
        isScanning = false
        isScanPaused = false
        isDemandScanning = false
        isLargeFolderMode = false
        isLazyOCRMode = !forceRescan
        dismissedLargeFolderBanner = false
        userRequestedFullScan = forceRescan
        lastDiscoveryRefresh = ContinuousClock.now

        guard !roots.isEmpty else {
            isDiscovering = false
            selection.removeAll()
            activeURL = nil
            setFilteredItems([])
            return
        }

        isDiscovering = true
        setFilteredItems([])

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

                    if self.cachedFilteredItems.isEmpty {
                        self.recomputeFilteredItems()
                        self.ensureValidActiveURL()
                        if self.viewMode == .queue, let active = self.activeURL {
                            self.requestOnDemandOCR(for: self.queuePrefetchURLs(around: active), urgent: true)
                        }
                    } else {
                        self.scheduleDiscoveryFilteredRefresh()
                    }
                }
            }

            if Task.isCancelled || self.loadGeneration != generation { return }

            self.discoveryRefreshTask?.cancel()
            self.discoveryRefreshTask = nil
            self.isDiscovering = false
            self.selection = self.selection.filter { self.itemIndexByURL[$0] != nil }
            self.recomputeFilteredItems(allowBackground: self.items.count >= Self.backgroundSortThreshold, afterUpdate: { [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.ensureValidActiveURL()
                guard !self.items.isEmpty else { return }
                if forceRescan || self.userRequestedFullScan {
                    self.startFullBackgroundScan()
                } else {
                    self.isLazyOCRMode = true
                    if self.viewMode == .queue, let active = self.activeURL {
                        self.requestOnDemandOCR(for: self.queuePrefetchURLs(around: active), urgent: true)
                    }
                }
            })
        }
    }

    func stopDiscovery() {
        guard isDiscovering else { return }
        discoveryTask?.cancel()
        discoveryTask = nil
        discoveryRefreshTask?.cancel()
        discoveryRefreshTask = nil
        isDiscovering = false
        selection = selection.filter { itemIndexByURL[$0] != nil }
        let generation = loadGeneration
        recomputeFilteredItems(allowBackground: items.count >= Self.backgroundSortThreshold) { [weak self] in
            guard let self, self.loadGeneration == generation else { return }
            self.ensureValidActiveURL()
            if !self.items.isEmpty {
                self.isLazyOCRMode = true
                if self.viewMode == .queue, let active = self.activeURL {
                    self.requestOnDemandOCR(for: self.queuePrefetchURLs(around: active), urgent: true)
                }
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

    func queuePrefetchURLs(around url: URL, lookahead: Int = AppModel.queueOCRLookahead) -> [URL] {
        var result = [url]
        guard lookahead > 0, let idx = filteredIndexByURL[url] ?? cachedFilteredItems.firstIndex(where: { $0.url == url }) else {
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
        guard !Task.isCancelled, loadGeneration == generation else {
            inFlightOCR.remove(url)
            return
        }
        let meta = itemIndexByURL[url].flatMap { idx -> (Int64, Date)? in
            guard idx < items.count else { return nil }
            return (items[idx].fileSize, items[idx].modifiedAt)
        }

        let result = await Task.detached(priority: commitImmediately ? .userInitiated : .utility) { () -> ScanResult? in
            guard !Task.isCancelled else { return nil }
            return try? PIIScrubber.scanImage(url: url)
        }.value

        if let result, let meta {
            await cache.store(url: url, fileSize: meta.0, modifiedAt: meta.1, result: result)
            await cache.flushIfNeeded(threshold: Self.scanCacheFlushThreshold)
        }

        guard loadGeneration == generation else { return }
        inFlightOCR.remove(url)
        guard !Task.isCancelled, let result else { return }

        if commitImmediately || url == activeURL {
            pendingScanBuffer.removeValue(forKey: url)
            if applyScanResult(result, for: url) {
                recomputeFilteredItems()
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
        var needsRefilter = false
        for (url, result) in buffer {
            if applyScanResult(result, for: url) {
                needsRefilter = true
            }
        }
        if needsRefilter {
            recomputeFilteredItems()
        }
    }

    /// Applies an OCR result in O(1). Returns true only when active filter membership changed and a refilter is needed.
    private func applyScanResult(_ result: ScanResult, for url: URL) -> Bool {
        guard let idx = itemIndexByURL[url], idx < items.count else { return false }
        let now = Date()
        let threshold = throwawayAgeThreshold
        let oldItem = items[idx]
        let isSkipped = skipStore.isSkippedPath(url.path)
        let wasMember = Self.matchesFilter(
            item: oldItem,
            isSkipped: isSkipped,
            filter: filter,
            query: debouncedSearchQuery,
            throwawayThreshold: threshold,
            now: now
        )
        let wasUnscanned = oldItem.scan == nil

        var counts = filterCounts
        Self.adjustFilterCounts(&counts, for: oldItem, isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: -1)
        items[idx].scan = result
        let updatedItem = items[idx]
        Self.adjustFilterCounts(&counts, for: updatedItem, isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: 1)
        filterCounts = counts
        if wasUnscanned {
            scannedCount += 1
        }

        let isMember = Self.matchesFilter(
            item: updatedItem,
            isSkipped: isSkipped,
            filter: filter,
            query: debouncedSearchQuery,
            throwawayThreshold: threshold,
            now: now
        )
        if wasMember && isMember, let fIdx = filteredIndexByURL[url], fIdx < cachedFilteredItems.count {
            cachedFilteredItems[fIdx] = updatedItem
            return false
        }
        return wasMember != isMember
    }

    private func appendDiscoveredBatch(_ batch: [ImageItem]) {
        let now = Date()
        let threshold = throwawayAgeThreshold
        items.reserveCapacity(items.count + batch.count)
        var counts = filterCounts
        var addedScanned = 0
        for item in batch {
            guard itemIndexByURL[item.url] == nil else { continue }
            itemIndexByURL[item.url] = items.count
            items.append(item)
            let isSkipped = skipStore.isSkippedPath(item.url.path)
            Self.adjustFilterCounts(&counts, for: item, isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: 1)
            if item.scan != nil {
                addedScanned += 1
            }
        }
        filterCounts = counts
        scannedCount += addedScanned
        scanTotal = items.count
    }

    private func scheduleDiscoveryFilteredRefresh() {
        let now = ContinuousClock.now
        if now - lastDiscoveryRefresh >= Self.discoveryRefreshInterval {
            lastDiscoveryRefresh = now
            discoveryRefreshTask?.cancel()
            discoveryRefreshTask = nil
            recomputeFilteredItems()
            return
        }
        guard discoveryRefreshTask == nil else { return }
        let generation = loadGeneration
        discoveryRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: Self.discoveryRefreshInterval)
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            self.discoveryRefreshTask = nil
            self.lastDiscoveryRefresh = ContinuousClock.now
            self.recomputeFilteredItems()
        }
    }

    private func cancelAllWork() {
        discoveryTask?.cancel()
        discoveryTask = nil
        discoveryRefreshTask?.cancel()
        discoveryRefreshTask = nil
        sortTask?.cancel()
        sortTask = nil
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

    private func setFilteredItems(_ filtered: [ImageItem]) {
        var indexMap: [URL: Int] = [:]
        indexMap.reserveCapacity(filtered.count)
        for (i, item) in filtered.enumerated() {
            indexMap[item.url] = i
        }
        filteredIndexByURL = indexMap
        visibleURLSet = Set(indexMap.keys)
        cachedFilteredItems = filtered
    }

    private func recomputeDerivedState() {
        _ = skippedRevision
        let now = Date()
        let threshold = throwawayAgeThreshold
        var counts = FilterCounts()
        for item in items {
            let isSkipped = skipStore.isSkippedPath(item.url.path)
            Self.adjustFilterCounts(&counts, for: item, isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: 1)
        }
        filterCounts = counts
        recomputeFilteredItems()
    }

    private func recomputeFilteredItems(
        allowBackground: Bool? = nil,
        afterUpdate: (() -> Void)? = nil
    ) {
        _ = skippedRevision
        derivedRevision += 1
        let revision = derivedRevision
        let generation = loadGeneration
        let activeFilter = filter
        let activeSort = sortOrder
        let query = debouncedSearchQuery
        let threshold = throwawayAgeThreshold
        let now = Date()
        let useBackground = allowBackground ?? (items.count >= Self.backgroundSortThreshold)

        sortTask?.cancel()
        sortTask = nil

        if !useBackground {
            let filtered = Self.filterAndSort(
                items: items,
                skippedPaths: skipStore.allPaths(),
                filter: activeFilter,
                sortOrder: activeSort,
                query: query,
                throwawayThreshold: threshold,
                now: now
            )
            setFilteredItems(filtered)
            afterUpdate?()
            return
        }

        let snapshot = items
        let skippedSnapshot = skipStore.allPaths()
        sortTask = Task { [weak self] in
            let filtered = await Task.detached(priority: .userInitiated) {
                Self.filterAndSort(
                    items: snapshot,
                    skippedPaths: skippedSnapshot,
                    filter: activeFilter,
                    sortOrder: activeSort,
                    query: query,
                    throwawayThreshold: threshold,
                    now: now
                )
            }.value
            guard let self,
                  !Task.isCancelled,
                  self.loadGeneration == generation,
                  self.derivedRevision == revision else { return }
            self.sortTask = nil
            self.setFilteredItems(filtered)
            afterUpdate?()
        }
    }

    private nonisolated static func adjustFilterCounts(
        _ counts: inout FilterCounts,
        for item: ImageItem,
        isSkipped: Bool,
        throwawayThreshold: ThrowawayAgeThreshold,
        now: Date,
        delta: Int
    ) {
        if isSkipped {
            counts.skipped += delta
            return
        }
        counts.all += delta
        if item.isScreenCapture {
            counts.screenshots += delta
        }
        if ThrowawayEvaluator.isCandidate(item, isSkipped: false, olderThan: throwawayThreshold, now: now) {
            counts.throwaways += delta
        }
        if let scan = item.scan {
            switch scan.bucket {
            case .receipt, .statement: counts.financial += delta
            case .uiChat: counts.uiChat += delta
            case .document: counts.document += delta
            case .image: counts.image += delta
            }
            if scan.hasPII {
                counts.hasPII += delta
            }
        } else {
            counts.unscanned += delta
        }
    }

    private nonisolated static func filterAndSort(
        items: [ImageItem],
        skippedPaths: Set<String>,
        filter: SidebarFilter,
        sortOrder: SortOrder,
        query: String,
        throwawayThreshold: ThrowawayAgeThreshold,
        now: Date
    ) -> [ImageItem] {
        var filtered: [ImageItem] = []
        filtered.reserveCapacity(filter == .all && query.isEmpty ? items.count : min(items.count, 512))
        for item in items {
            let isSkipped = skippedPaths.contains(item.url.path)
            if matchesFilter(
                item: item,
                isSkipped: isSkipped,
                filter: filter,
                query: query,
                throwawayThreshold: throwawayThreshold,
                now: now
            ) {
                filtered.append(item)
            }
        }
        sortItems(&filtered, order: sortOrder)
        return filtered
    }

    private nonisolated static func matchesFilter(
        item: ImageItem,
        isSkipped: Bool,
        filter: SidebarFilter,
        query: String,
        throwawayThreshold: ThrowawayAgeThreshold,
        now: Date
    ) -> Bool {
        if filter == .skipped {
            guard isSkipped else { return false }
        } else if isSkipped {
            // Permanently skipped items stay out of the queue and regular views.
            return false
        }

        switch filter {
        case .all, .skipped:
            break
        case .screenshots:
            guard item.isScreenCapture else { return false }
        case .throwaways:
            guard ThrowawayEvaluator.isCandidate(
                item,
                isSkipped: false,
                olderThan: throwawayThreshold,
                now: now
            ) else { return false }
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
        if item.fileName.range(of: query, options: [.caseInsensitive, .literal]) != nil {
            return true
        }
        if let scan = item.scan {
            if scan.bucket.label.range(of: query, options: [.caseInsensitive, .literal]) != nil {
                return true
            }
            if scan.ocrText.range(of: query, options: [.caseInsensitive, .literal]) != nil {
                return true
            }
        }
        return false
    }

    private nonisolated static func sortItems(_ list: inout [ImageItem], order: SortOrder) {
        switch order {
        case .newest:
            list.sort { $0.modifiedAt > $1.modifiedAt }
        case .oldest:
            list.sort { $0.modifiedAt < $1.modifiedAt }
        case .largest:
            list.sort { $0.fileSize > $1.fileSize }
        case .name:
            // Schwartzian transform avoids repeated ICU locale comparisons during sort.
            list = list
                .map { (key: $0.fileName.lowercased(), item: $0) }
                .sorted { $0.key < $1.key }
                .map(\.item)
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

    func sweepThrowaways(_ targets: [ImageItem]) {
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
            sessionHandledCount += removed.count
            syncUndoState()
            activeURL = nextCandidate
            showToast("Swept \(removed.count) throwaway screenshot(s) to Trash")
        }
        showSweepSheet = false
    }

    func suggestedStem(for item: ImageItem) -> String {
        guard let scan = item.scan else { return item.stem }
        return SmartNamer.suggestStem(
            ocrText: scan.ocrText,
            bucket: scan.bucket,
            originalFileName: item.fileName,
            fallbackDate: item.createdAt,
            ocrLines: scan.ocrLines,
            imageLabels: scan.imageLabels
        )
    }

    func nameSuggestions(for item: ImageItem) -> [NameSuggestion] {
        guard let scan = item.scan else { return [] }
        return SmartNamer.suggestStems(
            ocrText: scan.ocrText,
            bucket: scan.bucket,
            originalFileName: item.fileName,
            fallbackDate: item.createdAt,
            ocrLines: scan.ocrLines,
            imageLabels: scan.imageLabels
        )
    }

    var isOnDeviceAIAvailable: Bool {
        OnDeviceNamer.isAvailable
    }

    func generateOnDeviceAIStem(for item: ImageItem) async -> String? {
        guard let scan = item.scan else { return nil }
        do {
            let suggestion = try await OnDeviceNamer.suggestStem(
                ocrText: scan.ocrText,
                bucket: scan.bucket,
                originalFileName: item.fileName,
                fallbackDate: item.createdAt,
                imageLabels: scan.imageLabels
            )
            if suggestion == nil {
                showToast("On-device model unavailable on this Mac")
            }
            return suggestion
        } catch {
            lastError = "On-device naming failed: \(error.localizedDescription)"
            return nil
        }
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
                    isScreenCapture: item.isScreenCapture,
                    scan: item.scan
                )
                items[idx] = updated
                itemIndexByURL[newURL] = idx
                if let buffered = pendingScanBuffer.removeValue(forKey: item.url) {
                    pendingScanBuffer[newURL] = buffered
                }
                cancelDemandOCR(for: item.url)
                recomputeFilteredItems()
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
            isScreenCapture: ScreenshotMetadata.isScreenCapture(url: std),
            scan: scanOverride
        )

        let now = Date()
        let threshold = throwawayAgeThreshold
        if let existingIdx = itemIndexByURL[std], existingIdx < items.count {
            let oldItem = items[existingIdx]
            let wasScanned = oldItem.scan != nil
            var counts = filterCounts
            let isSkipped = skipStore.isSkippedPath(std.path)
            Self.adjustFilterCounts(&counts, for: oldItem, isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: -1)
            items[existingIdx] = newItem
            Self.adjustFilterCounts(&counts, for: newItem, isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: 1)
            filterCounts = counts
            if wasScanned && newItem.scan == nil {
                scannedCount = max(0, scannedCount - 1)
            } else if !wasScanned && newItem.scan != nil {
                scannedCount += 1
            }
        } else {
            itemIndexByURL[std] = items.count
            items.append(newItem)
            var counts = filterCounts
            let isSkipped = skipStore.isSkippedPath(std.path)
            Self.adjustFilterCounts(&counts, for: newItem, isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: 1)
            filterCounts = counts
            if newItem.scan != nil {
                scannedCount += 1
            }
            scanTotal = items.count
        }
        recomputeFilteredItems()

        if newItem.scan == nil {
            let generation = loadGeneration
            Task { [weak self] in
                guard let self else { return }
                if let hit = await self.cache.lookup(url: std, fileSize: newItem.fileSize, modifiedAt: newItem.modifiedAt) {
                    guard self.loadGeneration == generation else { return }
                    if self.applyScanResult(hit, for: std) {
                        self.recomputeFilteredItems()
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
        let now = Date()
        let threshold = throwawayAgeThreshold
        var counts = filterCounts
        for url in urls {
            pendingScanBuffer.removeValue(forKey: url)
            cancelDemandOCR(for: url)
            selection.remove(url)
            if let idx = itemIndexByURL[url], idx < items.count {
                let isSkipped = skipStore.isSkippedPath(url.path)
                Self.adjustFilterCounts(&counts, for: items[idx], isSkipped: isSkipped, throwawayThreshold: threshold, now: now, delta: -1)
            }
        }

        var kept: [ImageItem] = []
        kept.reserveCapacity(max(0, items.count - urls.count))
        var newIndexMap: [URL: Int] = [:]
        newIndexMap.reserveCapacity(max(0, items.count - urls.count))
        var newScannedCount = 0
        var newThrowawayCount = 0

        for item in items {
            if urls.contains(item.url) {
                continue
            }
            newIndexMap[item.url] = kept.count
            kept.append(item)
            if item.scan != nil {
                newScannedCount += 1
            }
            let isSkipped = skipStore.isSkippedPath(item.url.path)
            if ThrowawayEvaluator.isCandidate(item, isSkipped: isSkipped, olderThan: threshold, now: now) {
                newThrowawayCount += 1
            }
        }

        items = kept
        itemIndexByURL = newIndexMap
        counts.throwaways = newThrowawayCount
        filterCounts = counts
        scannedCount = newScannedCount
        scanTotal = kept.count

        // Remove from cachedFilteredItems in place to preserve sort order without re-sorting.
        let filteredKept = cachedFilteredItems.filter { !urls.contains($0.url) }
        setFilteredItems(filteredKept)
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
