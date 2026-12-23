import CoreGraphics
import Foundation
import ImageIO

/// Fast, thread-safe in-memory thumbnail cache backed by ImageIO downsampling.
public final class ThumbnailCache: @unchecked Sendable {
    public static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, CGImage>()

    public init(countLimit: Int = 600) {
        cache.countLimit = countLimit
    }

    public func cachedThumbnail(for url: URL, maxPixelSize: Int) -> CGImage? {
        let key = cacheKey(url: url, maxPixelSize: maxPixelSize)
        return cache.object(forKey: key)
    }

    public func thumbnail(for url: URL, maxPixelSize: Int) -> CGImage? {
        let key = cacheKey(url: url, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        cache.setObject(cg, forKey: key)
        return cg
    }

    public func invalidate(for url: URL) {
        cache.removeAllObjects()
    }

    public func clear() {
        cache.removeAllObjects()
    }

    private func cacheKey(url: URL, maxPixelSize: Int) -> NSString {
        "\(url.path)::\(maxPixelSize)" as NSString
    }
}
