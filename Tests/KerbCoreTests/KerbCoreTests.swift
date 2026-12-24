import AppKit
import CoreGraphics
import ImageIO
import KerbCore
import UniformTypeIdentifiers
import XCTest

final class KerbCoreTests: XCTestCase {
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
            .appendingPathComponent("kerb-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let src = tmp.appendingPathComponent("receipt.png")
        try Data("hello".utf8).write(to: src)

        let existingKeep = tmp.appendingPathComponent("Keep", isDirectory: true)
        try FileManager.default.createDirectory(at: existingKeep, withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingKeep.appendingPathComponent("receipt.png"))

        let organizer = FileOrganizer()
        let record = try organizer.file(src, into: .keep, archiveRoot: tmp)
        XCTAssertEqual(record.movedURL.lastPathComponent, "receipt-2.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: record.movedURL.path))

        let undone = try organizer.undoLast()
        XCTAssertNotNil(undone)
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
    }

    func testSkipStorePersistsAcrossInstancesAndSupportsUndo() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-skip-\(UUID().uuidString)", isDirectory: true)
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
            .appendingPathComponent("kerb-custom-\(UUID().uuidString)", isDirectory: true)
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
            .appendingPathComponent("kerb-rename-\(UUID().uuidString)", isDirectory: true)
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
            .appendingPathComponent("kerb-scrub-\(UUID().uuidString)", isDirectory: true)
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

    func testEnumerateImagesPrunesDevDirectoriesAndStreamsBatches() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-enum-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let keepDirs = ["screenshots", "repo/assets"]
        let noisyDirs = ["repo/node_modules/pkg", "repo/target/debug", "repo/dist", "repo/DerivedData/Build"]
        for dir in keepDirs + noisyDirs {
            let url = tmp.appendingPathComponent(dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("img".utf8).write(to: url.appendingPathComponent("sample.png"))
        }
        // Regular non-image files should be counted as checked without causing errors.
        try Data("code".utf8).write(to: tmp.appendingPathComponent("repo/index.ts"))

        let pruned = FileOrganizer.enumerateImages(in: [tmp], includeSubfolders: true, hideScrubbed: false, pruneDevDirectories: true)
        XCTAssertEqual(pruned.count, 2, "Expected only non-dev images when pruning is enabled")

        let unpruned = FileOrganizer.enumerateImages(in: [tmp], includeSubfolders: true, hideScrubbed: false, pruneDevDirectories: false)
        XCTAssertEqual(unpruned.count, 6, "Expected all images when pruning is disabled")

        var streamed: [ImageItem] = []
        var finalSkippedDirs = 0
        var sawFinal = false
        for await progress in FileOrganizer.enumerateImagesStream(
            in: [tmp],
            includeSubfolders: true,
            hideScrubbed: false,
            pruneDevDirectories: true,
            batchSize: 1,
            batchInterval: .milliseconds(10)
        ) {
            streamed.append(contentsOf: progress.batch)
            finalSkippedDirs = progress.skippedDirectories
            if progress.isFinal {
                sawFinal = true
            }
        }
        XCTAssertTrue(sawFinal)
        XCTAssertEqual(streamed.count, 2)
        XCTAssertEqual(finalSkippedDirs, 4)
    }

    func testScanCacheLazyLoadBatchLookupAndPeriodicFlush() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let cacheURL = tmp.appendingPathComponent("scan-cache.json")
        let modified = Date(timeIntervalSince1970: 1_766_000_000)
        let itemA = ImageItem(url: tmp.appendingPathComponent("a.png"), sourceRoot: tmp, fileSize: 100, modifiedAt: modified, createdAt: modified)
        let itemB = ImageItem(url: tmp.appendingPathComponent("b.png"), sourceRoot: tmp, fileSize: 200, modifiedAt: modified, createdAt: modified)
        let scanA = ScanResult(bucket: .receipt, piiCounts: ["EMAIL": 1], ocrText: "Total $10.00", pixelWidth: 800, pixelHeight: 600)

        let cache = ScanCache(fileURL: cacheURL)
        await cache.store(url: itemA.url, fileSize: itemA.fileSize, modifiedAt: itemA.modifiedAt, result: scanA)
        await cache.flushIfNeeded(threshold: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path), "Should not flush below threshold")

        await cache.flushIfNeeded(threshold: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path), "Should flush once threshold is met")

        let reloaded = ScanCache(fileURL: cacheURL)
        let hits = await reloaded.batchLookup(items: [itemA, itemB])
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[itemA.url]?.bucket, .receipt)
        XCTAssertNil(hits[itemB.url])
    }

    func testThumbnailCacheInvalidatesOnlyTargetURL() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-thumb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let urlA = tmp.appendingPathComponent("a.png")
        let urlB = tmp.appendingPathComponent("b.png")
        try writeSolidPNG(width: 128, height: 128, to: urlA)
        try writeSolidPNG(width: 128, height: 128, to: urlB)

        let cache = ThumbnailCache(countLimit: 20)
        XCTAssertNotNil(cache.thumbnail(for: urlA, maxPixelSize: 512))
        XCTAssertNotNil(cache.thumbnail(for: urlB, maxPixelSize: 512))

        cache.invalidate(for: urlA)
        XCTAssertNil(cache.cachedThumbnail(for: urlA, maxPixelSize: 512))
        XCTAssertNotNil(cache.cachedThumbnail(for: urlB, maxPixelSize: 512))
    }

    func testScanImageFastPathsTinyIcons() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-tiny-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let iconURL = tmp.appendingPathComponent("favicon.png")
        try writeSolidPNG(width: 32, height: 32, to: iconURL)

        let result = try PIIScrubber.scanImage(url: iconURL)
        XCTAssertEqual(result.bucket, .image)
        XCTAssertTrue(result.ocrText.isEmpty)
        XCTAssertEqual(result.pixelWidth, 32)
        XCTAssertEqual(result.pixelHeight, 32)
    }

    func testScanCacheJournalsLargeCachesAndCompactsOnFlush() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-journal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let cacheURL = tmp.appendingPathComponent("scan-cache.json")
        let journalURL = cacheURL.appendingPathExtension("journal")
        let modified = Date(timeIntervalSince1970: 1_766_000_000)
        let sample = ScanResult(bucket: .image, piiCounts: [:], ocrText: "ok", pixelWidth: 100, pixelHeight: 100)

        let cache = ScanCache(fileURL: cacheURL)
        for i in 0..<505 {
            let url = tmp.appendingPathComponent("img-\(i).png")
            await cache.store(url: url, fileSize: Int64(i), modifiedAt: modified, result: sample)
        }
        await cache.flushIfNeeded(threshold: 100)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalURL.path), "Large caches should append to journal")

        // Remove one entry and append again before reloading.
        let removedURL = tmp.appendingPathComponent("img-0.png")
        await cache.remove(url: removedURL)
        await cache.flushIfNeeded(threshold: 1)

        let reloaded = ScanCache(fileURL: cacheURL)
        let removedHit = await reloaded.lookup(url: removedURL, fileSize: 0, modifiedAt: modified)
        let keptHit = await reloaded.lookup(url: tmp.appendingPathComponent("img-504.png"), fileSize: 504, modifiedAt: modified)
        XCTAssertNil(removedHit)
        XCTAssertEqual(keptHit?.bucket, .image)

        // Explicit flush compacts into main JSON and removes journal.
        let extraURL = tmp.appendingPathComponent("img-extra.png")
        await reloaded.store(url: extraURL, fileSize: 999, modifiedAt: modified, result: sample)
        await reloaded.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))
    }

    func testThumbnailCacheAsyncLoadAndCostLimit() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-thumb-async-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let urls = (0..<6).map { tmp.appendingPathComponent("t-\($0).png") }
        for url in urls {
            try writeSolidPNG(width: 256, height: 256, to: url)
        }

        let cache = ThumbnailCache(countLimit: 100, totalCostLimit: 512 * 1024)
        await withTaskGroup(of: Bool.self) { group in
            for url in urls {
                group.addTask {
                    await cache.loadThumbnail(for: url, maxPixelSize: 256) != nil
                }
            }
            for await loaded in group {
                XCTAssertTrue(loaded)
            }
        }
    }

    func testSkipStoreFastPathLookup() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-skip-fast-\(UUID().uuidString)", isDirectory: true)
        let storeURL = tmp.appendingPathComponent("skipped.json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let url = tmp.appendingPathComponent("shot.png").standardizedFileURL
        let store = SkipStore(fileURL: storeURL)
        XCTAssertFalse(store.isSkippedPath(url.path))
        store.skip(url)
        XCTAssertTrue(store.isSkippedPath(url.path))
    }

    func testScreenshotMetadataReadsAndWritesStrictPlistBoolean() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("kerb-meta-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let shotURL = tmp.appendingPathComponent("shot.png")
        let photoURL = tmp.appendingPathComponent("photo.png")
        try Data("png".utf8).write(to: shotURL)
        try Data("png".utf8).write(to: photoURL)

        XCTAssertFalse(ScreenshotMetadata.isScreenCapture(url: shotURL))
        try ScreenshotMetadata.setScreenCapture(true, on: shotURL)
        XCTAssertTrue(ScreenshotMetadata.isScreenCapture(url: shotURL))

        try ScreenshotMetadata.setScreenCapture(false, on: photoURL)
        XCTAssertFalse(ScreenshotMetadata.isScreenCapture(url: photoURL))

        // Verify FileOrganizer carries the metadata into discovered ImageItem records.
        let enumerated = FileOrganizer.enumerateImages(in: [tmp], includeSubfolders: false, hideScrubbed: false)
        let byName = Dictionary(uniqueKeysWithValues: enumerated.map { ($0.fileName, $0) })
        XCTAssertEqual(byName["shot.png"]?.isScreenCapture, true)
        XCTAssertEqual(byName["photo.png"]?.isScreenCapture, false)

        // Strict plist boolean parsing rejects integer 1 and corrupt payloads.
        let intPlist = try PropertyListSerialization.data(fromPropertyList: 1, format: .binary, options: 0)
        XCTAssertFalse(ScreenshotMetadata.parsePlistBoolean(intPlist))
        XCTAssertFalse(ScreenshotMetadata.parsePlistBoolean(Data("not-a-plist".utf8)))
        XCTAssertFalse(ScreenshotMetadata.parsePlistBoolean(Data()))
    }

    func testThrowawayEvaluatorOnlySelectsStaleUIChatScreenshots() {
        let root = URL(fileURLWithPath: "/tmp/downloads")
        let now = Date(timeIntervalSince1970: 1_766_500_000)
        let old = now.addingTimeInterval(-ThrowawayAgeThreshold.threeDays.timeInterval - 60)
        let exactCutoff = now.addingTimeInterval(-ThrowawayAgeThreshold.threeDays.timeInterval)
        let recent = now.addingTimeInterval(-3600)

        func makeScan(_ bucket: ImageBucket) -> ScanResult {
            ScanResult(bucket: bucket, piiCounts: [:], ocrText: "sample", pixelWidth: 800, pixelHeight: 600)
        }

        func makeItem(
            _ name: String,
            created: Date,
            modified: Date? = nil,
            isScreenshot: Bool = true,
            bucket: ImageBucket? = .uiChat
        ) -> ImageItem {
            ImageItem(
                url: root.appendingPathComponent(name),
                sourceRoot: root,
                fileSize: 1024,
                modifiedAt: modified ?? created,
                createdAt: created,
                isScreenCapture: isScreenshot,
                scan: bucket.map(makeScan)
            )
        }

        let staleUIChat = makeItem("stale-ui.png", created: old)
        let boundaryUIChat = makeItem("boundary-ui.png", created: exactCutoff)
        let downloadedUIChat = makeItem("download-ui.png", created: old, isScreenshot: false)
        let receiptShot = makeItem("receipt.png", created: old, bucket: .receipt)
        let statementShot = makeItem("statement.png", created: old, bucket: .statement)
        let docShot = makeItem("doc.png", created: old, bucket: .document)
        let imageShot = makeItem("photo.png", created: old, bucket: .image)
        let unscannedShot = makeItem("unscanned.png", created: old, bucket: nil)
        let recentShot = makeItem("recent.png", created: recent)
        let editedShot = makeItem("edited.png", created: old, modified: recent)
        let scrubbedShot = makeItem("chat.scrubbed.png", created: old)
        let skippedShot = makeItem("skipped.png", created: old)

        let all = [
            staleUIChat,
            boundaryUIChat,
            downloadedUIChat,
            receiptShot,
            statementShot,
            docShot,
            imageShot,
            unscannedShot,
            recentShot,
            editedShot,
            scrubbedShot,
            skippedShot,
        ]
        let skippedPaths: Set<String> = [skippedShot.url.path]

        let candidates = ThrowawayEvaluator.candidates(
            in: all,
            skippedPaths: skippedPaths,
            olderThan: .threeDays,
            now: now
        )
        XCTAssertEqual(Set(candidates.map(\.fileName)), ["stale-ui.png", "boundary-ui.png"])

        XCTAssertTrue(ThrowawayEvaluator.isCandidate(recentShot, isSkipped: false, olderThan: .threeDays, now: now.addingTimeInterval(4 * 86_400)))
        XCTAssertFalse(ThrowawayEvaluator.isCandidate(staleUIChat, isSkipped: false, olderThan: .sevenDays, now: now))
    }

    func testImageClassifierWordBoundariesAvoidFalsePositives() {
        let prose = "In April, we reviewed syntax rules across multiple chapters and discussed best practices for writing clean notes."
        XCTAssertEqual(ImageClassifier.classify(ocrText: prose, fileName: "notes.png"), .image)

        let shellSnippet = "echo $1 $2 && ls -la"
        XCTAssertEqual(ImageClassifier.classify(ocrText: shellSnippet, fileName: "term.png"), .image)
    }

    func testSmartNamerSkipsSubtotalPaymentRailsAndPreservesAmountOnTruncation() {
        let receiptOCR = """
        Visa ending in 4242
        Acme Super Extraordinarily Long Specialty Coffee Roasters Marketplace Ltd
        Subtotal: $10.00
        Sales Tax: $0.82
        Total: $10.82
        """
        let stem = SmartNamer.suggestStem(
            ocrText: receiptOCR,
            bucket: .receipt,
            originalFileName: "shot.scrubbed.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600)
        )
        XCTAssertFalse(stem.contains("Visa"))
        XCTAssertTrue(stem.contains("Receipt"))
        XCTAssertTrue(stem.contains("$10.82"))
        XCTAssertFalse(stem.contains("$10.00"))
        XCTAssertTrue(stem.hasSuffix(".scrubbed"))
        let withoutSuffix = stem.replacingOccurrences(of: ".scrubbed", with: "")
        XCTAssertLessThanOrEqual(withoutSuffix.count, 72)

        let fallbackLimit = """
        Chase Bank
        Credit Limit: $15,000.00
        You saved $250.00 this year
        Balance Due: €42.50
        """
        let eurStem = SmartNamer.suggestStem(
            ocrText: fallbackLimit,
            bucket: .statement,
            originalFileName: "stmt.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600)
        )
        XCTAssertTrue(eurStem.contains("€42.50"))
        XCTAssertFalse(eurStem.contains("15,000"))

        let refundOCR = """
        Target
        Order Total: ($19.99)
        """
        let refundStem = SmartNamer.suggestStem(
            ocrText: refundOCR,
            bucket: .receipt,
            originalFileName: "refund.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600)
        )
        XCTAssertTrue(refundStem.contains("-$19.99"))

        let wholeDollarOCR = """
        Parking Garage
        Total Paid: $25
        """
        let wholeStem = SmartNamer.suggestStem(
            ocrText: wholeDollarOCR,
            bucket: .receipt,
            originalFileName: "parking.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600)
        )
        XCTAssertTrue(wholeStem.contains("$25"))
    }

    func testSmartNamerDatePriorityValidationAndFormats() {
        let receiptOCR = """
        Date: 02/31/2026
        Expiration Date: 05/12/2030
        Payment Date: 13 Dec 2026
        Trader Joe's
        Total: $64.20
        """
        let stem = SmartNamer.suggestStem(
            ocrText: receiptOCR,
            bucket: .receipt,
            originalFileName: "groceries.png",
            fallbackDate: Date(timeIntervalSince1970: 0)
        )
        XCTAssertTrue(stem.hasPrefix("2026-12-13 "), "Got \(stem)")

        let apostropheOCR = """
        Bakery
        Order Date: Dec 5, '26
        Total: $8.50
        """
        let apostropheStem = SmartNamer.suggestStem(
            ocrText: apostropheOCR,
            bucket: .receipt,
            originalFileName: "bakery.png",
            fallbackDate: Date(timeIntervalSince1970: 0)
        )
        XCTAssertTrue(apostropheStem.hasPrefix("2026-12-05 "), "Got \(apostropheStem)")

        let statementOCR = """
        Capital One
        Billing Period: Nov 1 - Nov 30, 2026
        New Balance: $312.40
        """
        let stmtStem = SmartNamer.suggestStem(
            ocrText: statementOCR,
            bucket: .statement,
            originalFileName: "statement.png",
            fallbackDate: Date(timeIntervalSince1970: 0)
        )
        XCTAssertTrue(stmtStem.hasPrefix("2026-11-30 "), "Got \(stmtStem)")
        XCTAssertTrue(stmtStem.contains("Statement"))
        XCTAssertTrue(stmtStem.contains("$312.40"))
    }

    func testSmartNamerUsesLayoutRowPairingAndTallestHeading() {
        let rawLines = [
            OCRLine(text: "$89.10", minX: 0.72, minY: 0.50, maxX: 0.90, maxY: 0.53),
            OCRLine(text: "tabs | settings | help", minX: 0.05, minY: 0.94, maxX: 0.50, maxY: 0.96),
            OCRLine(text: "Total", minX: 0.08, minY: 0.50, maxX: 0.22, maxY: 0.53),
            OCRLine(text: "Blue Bottle Coffee", minX: 0.10, minY: 0.80, maxX: 0.65, maxY: 0.87),
            OCRLine(text: "Subtotal", minX: 0.08, minY: 0.58, maxX: 0.26, maxY: 0.61),
            OCRLine(text: "$80.00", minX: 0.72, minY: 0.58, maxX: 0.90, maxY: 0.61),
        ]
        let sorted = PIIScrubber.sortLinesInReadingOrder(rawLines)
        XCTAssertEqual(sorted.map(\.text), [
            "tabs | settings | help",
            "Blue Bottle Coffee",
            "Subtotal",
            "$80.00",
            "Total",
            "$89.10",
        ])

        let suggestions = SmartNamer.suggestStems(
            ocrText: sorted.map(\.text).joined(separator: "\n"),
            bucket: .receipt,
            originalFileName: "coffee.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600),
            ocrLines: sorted
        )
        XCTAssertFalse(suggestions.isEmpty)
        XCTAssertTrue(suggestions[0].stem.contains("$89.10"), "Got \(suggestions)")
        XCTAssertTrue(suggestions.contains { $0.stem.contains("Blue Bottle Coffee") }, "Got \(suggestions)")
    }

    func testSmartNamerDomainErrorSceneAndNormalization() {
        let uiOCR = """
        https://www.github.com/otherhours/kerb
        Build failed
        TypeError: Cannot read properties of undefined
        """
        let uiSuggestions = SmartNamer.suggestStems(
            ocrText: uiOCR,
            bucket: .uiChat,
            originalFileName: "err.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600)
        )
        XCTAssertTrue(uiSuggestions.contains { $0.label == "Error" && $0.stem.contains("TypeError") }, "Got \(uiSuggestions)")
        XCTAssertTrue(uiSuggestions.contains { $0.label == "Domain" && $0.stem.contains("Github") }, "Got \(uiSuggestions)")

        let sceneSuggestions = SmartNamer.suggestStems(
            ocrText: "",
            bucket: .image,
            originalFileName: "IMG_4821.png",
            fallbackDate: Date(timeIntervalSince1970: 1_766_145_600),
            imageLabels: ["Whiteboard", "Diagram"]
        )
        XCTAssertEqual(sceneSuggestions.first?.label, "Scene")
        XCTAssertTrue(sceneSuggestions.first?.stem.contains("Whiteboard") == true)

        XCTAssertEqual(
            SmartNamer.normalizeSuggestedStem("`\"2026-12-13 Costco Receipt $54.12.png\"`\nExtra text", preserveScrubbed: true),
            "2026-12-13 Costco Receipt $54.12.scrubbed"
        )
    }

    func testScanResultDecodesLegacyCacheWithoutLayoutOrLabels() throws {
        let legacyJSON = """
        {
          "bucket": "receipt",
          "piiCounts": {"EMAIL": 1},
          "ocrText": "Total $10.00",
          "pixelWidth": 800,
          "pixelHeight": 600,
          "scannedAt": 1766000000
        }
        """
        let decoded = try JSONDecoder().decode(ScanResult.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.bucket, .receipt)
        XCTAssertNil(decoded.ocrLines)
        XCTAssertNil(decoded.imageLabels)
    }

    private func writeSolidPNG(width: Int, height: Int, to url: URL) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        try PIIScrubber.saveCleanPNG(cg, to: url)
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
