import Foundation

public struct UndoRecord: Sendable {
    public let originalURL: URL
    public let movedURL: URL
    public let actionDescription: String
}

/// Safe file operations (recoverable Trash, collision-free moves, and Undo restoration).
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

    @discardableResult
    public func moveToTrash(_ url: URL) throws -> UndoRecord {
        var resulting: NSURL?
        try fm.trashItem(at: url, resultingItemURL: &resulting)
        let record = UndoRecord(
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
        let folder = archiveRoot.appendingPathComponent(destination.rawValue, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = uniqueDestinationURL(in: folder, fileName: url.lastPathComponent)
        try fm.moveItem(at: url, to: target)
        let record = UndoRecord(
            originalURL: url,
            movedURL: target,
            actionDescription: "Move \(url.lastPathComponent) → \(destination.rawValue)"
        )
        undoStack.append(record)
        return record
    }

    @discardableResult
    public func undoLast() throws -> UndoRecord? {
        guard let record = undoStack.popLast() else { return nil }
        let parent = record.originalURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let restoreURL = fm.fileExists(atPath: record.originalURL.path)
            ? uniqueDestinationURL(in: parent, fileName: record.originalURL.lastPathComponent)
            : record.originalURL
        try fm.moveItem(at: record.movedURL, to: restoreURL)
        return UndoRecord(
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
