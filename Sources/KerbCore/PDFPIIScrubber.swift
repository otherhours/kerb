import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public enum PDFScrubError: LocalizedError {
    case cannotOpenPDF(URL)
    case lockedPDF(URL)
    case emptyPDF(URL)
    case pageOutOfBounds(Int)
    case contextCreationFailed
    case finalizeFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .cannotOpenPDF(let url):
            return "Cannot open PDF: \(url.lastPathComponent)"
        case .lockedPDF(let url):
            return "PDF is password-protected: \(url.lastPathComponent)"
        case .emptyPDF(let url):
            return "PDF has no pages: \(url.lastPathComponent)"
        case .pageOutOfBounds(let index):
            return "Page \(index + 1) is out of range."
        case .contextCreationFailed:
            return "Failed to create graphics context for PDF page."
        case .finalizeFailed(let url):
            return "Failed to write scrubbed PDF: \(url.lastPathComponent)"
        }
    }
}

public enum PDFRenderDPI: Int, CaseIterable, Identifiable, Sendable {
    case compact = 150
    case standard = 200
    case high = 300

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .compact: return "150 DPI"
        case .standard: return "200 DPI"
        case .high: return "300 DPI"
        }
    }

    public var maxPixelDimension: Int {
        switch self {
        case .compact: return 2200
        case .standard: return 2800
        case .high: return 3800
        }
    }
}

public struct PDFDocumentInfo: Equatable, Sendable {
    public let url: URL
    public let pageCount: Int
    public let fileSize: Int64
    public let metadataKeys: [String]
    public let isEncrypted: Bool

    public init(url: URL, pageCount: Int, fileSize: Int64, metadataKeys: [String], isEncrypted: Bool) {
        self.url = url
        self.pageCount = pageCount
        self.fileSize = fileSize
        self.metadataKeys = metadataKeys
        self.isEncrypted = isEncrypted
    }
}

/// Resolution-independent detection rect stored in normalized coordinates (0...1, bottom-left origin).
public struct NormalizedPIIDetection: Equatable, Sendable {
    public let entity: String
    public let normalizedRect: CGRect

    public init(entity: String, normalizedRect: CGRect) {
        self.entity = entity
        self.normalizedRect = normalizedRect
    }
}

public struct PDFPageScanResult: Identifiable, Sendable {
    public var id: Int { pageIndex }
    public let pageIndex: Int
    public let pageSizePoints: CGSize
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let detections: [NormalizedPIIDetection]
    public var manualRects: [CGRect] // normalized 0...1, bottom-left origin
    public let redactedCounts: [String: Int]
    public let remainingCounts: [String: Int]
    public let thumbnail: CGImage?

    public init(
        pageIndex: Int,
        pageSizePoints: CGSize,
        pixelWidth: Int,
        pixelHeight: Int,
        detections: [NormalizedPIIDetection],
        manualRects: [CGRect] = [],
        redactedCounts: [String: Int],
        remainingCounts: [String: Int],
        thumbnail: CGImage?
    ) {
        self.pageIndex = pageIndex
        self.pageSizePoints = pageSizePoints
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.detections = detections
        self.manualRects = manualRects
        self.redactedCounts = redactedCounts
        self.remainingCounts = remainingCounts
        self.thumbnail = thumbnail
    }

    public var autoRedactedTotal: Int {
        redactedCounts.values.reduce(0, +)
    }

    public var totalRedactedCount: Int {
        autoRedactedTotal + manualRects.count
    }

    public var remainingTotal: Int {
        remainingCounts.values.reduce(0, +)
    }

    public var allCounts: [String: Int] {
        var counts = redactedCounts
        if !manualRects.isEmpty {
            counts["MANUAL", default: 0] += manualRects.count
        }
        return counts
    }
}

/// Offline PDF rasterization, Vision OCR PII detection, redaction, and metadata-free PDF rebuilding.
/// Rebuilds every page purely from flattened redacted pixels so no hidden text layers, annotations,
/// form values, or PDF document metadata survive export.
public enum PDFPIIScrubber {
    public static func isPDF(url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    /// Inspects a PDF for page count, lock state, and non-empty metadata fields to strip on export.
    public static func inspect(url: URL) throws -> PDFDocumentInfo {
        guard let document = PDFDocument(url: url) else {
            throw PDFScrubError.cannotOpenPDF(url)
        }
        if document.isLocked {
            throw PDFScrubError.lockedPDF(url)
        }
        let pageCount = document.pageCount
        guard pageCount > 0 else {
            throw PDFScrubError.emptyPDF(url)
        }

        let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
        let fileSize = Int64(vals?.fileSize ?? 0)

        var metadataKeys: [String] = []
        if let attrs = document.documentAttributes {
            let labelMap: [(PDFDocumentAttribute, String)] = [
                (.titleAttribute, "Title"),
                (.authorAttribute, "Author"),
                (.subjectAttribute, "Subject"),
                (.creatorAttribute, "Creator"),
                (.producerAttribute, "Producer"),
                (.keywordsAttribute, "Keywords"),
                (.creationDateAttribute, "Creation Date"),
                (.modificationDateAttribute, "Modified Date"),
            ]
            for (attr, label) in labelMap {
                guard let value = attrs[attr] else { continue }
                if let str = value as? String {
                    if !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        metadataKeys.append(label)
                    }
                } else if let list = value as? [Any] {
                    if !list.isEmpty {
                        metadataKeys.append(label)
                    }
                } else {
                    metadataKeys.append(label)
                }
            }
        }

        return PDFDocumentInfo(
            url: url,
            pageCount: pageCount,
            fileSize: fileSize,
            metadataKeys: metadataKeys,
            isEncrypted: document.isEncrypted
        )
    }

    /// Renders a PDF page onto an opaque white RGB CGImage with rotation baked in.
    public static func renderPageImage(
        document: PDFDocument,
        pageIndex: Int,
        dpi: PDFRenderDPI = .standard
    ) throws -> (image: CGImage, pageSizePoints: CGSize) {
        guard let page = document.page(at: pageIndex) else {
            throw PDFScrubError.pageOutOfBounds(pageIndex)
        }

        let boxType: PDFDisplayBox = .cropBox
        let rawBox = page.bounds(for: boxType)
        let rotation = ((page.rotation % 360) + 360) % 360
        let orientedSize: CGSize = (rotation == 90 || rotation == 270)
            ? CGSize(width: max(1, rawBox.height), height: max(1, rawBox.width))
            : CGSize(width: max(1, rawBox.width), height: max(1, rawBox.height))

        let dpiScale = CGFloat(dpi.rawValue) / 72.0
        let rawPixelW = orientedSize.width * dpiScale
        let rawPixelH = orientedSize.height * dpiScale
        let maxRaw = max(rawPixelW, rawPixelH)
        let clampScale = maxRaw > CGFloat(dpi.maxPixelDimension)
            ? CGFloat(dpi.maxPixelDimension) / maxRaw
            : 1.0

        let pixelWidth = max(1, Int((rawPixelW * clampScale).rounded()))
        let pixelHeight = max(1, Int((rawPixelH * clampScale).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw PDFScrubError.contextCreationFailed
        }

        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        ctx.interpolationQuality = .high
        ctx.saveGState()
        let scaleX = CGFloat(pixelWidth) / orientedSize.width
        let scaleY = CGFloat(pixelHeight) / orientedSize.height
        ctx.scaleBy(x: scaleX, y: scaleY)
        // PDFPage.draw(with:to:) already applies the page's rotation and cropBox origin transform.
        page.draw(with: boxType, to: ctx)
        ctx.restoreGState()

        guard let image = ctx.makeImage() else {
            throw PDFScrubError.contextCreationFailed
        }
        return (image, orientedSize)
    }

    /// Scans a single PDF page image for PII and validates the redacted output with a re-scan.
    public static func scanPage(
        document: PDFDocument,
        pageIndex: Int,
        dpi: PDFRenderDPI = .standard,
        options: ScrubOptions = ScrubOptions(),
        existingManualRects: [CGRect] = []
    ) throws -> PDFPageScanResult {
        try autoreleasepool {
            let (image, pageSizePoints) = try renderPageImage(document: document, pageIndex: pageIndex, dpi: dpi)
            let w = CGFloat(image.width)
            let h = CGFloat(image.height)

            let (found, _) = try PIIScrubber.detectPII(in: image, options: options)
            let normalizedFound = found.map {
                NormalizedPIIDetection(
                    entity: $0.entity,
                    normalizedRect: normalizedRect(fromPixelRect: $0.rect, width: w, height: h)
                )
            }

            let redacted = try redactImage(
                baseImage: image,
                normalizedDetections: normalizedFound,
                normalizedManualRects: existingManualRects,
                options: options
            )
            let (remaining, _) = try PIIScrubber.detectPII(in: redacted, options: options)
            let thumb = makeThumbnail(from: redacted, maxPixelSize: 220)

            return PDFPageScanResult(
                pageIndex: pageIndex,
                pageSizePoints: pageSizePoints,
                pixelWidth: image.width,
                pixelHeight: image.height,
                detections: normalizedFound,
                manualRects: existingManualRects,
                redactedCounts: PIIScrubber.countEntities(found),
                remainingCounts: PIIScrubber.countEntities(remaining),
                thumbnail: thumb
            )
        }
    }

    /// Applies normalized auto detections and manual user boxes onto a page image.
    public static func redactImage(
        baseImage: CGImage,
        normalizedDetections: [NormalizedPIIDetection],
        normalizedManualRects: [CGRect],
        options: ScrubOptions
    ) throws -> CGImage {
        let w = CGFloat(baseImage.width)
        let h = CGFloat(baseImage.height)
        let autoDetections = normalizedDetections.map {
            PIIDetection(
                entity: $0.entity,
                rect: pixelRect(fromNormalizedRect: $0.normalizedRect, width: w, height: h)
            )
        }
        // Paint auto detections with options.padding; paint manual boxes exactly (no unintended bleed).
        let withAuto = try PIIScrubber.redact(image: baseImage, detections: autoDetections, options: options)
        guard !normalizedManualRects.isEmpty else {
            return withAuto
        }

        var exactOptions = options
        exactOptions.padding = 0
        let manualDetections = normalizedManualRects.map {
            PIIDetection(
                entity: "MANUAL",
                rect: pixelRect(fromNormalizedRect: $0, width: w, height: h)
            )
        }
        return try PIIScrubber.redact(image: withAuto, detections: manualDetections, options: exactOptions)
    }

    /// Re-runs only the verification OCR pass after manual boxes or padding change.
    public static func verifyRemainingPII(
        baseImage: CGImage,
        normalizedDetections: [NormalizedPIIDetection],
        normalizedManualRects: [CGRect],
        options: ScrubOptions
    ) throws -> (redactedImage: CGImage, remainingCounts: [String: Int]) {
        let redacted = try redactImage(
            baseImage: baseImage,
            normalizedDetections: normalizedDetections,
            normalizedManualRects: normalizedManualRects,
            options: options
        )
        let (remaining, _) = try PIIScrubber.detectPII(in: redacted, options: options)
        return (redacted, PIIScrubber.countEntities(remaining))
    }

    /// Streams redacted rasterized pages into a clean, metadata-free PDF file with original page sizes preserved.
    public static func exportScrubbedPDF(
        sourceURL: URL,
        to destinationURL: URL,
        pages: [PDFPageScanResult],
        dpi: PDFRenderDPI = .standard,
        options: ScrubOptions = ScrubOptions(),
        onProgress: ((_ completed: Int, _ total: Int) -> Void)? = nil
    ) throws {
        guard let document = PDFDocument(url: sourceURL) else {
            throw PDFScrubError.cannotOpenPDF(sourceURL)
        }
        if document.isLocked {
            throw PDFScrubError.lockedPDF(sourceURL)
        }
        guard !pages.isEmpty else {
            throw PDFScrubError.emptyPDF(sourceURL)
        }

        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        // Explicitly pass empty strings for common PDF info keys so nothing leaks from the source document.
        let auxiliaryInfo: [CFString: Any] = [
            kCGPDFContextTitle: "",
            kCGPDFContextAuthor: "",
            kCGPDFContextSubject: "",
            kCGPDFContextKeywords: "",
            kCGPDFContextCreator: "",
        ]

        var initialBox = CGRect(origin: .zero, size: pages[0].pageSizePoints)
        guard let pdfContext = CGContext(
            destinationURL as CFURL,
            mediaBox: &initialBox,
            auxiliaryInfo as CFDictionary
        ) else {
            throw PDFScrubError.finalizeFailed(destinationURL)
        }

        let total = pages.count
        for (idx, pageResult) in pages.enumerated() {
            try autoreleasepool {
                let (rendered, pageSizePoints) = try renderPageImage(
                    document: document,
                    pageIndex: pageResult.pageIndex,
                    dpi: dpi
                )
                let redacted = try redactImage(
                    baseImage: rendered,
                    normalizedDetections: pageResult.detections,
                    normalizedManualRects: pageResult.manualRects,
                    options: options
                )

                var mediaBox = CGRect(origin: .zero, size: pageSizePoints)
                let pageInfo: [CFString: Any] = [
                    kCGPDFContextMediaBox: NSData(bytes: &mediaBox, length: MemoryLayout<CGRect>.size),
                ]
                pdfContext.beginPDFPage(pageInfo as CFDictionary)
                pdfContext.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                pdfContext.fill(mediaBox)
                pdfContext.draw(redacted, in: mediaBox)
                pdfContext.endPDFPage()
            }
            onProgress?(idx + 1, total)
        }

        pdfContext.closePDF()

        guard FileManager.default.fileExists(atPath: destinationURL.path) else {
            throw PDFScrubError.finalizeFailed(destinationURL)
        }
    }

    public static func makeThumbnail(from image: CGImage, maxPixelSize: Int) -> CGImage? {
        let w = image.width
        let h = image.height
        let maxDim = max(w, h)
        guard maxDim > 0 else { return nil }
        let scale = maxDim > maxPixelSize ? CGFloat(maxPixelSize) / CGFloat(maxDim) : 1.0
        let tw = max(1, Int((CGFloat(w) * scale).rounded()))
        let th = max(1, Int((CGFloat(h) * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: tw,
            height: th,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: tw, height: th))
        return ctx.makeImage()
    }

    public static func normalizedRect(fromPixelRect rect: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
        guard width > 0, height > 0 else { return .zero }
        let x = max(0, min(1, rect.origin.x / width))
        let y = max(0, min(1, rect.origin.y / height))
        let maxX = max(x, min(1, rect.maxX / width))
        let maxY = max(y, min(1, rect.maxY / height))
        return CGRect(x: x, y: y, width: maxX - x, height: maxY - y)
    }

    public static func pixelRect(fromNormalizedRect rect: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x * width,
            y: rect.origin.y * height,
            width: rect.size.width * width,
            height: rect.size.height * height
        )
    }
}
