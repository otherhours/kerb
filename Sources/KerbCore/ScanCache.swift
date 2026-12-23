import Foundation

private struct CacheEntry: Codable {
    let fileSize: Int64
    let modifiedAt: TimeInterval
    let result: ScanResult
}

/// Persistent local JSON cache for offline Vision OCR, bucket classification, and PII counts.
public actor ScanCache {
    private var entries: [String: CacheEntry] = [:]
    private let fileURL: URL
    private var isLoaded = false
    private var isDirty = false
    private var dirtyWritesSinceFlush = 0

    public init(fileURL: URL? = nil) {
        if let custom = fileURL {
            self.fileURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.fileURL = appSupport
                .appendingPathComponent("Kerb", isDirectory: true)
                .appendingPathComponent("scan-cache.json")
        }
    }

    public func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) else {
            return
        }
        entries = decoded
    }

    public func lookup(url: URL, fileSize: Int64, modifiedAt: Date) -> ScanResult? {
        loadIfNeeded()
        return lookupLoaded(path: url.path, fileSize: fileSize, modifiedAt: modifiedAt)
    }

    public func batchLookup(items: [ImageItem]) -> [URL: ScanResult] {
        loadIfNeeded()
        var hits: [URL: ScanResult] = [:]
        hits.reserveCapacity(min(items.count, entries.count))
        for item in items {
            if let result = lookupLoaded(path: item.url.path, fileSize: item.fileSize, modifiedAt: item.modifiedAt) {
                hits[item.url] = result
            }
        }
        return hits
    }

    public func store(url: URL, fileSize: Int64, modifiedAt: Date, result: ScanResult) {
        loadIfNeeded()
        entries[url.path] = CacheEntry(
            fileSize: fileSize,
            modifiedAt: modifiedAt.timeIntervalSince1970,
            result: result
        )
        isDirty = true
        dirtyWritesSinceFlush += 1
    }

    public func remove(url: URL) {
        loadIfNeeded()
        if entries.removeValue(forKey: url.path) != nil {
            isDirty = true
            dirtyWritesSinceFlush += 1
        }
    }

    public func flushIfNeeded(threshold: Int = 25) {
        guard isDirty, dirtyWritesSinceFlush >= threshold else { return }
        flush()
    }

    public func flush() {
        guard isDirty else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
            isDirty = false
            dirtyWritesSinceFlush = 0
        } catch {
            // Non-fatal: cache simply won't persist this write.
        }
    }

    private func lookupLoaded(path: String, fileSize: Int64, modifiedAt: Date) -> ScanResult? {
        guard let entry = entries[path] else { return nil }
        guard entry.fileSize == fileSize, abs(entry.modifiedAt - modifiedAt.timeIntervalSince1970) < 1.0 else {
            return nil
        }
        return entry.result
    }
}
