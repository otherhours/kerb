import Foundation
import NaturalLanguage

/// Pure offline, layout-aware filename generator built on top of Apple Vision OCR and NaturalLanguage.
public enum SmartNamer {
    private static let maxStemLength = 72

    private static let isoDateRegex = try! NSRegularExpression(
        pattern: #"\b(20\d{2}|19\d{2})[-/.](0?[1-9]|1[0-2])[-/.](0?[1-9]|[12]\d|3[01])\b"#
    )
    private static let usDateRegex = try! NSRegularExpression(
        pattern: #"\b(0?[1-9]|1[0-2])/(0?[1-9]|[12]\d|3[01])/(20\d{2}|19\d{2}|\d{2})\b"#
    )
    private static let namedMonthFirstDateRegex = try! NSRegularExpression(
        pattern: #"(?i)\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+([0-3]?\d)(?:st|nd|rd|th)?,?\s+(?:'(\d{2})|(20\d{2}|19\d{2}))\b"#
    )
    private static let namedDayFirstDateRegex = try! NSRegularExpression(
        pattern: #"(?i)\b([0-3]?\d)(?:st|nd|rd|th)?\s+(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?,?\s+(?:'(\d{2})|(20\d{2}|19\d{2}))\b"#
    )
    private static let monthYearRegex = try! NSRegularExpression(
        pattern: #"(?i)\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+(20\d{2}|19\d{2})\b"#
    )
    private static let monthDayOnlyRegex = try! NSRegularExpression(
        pattern: #"(?i)\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+([0-3]?\d)\b"#
    )
    private static let dateDetector: NSDataDetector? = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    // Matches amounts with cents (or whole-currency amounts when requireCents == false), supporting $, €, £, ISO suffix, and negative/refund syntax.
    private static let amountWithCentsRegex = try! NSRegularExpression(
        pattern: #"(?i)(?:(?<paren>\()\s*)?(?<neg>-\s*)?(?:(?<sym>[$€£])\s*(?<num1>\d{1,6}(?:,\d{3})*\.\d{2})|(?<num2>\d{1,6}(?:,\d{3})*\.\d{2})\s*(?<iso>usd|cad|eur|gbp)\b)(?:\s*\))?"#
    )
    private static let wholeAmountRegex = try! NSRegularExpression(
        pattern: #"(?i)(?:(?<paren>\()\s*)?(?<neg>-\s*)?(?:(?<sym>[$€£])\s*(?<num1>\d{1,6}(?:,\d{3})*(?:\.\d{2})?)|(?<num2>\d{1,6}(?:,\d{3})*(?:\.\d{2})?)\s*(?<iso>usd|cad|eur|gbp)\b)(?:\s*\))?"#
    )

    private static let emailDomainRegex = try! NSRegularExpression(pattern: #"@([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*)\.[a-zA-Z]{2,}"#)
    private static let urlHostRegex = try! NSRegularExpression(pattern: #"(?i)\b(?:https?://)?(?:www\.)?([a-z0-9-]+(?:\.[a-z0-9-]+)+\b)(?:[/:#?]|$)"#)
    private static let pageNumberRegex = try! NSRegularExpression(pattern: #"(?i)^page\s+\d+(?:\s+of\s+\d+)?$"#)
    private static let timeOnlyRegex = try! NSRegularExpression(pattern: #"(?i)^(?:[a-z]{3}\s+)?\d{1,2}:\d{2}(?::\d{2})?\s*(?:am|pm)?(?:\s*[-·•|]\s*.*)?$"#)
    private static let errorLineRegex = try! NSRegularExpression(
        pattern: #"(?i)\b(?:fatal\s+error|traceback|[a-z]*error|[a-z]*exception|panic|segfault|unhandled\s+rejection)\s*[:\-]\s*(.+)"#
    )

    private static let priorityDateLabels = [
        "payment date",
        "transaction date",
        "order date",
        "invoice date",
        "statement date",
        "billing date",
        "purchase date",
        "receipt date",
        "paid on",
        "charged on",
        "date:",
        "date",
    ]
    private static let statementPeriodLabels = [
        "statement period",
        "billing period",
        "billing cycle",
        "period ending",
        "service period",
        "statement for",
    ]
    private static let excludedDateLineTerms = [
        "due date",
        "payment due",
        "expiration",
        "exp date",
        "exp.",
        "exp:",
        "valid thru",
        "valid through",
        "birth",
        "dob",
        "member since",
        "customer since",
        "copyright",
        "©",
        "founded",
        "est.",
    ]

    private static let priorityAmountLabels = [
        "payment amount",
        "amount paid",
        "grand total",
        "total paid",
        "total charged",
        "total due",
        "amount due",
        "order total",
        "invoice total",
        "new balance",
        "closing balance",
        "balance due",
        "statement balance",
        "total",
        "charged",
        "paid",
    ]
    private static let excludedTotalLineTerms = [
        "subtotal",
        "sub-total",
        "sub total",
        "pre-tax",
        "pretax",
        "total savings",
        "total discount",
        "total tax",
        "total weight",
        "total items",
        "total qty",
        "total quantity",
        "total points",
        "total miles",
        "total rewards",
        "total cash back",
        "estimated total",
    ]
    private static let excludedFallbackAmountTerms = [
        "credit limit",
        "available credit",
        "spending limit",
        "cash advance limit",
        "you saved",
        "save up to",
        "savings",
        "discount",
        "% off",
        "reward",
        "cash back",
        "apr",
        "ytd",
        "year to date",
        "year-to-date",
        "annual fee",
        "minimum payment",
        "coverage",
        "insured",
        "deductible",
    ]

    private static let paymentRailStopList: Set<String> = [
        "visa", "mastercard", "amex", "american express", "discover", "paypal",
        "apple pay", "google pay", "shop pay", "stripe", "venmo", "zelle",
        "klarna", "afterpay", "affirm", "debit", "credit", "maestro", "jcb",
        "diners club", "ach", "eft", "checking", "savings", "card", "payment",
        "receipt", "invoice", "statement", "order", "total", "balance",
    ]

    private static let boilerplatePrefixes = [
        "print this page",
        "thank you",
        "your payment has been",
        "your order has been",
        "a confirmation email",
        "enter payment",
        "confirmation number",
        "confirmation code",
        "account details",
        "account number",
        "payment details",
        "payment method",
        "billing address",
        "shipping address",
        "email address",
        "order summary",
        "order details",
        "receipt",
        "invoice",
        "statement",
        "search",
        "settings",
        "menu",
        "home",
        "back",
        "close",
        "cancel",
        "submit",
        "review",
        "sign in",
        "log in",
        "http://",
        "https://",
        "worked for",
        "no project",
        "open in",
        "add project",
        "ask anything",
        "copy code",
        "select all",
        "file edit",
        "file edit view",
        "show all",
        "view history",
        "bookmarks",
        "window help",
        "privacy policy",
        "terms of service",
        "all rights reserved",
        "copyright",
        "©",
    ]

    private static let genericEmailDomains: Set<String> = [
        "gmail", "yahoo", "outlook", "hotmail", "icloud", "me", "proton", "protonmail", "aol", "example",
    ]

    private static let ignoredURLDomains: Set<String> = [
        "localhost", "local", "example", "bit", "tinyurl", "t", "goo",
        "gstatic", "googleapis", "cloudfront", "akamaihd", "amazonaws", "sentry",
        "png", "jpg", "jpeg", "webp", "pdf", "html", "json", "com", "org", "net", "io",
    ]

    private static let monthMap: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
        "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
    ]

    private static let gregorianCalendar = Calendar(identifier: .gregorian)
    private static let posixDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Generates the top suggested filename stem (without extension; preserves `.scrubbed` suffix).
    public static func suggestStem(
        ocrText: String,
        bucket: ImageBucket,
        originalFileName: String,
        fallbackDate: Date,
        ocrLines: [OCRLine]? = nil,
        imageLabels: [String]? = nil
    ) -> String {
        let suggestions = suggestStems(
            ocrText: ocrText,
            bucket: bucket,
            originalFileName: originalFileName,
            fallbackDate: fallbackDate,
            ocrLines: ocrLines,
            imageLabels: imageLabels
        )
        return suggestions.first?.stem ?? URL(fileURLWithPath: originalFileName).deletingPathExtension().lastPathComponent
    }

    /// Generates up to 3 ranked, deduplicated filename stem candidates.
    public static func suggestStems(
        ocrText: String,
        bucket: ImageBucket,
        originalFileName: String,
        fallbackDate: Date,
        ocrLines: [OCRLine]? = nil,
        imageLabels: [String]? = nil
    ) -> [NameSuggestion] {
        let originalURL = URL(fileURLWithPath: originalFileName)
        let originalStem = originalURL.deletingPathExtension().lastPathComponent
        let isScrubbed = originalStem.hasSuffix(".scrubbed")

        let layoutLines: [OCRLine]
        if let ocrLines, !ocrLines.isEmpty {
            layoutLines = ocrLines
                .map {
                    OCRLine(
                        text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines),
                        minX: $0.minX,
                        minY: $0.minY,
                        maxX: $0.maxX,
                        maxY: $0.maxY
                    )
                }
                .filter { !$0.text.isEmpty }
        } else {
            layoutLines = ocrText
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .enumerated()
                .map { idx, text in
                    OCRLine(text: text, minX: 0, minY: max(0, 1.0 - Double(idx) * 0.03), maxX: 1, maxY: max(0.02, 1.0 - Double(idx) * 0.03 + 0.02))
                }
        }
        let hasGeometry = (ocrLines?.isEmpty == false)
        let lines = layoutLines.map(\.text)
        let dateFallback = formatDate(fallbackDate)

        // Low-OCR photo / image fallback using offline Vision scene labels.
        let compactOCR = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        if lines.isEmpty || (bucket == .image && compactOCR.count < 16) {
            if let labels = imageLabels, !labels.isEmpty {
                var results: [NameSuggestion] = []
                for (index, label) in labels.prefix(2).enumerated() {
                    let stem = assembleStem(
                        date: dateFallback,
                        subject: label,
                        bucketLabel: nil,
                        amount: nil,
                        isScrubbed: isScrubbed
                    )
                    if let stem {
                        results.append(NameSuggestion(label: index == 0 ? "Scene" : "Alt", stem: stem))
                    }
                }
                if !results.isEmpty {
                    return deduplicate(results)
                }
            }
            return [NameSuggestion(label: "Original", stem: originalStem)]
        }

        let dateString = extractDate(from: layoutLines, hasGeometry: hasGeometry, bucket: bucket) ?? dateFallback
        let amountString = (bucket == .receipt || bucket == .statement)
            ? extractAmount(from: layoutLines, hasGeometry: hasGeometry)
            : nil
        let bucketLabel: String? = switch bucket {
        case .receipt: "Receipt"
        case .statement: "Statement"
        default: nil
        }

        let orgSubject = (bucket == .receipt || bucket == .statement) ? detectOrganization(in: Array(lines.prefix(14))) : nil
        let headingSubject = hasGeometry ? extractTallestHeading(from: layoutLines) : nil
        let topLineSubject = extractTopMeaningfulLine(from: lines)
        let urlDomain = extractURLDomain(in: lines)
        let emailDomain = extractEmailDomain(in: lines)
        let domainSubject = urlDomain ?? emailDomain
        let errorSubject = (bucket == .uiChat) ? extractErrorSummary(from: lines) : nil

        var candidates: [NameSuggestion] = []
        func push(_ label: String, subject: String?, includeAmount: Bool = true, includeBucket: Bool = true) {
            guard let stem = assembleStem(
                date: dateString,
                subject: subject,
                bucketLabel: includeBucket ? bucketLabel : nil,
                amount: includeAmount ? amountString : nil,
                isScrubbed: isScrubbed
            ) else { return }
            candidates.append(NameSuggestion(label: label, stem: stem))
        }

        switch bucket {
        case .receipt, .statement:
            let primary = orgSubject ?? headingSubject ?? domainSubject ?? topLineSubject
            push("Best", subject: primary)
            if let headingSubject, headingSubject.caseInsensitiveCompare(primary ?? "") != .orderedSame {
                push("Heading", subject: headingSubject)
            }
            if let domainSubject, domainSubject.caseInsensitiveCompare(primary ?? "") != .orderedSame {
                push("Domain", subject: domainSubject)
            }
            if amountString != nil {
                push("No Amount", subject: primary, includeAmount: false)
            }
            if let topLineSubject, topLineSubject.caseInsensitiveCompare(primary ?? "") != .orderedSame {
                push("Top Line", subject: topLineSubject)
            }
        case .uiChat:
            if let errorSubject {
                push("Error", subject: errorSubject)
            }
            if let headingSubject {
                push("Heading", subject: headingSubject)
            }
            if let topLineSubject {
                push("Best", subject: topLineSubject)
            }
            if let domainSubject {
                push("Domain", subject: domainSubject)
            }
        case .document:
            if let headingSubject {
                push("Heading", subject: headingSubject)
            }
            if let topLineSubject {
                push("Best", subject: topLineSubject)
            }
            if let domainSubject {
                push("Domain", subject: domainSubject)
            }
        case .image:
            if let headingSubject {
                push("Heading", subject: headingSubject)
            }
            if let topLineSubject {
                push("Best", subject: topLineSubject)
            }
            if let label = imageLabels?.first {
                push("Scene", subject: label)
            }
        }

        let unique = deduplicate(candidates)
        if unique.isEmpty {
            return [NameSuggestion(label: "Original", stem: originalStem)]
        }
        return Array(unique.prefix(3))
    }

    public static func sanitizeFileName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: " ")
        let collapsed = cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return collapsed
    }

    /// Normalizes LLM/external suggestions (strips quotes, backticks, markdown, and trailing image extension) while preserving `.scrubbed`.
    public static func normalizeSuggestedStem(_ raw: String, preserveScrubbed: Bool) -> String {
        var text = raw
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init) ?? ""
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'`“”‘’"))
        if let extRange = text.range(of: #"\.(?:png|jpe?g|webp|heic|tiff?|bmp|gif)$"#, options: [.regularExpression, .caseInsensitive]) {
            text.removeSubrange(extRange)
        }
        var stem = sanitizeFileName(text)
        if stem.count > maxStemLength {
            stem = truncateAtWordBoundary(stem, maxLength: maxStemLength)
        }
        if preserveScrubbed && !stem.isEmpty && !stem.hasSuffix(".scrubbed") {
            stem += ".scrubbed"
        }
        return stem
    }

    // MARK: - Assembly & Truncation

    private static func assembleStem(
        date: String,
        subject: String?,
        bucketLabel: String?,
        amount: String?,
        isScrubbed: Bool
    ) -> String? {
        var tailParts: [String] = []
        if let bucketLabel {
            tailParts.append(bucketLabel)
        }
        if let amount, !amount.isEmpty {
            tailParts.append(amount)
        }

        let cleanSubject = subject.map(sanitizeFileName).flatMap { $0.isEmpty ? nil : $0 }
        let includeBucketLabel: Bool
        if let bucketLabel, let cleanSubject, cleanSubject.lowercased().contains(bucketLabel.lowercased()) {
            includeBucketLabel = false
        } else {
            includeBucketLabel = bucketLabel != nil
        }

        var fixedParts: [String] = [date]
        if includeBucketLabel, let bucketLabel {
            fixedParts.append(bucketLabel)
        }
        if let amount, !amount.isEmpty {
            fixedParts.append(amount)
        }

        let fixedLength = fixedParts.joined(separator: " ").count
        let budgetForSubject = maxStemLength - fixedLength - (cleanSubject != nil ? 1 : 0)

        var parts: [String] = [date]
        if let cleanSubject, budgetForSubject >= 4 {
            let fitted = truncateAtWordBoundary(cleanSubject, maxLength: budgetForSubject)
            if !fitted.isEmpty {
                parts.append(fitted)
            }
        }
        if includeBucketLabel, let bucketLabel {
            parts.append(bucketLabel)
        }
        if let amount, !amount.isEmpty {
            parts.append(amount)
        }

        var stem = sanitizeFileName(parts.joined(separator: " "))
        guard !stem.isEmpty else { return nil }
        if isScrubbed && !stem.hasSuffix(".scrubbed") {
            stem += ".scrubbed"
        }
        return stem
    }

    private static func truncateAtWordBoundary(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let words = text.split(whereSeparator: \.isWhitespace)
        var result = ""
        for word in words {
            let candidate = result.isEmpty ? String(word) : "\(result) \(word)"
            if candidate.count <= maxLength {
                result = candidate
            } else {
                break
            }
        }
        if !result.isEmpty {
            return result.trimmingCharacters(in: CharacterSet(charactersIn: " .-,;:"))
        }
        return String(text.prefix(maxLength)).trimmingCharacters(in: CharacterSet(charactersIn: " .-,;:"))
    }

    private static func deduplicate(_ items: [NameSuggestion]) -> [NameSuggestion] {
        var seen: Set<String> = []
        return items.filter { seen.insert($0.stem.lowercased()).inserted }
    }

    // MARK: - Date

    private static func extractDate(from lines: [OCRLine], hasGeometry: Bool, bucket: ImageBucket) -> String? {
        // 1. Labels-first priority pass so specific labels beat generic "Date".
        for label in priorityDateLabels {
            for (idx, line) in lines.enumerated() {
                let lower = line.text.lowercased()
                guard lower.contains(label), !isExcludedDateLine(lower) else { continue }
                if let found = parseDateInLine(line.text) {
                    return found
                }
                if let paired = pairedValue(after: idx, in: lines, hasGeometry: hasGeometry, accept: parseDateInLine) {
                    return paired
                }
            }
        }

        // 2. For statements, look for billing/statement period ranges and return YYYY-MM (or end date).
        if bucket == .statement {
            for label in statementPeriodLabels {
                for (idx, line) in lines.enumerated() {
                    guard line.text.lowercased().contains(label) else { continue }
                    if let period = parseStatementPeriod(in: line.text) {
                        return period
                    }
                    if let paired = pairedValue(after: idx, in: lines, hasGeometry: hasGeometry, accept: parseStatementPeriod) {
                        return paired
                    }
                }
            }
        }

        // 3. First valid date anywhere outside excluded lines.
        for line in lines {
            if isExcludedDateLine(line.text.lowercased()) { continue }
            if let found = parseDateInLine(line.text) {
                return found
            }
        }

        // 4. For statements with only a "November 2026" heading, use YYYY-MM.
        if bucket == .statement {
            for line in lines.prefix(12) {
                if let period = parseMonthYear(in: line.text) {
                    return period
                }
            }
        }

        return nil
    }

    private static func isExcludedDateLine(_ lower: String) -> Bool {
        excludedDateLineTerms.contains(where: { lower.contains($0) })
    }

    private static func parseStatementPeriod(in line: String) -> String? {
        let dates = allDatesInLine(line)
        if let last = dates.last {
            return last
        }
        if let ym = parseMonthYear(in: line) {
            return ym
        }
        return nil
    }

    private static func parseMonthYear(in line: String) -> String? {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let m = monthYearRegex.firstMatch(in: line, range: range),
              let monthRange = Range(m.range(at: 1), in: line),
              let y = intGroup(m, 2, in: line) else { return nil }
        let prefix = String(line[monthRange].prefix(3)).lowercased()
        guard let mo = monthMap[prefix], y >= 1995 && y <= 2035 else { return nil }
        return String(format: "%04d-%02d", y, mo)
    }

    private static func parseDateInLine(_ line: String) -> String? {
        if let first = allDatesInLine(line).first {
            return first
        }
        // Fallback: NSDataDetector catches additional locale/punctuation formats.
        guard let detector = dateDetector else { return nil }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        for match in detector.matches(in: line, options: [], range: range) {
            guard let date = match.date, let r = Range(match.range, in: line) else { continue }
            let snippet = String(line[r]).lowercased()
            // Reject time-only matches like "2:30 PM" that don't actually state a calendar date.
            let hasExplicitDateHint = snippet.contains("/") || snippet.contains("-")
                || snippet.range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression) != nil
                || monthMap.keys.contains(where: { snippet.contains($0) })
            guard hasExplicitDateHint else { continue }
            let year = gregorianCalendar.component(.year, from: date)
            guard year >= 1995 && year <= 2035 else { continue }
            return formatDate(date)
        }
        return nil
    }

    private static func allDatesInLine(_ line: String) -> [String] {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        var results: [(location: Int, formatted: String)] = []

        for m in isoDateRegex.matches(in: line, range: range) {
            if let y = intGroup(m, 1, in: line),
               let mo = intGroup(m, 2, in: line),
               let d = intGroup(m, 3, in: line),
               let formatted = validatedDateString(year: y, month: mo, day: d) {
                results.append((m.range.location, formatted))
            }
        }
        for m in usDateRegex.matches(in: line, range: range) {
            if let mo = intGroup(m, 1, in: line),
               let d = intGroup(m, 2, in: line),
               var y = intGroup(m, 3, in: line) {
                if y < 100 { y += 2000 }
                if let formatted = validatedDateString(year: y, month: mo, day: d) {
                    results.append((m.range.location, formatted))
                }
            }
        }
        for m in namedMonthFirstDateRegex.matches(in: line, range: range) {
            if let monthRange = Range(m.range(at: 1), in: line),
               let d = intGroup(m, 2, in: line),
               let y = yearFromTwoOrFourDigitGroups(m, shortGroup: 3, fullGroup: 4, in: line) {
                let prefix = String(line[monthRange].prefix(3)).lowercased()
                if let mo = monthMap[prefix], let formatted = validatedDateString(year: y, month: mo, day: d) {
                    results.append((m.range.location, formatted))
                }
            }
        }
        for m in namedDayFirstDateRegex.matches(in: line, range: range) {
            if let d = intGroup(m, 1, in: line),
               let monthRange = Range(m.range(at: 2), in: line),
               let y = yearFromTwoOrFourDigitGroups(m, shortGroup: 3, fullGroup: 4, in: line) {
                let prefix = String(line[monthRange].prefix(3)).lowercased()
                if let mo = monthMap[prefix], let formatted = validatedDateString(year: y, month: mo, day: d) {
                    results.append((m.range.location, formatted))
                }
            }
        }

        // If a range like "Nov 1 - Nov 30, 2026" has a year only at the end, borrow it for earlier month/day only if needed.
        if results.count == 1, let trailingYear = Int(results[0].formatted.prefix(4)) {
            let extra = monthDayOnlyRegex.matches(in: line, range: range)
            if extra.count >= 2,
               let first = results.first,
               let lastMatch = extra.last,
               lastMatch.range.location >= first.location,
               let monthRange = Range(lastMatch.range(at: 1), in: line),
               let d = intGroup(lastMatch, 2, in: line),
               let mo = monthMap[String(line[monthRange].prefix(3)).lowercased()],
               let formatted = validatedDateString(year: trailingYear, month: mo, day: d) {
                results.append((lastMatch.range.location, formatted))
            }
        }

        return results.sorted { $0.location < $1.location }.map(\.formatted)
    }

    private static func yearFromTwoOrFourDigitGroups(
        _ match: NSTextCheckingResult,
        shortGroup: Int,
        fullGroup: Int,
        in string: String
    ) -> Int? {
        if let shortYear = intGroup(match, shortGroup, in: string) {
            return shortYear >= 70 ? 1900 + shortYear : 2000 + shortYear
        }
        return intGroup(match, fullGroup, in: string)
    }

    private static func validatedDateString(year: Int, month: Int, day: Int) -> String? {
        guard year >= 1995 && year <= 2035, (1...12).contains(month), (1...31).contains(day) else {
            return nil
        }
        var comps = DateComponents()
        comps.calendar = gregorianCalendar
        comps.year = year
        comps.month = month
        comps.day = day
        guard let date = gregorianCalendar.date(from: comps) else { return nil }
        let check = gregorianCalendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year && check.month == month && check.day == day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func formatDate(_ date: Date) -> String {
        posixDateFormatter.string(from: date)
    }

    // MARK: - Amount

    private static func extractAmount(from lines: [OCRLine], hasGeometry: Bool) -> String? {
        // 1. Priority labels (most specific first), rejecting Subtotal / Total Savings / etc. when checking generic "total".
        for label in priorityAmountLabels {
            for (idx, line) in lines.enumerated() {
                let lower = line.text.lowercased()
                guard matchesAmountLabel(label, in: lower) else { continue }
                if let amt = firstAmount(in: line.text, requireCents: false)?.text {
                    return amt
                }
                if let paired = pairedValue(
                    after: idx,
                    in: lines,
                    hasGeometry: hasGeometry,
                    accept: { firstAmount(in: $0, requireCents: false)?.text }
                ) {
                    return paired
                }
            }
        }

        // 2. Fallback: largest amount with cents, skipping credit-limit / savings / APR lines.
        var best: (value: Double, text: String)?
        for line in lines {
            let lower = line.text.lowercased()
            if excludedFallbackAmountTerms.contains(where: { lower.contains($0) }) { continue }
            for parsed in allAmounts(in: line.text, requireCents: true) {
                let magnitude = abs(parsed.value)
                if best == nil || magnitude > abs(best!.value) {
                    best = parsed
                }
            }
        }
        return best?.text
    }

    private static func matchesAmountLabel(_ label: String, in lowerLine: String) -> Bool {
        guard lowerLine.contains(label) else { return false }
        if label == "total" || label == "paid" || label == "charged" {
            if excludedTotalLineTerms.contains(where: { lowerLine.contains($0) }) {
                return false
            }
        }
        // Prevent "total" from matching "subtotal" even if spacing/punctuation varies.
        if label == "total" {
            return lowerLine.range(of: #"(?<![a-z-])total\b"#, options: .regularExpression) != nil
        }
        return true
    }

    private static func firstAmount(in line: String, requireCents: Bool) -> (value: Double, text: String)? {
        allAmounts(in: line, requireCents: requireCents).first
    }

    private static func allAmounts(in line: String, requireCents: Bool) -> [(value: Double, text: String)] {
        let regex = requireCents ? amountWithCentsRegex : wholeAmountRegex
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        var results: [(value: Double, text: String)] = []

        for match in regex.matches(in: line, range: range) {
            let isParenNegative = match.range(withName: "paren").location != NSNotFound
            let isMinusNegative = match.range(withName: "neg").location != NSNotFound
            let isNegative = isParenNegative || isMinusNegative

            let symRange = match.range(withName: "sym")
            let num1Range = match.range(withName: "num1")
            let num2Range = match.range(withName: "num2")
            let isoRange = match.range(withName: "iso")

            let formatted: String
            let numericString: String
            if symRange.location != NSNotFound,
               let sr = Range(symRange, in: line),
               num1Range.location != NSNotFound,
               let nr = Range(num1Range, in: line) {
                let sym = String(line[sr])
                let num = String(line[nr])
                numericString = num.replacingOccurrences(of: ",", with: "")
                formatted = "\(isNegative ? "-" : "")\(sym)\(num)"
            } else if num2Range.location != NSNotFound,
                      let nr = Range(num2Range, in: line),
                      isoRange.location != NSNotFound,
                      let ir = Range(isoRange, in: line) {
                let num = String(line[nr])
                let iso = String(line[ir]).uppercased()
                numericString = num.replacingOccurrences(of: ",", with: "")
                formatted = "\(isNegative ? "-" : "")\(num) \(iso)"
            } else {
                continue
            }

            if let rawVal = Double(numericString) {
                results.append((isNegative ? -rawVal : rawVal, formatted))
            }
        }
        return results
    }

    // MARK: - Layout Pairing

    private static func pairedValue<T>(
        after index: Int,
        in lines: [OCRLine],
        hasGeometry: Bool,
        accept: (String) -> T?
    ) -> T? {
        let anchor = lines[index]
        if hasGeometry {
            let rowTolerance = max(anchor.height * 0.85, 0.014)
            let sameRow = lines.enumerated()
                .filter { idx, other in
                    idx != index
                        && other.minX >= anchor.minX
                        && abs(other.midY - anchor.midY) <= rowTolerance
                }
                .sorted { $0.element.minX < $1.element.minX }
            for (_, candidate) in sameRow {
                if let value = accept(candidate.text) {
                    return value
                }
            }
        }
        // Fallback: immediate next line when receipts stack label above value.
        if index + 1 < lines.count, let value = accept(lines[index + 1].text) {
            return value
        }
        return nil
    }

    // MARK: - Vendor / Subject / Heading / Domain / Error

    private static func extractTallestHeading(from lines: [OCRLine]) -> String? {
        let candidates = lines.filter { line in
            // Prefer top 60% of the image; Vision uses bottom-left origin.
            line.midY >= 0.40
                && !isBoilerplate(line.text)
                && !isPaymentRailOnly(line.text)
                && line.text.filter(\.isLetter).count >= 3
        }
        guard !candidates.isEmpty else { return nil }

        let scored = candidates.map { line -> (line: OCRLine, score: Double) in
            let heightScore = line.height * 100.0
            let positionBoost = line.midY * 0.4
            let lengthPenalty = line.text.count > 70 ? 0.5 : 0.0
            return (line, heightScore + positionBoost - lengthPenalty)
        }
        guard let best = scored.max(by: { $0.score < $1.score })?.line else { return nil }
        let cleaned = best.text.trimmingCharacters(in: CharacterSet(charactersIn: "·•|-_:*# "))
        guard cleaned.filter(\.isLetter).count >= 3 else { return nil }
        return trimWords(cleaned, maxWords: 6)
    }

    private static func extractTopMeaningfulLine(from lines: [String]) -> String? {
        for line in lines.prefix(12) {
            if isBoilerplate(line) || isPaymentRailOnly(line) { continue }
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: "·•|-_:*# "))
            guard trimmed.filter(\.isLetter).count >= 4 else { continue }
            return trimWords(trimmed, maxWords: 6)
        }
        return nil
    }

    private static func detectOrganization(in lines: [String]) -> String? {
        let tagger = NLTagger(tagSchemes: [.nameType])
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        for line in lines {
            if isBoilerplate(line) { continue }
            tagger.string = line
            tagger.setLanguage(.english, range: line.startIndex..<line.endIndex)
            var found: String?
            tagger.enumerateTags(
                in: line.startIndex..<line.endIndex,
                unit: .word,
                scheme: .nameType,
                options: options
            ) { tag, range in
                if tag == .organizationName {
                    let candidate = String(line[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if candidate.filter(\.isLetter).count >= 3
                        && !isBoilerplate(candidate)
                        && !isPaymentRailOnly(candidate) {
                        found = candidate
                        return false
                    }
                }
                return true
            }
            if let found { return trimWords(found, maxWords: 4) }
        }
        return nil
    }

    private static func extractEmailDomain(in lines: [String]) -> String? {
        for line in lines {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            for match in emailDomainRegex.matches(in: line, range: range) {
                guard let r = Range(match.range(at: 1), in: line) else { continue }
                let parts = line[r].lowercased().split(separator: ".").map(String.init)
                guard let brand = parts.last,
                      brand.count >= 3,
                      !genericEmailDomains.contains(brand),
                      !paymentRailStopList.contains(brand) else { continue }
                return brand.capitalized
            }
        }
        return nil
    }

    private static func extractURLDomain(in lines: [String]) -> String? {
        for line in lines {
            // Skip email addresses here so extractEmailDomain handles them explicitly.
            if line.contains("@") && !line.lowercased().contains("http") { continue }
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            for match in urlHostRegex.matches(in: line, range: range) {
                guard let r = Range(match.range(at: 1), in: line) else { continue }
                let host = String(line[r]).lowercased()
                let parts = host.split(separator: ".").map(String.init)
                guard parts.count >= 2 else { continue }
                // Require a plausible TLD (2-10 letters) so filenames like "report.2026" don't look like domains.
                let tld = parts.last ?? ""
                guard tld.count >= 2 && tld.count <= 10 && tld.allSatisfy(\.isLetter) else { continue }
                let brand = parts.count >= 3 && ["co", "com", "org", "gov", "ac"].contains(parts[parts.count - 2])
                    ? parts[parts.count - 3]
                    : parts[parts.count - 2]
                guard brand.count >= 3,
                      !ignoredURLDomains.contains(brand),
                      !genericEmailDomains.contains(brand),
                      !paymentRailStopList.contains(brand) else { continue }
                return brand.capitalized
            }
        }
        return nil
    }

    private static func extractErrorSummary(from lines: [String]) -> String? {
        for line in lines {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if errorLineRegex.firstMatch(in: line, range: range) != nil {
                let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: "·•|-_:*# "))
                if cleaned.filter(\.isLetter).count >= 6 {
                    return trimWords(cleaned, maxWords: 6)
                }
            }
        }
        return nil
    }

    private static func isPaymentRailOnly(_ text: String) -> Bool {
        let cleaned = text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "·•|-_:*#,."))
        if paymentRailStopList.contains(cleaned) { return true }
        // e.g. "Visa ending in 4242" or "Mastercard •••• 1234"
        if cleaned.range(of: #"^(?:visa|mastercard|amex|american express|discover|apple pay|paypal)\b.*(?:\bending|\*{2,}|•{2,}|\d{4}$)"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func isBoilerplate(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.count < 4 { return true }
        if boilerplatePrefixes.contains(where: { lower.hasPrefix($0) || lower == $0 }) { return true }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        if pageNumberRegex.firstMatch(in: trimmed, range: range) != nil { return true }
        if timeOnlyRegex.firstMatch(in: trimmed, range: range) != nil { return true }
        let letterCount = lower.filter(\.isLetter).count
        return letterCount < 4 || Double(letterCount) / Double(max(1, lower.count)) < 0.35
    }

    private static func trimWords(_ text: String, maxWords: Int) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        return words.prefix(maxWords).joined(separator: " ")
    }

    private static func intGroup(_ match: NSTextCheckingResult, _ group: Int, in string: String) -> Int? {
        guard let r = Range(match.range(at: group), in: string) else { return nil }
        return Int(string[r])
    }
}
