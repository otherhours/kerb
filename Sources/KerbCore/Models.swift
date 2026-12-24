import Foundation
import CoreGraphics

public enum ImageBucket: String, Codable, CaseIterable, Identifiable, Sendable {
    case receipt
    case statement
    case uiChat
    case document
    case image

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .receipt: return "Receipt"
        case .statement: return "Statement"
        case .uiChat: return "UI / Chat"
        case .document: return "Document"
        case .image: return "Image"
        }
    }

    public var systemImage: String {
        switch self {
        case .receipt: return "receipt"
        case .statement: return "doc.text.magnifyingglass"
        case .uiChat: return "macwindow"
        case .document: return "doc.plaintext"
        case .image: return "photo"
        }
    }
}

public enum FilingDestination: String, CaseIterable, Identifiable, Sendable {
    case keep = "Keep"

    public var id: String { rawValue }

    public var shortcutHint: String { "K" }

    public var systemImage: String { "bookmark.fill" }
}

public struct ScrubOptions: Equatable, Sendable {
    public var includeDates: Bool
    public var redactOrderCodes: Bool
    public var redactOrgs: Bool
    public var redactURLs: Bool
    public var keepPlaces: Bool
    public var padding: CGFloat
    public var fillRed: CGFloat
    public var fillGreen: CGFloat
    public var fillBlue: CGFloat

    public init(
        includeDates: Bool = false,
        redactOrderCodes: Bool = false,
        redactOrgs: Bool = false,
        redactURLs: Bool = false,
        keepPlaces: Bool = false,
        padding: CGFloat = 4,
        fillRed: CGFloat = 0,
        fillGreen: CGFloat = 0,
        fillBlue: CGFloat = 0
    ) {
        self.includeDates = includeDates
        self.redactOrderCodes = redactOrderCodes
        self.redactOrgs = redactOrgs
        self.redactURLs = redactURLs
        self.keepPlaces = keepPlaces
        self.padding = padding
        self.fillRed = fillRed
        self.fillGreen = fillGreen
        self.fillBlue = fillBlue
    }
}

public struct PIIDetection: Sendable {
    public let entity: String
    public let rect: CGRect // Pixel coords, bottom-left origin matching CGContext

    public init(entity: String, rect: CGRect) {
        self.entity = entity
        self.rect = rect
    }
}

public struct OCRLine: Codable, Equatable, Sendable {
    public let text: String
    /// Normalized Vision coordinates (0...1, bottom-left origin).
    public let minX: Double
    public let minY: Double
    public let maxX: Double
    public let maxY: Double

    public init(text: String, minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.text = text
        self.minX = (minX * 10_000).rounded() / 10_000
        self.minY = (minY * 10_000).rounded() / 10_000
        self.maxX = (maxX * 10_000).rounded() / 10_000
        self.maxY = (maxY * 10_000).rounded() / 10_000
    }

    public var midY: Double { (minY + maxY) * 0.5 }
    public var height: Double { max(0, maxY - minY) }
    public var width: Double { max(0, maxX - minX) }
}

public struct NameSuggestion: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let stem: String

    public init(label: String, stem: String) {
        self.id = "\(label)::\(stem)"
        self.label = label
        self.stem = stem
    }
}

public struct ScanResult: Codable, Equatable, Sendable {
    public var bucket: ImageBucket
    public var piiCounts: [String: Int]
    public var ocrText: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var scannedAt: Date
    public var ocrLines: [OCRLine]?
    public var imageLabels: [String]?

    public init(
        bucket: ImageBucket,
        piiCounts: [String: Int],
        ocrText: String,
        pixelWidth: Int,
        pixelHeight: Int,
        scannedAt: Date = Date(),
        ocrLines: [OCRLine]? = nil,
        imageLabels: [String]? = nil
    ) {
        self.bucket = bucket
        self.piiCounts = piiCounts
        self.ocrText = ocrText
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scannedAt = scannedAt
        self.ocrLines = ocrLines
        self.imageLabels = imageLabels
    }

    public var totalPIICount: Int {
        piiCounts.values.reduce(0, +)
    }

    public var hasPII: Bool {
        totalPIICount > 0
    }

    public var piiSummary: String {
        guard !piiCounts.isEmpty else { return "None" }
        return piiCounts.keys.sorted().map { "\($0): \(piiCounts[$0]!)" }.joined(separator: ", ")
    }
}

public struct ImageItem: Identifiable, Hashable, Sendable {
    public let id: URL
    public let url: URL
    public let sourceRoot: URL
    public let fileSize: Int64
    public let modifiedAt: Date
    public let createdAt: Date
    public let isScreenCapture: Bool
    public var scan: ScanResult?

    public init(
        url: URL,
        sourceRoot: URL,
        fileSize: Int64,
        modifiedAt: Date,
        createdAt: Date,
        isScreenCapture: Bool = false,
        scan: ScanResult? = nil
    ) {
        self.id = url
        self.url = url
        self.sourceRoot = sourceRoot
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
        self.createdAt = createdAt
        self.isScreenCapture = isScreenCapture
        self.scan = scan
    }

    public var fileName: String { url.lastPathComponent }
    public var stem: String { url.deletingPathExtension().lastPathComponent }
    public var isScrubbedOutput: Bool { stem.hasSuffix(".scrubbed") }

    public static func == (lhs: ImageItem, rhs: ImageItem) -> Bool {
        lhs.url == rhs.url
            && lhs.fileSize == rhs.fileSize
            && lhs.modifiedAt == rhs.modifiedAt
            && lhs.isScreenCapture == rhs.isScreenCapture
            && lhs.scan == rhs.scan
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(url)
    }
}

public enum ThrowawayAgeThreshold: Int, Codable, CaseIterable, Identifiable, Sendable {
    case oneDay = 1
    case threeDays = 3
    case sevenDays = 7
    case fourteenDays = 14
    case thirtyDays = 30

    public var id: Int { rawValue }

    public var timeInterval: TimeInterval {
        TimeInterval(rawValue) * 86_400
    }

    public var label: String {
        rawValue == 1 ? "1 day" : "\(rawValue) days"
    }
}

/// Pure, conservative rules for identifying disposable screenshots inside mixed folders like `~/Downloads`.
public enum ThrowawayEvaluator {
    public static func isCandidate(
        _ item: ImageItem,
        isSkipped: Bool,
        olderThan threshold: ThrowawayAgeThreshold,
        now: Date = Date()
    ) -> Bool {
        guard !isSkipped,
              !item.isScrubbedOutput,
              item.isScreenCapture,
              item.scan?.bucket == .uiChat else {
            return false
        }
        let cutoff = now.addingTimeInterval(-threshold.timeInterval)
        return item.createdAt <= cutoff && item.modifiedAt <= cutoff
    }

    public static func candidates(
        in items: [ImageItem],
        skippedPaths: Set<String>,
        olderThan threshold: ThrowawayAgeThreshold,
        now: Date = Date()
    ) -> [ImageItem] {
        items.filter { item in
            isCandidate(
                item,
                isSkipped: skippedPaths.contains(item.url.path),
                olderThan: threshold,
                now: now
            )
        }
    }
}

public struct ScrubOutcome: Sendable {
    public let originalImage: CGImage
    public let redactedImage: CGImage
    public let redactedCounts: [String: Int]
    public let remainingCounts: [String: Int]

    public var redactedTotal: Int { redactedCounts.values.reduce(0, +) }
    public var remainingTotal: Int { remainingCounts.values.reduce(0, +) }

    public static func formatCounts(_ counts: [String: Int]) -> String {
        guard !counts.isEmpty else { return "None" }
        return counts.keys.sorted().map { "\($0): \(counts[$0]!)" }.joined(separator: ", ")
    }
}

public enum SupportedImages {
    public static let extensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "tif", "tiff", "bmp", "gif",
    ]

    public static func isSupported(url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }
}
