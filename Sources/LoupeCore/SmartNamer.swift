import Foundation
import NaturalLanguage

/// Pure offline, rule-based filename generator built on top of Apple Vision OCR text.
public enum SmartNamer {
    private static let isoDateRegex = try! NSRegularExpression(pattern: #"\b(20\d{2})[-/](0?[1-9]|1[0-2])[-/](0?[1-9]|[12]\d|3[01])\b"#)
    private static let usDateRegex = try! NSRegularExpression(pattern: #"\b(0?[1-9]|1[0-2])/(0?[1-9]|[12]\d|3[01])/(20\d{2}|\d{2})\b"#)
    private static let namedDateRegex = try! NSRegularExpression(
        pattern: #"(?i)\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+([0-3]?\d),?\s+(20\d{2})\b"#
    )
    private static let amountRegex = try! NSRegularExpression(pattern: #"\$\s*\d{1,5}(?:,\d{3})*\.\d{2}"#)
    private static let emailDomainRegex = try! NSRegularExpression(pattern: #"@([a-zA-Z0-9-]+)\.[a-zA-Z]{2,}"#)
    private static let priorityDateLabels = ["payment date", "order date", "statement date", "billing date", "invoice date", "transaction date", "date:", "paid on", "date"]
    private static let priorityAmountLabels = ["payment amount", "amount paid", "grand total", "amount due", "total due", "closing balance", "new balance", "order total", "total", "charged", "paid"]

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
        "show all",
    ]

    private static let genericEmailDomains: Set<String> = [
        "gmail", "yahoo", "outlook", "hotmail", "icloud", "me", "proton", "protonmail", "aol", "example",
    ]

    private static let monthMap: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
        "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
    ]

    /// Generates a suggested filename stem (without extension; preserves `.scrubbed` suffix).
    public static func suggestStem(
        ocrText: String,
        bucket: ImageBucket,
        originalFileName: String,
        fallbackDate: Date
    ) -> String {
        let originalURL = URL(fileURLWithPath: originalFileName)
        let originalStem = originalURL.deletingPathExtension().lastPathComponent
        let isScrubbed = originalStem.hasSuffix(".scrubbed")

        let lines = ocrText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if lines.isEmpty || bucket == .image && ocrText.trimmingCharacters(in: .whitespacesAndNewlines).count < 16 {
            return originalStem
        }

        let dateString = extractDate(from: lines) ?? formatDate(fallbackDate)
        let amountString = (bucket == .receipt || bucket == .statement) ? extractAmount(from: lines) : nil
        let subject = extractSubject(from: lines, bucket: bucket)

        var parts: [String] = [dateString]
        if let subject, !subject.isEmpty {
            parts.append(subject)
        }
        if bucket == .receipt || bucket == .statement {
            let label = bucket == .receipt ? "Receipt" : "Statement"
            if subject?.lowercased().contains(label.lowercased()) != true {
                parts.append(label)
            }
        }
        if let amountString {
            parts.append(amountString)
        }

        var stem = sanitizeFileName(parts.joined(separator: " "))
        if stem.isEmpty {
            return originalStem
        }
        if stem.count > 72 {
            stem = String(stem.prefix(72)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if isScrubbed && !stem.hasSuffix(".scrubbed") {
            stem += ".scrubbed"
        }
        return stem
    }

    public static func sanitizeFileName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: " ")
        let collapsed = cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return collapsed
    }

    // MARK: - Date

    private static func extractDate(from lines: [String]) -> String? {
        // First pass: check lines with explicit date labels.
        for line in lines {
            let lower = line.lowercased()
            if priorityDateLabels.contains(where: { lower.contains($0) }),
               let found = parseDateInLine(line) {
                return found
            }
        }
        // Second pass: first valid date anywhere in OCR text.
        for line in lines {
            if let found = parseDateInLine(line) {
                return found
            }
        }
        return nil
    }

    private static func parseDateInLine(_ line: String) -> String? {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        if let m = isoDateRegex.firstMatch(in: line, range: range),
           let y = intGroup(m, 1, in: line),
           let mo = intGroup(m, 2, in: line),
           let d = intGroup(m, 3, in: line) {
            return String(format: "%04d-%02d-%02d", y, mo, d)
        }
        if let m = usDateRegex.firstMatch(in: line, range: range),
           let mo = intGroup(m, 1, in: line),
           let d = intGroup(m, 2, in: line),
           var y = intGroup(m, 3, in: line) {
            if y < 100 { y += 2000 }
            return String(format: "%04d-%02d-%02d", y, mo, d)
        }
        if let m = namedDateRegex.firstMatch(in: line, range: range),
           let monthRange = Range(m.range(at: 1), in: line),
           let d = intGroup(m, 2, in: line),
           let y = intGroup(m, 3, in: line) {
            let prefix = String(line[monthRange].prefix(3)).lowercased()
            if let mo = monthMap[prefix], d >= 1 && d <= 31 {
                return String(format: "%04d-%02d-%02d", y, mo, d)
            }
        }
        return nil
    }

    private static func formatDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    // MARK: - Amount

    private static func extractAmount(from lines: [String]) -> String? {
        // Priority labels (most specific first)
        for label in priorityAmountLabels {
            for (idx, line) in lines.enumerated() {
                if line.lowercased().contains(label) {
                    if let amt = firstAmount(in: line) {
                        return amt
                    }
                    // Many receipts put the value on the very next OCR line.
                    if idx + 1 < lines.count, let amt = firstAmount(in: lines[idx + 1]) {
                        return amt
                    }
                }
            }
        }
        // Fallback: largest dollar amount on the receipt/statement.
        var best: (value: Double, text: String)?
        for line in lines {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            for match in amountRegex.matches(in: line, range: range) {
                guard let r = Range(match.range, in: line) else { continue }
                let raw = String(line[r]).replacingOccurrences(of: " ", with: "")
                let numeric = raw.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
                if let val = Double(numeric) {
                    if best == nil || val > best!.value {
                        best = (val, raw)
                    }
                }
            }
        }
        return best?.text
    }

    private static func firstAmount(in line: String) -> String? {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let m = amountRegex.firstMatch(in: line, range: range),
              let r = Range(m.range, in: line) else { return nil }
        return String(line[r]).replacingOccurrences(of: " ", with: "")
    }

    // MARK: - Vendor / Subject

    private static func extractSubject(from lines: [String], bucket: ImageBucket) -> String? {
        // 1. For financial docs, prefer Apple's organization detector on the top lines.
        if bucket == .receipt || bucket == .statement {
            let topSlice = Array(lines.prefix(12))
            if let org = detectOrganization(in: topSlice) {
                return trimWords(org, maxWords: 4)
            }
            if let domain = extractEmailDomain(in: lines) {
                return domain.capitalized
            }
        }

        // 2. Clean top meaningful heading line (skip UI chrome / boilerplate / pure numbers).
        for line in lines.prefix(10) {
            if isBoilerplate(line) { continue }
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: "·•|-_:*# "))
            let letters = trimmed.filter(\.isLetter)
            guard letters.count >= 4 else { continue }
            guard trimmed.count <= 80 else {
                return trimWords(trimmed, maxWords: 6)
            }
            return trimWords(trimmed, maxWords: 6)
        }

        // 3. Last-ditch fallback: first email domain if present.
        if let domain = extractEmailDomain(in: lines) {
            return domain.capitalized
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
                    if candidate.filter(\.isLetter).count >= 3 && !isBoilerplate(candidate) {
                        found = candidate
                        return false
                    }
                }
                return true
            }
            if let found { return found }
        }
        return nil
    }

    private static func extractEmailDomain(in lines: [String]) -> String? {
        for line in lines {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            for match in emailDomainRegex.matches(in: line, range: range) {
                guard let r = Range(match.range(at: 1), in: line) else { continue }
                let domain = String(line[r]).lowercased()
                if domain.count >= 3 && !genericEmailDomains.contains(domain) {
                    return domain
                }
            }
        }
        return nil
    }

    private static func isBoilerplate(_ line: String) -> Bool {
        let lower = line.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.count < 4 { return true }
        if boilerplatePrefixes.contains(where: { lower.hasPrefix($0) || lower == $0 }) { return true }
        // Lines that are mostly numbers/symbols (e.g. timestamps, phone numbers, totals)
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
