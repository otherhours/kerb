import Foundation

/// Lightweight offline heuristic classifier for separating receipts & statements from throwaway UI/chat screenshots.
public enum ImageClassifier {
    private static let statementKeywords: [(String, Int)] = [
        ("statement", 4),
        ("account summary", 5),
        ("billing period", 4),
        ("statement period", 4),
        ("payment due", 4),
        ("minimum payment", 4),
        ("opening balance", 4),
        ("closing balance", 4),
        ("new balance", 4),
        ("previous balance", 4),
        ("current balance", 3),
        ("invoice", 3),
        ("amount due", 3),
        ("routing number", 4),
        ("account number", 3),
        ("apr", 2),
        ("transactions", 2),
        ("direct deposit", 3),
        ("wire transfer", 3),
        ("1099", 4),
        ("w-2", 4),
    ]

    private static let receiptKeywords: [(String, Int)] = [
        ("receipt", 5),
        ("subtotal", 4),
        ("sub-total", 4),
        ("order summary", 4),
        ("order confirmation", 4),
        ("order #", 4),
        ("order number", 4),
        ("thank you for your order", 5),
        ("thank you for your purchase", 5),
        ("amount paid", 4),
        ("payment method", 3),
        ("sales tax", 3),
        ("tax", 2),
        ("tip", 2),
        ("total", 2),
        ("visa", 2),
        ("mastercard", 2),
        ("amex", 2),
        ("card ending", 3),
        ("ending in", 2),
        ("paid", 2),
        ("charged", 2),
        ("qty", 2),
    ]

    private static let uiChatKeywords: [(String, Int)] = [
        ("reply", 2),
        ("message", 1),
        ("send", 1),
        ("thread", 2),
        ("copy code", 4),
        ("commit", 2),
        ("pull request", 3),
        ("console", 2),
        ("error:", 2),
        ("exception", 2),
        ("localhost", 3),
        ("http://", 1),
        ("https://", 1),
        ("settings", 1),
        ("search", 1),
        ("sign in", 2),
        ("dashboard", 2),
        ("terminal", 2),
        ("traceback", 4),
        ("npm ", 2),
        ("git ", 2),
        ("import ", 1),
        ("func ", 1),
        ("const ", 1),
    ]

    private static let statementMatchers: [(NSRegularExpression, Int)] = compileMatchers(statementKeywords)
    private static let receiptMatchers: [(NSRegularExpression, Int)] = compileMatchers(receiptKeywords)
    private static let uiChatMatchers: [(NSRegularExpression, Int)] = compileMatchers(uiChatKeywords)

    private static func compileMatchers(_ items: [(String, Int)]) -> [(NSRegularExpression, Int)] {
        items.compactMap { keyword, weight in
            let trimmed = keyword.trimmingCharacters(in: .whitespaces)
            let escaped = NSRegularExpression.escapedPattern(for: trimmed)
            let needsLeadingBoundary = trimmed.first.map { $0.isLetter || $0.isNumber } ?? false
            let needsTrailingBoundary = !keyword.hasSuffix(" ") && (trimmed.last.map { $0.isLetter || $0.isNumber } ?? false)
            let prefix = needsLeadingBoundary ? #"\b"# : ""
            let suffix = keyword.hasSuffix(" ") ? #"\s+"# : (needsTrailingBoundary ? #"\b"# : "")
            guard let regex = try? NSRegularExpression(pattern: "(?i)\(prefix)\(escaped)\(suffix)") else {
                return nil
            }
            return (regex, weight)
        }
    }

    private static func score(_ text: String, range: NSRange, matchers: [(NSRegularExpression, Int)]) -> Int {
        var total = 0
        for (regex, weight) in matchers where regex.firstMatch(in: text, range: range) != nil {
            total += weight
        }
        return total
    }

    public static func classify(ocrText: String, fileName: String = "") -> ImageBucket {
        let trimmed = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let lowerName = fileName.lowercased()

        if trimmed.count < 20 {
            return .image
        }

        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        var statementScore = score(trimmed, range: range, matchers: statementMatchers)
        var receiptScore = score(trimmed, range: range, matchers: receiptMatchers)
        var uiScore = score(trimmed, range: range, matchers: uiChatMatchers)

        // Currency amounts strongly support receipt/statement classification (require cents, comma grouping, or ISO code to avoid $0/$1 in shell/code).
        if lower.range(of: #"(?:[$€£]\s*(?:\d{1,6}(?:,\d{3})*\.\d{2}|\d{1,3}(?:,\d{3})+)|\b\d{1,6}(?:,\d{3})*\.\d{2}\s*(?:usd|cad|eur|gbp)\b)"#, options: .regularExpression) != nil {
            receiptScore += 2
            statementScore += 1
        }
        if lowerName.contains("receipt") { receiptScore += 4 }
        if lowerName.contains("statement") || lowerName.contains("invoice") { statementScore += 4 }
        if lowerName.contains("screenshot") || lowerName.contains("screen shot") { uiScore += 1 }

        let topScore = max(statementScore, receiptScore, uiScore)
        if statementScore >= 6 && statementScore >= receiptScore {
            return .statement
        }
        if receiptScore >= 5 && receiptScore > statementScore {
            return .receipt
        }
        if uiScore >= 4 && uiScore >= topScore {
            return .uiChat
        }

        if lowerName.contains("screenshot") || lowerName.contains("screen shot") {
            let lineCount = trimmed.split(whereSeparator: \.isNewline).count
            if lineCount >= 3 && trimmed.count < 400 {
                return .uiChat
            }
        }

        if trimmed.count >= 250 {
            return .document
        }
        return uiScore >= 2 ? .uiChat : .image
    }
}
