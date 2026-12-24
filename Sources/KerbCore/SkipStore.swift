import Foundation

/// Persists permanently skipped image paths across launches.
public final class SkipStore {
    private let fileURL: URL
    private var skippedPaths: Set<String> = []

    public init(fileURL: URL? = nil) {
        if let custom = fileURL {
            self.fileURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.fileURL = appSupport
                .appendingPathComponent("Kerb", isDirectory: true)
                .appendingPathComponent("skipped.json")
        }
        load()
    }

    public var count: Int { skippedPaths.count }

    public func isSkipped(_ url: URL) -> Bool {
        skippedPaths.contains(url.standardizedFileURL.path)
    }

    /// Fast-path lookup when the caller already holds a standardized file path.
    public func isSkippedPath(_ standardizedPath: String) -> Bool {
        skippedPaths.contains(standardizedPath)
    }

    public func skip(_ url: URL) {
        skippedPaths.insert(url.standardizedFileURL.path)
        save()
    }

    public func unskip(_ url: URL) {
        if skippedPaths.remove(url.standardizedFileURL.path) != nil {
            save()
        }
    }

    public func resetAll() {
        skippedPaths.removeAll()
        save()
    }

    public func allPaths() -> Set<String> {
        skippedPaths
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return
        }
        skippedPaths = Set(decoded)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(Array(skippedPaths).sorted())
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Non-fatal: in-memory set still tracks skips for the session.
        }
    }
}
