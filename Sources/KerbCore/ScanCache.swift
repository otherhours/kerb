import Foundation

private struct CacheEntry: Codable {
    let fileSize: Int64
    let modifiedAt: TimeInterval
    let result: ScanResult
}

private struct JournalRecord: Codable {
    let path: String
    let entry: CacheEntry?
}

/// Persistent local cache for offline Vision OCR, bucket classification, and PII counts.
/// Uses an append-only JSONL journal for incremental writes on large caches so periodic flushes stay O(batch).
public actor ScanCache {
    private static let journalModeThreshold = 500
    private static let journalCompactionLimit = 1000

    private var entries: [String: CacheEntry] = [:]
    private let fileURL: URL
    private let journalURL: URL
    private var isLoaded = false
    private var isDirty = false
    private var dirtyWritesSinceFlush = 0
    private var pendingJournalOps: [JournalRecord] = []
    private var journalLineCount = 0

    public init(fileURL: URL? = nil) {
        if let custom = fileURL {
            self.fileURL = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.fileURL = appSupport
                .appendingPathComponent("Kerb", isDirectory: true)
                .appendingPathComponent("scan-cache.json")
        }
        self.journalURL = self.fileURL.appendingPathExtension("journal")
    }

    public func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) {
            entries = decoded
        }
        replayJournalIfNeeded()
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
        let entry = CacheEntry(
            fileSize: fileSize,
            modifiedAt: modifiedAt.timeIntervalSince1970,
            result: result
        )
        let path = url.path
        entries[path] = entry
        pendingJournalOps.append(JournalRecord(path: path, entry: entry))
        isDirty = true
        dirtyWritesSinceFlush += 1
    }

    public func remove(url: URL) {
        loadIfNeeded()
        let path = url.path
        if entries.removeValue(forKey: path) != nil {
            pendingJournalOps.append(JournalRecord(path: path, entry: nil))
            isDirty = true
            dirtyWritesSinceFlush += 1
        }
    }

    public func flushIfNeeded(threshold: Int = 25) {
        guard isDirty, dirtyWritesSinceFlush >= threshold else { return }
        if entries.count >= Self.journalModeThreshold &&
            journalLineCount + pendingJournalOps.count < Self.journalCompactionLimit {
            flushJournal()
        } else {
            flush()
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
            try? FileManager.default.removeItem(at: journalURL)
            pendingJournalOps.removeAll()
            journalLineCount = 0
            isDirty = false
            dirtyWritesSinceFlush = 0
        } catch {
            // Non-fatal: cache simply won't persist this write.
        }
    }

    private func flushJournal() {
        guard !pendingJournalOps.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(
                at: journalURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            var payload = Data()
            payload.reserveCapacity(pendingJournalOps.count * 256)
            for op in pendingJournalOps {
                payload.append(try encoder.encode(op))
                payload.append(0x0A) // '\n'
            }
            if FileManager.default.fileExists(atPath: journalURL.path) {
                let handle = try FileHandle(forWritingTo: journalURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: payload)
            } else {
                try payload.write(to: journalURL, options: .atomic)
            }
            journalLineCount += pendingJournalOps.count
            pendingJournalOps.removeAll(keepingCapacity: true)
            dirtyWritesSinceFlush = 0
        } catch {
            // Fall back to full write on journal failure.
            flush()
        }
    }

    private func replayJournalIfNeeded() {
        guard let data = try? Data(contentsOf: journalURL), !data.isEmpty else { return }
        let decoder = JSONDecoder()
        var count = 0
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let record = try? decoder.decode(JournalRecord.self, from: Data(line)) else {
                continue
            }
            if let entry = record.entry {
                entries[record.path] = entry
            } else {
                entries.removeValue(forKey: record.path)
            }
            count += 1
        }
        journalLineCount = count
    }

    private func lookupLoaded(path: String, fileSize: Int64, modifiedAt: Date) -> ScanResult? {
        guard let entry = entries[path] else { return nil }
        guard entry.fileSize == fileSize, abs(entry.modifiedAt - modifiedAt.timeIntervalSince1970) < 1.0 else {
            return nil
        }
        return entry.result
    }
}
