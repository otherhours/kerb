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

    public static func enumerateImages(
        in roots: [URL],
        includeSubfolders: Bool,
        hideScrubbed: Bool
    ) -> [ImageItem] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .creationDateKey,
        ]
        var seen: Set<URL> = []
        var items: [ImageItem] = []

        for root in roots {
            let options: FileManager.DirectoryEnumerationOptions = includeSubfolders
                ? [.skipsHiddenFiles, .skipsPackageDescendants]
                : [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]

            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: Array(keys),
                options: options
            ) else {
                continue
            }

            for case let url as URL in enumerator {
                let standardized = url.standardizedFileURL
                guard SupportedImages.isSupported(url: standardized) else { continue }
                guard !seen.contains(standardized) else { continue }
                let stem = standardized.deletingPathExtension().lastPathComponent
                if hideScrubbed && stem.hasSuffix(".scrubbed") { continue }

                guard let vals = try? standardized.resourceValues(forKeys: keys),
                      vals.isRegularFile == true else {
                    continue
                }

                seen.insert(standardized)
                let modified = vals.contentModificationDate ?? .distantPast
                let created = vals.creationDate ?? modified
                items.append(
                    ImageItem(
                        url: standardized,
                        sourceRoot: root.standardizedFileURL,
                        fileSize: Int64(vals.fileSize ?? 0),
                        modifiedAt: modified,
                        createdAt: created
                    )
                )
            }
        }

        return items
    }
}
