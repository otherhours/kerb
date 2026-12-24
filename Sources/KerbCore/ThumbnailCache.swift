import CoreGraphics
import Foundation
import ImageIO

/// Fast, thread-safe in-memory thumbnail cache backed by ImageIO downsampling with byte-cost eviction.
public final class ThumbnailCache: @unchecked Sendable {
    public static let shared = ThumbnailCache()
    public static let defaultTotalCostLimit = 256 * 1024 * 1024 // 256 MB

    private let cache = NSCache<NSString, CGImage>()
    private let lock = NSLock()
    private var keysByPath: [String: Set<NSString>] = [:]
    private let decodeGate = AsyncConcurrencyGate(
        maxConcurrent: max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
    )

    public init(countLimit: Int = 600, totalCostLimit: Int = defaultTotalCostLimit) {
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimit
    }

    public func cachedThumbnail(for url: URL, maxPixelSize: Int) -> CGImage? {
        let key = cacheKey(url: url, maxPixelSize: maxPixelSize)
        return cache.object(forKey: key)
    }

    /// Loads a thumbnail with bounded ImageIO decode concurrency so fast scrolling never spikes threads or RAM.
    public func loadThumbnail(for url: URL, maxPixelSize: Int) async -> CGImage? {
        if let hit = cachedThumbnail(for: url, maxPixelSize: maxPixelSize) {
            return hit
        }
        guard !Task.isCancelled else { return nil }
        let acquired = await decodeGate.acquire()
        guard acquired else { return nil }
        defer { decodeGate.release() }
        guard !Task.isCancelled else { return nil }
        if let hit = cachedThumbnail(for: url, maxPixelSize: maxPixelSize) {
            return hit
        }
        return await Task.detached(priority: .userInitiated) { [self] in
            guard !Task.isCancelled else { return nil }
            return self.thumbnail(for: url, maxPixelSize: maxPixelSize)
        }.value
    }

    public func thumbnail(for url: URL, maxPixelSize: Int) -> CGImage? {
        let key = cacheKey(url: url, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key) {
            return hit
        }
        let cg: CGImage? = autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return nil
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        guard let cg else { return nil }
        let cost = max(1, cg.bytesPerRow * cg.height)
        cache.setObject(cg, forKey: key, cost: cost)
        lock.lock()
        keysByPath[url.path, default: []].insert(key)
        lock.unlock()
        return cg
    }

    public func invalidate(for url: URL) {
        lock.lock()
        let keys = keysByPath.removeValue(forKey: url.path)
        lock.unlock()
        guard let keys else { return }
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }

    public func clear() {
        lock.lock()
        keysByPath.removeAll()
        lock.unlock()
        cache.removeAllObjects()
    }

    private func cacheKey(url: URL, maxPixelSize: Int) -> NSString {
        "\(url.path)::\(maxPixelSize)" as NSString
    }
}

/// Lightweight FIFO concurrency gate that supports Swift Task cancellation while queued.
private final class AsyncConcurrencyGate: @unchecked Sendable {
    private let lock = NSLock()
    private let maxConcurrent: Int
    private var running = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(maxConcurrent: Int) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(returning: false)
                    return
                }
                if running < maxConcurrent {
                    running += 1
                    lock.unlock()
                    continuation.resume(returning: true)
                } else {
                    waiters.append((id: waiterID, continuation: continuation))
                    lock.unlock()
                }
            }
        } onCancel: {
            lock.lock()
            if let idx = waiters.firstIndex(where: { $0.id == waiterID }) {
                let removed = waiters.remove(at: idx)
                lock.unlock()
                removed.continuation.resume(returning: false)
            } else {
                lock.unlock()
            }
        }
    }

    func release() {
        lock.lock()
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            lock.unlock()
            next.continuation.resume(returning: true)
        } else {
            running = max(0, running - 1)
            lock.unlock()
        }
    }
}
