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
    private var isDirty = false

    public init(fileURL: URL? = nil) {
        if let custom = fileURL {
            self.fileURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.fileURL = appSupport
                .appendingPathComponent("Loupe", isDirectory: true)
                .appendingPathComponent("scan-cache.json")
        }
        if let data = try? Data(contentsOf: self.fileURL),
           let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) {
            self.entries = decoded
        }
    }

    public func lookup(url: URL, fileSize: Int64, modifiedAt: Date) -> ScanResult? {
        guard let entry = entries[url.path] else { return nil }
        guard entry.fileSize == fileSize, abs(entry.modifiedAt - modifiedAt.timeIntervalSince1970) < 1.0 else {
            return nil
        }
        return entry.result
    }

    public func store(url: URL, fileSize: Int64, modifiedAt: Date, result: ScanResult) {
        entries[url.path] = CacheEntry(
            fileSize: fileSize,
            modifiedAt: modifiedAt.timeIntervalSince1970,
            result: result
        )
        isDirty = true
    }

    public func remove(url: URL) {
        if entries.removeValue(forKey: url.path) != nil {
            isDirty = true
        }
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
        } catch {
            // Non-fatal: cache simply won't persist this write.
        }
    }
}
