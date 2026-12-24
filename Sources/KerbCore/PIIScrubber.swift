import CoreGraphics
import Foundation
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
import Vision

public enum PIIScrubberError: LocalizedError {
    case cannotOpenImage(URL)
    case cannotDecodeImage(URL)
    case contextCreationFailed
    case finalizeFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .cannotOpenImage(let url): return "Cannot open image: \(url.lastPathComponent)"
        case .cannotDecodeImage(let url): return "Cannot decode image: \(url.lastPathComponent)"
        case .contextCreationFailed: return "Failed to create graphics context."
        case .finalizeFailed(let url): return "Failed to write PNG: \(url.lastPathComponent)"
        }
    }
}

private struct RegexRule {
    let entity: String
    let regex: NSRegularExpression
    let captureGroup: Int
    let validate: ((_ match: String, _ line: String) -> Bool)?

    init(
        _ entity: String,
        _ pattern: String,
        options: NSRegularExpression.Options = [],
        captureGroup: Int = 0,
        validate: ((_ match: String, _ line: String) -> Bool)? = nil
    ) {
        self.entity = entity
        self.regex = try! NSRegularExpression(pattern: pattern, options: options)
        self.captureGroup = captureGroup
        self.validate = validate
    }
}

/// Offline image OCR, PII detection, redaction, and metadata stripping using Apple frameworks only.
public enum PIIScrubber {
    private static let isoDateRegex = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}$"#)
    private static let ssnExactRegex = try! NSRegularExpression(pattern: #"^\d{3}-\d{2}-\d{4}$"#)
    private static let sensitiveNumberContext = try! NSRegularExpression(
        pattern: #"(?i)\b(?:account|acct|routing|iban|swift|card|debit|credit|visa|mastercard|amex|ssn|social\s+security|ein|tin|tax\s*id|policy|member\s*id|subscriber|license|passport|bank|wire|ach|dob|mrn)\b"#
    )
    private static let confirmationContext = try! NSRegularExpression(
        pattern: #"(?i)\b(?:confirmation|confirm(?:ed)?|order|receipt|invoice|reference|ref|tracking|ticket|reservation|booking|auth(?:orization)?|approval|claim|case)\s*(?:number|no\.?|code|id|#)?\b"#
    )

    private static func isValidIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let n = Int(part) else { return false }
            return n >= 0 && n <= 255
        }
    }

    private static func isISODate(_ s: String) -> Bool {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return isoDateRegex.firstMatch(in: trimmed, range: range) != nil
    }

    private static func isSSNFormat(_ s: String) -> Bool {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return ssnExactRegex.firstMatch(in: trimmed, range: range) != nil
    }

    /// Standard Luhn checksum for distinguishing real payment card numbers from generic order/confirmation codes.
    public static func passesLuhn(_ s: String) -> Bool {
        let digits = s.compactMap { $0.wholeNumberValue }
        guard digits.count >= 13 && digits.count <= 19 else { return false }
        var sum = 0
        for (idx, digit) in digits.reversed().enumerated() {
            if idx % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    private static func hasSensitiveContext(_ line: String) -> Bool {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return sensitiveNumberContext.firstMatch(in: line, range: range) != nil
    }

    private static func hasConfirmationContext(_ line: String) -> Bool {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return confirmationContext.firstMatch(in: line, range: range) != nil
    }

    private static func looksLikeCodeToken(_ text: String) -> Bool {
        // Avoid mis-tagging alphanumeric codes (e.g. I88PQQXM9M) as personal names.
        return text.contains(where: \.isNumber)
    }

    private static func buildRegexRules(options: ScrubOptions) -> [RegexRule] {
        var rules: [RegexRule] = [
            RegexRule("EMAIL", #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#),
            RegexRule("SSN", #"\b\d{3}-\d{2}-\d{4}\b"#),
            RegexRule("PHONE", #"(?<!\d)(?:\+?1[-.\s]?)?(?:\(\d{3}\)[-.\s]?|\d{3}[-.\s])\d{3}[-.\s]\d{4}(?!\d)"#),
            // Real payment cards (Luhn-valid 13-19 digits) are always redacted.
            RegexRule("CREDIT_CARD", #"\b\d(?:[ -]*\d){12,18}\b"#) { match, _ in
                passesLuhn(match)
            },
            // Account/policy/routing numbers (8-19 digits): preserve confirmation/order codes by default.
            RegexRule("ACCOUNT_NUMBER", #"\b\d(?:[ -]*\d){7,18}\b"#) { match, line in
                if !options.includeDates && isISODate(match) { return false }
                if isSSNFormat(match) { return false }   // already counted as SSN
                if passesLuhn(match) { return false }    // already counted as CREDIT_CARD
                if options.redactOrderCodes { return true }
                if hasConfirmationContext(line) && !hasSensitiveContext(line) { return false }
                return hasSensitiveContext(line)
            },
            RegexRule("IP_ADDRESS", #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#) { match, _ in
                isValidIPv4(match)
            },
            RegexRule(
                "PERSON",
                #"(?i:customer|name|cardholder|bill\s+to|ship\s+to|recipient|patient|account\s+holder|attn|from|to)\s*:\s*([A-Z][a-zA-Z.'-]+(?:\s+[A-Z][a-zA-Z.'-]+){0,3})"#,
                captureGroup: 1
            ),
            RegexRule(
                "STREET_ADDRESS",
                #"\b\d{1,5}\s+(?:[A-Z0-9][A-Za-z0-9.'-]*\s+){1,4}(?:St|Street|Ave|Avenue|Rd|Road|Blvd|Boulevard|Dr|Drive|Ln|Lane|Ct|Court|Way|Pl|Place|Pkwy|Parkway|Cir|Circle|Ter|Terrace)\.?\b"#,
                options: [.caseInsensitive]
            ),
        ]
        if options.redactOrderCodes {
            rules.append(RegexRule("ORDER_CODE", #"#\d{3,}"#))
        }
        if options.redactURLs {
            rules.append(RegexRule("URL", #"\bhttps?://[^\s<>\"{}|\\^`\[\]]+"#))
        }
        if options.includeDates {
            rules.append(RegexRule("DATE", #"\b\d{4}-\d{2}-\d{2}\b|\b\d{1,2}/\d{1,2}/\d{2,4}\b"#))
        }
        return rules
    }

    /// Reads oriented pixel dimensions from image headers without decoding pixels.
    public static func imagePixelSize(url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }
        var pw = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        var ph = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 && orientation <= 8 {
            swap(&pw, &ph)
        }
        guard pw > 0, ph > 0 else { return nil }
        return (pw, ph)
    }

    /// Loads an image with EXIF orientation baked in, alpha flattened on white, and all metadata dropped.
    public static func loadCleanImage(url: URL, maxPixelSize: Int? = nil) throws -> CGImage {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw PIIScrubberError.cannotOpenImage(url)
            }

            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let pw = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let ph = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let maxDim = max(pw, ph)
            let targetMax: Int
            if let limit = maxPixelSize, limit > 0, maxDim > 0 {
                targetMax = min(maxDim, limit)
            } else {
                targetMax = maxDim
            }

            let rawImage: CGImage?
            if targetMax > 0 {
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: targetMax,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                rawImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
            } else {
                rawImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }

            guard let img = rawImage else {
                throw PIIScrubberError.cannotDecodeImage(url)
            }

            let w = img.width
            let h = img.height
            guard let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else {
                throw PIIScrubberError.contextCreationFailed
            }
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))

            guard let clean = ctx.makeImage() else {
                throw PIIScrubberError.contextCreationFailed
            }
            return clean
        }
    }

    public static func detectPII(
        in image: CGImage,
        options: ScrubOptions = ScrubOptions()
    ) throws -> (detections: [PIIDetection], lines: [String]) {
        let (detections, ocrLines) = try detectPIIWithLayout(in: image, options: options)
        return (detections, ocrLines.map(\.text))
    }

    /// Runs Vision OCR once, returning both PII detections and reading-order lines with normalized bounding boxes.
    public static func detectPIIWithLayout(
        in image: CGImage,
        options: ScrubOptions = ScrubOptions()
    ) throws -> (detections: [PIIDetection], ocrLines: [OCRLine]) {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let rules = buildRegexRules(options: options)

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform([request])

        guard let observations = request.results else {
            return ([], [])
        }

        var detections: [PIIDetection] = []
        var ocrLines: [OCRLine] = []
        ocrLines.reserveCapacity(observations.count)
        let tagger = NLTagger(tagSchemes: [.nameType])

        for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let line = candidate.string
            let box = obs.boundingBox
            ocrLines.append(
                OCRLine(
                    text: line,
                    minX: Double(box.minX),
                    minY: Double(box.minY),
                    maxX: Double(box.maxX),
                    maxY: Double(box.maxY)
                )
            )

            func addBox(entity: String, range: Range<String.Index>) {
                let rect: CGRect
                if let subObs = try? candidate.boundingBox(for: range) {
                    rect = boundingRect(for: subObs, width: w, height: h)
                } else {
                    rect = pixelRect(fromNormalized: obs.boundingBox, width: w, height: h)
                }
                detections.append(PIIDetection(entity: entity, rect: rect))
            }

            let fullNSRange = NSRange(line.startIndex..<line.endIndex, in: line)
            for rule in rules {
                for match in rule.regex.matches(in: line, range: fullNSRange) {
                    let targetNSRange = match.range(at: rule.captureGroup)
                    guard targetNSRange.location != NSNotFound,
                          let range = Range(targetNSRange, in: line) else { continue }
                    let snippet = String(line[range])
                    if let validate = rule.validate, !validate(snippet, line) {
                        continue
                    }
                    addBox(entity: rule.entity, range: range)
                }
            }

            tagger.string = line
            tagger.setLanguage(.english, range: line.startIndex..<line.endIndex)
            let nlOptions: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(
                in: line.startIndex..<line.endIndex,
                unit: .word,
                scheme: .nameType,
                options: nlOptions
            ) { tag, tokenRange in
                guard let tag = tag else { return true }
                let tokenText = String(line[tokenRange])
                if looksLikeCodeToken(tokenText) { return true }
                switch tag {
                case .personalName:
                    var extended = tokenRange
                    var cursor = tokenRange.upperBound
                    var added = 0
                    while cursor < line.endIndex && added < 2 {
                        let rest = line[cursor...]
                        let wsCount = rest.prefix(while: { $0 == " " || $0 == "\t" }).count
                        guard wsCount > 0 else { break }
                        let wordStart = line.index(cursor, offsetBy: wsCount)
                        guard wordStart < line.endIndex, line[wordStart].isUppercase else { break }
                        let wordEnd = line[wordStart...].firstIndex(
                            where: { !$0.isLetter && $0 != "'" && $0 != "-" && $0 != "." }
                        ) ?? line.endIndex
                        guard !line[wordStart..<wordEnd].isEmpty else { break }
                        extended = extended.lowerBound..<wordEnd
                        cursor = wordEnd
                        added += 1
                    }
                    addBox(entity: "PERSON", range: extended)
                case .placeName where !options.keepPlaces:
                    addBox(entity: "PLACE", range: tokenRange)
                case .organizationName where options.redactOrgs:
                    addBox(entity: "ORG", range: tokenRange)
                default:
                    break
                }
                return true
            }
        }

        return (detections, sortLinesInReadingOrder(ocrLines))
    }

    /// Sorts Vision OCR lines top-to-bottom into horizontal row bands, then left-to-right within each band.
    public static func sortLinesInReadingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        guard lines.count > 1 else { return lines }
        // Vision coordinates use bottom-left origin, so higher midY means higher on screen.
        let byTop = lines.sorted {
            if abs($0.midY - $1.midY) > 0.0001 {
                return $0.midY > $1.midY
            }
            return $0.minX < $1.minX
        }

        var rows: [[OCRLine]] = []
        var rowMidYs: [Double] = []
        var rowHeights: [Double] = []

        for line in byTop {
            let lineH = max(line.height, 0.012)
            var placed = false
            for idx in rows.indices.reversed() {
                let refY = rowMidYs[idx]
                let refH = rowHeights[idx]
                let tolerance = max(min(lineH, refH) * 0.6, 0.01)
                if abs(line.midY - refY) <= tolerance {
                    rows[idx].append(line)
                    let count = Double(rows[idx].count)
                    rowMidYs[idx] = ((refY * (count - 1)) + line.midY) / count
                    rowHeights[idx] = max(refH, lineH)
                    placed = true
                    break
                }
                if refY - line.midY > 0.12 {
                    break
                }
            }
            if !placed {
                rows.append([line])
                rowMidYs.append(line.midY)
                rowHeights.append(lineH)
            }
        }

        let orderedRows = rows.enumerated().sorted { rowMidYs[$0.offset] > rowMidYs[$1.offset] }.map(\.element)
        return orderedRows.flatMap { row in
            row.sorted { $0.minX < $1.minX }
        }
    }

    private static let genericImageLabels: Set<String> = [
        "material", "structure", "object", "other", "pattern", "color", "texture",
        "adult", "people", "person", "screenshot", "text", "font", "sign",
        "graphic", "graphics", "design", "illustration", "art", "image", "photo",
        "indoor", "outdoor", "inside", "outside", "room", "background", "wall",
        "floor", "surface", "close_up", "closeup", "nature", "natural", "scene",
        "light", "shadow", "dark", "bright", "black", "white", "blue", "red",
        "green", "yellow", "gray", "grey", "brown", "orange", "purple", "pink",
        "paper", "electronics", "device", "technology", "consumer_electronics",
        "furniture", "container", "product", "machine", "equipment", "tool",
        "clothing", "apparel", "fashion", "accessory", "footwear", "handwear",
    ]

    /// Uses Apple's offline Vision image classifier to suggest scene/object labels for low-OCR photos.
    public static func classifyImageLabels(
        in image: CGImage,
        maxLabels: Int = 3,
        minConfidence: Float = 0.45
    ) -> [String] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        guard let observations = request.results else { return [] }

        var labels: [String] = []
        var seen: Set<String> = []
        for obs in observations where obs.confidence >= minConfidence {
            let raw = obs.identifier.lowercased()
            if genericImageLabels.contains(raw) { continue }
            let formatted = raw
                .replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard formatted.count >= 3, seen.insert(formatted).inserted else { continue }
            labels.append(formatted.capitalized)
            if labels.count >= maxLabels { break }
        }
        return labels
    }

    public static func detectPIIInText(
        _ text: String,
        options: ScrubOptions = ScrubOptions()
    ) -> [String: Int] {
        let rules = buildRegexRules(options: options)
        let tagger = NLTagger(tagSchemes: [.nameType])
        var counts: [String: Int] = [:]

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let fullNSRange = NSRange(line.startIndex..<line.endIndex, in: line)
            for rule in rules {
                for match in rule.regex.matches(in: line, range: fullNSRange) {
                    let targetNSRange = match.range(at: rule.captureGroup)
                    guard targetNSRange.location != NSNotFound,
                          let range = Range(targetNSRange, in: line) else { continue }
                    let snippet = String(line[range])
                    if let validate = rule.validate, !validate(snippet, line) {
                        continue
                    }
                    counts[rule.entity, default: 0] += 1
                }
            }

            tagger.string = line
            tagger.setLanguage(.english, range: line.startIndex..<line.endIndex)
            let nlOptions: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(
                in: line.startIndex..<line.endIndex,
                unit: .word,
                scheme: .nameType,
                options: nlOptions
            ) { tag, tokenRange in
                guard let tag = tag else { return true }
                if looksLikeCodeToken(String(line[tokenRange])) { return true }
                switch tag {
                case .personalName: counts["PERSON", default: 0] += 1
                case .placeName where !options.keepPlaces: counts["PLACE", default: 0] += 1
                case .organizationName where options.redactOrgs: counts["ORG", default: 0] += 1
                default: break
                }
                return true
            }
        }

        return counts
    }

    public static func redact(
        image: CGImage,
        detections: [PIIDetection],
        options: ScrubOptions = ScrubOptions()
    ) throws -> CGImage {
        let w = image.width
        let h = image.height
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)

        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw PIIScrubberError.contextCreationFailed
        }

        ctx.draw(image, in: bounds)
        ctx.setFillColor(red: options.fillRed, green: options.fillGreen, blue: options.fillBlue, alpha: 1.0)
        for d in detections {
            let padded = d.rect.insetBy(dx: -options.padding, dy: -options.padding).intersection(bounds)
            if !padded.isNull && !padded.isEmpty {
                ctx.fill(padded)
            }
        }

        guard let out = ctx.makeImage() else {
            throw PIIScrubberError.contextCreationFailed
        }
        return out
    }

    public static func scrubPreview(url: URL, options: ScrubOptions = ScrubOptions()) throws -> ScrubOutcome {
        let clean = try loadCleanImage(url: url)
        let (found, _) = try detectPII(in: clean, options: options)
        let redacted = try redact(image: clean, detections: found, options: options)
        let (remaining, _) = try detectPII(in: redacted, options: options)
        return ScrubOutcome(
            originalImage: clean,
            redactedImage: redacted,
            redactedCounts: countEntities(found),
            remainingCounts: countEntities(remaining)
        )
    }

    public static func saveCleanPNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw PIIScrubberError.finalizeFailed(url)
        }
        CGImageDestinationAddImage(dest, image, [:] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw PIIScrubberError.finalizeFailed(url)
        }
    }

    public static func scanImage(url: URL, options: ScrubOptions = ScrubOptions()) throws -> ScanResult {
        try autoreleasepool {
            let headerSize = imagePixelSize(url: url)
            // Skip expensive pixel decoding & Vision OCR for tiny icon/favicon assets.
            if let size = headerSize, size.width < 96 && size.height < 96 {
                return ScanResult(
                    bucket: .image,
                    piiCounts: [:],
                    ocrText: "",
                    pixelWidth: size.width,
                    pixelHeight: size.height
                )
            }

            // Cap total decoded pixels (~4.9 MP) while preserving aspect ratio for tall receipts/screenshots.
            let maxOCRTotalPixels = 2560 * 1920
            let ocrLimit: Int?
            if let size = headerSize {
                let totalPixels = Double(size.width) * Double(size.height)
                if totalPixels > Double(maxOCRTotalPixels) {
                    let scale = sqrt(Double(maxOCRTotalPixels) / totalPixels)
                    ocrLimit = max(1600, Int((Double(max(size.width, size.height)) * scale).rounded()))
                } else {
                    ocrLimit = nil
                }
            } else {
                ocrLimit = nil
            }

            let clean = try loadCleanImage(url: url, maxPixelSize: ocrLimit)
            let (detections, ocrLines) = try detectPIIWithLayout(in: clean, options: options)
            let text = ocrLines.map(\.text).joined(separator: "\n")
            let bucket = ImageClassifier.classify(ocrText: text, fileName: url.lastPathComponent)
            let imageLabels: [String]?
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 {
                let labels = classifyImageLabels(in: clean)
                imageLabels = labels.isEmpty ? nil : labels
            } else {
                imageLabels = nil
            }
            return ScanResult(
                bucket: bucket,
                piiCounts: countEntities(detections),
                ocrText: text,
                pixelWidth: headerSize?.width ?? clean.width,
                pixelHeight: headerSize?.height ?? clean.height,
                ocrLines: ocrLines.isEmpty ? nil : ocrLines,
                imageLabels: imageLabels
            )
        }
    }

    public static func countEntities(_ detections: [PIIDetection]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for d in detections {
            counts[d.entity, default: 0] += 1
        }
        return counts
    }

    private static func pixelRect(fromNormalized box: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(
            x: box.origin.x * width,
            y: box.origin.y * height,
            width: box.size.width * width,
            height: box.size.height * height
        )
    }

    private static func boundingRect(for observation: VNRectangleObservation, width: CGFloat, height: CGFloat) -> CGRect {
        let xs = [observation.topLeft.x, observation.topRight.x, observation.bottomLeft.x, observation.bottomRight.x]
        let ys = [observation.topLeft.y, observation.topRight.y, observation.bottomLeft.y, observation.bottomRight.y]
        let minX = (xs.min() ?? 0) * width
        let maxX = (xs.max() ?? 0) * width
        let minY = (ys.min() ?? 0) * height
        let maxY = (ys.max() ?? 0) * height
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }
}
