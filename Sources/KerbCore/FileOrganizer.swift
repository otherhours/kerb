import Foundation

public enum UndoKind: Sendable {
    case fileMove
    case skip
}

public struct UndoRecord: Sendable {
    public let kind: UndoKind
    public let originalURL: URL
    public let movedURL: URL
    public let actionDescription: String

    public init(kind: UndoKind = .fileMove, originalURL: URL, movedURL: URL, actionDescription: String) {
        self.kind = kind
        self.originalURL = originalURL
        self.movedURL = movedURL
        self.actionDescription = actionDescription
    }
}

public struct EnumerationProgress: Sendable {
    public let checkedEntries: Int
    public let foundImages: Int
    public let skippedDirectories: Int
    public let batch: [ImageItem]
    public let isFinal: Bool

    public init(
        checkedEntries: Int,
        foundImages: Int,
        skippedDirectories: Int,
        batch: [ImageItem],
        isFinal: Bool = false
    ) {
        self.checkedEntries = checkedEntries
        self.foundImages = foundImages
        self.skippedDirectories = skippedDirectories
        self.batch = batch
        self.isFinal = isFinal
    }
}

/// Safe file operations (recoverable Trash, collision-free moves, custom folders, and Undo restoration).
public final class FileOrganizer {
    private let fm: FileManager
    public private(set) var undoStack: [UndoRecord] = []

    public init(fileManager: FileManager = .default) {
        self.fm = fileManager
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    public var nextUndoDescription: String? {
        undoStack.last?.actionDescription
    }

    public var nextUndoRecord: UndoRecord? {
        undoStack.last
    }

    public func recordSkip(_ url: URL) {
        undoStack.append(
            UndoRecord(
                kind: .skip,
                originalURL: url,
                movedURL: url,
                actionDescription: "Skip \(url.lastPathComponent)"
            )
        )
    }

    @discardableResult
    public func moveToTrash(_ url: URL) throws -> UndoRecord {
        var resulting: NSURL?
        try fm.trashItem(at: url, resultingItemURL: &resulting)
        let record = UndoRecord(
            kind: .fileMove,
            originalURL: url,
            movedURL: (resulting as URL?) ?? url,
            actionDescription: "Trash \(url.lastPathComponent)"
        )
        undoStack.append(record)
        return record
    }

    @discardableResult
    public func file(
        _ url: URL,
        into destination: FilingDestination,
        archiveRoot: URL
    ) throws -> UndoRecord {
        try file(url, intoFolderNamed: destination.rawValue, archiveRoot: archiveRoot)
    }

    @discardableResult
    public func file(
        _ url: URL,
        intoFolderNamed folderName: String,
        archiveRoot: URL,
        renamedStem: String? = nil
    ) throws -> UndoRecord {
        let folder = archiveRoot.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileName = makeFileName(for: url, newStem: renamedStem)
        let target = uniqueDestinationURL(in: folder, fileName: fileName)
        try fm.moveItem(at: url, to: target)
        let record = UndoRecord(
            kind: .fileMove,
            originalURL: url,
            movedURL: target,
            actionDescription: "Move \(url.lastPathComponent) → \(folderName)"
        )
        undoStack.append(record)
        return record
    }

    @discardableResult
    public func rename(_ url: URL, toStem newStem: String) throws -> UndoRecord {
        let parent = url.deletingLastPathComponent()
        let fileName = makeFileName(for: url, newStem: newStem)
        let target = uniqueDestinationURL(in: parent, fileName: fileName)
        guard target.standardizedFileURL != url.standardizedFileURL else {
            return UndoRecord(
                kind: .fileMove,
                originalURL: url,
                movedURL: url,
                actionDescription: "Unchanged \(url.lastPathComponent)"
            )
        }
        try fm.moveItem(at: url, to: target)
        let record = UndoRecord(
            kind: .fileMove,
            originalURL: url,
            movedURL: target,
            actionDescription: "Rename \(url.lastPathComponent) → \(target.lastPathComponent)"
        )
        undoStack.append(record)
        return record
    }

    private func makeFileName(for url: URL, newStem: String?) -> String {
        guard let rawStem = newStem else { return url.lastPathComponent }
        let safe = SmartNamer.sanitizeFileName(rawStem)
        guard !safe.isEmpty else { return url.lastPathComponent }
        let ext = url.pathExtension
        return ext.isEmpty ? safe : "\(safe).\(ext)"
    }

    @discardableResult
    public func undoLast() throws -> UndoRecord? {
        guard let record = undoStack.popLast() else { return nil }
        if record.kind == .skip {
            return UndoRecord(
                kind: .skip,
                originalURL: record.originalURL,
                movedURL: record.originalURL,
                actionDescription: "Un-skipped \(record.originalURL.lastPathComponent)"
            )
        }
        let parent = record.originalURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let restoreURL = fm.fileExists(atPath: record.originalURL.path)
            ? uniqueDestinationURL(in: parent, fileName: record.originalURL.lastPathComponent)
            : record.originalURL
        try fm.moveItem(at: record.movedURL, to: restoreURL)
        return UndoRecord(
            kind: .fileMove,
            originalURL: record.originalURL,
            movedURL: restoreURL,
            actionDescription: "Restored \(restoreURL.lastPathComponent)"
        )
    }

    public func uniqueDestinationURL(in folder: URL, fileName: String) -> URL {
        let candidate = folder.appendingPathComponent(fileName)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let base = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 2
        while true {
            let nextName = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            let nextURL = folder.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            index += 1
        }
    }

    public static let defaultExcludedDirectoryNames: Set<String> = [
        "node_modules", "target", "dist", "build", "deriveddata",
        "pods", "vendor", ".venv", "venv", "__pycache__", "coverage",
        ".pnpm-store", "bower_components", "carthage", ".next", ".nuxt",
        ".turbo", ".cache", ".gradle", ".cargo", ".build", ".swiftpm",
    ]

    public static func enumerateImages(
        in roots: [URL],
        includeSubfolders: Bool,
        hideScrubbed: Bool,
        pruneDevDirectories: Bool = true,
        excludedDirectoryNames: Set<String> = defaultExcludedDirectoryNames
    ) -> [ImageItem] {
        var results: [ImageItem] = []
        enumerateImagesCore(
            in: roots,
            includeSubfolders: includeSubfolders,
            hideScrubbed: hideScrubbed,
            pruneDevDirectories: pruneDevDirectories,
            excludedDirectoryNames: excludedDirectoryNames,
            isCancelled: { false },
            onEntry: { _, _, _, item in
                if let item {
                    results.append(item)
                }
            }
        )
        return results
    }

    /// Streams discovered images in batches on a background task so large folder trees never block the UI.
    public static func enumerateImagesStream(
        in roots: [URL],
        includeSubfolders: Bool,
        hideScrubbed: Bool,
        pruneDevDirectories: Bool = true,
        excludedDirectoryNames: Set<String> = defaultExcludedDirectoryNames,
        batchSize: Int = 250,
        batchInterval: Duration = .milliseconds(250),
        progressTickInterval: Int = 1000
    ) -> AsyncStream<EnumerationProgress> {
        AsyncStream { continuation in
            let worker = Task.detached(priority: .utility) {
                let clock = ContinuousClock()
                var lastYield = clock.now
                var lastReportedChecked = 0
                var lastChecked = 0
                var lastFound = 0
                var lastSkipped = 0
                var batch: [ImageItem] = []
                batch.reserveCapacity(batchSize)

                enumerateImagesCore(
                    in: roots,
                    includeSubfolders: includeSubfolders,
                    hideScrubbed: hideScrubbed,
                    pruneDevDirectories: pruneDevDirectories,
                    excludedDirectoryNames: excludedDirectoryNames,
                    isCancelled: { Task.isCancelled },
                    onEntry: { checked, found, skipped, item in
                        lastChecked = checked
                        lastFound = found
                        lastSkipped = skipped
                        if let item {
                            batch.append(item)
                        }

                        let now = clock.now
                        let elapsed = now - lastYield
                        let shouldFlushBatch = batch.count >= batchSize || (!batch.isEmpty && elapsed >= batchInterval)
                        let shouldTickCounts = checked - lastReportedChecked >= progressTickInterval && elapsed >= batchInterval
                        if shouldFlushBatch || shouldTickCounts {
                            continuation.yield(
                                EnumerationProgress(
                                    checkedEntries: checked,
                                    foundImages: found,
                                    skippedDirectories: skipped,
                                    batch: batch,
                                    isFinal: false
                                )
                            )
                            batch.removeAll(keepingCapacity: true)
                            lastYield = now
                            lastReportedChecked = checked
                        }
                    }
                )

                if !Task.isCancelled {
                    continuation.yield(
                        EnumerationProgress(
                            checkedEntries: lastChecked,
                            foundImages: lastFound,
                            skippedDirectories: lastSkipped,
                            batch: batch,
                            isFinal: true
                        )
                    )
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                worker.cancel()
            }
        }
    }

    private static func enumerateImagesCore(
        in roots: [URL],
        includeSubfolders: Bool,
        hideScrubbed: Bool,
        pruneDevDirectories: Bool,
        excludedDirectoryNames: Set<String>,
        isCancelled: () -> Bool,
        onEntry: (_ checkedEntries: Int, _ foundImages: Int, _ skippedDirectories: Int, _ item: ImageItem?) -> Void
    ) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .creationDateKey,
        ]
        var seen: Set<String> = []
        var checkedEntries = 0
        var foundImages = 0
        var skippedDirectories = 0

        for root in roots {
            if isCancelled() { return }
            let standardizedRoot = root.standardizedFileURL
            let options: FileManager.DirectoryEnumerationOptions = includeSubfolders
                ? [.skipsHiddenFiles, .skipsPackageDescendants]
                : [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]

            guard let enumerator = fm.enumerator(
                at: standardizedRoot,
                includingPropertiesForKeys: Array(keys),
                options: options
            ) else {
                continue
            }

            while true {
                let shouldStop = autoreleasepool { () -> Bool in
                    if isCancelled() { return true }
                    guard let url = enumerator.nextObject() as? URL else { return true }
                    checkedEntries += 1

                    // Read resourceValues directly from the enumerator URL to reuse prefetched metadata.
                    if includeSubfolders && pruneDevDirectories {
                        let name = url.lastPathComponent.lowercased()
                        if excludedDirectoryNames.contains(name),
                           let dirVals = try? url.resourceValues(forKeys: [.isDirectoryKey]),
                           dirVals.isDirectory == true {
                            enumerator.skipDescendants()
                            skippedDirectories += 1
                            onEntry(checkedEntries, foundImages, skippedDirectories, nil)
                            return false
                        }
                    }

                    // Skip non-image extensions before standardizing paths or reading resource values.
                    guard SupportedImages.isSupported(url: url) else {
                        if checkedEntries % 500 == 0 {
                            onEntry(checkedEntries, foundImages, skippedDirectories, nil)
                        }
                        return false
                    }

                    guard let vals = try? url.resourceValues(forKeys: keys),
                          vals.isRegularFile == true else {
                        return false
                    }

                    let standardized = url.standardizedFileURL
                    let path = standardized.path
                    guard !seen.contains(path) else { return false }
                    let stem = standardized.deletingPathExtension().lastPathComponent
                    if hideScrubbed && stem.hasSuffix(".scrubbed") { return false }

                    seen.insert(path)
                    foundImages += 1
                    let modified = vals.contentModificationDate ?? .distantPast
                    let created = vals.creationDate ?? modified
                    let item = ImageItem(
                        url: standardized,
                        sourceRoot: standardizedRoot,
                        fileSize: Int64(vals.fileSize ?? 0),
                        modifiedAt: modified,
                        createdAt: created,
                        isScreenCapture: ScreenshotMetadata.isScreenCapture(url: standardized)
                    )
                    onEntry(checkedEntries, foundImages, skippedDirectories, item)
                    return false
                }
                if shouldStop { break }
            }
        }
    }
}
