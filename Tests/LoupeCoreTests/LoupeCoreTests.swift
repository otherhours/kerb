import AppKit
import CoreGraphics
import ImageIO
import LoupeCore
import UniformTypeIdentifiers
import XCTest

final class LoupeCoreTests: XCTestCase {
    func testClassifierSeparatesReceiptsStatementsAndUIChat() {
        let receipt = """
        COFFEE SHOP
        Order #12345
        Subtotal $10.00
        Sales Tax $0.82
        Total $10.82
        Thank you for your purchase
        """
        XCTAssertEqual(ImageClassifier.classify(ocrText: receipt, fileName: "IMG_1022.jpg"), .receipt)

        let statement = """
        Monthly Statement
        Account Summary
        Billing Period: Nov 1 - Nov 30
        Previous Balance $100.00
        Closing Balance $245.10
        Payment Due Dec 15
        """
        XCTAssertEqual(ImageClassifier.classify(ocrText: statement, fileName: "scan.png"), .statement)

        let uiChat = """
        Terminal
        Error: npm install failed
        localhost:5173
        Copy code
        git commit -m fix
        """
        XCTAssertEqual(ImageClassifier.classify(ocrText: uiChat, fileName: "Screenshot 2026-12-22.png"), .uiChat)

        XCTAssertEqual(ImageClassifier.classify(ocrText: "hi", fileName: "cat.png"), .image)
    }

    func testPIIDetectionInTextMatchesCustomAndBuiltinPatterns() {
        let sample = """
        RECEIPT #98765
        Confirmation Number: 948372615
        Confirmation Code: I88PQQXM9M
        Date: 2026-12-22
        Customer: Jane Doe
        Account Number: 00030848068
        Email: jane.doe@example.com
        Phone: (555) 123-4567
        SSN: 123-45-6789
        Card: 4111 1111 1111 1111
        Address: 123 Main Street, Austin
        Total: $42.50
        """
        let counts = PIIScrubber.detectPIIInText(sample, options: ScrubOptions())
        // Confirmation / order codes are kept visible by default
        XCTAssertNil(counts["ORDER_CODE"])
        // Luhn-valid card & labeled account number are still scrubbed
        XCTAssertEqual(counts["CREDIT_CARD"], 1)
        XCTAssertEqual(counts["ACCOUNT_NUMBER"], 1)
        XCTAssertEqual(counts["EMAIL"], 1)
        XCTAssertEqual(counts["PHONE"], 1)
        XCTAssertEqual(counts["SSN"], 1)
        XCTAssertGreaterThanOrEqual(counts["PERSON"] ?? 0, 1)
        XCTAssertEqual(counts["STREET_ADDRESS"], 1)
        XCTAssertNil(counts["DATE"])

        let withCodes = PIIScrubber.detectPIIInText(sample, options: ScrubOptions(redactOrderCodes: true))
        XCTAssertEqual(withCodes["ORDER_CODE"], 1)
        XCTAssertEqual(withCodes["ACCOUNT_NUMBER"], 2) // includes confirmation numeric run

        let withDates = PIIScrubber.detectPIIInText(sample, options: ScrubOptions(includeDates: true))
        XCTAssertEqual(withDates["DATE"], 1)
    }

    func testFileOrganizerMovesWithUniqueNamesAndUndoes() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("loupe-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let src = tmp.appendingPathComponent("receipt.png")
        try Data("hello".utf8).write(to: src)

        let existingReceipts = tmp.appendingPathComponent("Receipts", isDirectory: true)
        try FileManager.default.createDirectory(at: existingReceipts, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingReceipts.appendingPathComponent("receipt.png"))

        let organizer = FileOrganizer()
        let record = try organizer.file(src, into: .receipts, archiveRoot: tmp)
        XCTAssertEqual(record.movedURL.lastPathComponent, "receipt-2.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: record.movedURL.path))

        let undone = try organizer.undoLast()
        XCTAssertNotNil(undone)
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
    }

    func testSkipStorePersistsAcrossInstancesAndSupportsUndo() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("loupe-skip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let storeURL = tmp.appendingPathComponent("skipped.json")
        let photoURL = tmp.appendingPathComponent("context-shot.png")
        try Data("img".utf8).write(to: photoURL)

        let store = SkipStore(fileURL: storeURL)
        XCTAssertFalse(store.isSkipped(photoURL))
        store.skip(photoURL)
        XCTAssertTrue(store.isSkipped(photoURL))

        // Reload from disk to verify persistence across launches.
        let reloaded = SkipStore(fileURL: storeURL)
        XCTAssertTrue(reloaded.isSkipped(photoURL))
        XCTAssertEqual(reloaded.count, 1)

        let organizer = FileOrganizer()
        organizer.recordSkip(photoURL)
        let undone = try organizer.undoLast()
        XCTAssertEqual(undone?.kind, .skip)
        reloaded.unskip(photoURL)
        XCTAssertFalse(reloaded.isSkipped(photoURL))

        reloaded.skip(photoURL)
        reloaded.resetAll()
        XCTAssertEqual(reloaded.count, 0)
    }

    func testFileOrganizerSupportsCustomFolderDestination() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("loupe-custom-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let src = tmp.appendingPathComponent("form.png")
        try Data("tax".utf8).write(to: src)

        let organizer = FileOrganizer()
        let record = try organizer.file(src, intoFolderNamed: "Taxes", archiveRoot: tmp)
        XCTAssertEqual(record.movedURL.deletingLastPathComponent().lastPathComponent, "Taxes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: record.movedURL.path))
    }

    func testSmartNamerExtractsDateVendorBucketAndAmount() {
        let receiptOCR = """
        Print this Page
        Your payment has been successfully processed.
        BlueCross BlueShield
        Confirmation Number: I88PQQXM9M
        Payment Date: 12/13/2026
        Payment Amount: $185.93
        """
        let receiptStem = SmartNamer.suggestStem(
            ocrText: receiptOCR,
            bucket: .receipt,
            originalFileName: "main.scrubbed.png",
            fallbackDate: Date(timeIntervalSince1970: 0)
        )
        XCTAssertTrue(receiptStem.hasPrefix("2026-12-13 "))
        XCTAssertTrue(receiptStem.contains("BlueCross"))
        XCTAssertTrue(receiptStem.contains("Receipt"))
        XCTAssertTrue(receiptStem.contains("$185.93"))
        XCTAssertTrue(receiptStem.hasSuffix(".scrubbed"))

        let docOCR = """
        No project
        Worked for 23s
        Organizing scripts in Raycast
        Details about local tools and automation.
        """
        let docStem = SmartNamer.suggestStem(
            ocrText: docOCR,
            bucket: .document,
            originalFileName: "Screenshot 2026-12-19 at 1.43.14 PM.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600)
        )
        XCTAssertTrue(docStem.contains("Organizing scripts in Raycast"))
    }

    func testFileOrganizerRenameAndUndo() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("loupe-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let src = tmp.appendingPathComponent("Screenshot 1.png")
        try Data("png".utf8).write(to: src)

        let organizer = FileOrganizer()
        let record = try organizer.rename(src, toStem: "2026-12-13 BlueCross Receipt $185.93")
        XCTAssertEqual(record.movedURL.lastPathComponent, "2026-12-13 BlueCross Receipt $185.93.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: record.movedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))

        _ = try organizer.undoLast()
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
    }

    func testPIIScrubberEndToEndAndStripsGPSMetadata() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("loupe-scrub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let inputURL = tmp.appendingPathComponent("synthetic_receipt.jpg")
        let outputURL = tmp.appendingPathComponent("synthetic_receipt.scrubbed.png")
        try writeSyntheticReceiptJPEG(to: inputURL)

        let outcome = try PIIScrubber.scrubPreview(url: inputURL, options: ScrubOptions())
        XCTAssertGreaterThan(outcome.redactedTotal, 0)
        XCTAssertEqual(outcome.remainingTotal, 0, "Expected 0 remaining PII regions, got \(outcome.remainingCounts)")

        try PIIScrubber.saveCleanPNG(outcome.redactedImage, to: outputURL)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(outputURL as CFURL, nil))
        let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]) ?? [:]
        XCTAssertNil(props["{GPS}"], "Expected GPS metadata to be stripped")
    }

    private func writeSyntheticReceiptJPEG(to url: URL) throws {
        let w = 1000, h = 560
        let img = NSImage(size: NSSize(width: w, height: h))
        img.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()

        let font = NSFont.systemFont(ofSize: 30, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 34, weight: .bold)
        let lines: [(String, NSFont)] = [
            ("RECEIPT #98765", boldFont),
            ("Date: 2026-12-22", font),
            ("Customer: Jane Doe", font),
            ("Email: jane.doe@example.com", font),
            ("Phone: (555) 123-4567", font),
            ("SSN: 123-45-6789", font),
            ("Card: 4111 2222 3333 4444", font),
            ("Total: $42.50", boldFont),
        ]
        var y: CGFloat = CGFloat(h) - 70
        for (text, f) in lines {
            (text as NSString).draw(at: NSPoint(x: 50, y: y), withAttributes: [.font: f, .foregroundColor: NSColor.black])
            y -= 58
        }
        img.unlockFocus()

        let tiff = try XCTUnwrap(img.tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let cg = try XCTUnwrap(rep.cgImage)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let meta: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 30.2672,
                kCGImagePropertyGPSLongitude: 97.7431,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitudeRef: "W",
            ],
        ]
        CGImageDestinationAddImage(dest, cg, meta as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
