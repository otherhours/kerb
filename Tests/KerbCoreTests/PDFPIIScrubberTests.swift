import AppKit
import CoreGraphics
import KerbCore
import PDFKit
import XCTest

final class PDFPIIScrubberTests: XCTestCase {
    func testInspectReadsPageCountAndMetadataKeys() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let pdfURL = tmp.appendingPathComponent("sample.pdf")
        try writeSyntheticPDF(
            to: pdfURL,
            pages: [
                ["Page 1", "Email: jane.doe@example.com"],
                ["Page 2", "Phone: (555) 123-4567"],
            ],
            metadata: [
                kCGPDFContextTitle: "Private Statement",
                kCGPDFContextAuthor: "Jane Doe",
                kCGPDFContextSubject: "Billing",
                kCGPDFContextKeywords: "secret, tax",
                kCGPDFContextCreator: "TestApp",
            ]
        )

        let info = try PDFPIIScrubber.inspect(url: pdfURL)
        XCTAssertEqual(info.pageCount, 2)
        XCTAssertFalse(info.isEncrypted)
        XCTAssertTrue(info.metadataKeys.contains("Title"))
        XCTAssertTrue(info.metadataKeys.contains("Author"))
        XCTAssertTrue(info.metadataKeys.contains("Subject"))
        XCTAssertTrue(info.metadataKeys.contains("Keywords"))
        XCTAssertTrue(info.metadataKeys.contains("Creator"))
    }

    func testEndToEndMultiPagePDFScrubStripsTextLayerAndMetadata() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let inputURL = tmp.appendingPathComponent("statement.pdf")
        let outputURL = tmp.appendingPathComponent("statement.scrubbed.pdf")

        let page1Lines = [
            "MONTHLY STATEMENT",
            "Customer: Jane Doe",
            "Email: jane.doe@example.com",
            "Phone: (555) 123-4567",
            "Total Due: $185.93",
        ]
        let page2Lines = [
            "PAYMENT DETAILS",
            "SSN: 123-45-6789",
            "Card: 4111 2222 3333 4444",
            "Balance: $0.00",
        ]
        try writeSyntheticPDF(
            to: inputURL,
            pages: [page1Lines, page2Lines],
            pageSize: CGSize(width: 612, height: 792),
            metadata: [
                kCGPDFContextTitle: "Confidential Tax Statement",
                kCGPDFContextAuthor: "Jane Doe",
                kCGPDFContextSubject: "SSN 123-45-6789",
                kCGPDFContextKeywords: "private, finance",
            ]
        )

        let doc = try XCTUnwrap(PDFDocument(url: inputURL))
        let page0 = try PDFPIIScrubber.scanPage(document: doc, pageIndex: 0, dpi: .standard)
        let page1 = try PDFPIIScrubber.scanPage(document: doc, pageIndex: 1, dpi: .standard)

        XCTAssertGreaterThan(page0.autoRedactedTotal, 0, "Expected PII detections on page 1")
        XCTAssertEqual(page0.remainingTotal, 0, "Expected 0 remaining PII on page 1, got \(page0.remainingCounts)")
        XCTAssertGreaterThan(page1.autoRedactedTotal, 0, "Expected PII detections on page 2")
        XCTAssertEqual(page1.remainingTotal, 0, "Expected 0 remaining PII on page 2, got \(page1.remainingCounts)")

        var exportedProgress: [(Int, Int)] = []
        try PDFPIIScrubber.exportScrubbedPDF(
            sourceURL: inputURL,
            to: outputURL,
            pages: [page0, page1],
            dpi: .standard
        ) { completed, total in
            exportedProgress.append((completed, total))
        }
        XCTAssertEqual(exportedProgress.last?.0, 2)
        XCTAssertEqual(exportedProgress.last?.1, 2)

        let outDoc = try XCTUnwrap(PDFDocument(url: outputURL))
        XCTAssertEqual(outDoc.pageCount, 2)

        // Verify physical page size is preserved in PDF points.
        let outPage0 = try XCTUnwrap(outDoc.page(at: 0))
        let bounds0 = outPage0.bounds(for: .mediaBox)
        XCTAssertEqual(bounds0.width, 612, accuracy: 1.0)
        XCTAssertEqual(bounds0.height, 792, accuracy: 1.0)

        // Verify hidden selectable text layer is completely removed.
        for i in 0..<outDoc.pageCount {
            let text = (outDoc.page(at: i)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertTrue(text.isEmpty, "Expected flattened PDF page \(i + 1) to have no extractable text, got: \(text)")
        }

        // Verify original sensitive metadata is completely stripped.
        let attrs = outDoc.documentAttributes ?? [:]
        XCTAssertTrue((attrs[PDFDocumentAttribute.titleAttribute] as? String ?? "").isEmpty, "Expected Title metadata stripped")
        XCTAssertTrue((attrs[PDFDocumentAttribute.authorAttribute] as? String ?? "").isEmpty, "Expected Author metadata stripped")
        XCTAssertTrue((attrs[PDFDocumentAttribute.subjectAttribute] as? String ?? "").isEmpty, "Expected Subject metadata stripped")
        let keywords = attrs[PDFDocumentAttribute.keywordsAttribute] as? [String] ?? []
        XCTAssertTrue(keywords.isEmpty, "Expected Keywords metadata stripped, got \(keywords)")

        // Re-scan the exported PDF with Vision OCR to confirm zero remaining PII.
        let rescan0 = try PDFPIIScrubber.scanPage(document: outDoc, pageIndex: 0, dpi: .standard)
        let rescan1 = try PDFPIIScrubber.scanPage(document: outDoc, pageIndex: 1, dpi: .standard)
        XCTAssertEqual(rescan0.autoRedactedTotal, 0, "Expected 0 PII after re-scanning exported page 1, got \(rescan0.redactedCounts)")
        XCTAssertEqual(rescan1.autoRedactedTotal, 0, "Expected 0 PII after re-scanning exported page 2, got \(rescan1.redactedCounts)")
    }

    func testManualRedactionBoxRedactsTopLeftCornerCoordinates() throws {
        // Create a 200x200 white image with a bright red square in the TOP-LEFT corner.
        let size = 200
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        // Bottom-left CGContext coords: top-left corner is y in [150, 200], x in [0, 50].
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 150, width: 50, height: 50))
        let base = try XCTUnwrap(ctx.makeImage())

        // Manual box in normalized bottom-left coordinates covering top-left corner.
        let manualRect = CGRect(x: 0.0, y: 0.75, width: 0.25, height: 0.25)
        let redacted = try PDFPIIScrubber.redactImage(
            baseImage: base,
            normalizedDetections: [],
            normalizedManualRects: [manualRect],
            options: ScrubOptions()
        )

        let topLeft = try XCTUnwrap(sampleRGB(in: redacted, x: 20, y: 20))     // top-left in bitmap rows
        let bottomRight = try XCTUnwrap(sampleRGB(in: redacted, x: 180, y: 180)) // bottom-right untouched
        XCTAssertEqual(topLeft.r, 0)
        XCTAssertEqual(topLeft.g, 0)
        XCTAssertEqual(topLeft.b, 0)
        XCTAssertEqual(bottomRight.r, 255)
        XCTAssertEqual(bottomRight.g, 255)
        XCTAssertEqual(bottomRight.b, 255)
    }

    func testRotatedPDFPagePreservesOrientedDimensionsAndDetectsPII() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let pdfURL = tmp.appendingPathComponent("rotated.pdf")
        try writeSyntheticPDF(
            to: pdfURL,
            pages: [["Email: rotated@example.com", "SSN: 123-45-6789"]],
            pageSize: CGSize(width: 612, height: 792)
        )

        // Apply 90° clockwise rotation and save.
        let originalDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        originalDoc.page(at: 0)?.rotation = 90
        let rotatedURL = tmp.appendingPathComponent("rotated-90.pdf")
        XCTAssertTrue(originalDoc.write(to: rotatedURL))

        let rotatedDoc = try XCTUnwrap(PDFDocument(url: rotatedURL))
        let (_, orientedSize) = try PDFPIIScrubber.renderPageImage(document: rotatedDoc, pageIndex: 0, dpi: .compact)
        XCTAssertEqual(orientedSize.width, 792, accuracy: 1.0)
        XCTAssertEqual(orientedSize.height, 612, accuracy: 1.0)

        let scan = try PDFPIIScrubber.scanPage(document: rotatedDoc, pageIndex: 0, dpi: .standard)
        XCTAssertEqual(scan.pageSizePoints.width, 792, accuracy: 1.0)
        XCTAssertEqual(scan.pageSizePoints.height, 612, accuracy: 1.0)
        XCTAssertGreaterThan(scan.autoRedactedTotal, 0, "Expected PII detected even on 90° rotated PDF page")
    }

    func testMissingFileThrowsCannotOpenPDF() {
        let missing = URL(fileURLWithPath: "/tmp/definitely-does-not-exist-\(UUID().uuidString).pdf")
        XCTAssertThrowsError(try PDFPIIScrubber.inspect(url: missing)) { error in
            guard case PDFScrubError.cannotOpenPDF = error else {
                XCTFail("Expected cannotOpenPDF, got \(error)")
                return
            }
        }
    }

    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-pdf-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeSyntheticPDF(
        to url: URL,
        pages: [[String]],
        pageSize: CGSize = CGSize(width: 612, height: 792),
        metadata: [CFString: Any] = [:]
    ) throws {
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let pdfContext = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &mediaBox, metadata as CFDictionary))

        for lines in pages {
            pdfContext.beginPDFPage(nil)
            pdfContext.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            pdfContext.fill(mediaBox)

            let nsContext = NSGraphicsContext(cgContext: pdfContext, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsContext

            var y = pageSize.height - 90
            for (idx, line) in lines.enumerated() {
                let font = NSFont.systemFont(ofSize: idx == 0 ? 22 : 18, weight: idx == 0 ? .bold : .regular)
                (line as NSString).draw(
                    at: NSPoint(x: 54, y: y),
                    withAttributes: [.font: font, .foregroundColor: NSColor.black]
                )
                y -= 42
            }

            NSGraphicsContext.restoreGraphicsState()
            pdfContext.endPDFPage()
        }
        pdfContext.closePDF()
    }

    private func sampleRGB(in image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8)? {
        guard x >= 0, x < image.width, y >= 0, y < image.height else { return nil }
        let bytesPerRow = image.width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * image.height)
        guard let ctx = CGContext(
            data: &buffer,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = y * bytesPerRow + x * 4
        return (buffer[offset], buffer[offset + 1], buffer[offset + 2])
    }
}
