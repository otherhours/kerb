import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Opt-in, 100% on-device filename generator backed by Apple's FoundationModels framework (macOS 26+).
/// Zero third-party dependencies and zero cloud calls.
public enum OnDeviceNamer {
    /// Returns true only on macOS 26+ when Apple Intelligence's on-device model is available.
    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return true
            }
        }
        #endif
        return false
    }

    /// Generates a concise, sanitized filename stem using the on-device language model.
    public static func suggestStem(
        ocrText: String,
        bucket: ImageBucket,
        originalFileName: String,
        fallbackDate: Date,
        imageLabels: [String]? = nil
    ) async throws -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else {
                return nil
            }

            let originalStem = URL(fileURLWithPath: originalFileName).deletingPathExtension().lastPathComponent
            let isScrubbed = originalStem.hasSuffix(".scrubbed")

            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            let fallback = f.string(from: fallbackDate)

            let clippedOCR = String(ocrText.prefix(2_500)).trimmingCharacters(in: .whitespacesAndNewlines)
            let labelsText = (imageLabels ?? []).joined(separator: ", ")

            let session = LanguageModelSession(
                model: .default,
                instructions: """
                Generate a concise macOS filename stem (no extension, no quotes, no explanation).
                Format: YYYY-MM-DD Subject (for receipts/statements include vendor, Receipt/Statement, and total amount if present).
                Max 65 characters. Never include slashes, colons, or personal info like emails, phone numbers, card numbers, or SSNs.
                Output only the filename stem.
                """
            )

            let prompt = """
            Bucket: \(bucket.label)
            Fallback date: \(fallback)
            Visual labels: \(labelsText.isEmpty ? "none" : labelsText)
            OCR text:
            \(clippedOCR.isEmpty ? "(none)" : clippedOCR)
            """

            let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: 48)
            let response = try await session.respond(to: prompt, options: options)
            let normalized = SmartNamer.normalizeSuggestedStem(response.content, preserveScrubbed: isScrubbed)
            return normalized.isEmpty ? nil : normalized
        }
        #endif
        return nil
    }
}
