import AppKit
import CoreGraphics
import Foundation
import KerbCore
import PDFKit
import UniformTypeIdentifiers

enum PDFPreviewLayout: String, CaseIterable, Identifiable {
    case sideBySide
    case scrubbedOnly
    case originalOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sideBySide: return "Split"
        case .scrubbedOnly: return "Scrubbed"
        case .originalOnly: return "Original"
        }
    }
}

@MainActor
final class PDFScrubModel: ObservableObject {
    @Published var options = ScrubOptions()
    @Published var dpi: PDFRenderDPI = .standard
    @Published var previewLayout: PDFPreviewLayout = .sideBySide
    @Published var drawModeEnabled = true

    @Published private(set) var sourceURL: URL?
    @Published private(set) var documentInfo: PDFDocumentInfo?
    @Published private(set) var pages: [PDFPageScanResult] = []
    @Published var selectedPageIndex = 0

    @Published private(set) var activeOriginalImage: CGImage?
    @Published private(set) var activeRedactedImage: CGImage?
    @Published private(set) var isLoadingActivePage = false

    @Published private(set) var isScanning = false
    @Published private(set) var scanCompletedPages = 0
    @Published private(set) var scanTotalPages = 0

    @Published private(set) var isExporting = false
    @Published private(set) var exportCompletedPages = 0
    @Published private(set) var exportTotalPages = 0

    @Published private(set) var lastSavedURL: URL?
    @Published var toastMessage: String?
    @Published var lastError: String?

    private let renderedPageCache = NSCache<NSNumber, CGImage>()
    private var scanTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var verifyTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var scanGeneration = 0

    init() {
        renderedPageCache.countLimit = 8
        renderedPageCache.totalCostLimit = 96 * 1024 * 1024
    }

    var currentPage: PDFPageScanResult? {
        guard pages.indices.contains(selectedPageIndex) else { return nil }
        return pages[selectedPageIndex]
    }

    var totalRedactedCounts: [String: Int] {
        var totals: [String: Int] = [:]
        for page in pages {
            for (entity, count) in page.allCounts {
                totals[entity, default: 0] += count
            }
        }
        return totals
    }

    var totalRedactedCount: Int {
        pages.reduce(0) { $0 + $1.totalRedactedCount }
    }

    var totalRemainingCount: Int {
        pages.reduce(0) { $0 + $1.remainingTotal }
    }

    var totalManualBoxes: Int {
        pages.reduce(0) { $0 + $1.manualRects.count }
    }

    var currentPageCanUndoBox: Bool {
        guard let page = currentPage else { return false }
        return !page.manualRects.isEmpty
    }

    // MARK: - Open / Clear

    func pickPDF() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.pdf]
        panel.prompt = "Open PDF"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadPDF(url: url)
    }

    func loadPDF(url: URL) {
        let std = url.standardizedFileURL
        guard PDFPIIScrubber.isPDF(url: std) else {
            lastError = "Only PDF files can be opened here: \(std.lastPathComponent)"
            return
        }

        cancelTasks()
        renderedPageCache.removeAllObjects()
        lastSavedURL = nil
        lastError = nil

        do {
            let info = try PDFPIIScrubber.inspect(url: std)
            sourceURL = std
            documentInfo = info
            pages = []
            selectedPageIndex = 0
            activeOriginalImage = nil
            activeRedactedImage = nil
            startScan(preserveManualRects: false)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearDocument() {
        cancelTasks()
        renderedPageCache.removeAllObjects()
        sourceURL = nil
        documentInfo = nil
        pages = []
        selectedPageIndex = 0
        activeOriginalImage = nil
        activeRedactedImage = nil
        lastSavedURL = nil
        lastError = nil
    }

    func rescan() {
        guard sourceURL != nil else { return }
        startScan(preserveManualRects: true)
    }

    func changeDPI(_ newDPI: PDFRenderDPI) {
        guard newDPI != dpi else { return }
        dpi = newDPI
        guard sourceURL != nil else { return }
        renderedPageCache.removeAllObjects()
        startScan(preserveManualRects: true)
    }

    /// Call when detection toggles change (not just padding).
    func detectionOptionsDidChange() {
        guard sourceURL != nil else { return }
        startScan(preserveManualRects: true)
    }

    /// Call when only padding changes — repaints instantly without re-running OCR across every page.
    func paddingDidChange() {
        repaintActivePage()
        scheduleVerifyActivePage()
    }

    // MARK: - Page Navigation

    func selectPage(_ index: Int) {
        guard let info = documentInfo, index >= 0, index < info.pageCount else { return }
        selectedPageIndex = index
        loadActivePageImages()
    }

    func stepPage(by delta: Int) {
        guard let info = documentInfo, info.pageCount > 0 else { return }
        let next = min(max(0, selectedPageIndex + delta), info.pageCount - 1)
        if next != selectedPageIndex {
            selectPage(next)
        }
    }

    // MARK: - Manual Redaction Boxes

    func addManualBox(_ normalizedRect: CGRect) {
        guard pages.indices.contains(selectedPageIndex) else { return }
        let clamped = normalizedRect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !clamped.isNull, clamped.width >= 0.005, clamped.height >= 0.005 else { return }
        pages[selectedPageIndex].manualRects.append(clamped)
        repaintActivePage()
        refreshThumbnail(for: selectedPageIndex)
        scheduleVerifyActivePage()
    }

    func undoLastManualBox() {
        guard pages.indices.contains(selectedPageIndex), !pages[selectedPageIndex].manualRects.isEmpty else { return }
        pages[selectedPageIndex].manualRects.removeLast()
        repaintActivePage()
        refreshThumbnail(for: selectedPageIndex)
        scheduleVerifyActivePage()
    }

    func clearManualBoxesOnCurrentPage() {
        guard pages.indices.contains(selectedPageIndex), !pages[selectedPageIndex].manualRects.isEmpty else { return }
        pages[selectedPageIndex].manualRects.removeAll()
        repaintActivePage()
        refreshThumbnail(for: selectedPageIndex)
        scheduleVerifyActivePage()
    }

    // MARK: - Export

    func exportPDF() {
        guard let sourceURL, !pages.isEmpty, !isExporting else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.directoryURL = sourceURL.deletingLastPathComponent()
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(stem).scrubbed.pdf"
        panel.prompt = "Save Scrubbed PDF"

        guard panel.runModal() == .OK, let destinationURL = panel.url?.standardizedFileURL else { return }
        runExport(sourceURL: sourceURL, destinationURL: destinationURL)
    }

    func revealLastSaved() {
        guard let url = lastSavedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func runExport(sourceURL: URL, destinationURL: URL) {
        let pagesSnapshot = pages
        let dpiSnapshot = dpi
        let optionsSnapshot = options

        isExporting = true
        exportCompletedPages = 0
        exportTotalPages = pagesSnapshot.count
        lastError = nil

        // Write to a sibling temp file first so overwriting sourceURL or failing mid-write never corrupts files.
        let tempURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(destinationURL.lastPathComponent).kerb-\(UUID().uuidString).tmp")

        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try PDFPIIScrubber.exportScrubbedPDF(
                        sourceURL: sourceURL,
                        to: tempURL,
                        pages: pagesSnapshot,
                        dpi: dpiSnapshot,
                        options: optionsSnapshot
                    ) { completed, total in
                        Task { @MainActor [weak self] in
                            self?.exportCompletedPages = completed
                            self?.exportTotalPages = total
                        }
                    }
                }.value

                let fm = FileManager.default
                if fm.fileExists(atPath: destinationURL.path) {
                    _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
                } else {
                    try fm.moveItem(at: tempURL, to: destinationURL)
                }

                guard let self else { return }
                self.isExporting = false
                self.lastSavedURL = destinationURL
                self.showToast("Saved \(destinationURL.lastPathComponent) (metadata & text stripped)")
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                guard let self else { return }
                self.isExporting = false
                self.lastError = "Could not save scrubbed PDF: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Internal Scanning & Preview Caching

    private func cancelTasks() {
        scanTask?.cancel()
        scanTask = nil
        previewTask?.cancel()
        previewTask = nil
        verifyTask?.cancel()
        verifyTask = nil
        isScanning = false
    }

    private func startScan(preserveManualRects: Bool) {
        guard let url = sourceURL, let info = documentInfo else { return }

        scanTask?.cancel()
        verifyTask?.cancel()
        scanGeneration += 1
        let generation = scanGeneration

        let existingManual: [Int: [CGRect]] = preserveManualRects
            ? Dictionary(uniqueKeysWithValues: pages.map { ($0.pageIndex, $0.manualRects) })
            : [:]

        let opts = options
        let renderDPI = dpi
        let pageCount = info.pageCount

        if !preserveManualRects {
            pages = []
            selectedPageIndex = 0
            activeOriginalImage = nil
            activeRedactedImage = nil
        }

        isScanning = true
        scanCompletedPages = 0
        scanTotalPages = pageCount

        scanTask = Task { [weak self] in
            let finalResult: Result<[PDFPageScanResult], Error> = await Task.detached(priority: .userInitiated) {
                guard let doc = PDFDocument(url: url) else {
                    return .failure(PDFScrubError.cannotOpenPDF(url))
                }
                if doc.isLocked {
                    return .failure(PDFScrubError.lockedPDF(url))
                }

                var updatedPages: [PDFPageScanResult] = []
                updatedPages.reserveCapacity(pageCount)

                for index in 0..<pageCount {
                    if Task.isCancelled {
                        return .success(updatedPages)
                    }
                    let manual = existingManual[index] ?? []
                    do {
                        let result = try PDFPIIScrubber.scanPage(
                            document: doc,
                            pageIndex: index,
                            dpi: renderDPI,
                            options: opts,
                            existingManualRects: manual
                        )
                        updatedPages.append(result)
                        let completed = index + 1
                        await MainActor.run { [weak self] in
                            guard let self, self.scanGeneration == generation else { return }
                            if self.pages.indices.contains(index) {
                                self.pages[index] = result
                            } else {
                                self.pages.append(result)
                            }
                            self.scanCompletedPages = completed
                            if index == self.selectedPageIndex {
                                self.loadActivePageImages()
                            }
                        }
                    } catch {
                        return .failure(error)
                    }
                }
                return .success(updatedPages)
            }.value

            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.scanGeneration == generation else { return }
                self.isScanning = false
                switch finalResult {
                case .success(let updatedPages):
                    self.pages = updatedPages
                    if self.selectedPageIndex >= updatedPages.count {
                        self.selectedPageIndex = max(0, updatedPages.count - 1)
                    }
                    self.loadActivePageImages()
                case .failure(let error):
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    private func loadActivePageImages() {
        previewTask?.cancel()
        guard let url = sourceURL, pages.indices.contains(selectedPageIndex) else {
            activeOriginalImage = nil
            activeRedactedImage = nil
            return
        }

        let index = selectedPageIndex
        let page = pages[index]
        let opts = options
        let renderDPI = dpi

        if let cached = renderedPageCache.object(forKey: NSNumber(value: index)) {
            activeOriginalImage = cached
            activeRedactedImage = try? PDFPIIScrubber.redactImage(
                baseImage: cached,
                normalizedDetections: page.detections,
                normalizedManualRects: page.manualRects,
                options: opts
            )
            isLoadingActivePage = false
            return
        }

        isLoadingActivePage = true
        previewTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) { () -> (CGImage, CGImage)? in
                guard let doc = PDFDocument(url: url),
                      let (base, _) = try? PDFPIIScrubber.renderPageImage(document: doc, pageIndex: index, dpi: renderDPI),
                      let redacted = try? PDFPIIScrubber.redactImage(
                        baseImage: base,
                        normalizedDetections: page.detections,
                        normalizedManualRects: page.manualRects,
                        options: opts
                      ) else {
                    return nil
                }
                return (base, redacted)
            }.value

            guard let self, !Task.isCancelled, self.selectedPageIndex == index else { return }
            self.isLoadingActivePage = false
            if let (base, redacted) = rendered {
                let cost = base.bytesPerRow * base.height
                self.renderedPageCache.setObject(base, forKey: NSNumber(value: index), cost: cost)
                self.activeOriginalImage = base
                self.activeRedactedImage = redacted
            }
        }
    }

    private func repaintActivePage() {
        guard let base = activeOriginalImage, pages.indices.contains(selectedPageIndex) else { return }
        let page = pages[selectedPageIndex]
        if let redacted = try? PDFPIIScrubber.redactImage(
            baseImage: base,
            normalizedDetections: page.detections,
            normalizedManualRects: page.manualRects,
            options: options
        ) {
            activeRedactedImage = redacted
        }
    }

    private func refreshThumbnail(for index: Int) {
        guard let redacted = activeRedactedImage,
              index == selectedPageIndex,
              pages.indices.contains(index),
              let thumb = PDFPIIScrubber.makeThumbnail(from: redacted, maxPixelSize: 220) else {
            return
        }
        let existing = pages[index]
        pages[index] = PDFPageScanResult(
            pageIndex: existing.pageIndex,
            pageSizePoints: existing.pageSizePoints,
            pixelWidth: existing.pixelWidth,
            pixelHeight: existing.pixelHeight,
            detections: existing.detections,
            manualRects: existing.manualRects,
            redactedCounts: existing.redactedCounts,
            remainingCounts: existing.remainingCounts,
            thumbnail: thumb
        )
    }

    private func scheduleVerifyActivePage() {
        verifyTask?.cancel()
        guard let base = activeOriginalImage, pages.indices.contains(selectedPageIndex) else { return }
        let index = selectedPageIndex
        let page = pages[index]
        let opts = options
        let generation = scanGeneration

        verifyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }

            let verified = await Task.detached(priority: .utility) { () -> (CGImage, [String: Int])? in
                try? PDFPIIScrubber.verifyRemainingPII(
                    baseImage: base,
                    normalizedDetections: page.detections,
                    normalizedManualRects: page.manualRects,
                    options: opts
                )
            }.value

            guard let self,
                  !Task.isCancelled,
                  self.scanGeneration == generation,
                  self.pages.indices.contains(index),
                  let (redacted, remainingCounts) = verified else { return }

            let existing = self.pages[index]
            let thumb = PDFPIIScrubber.makeThumbnail(from: redacted, maxPixelSize: 220) ?? existing.thumbnail
            self.pages[index] = PDFPageScanResult(
                pageIndex: existing.pageIndex,
                pageSizePoints: existing.pageSizePoints,
                pixelWidth: existing.pixelWidth,
                pixelHeight: existing.pixelHeight,
                detections: existing.detections,
                manualRects: existing.manualRects,
                redactedCounts: existing.redactedCounts,
                remainingCounts: remainingCounts,
                thumbnail: thumb
            )
            if self.selectedPageIndex == index {
                self.activeRedactedImage = redacted
            }
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.0))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
