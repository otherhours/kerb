import CoreGraphics
import LoupeCore
import SwiftUI

struct ScrubSheetView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let item: ImageItem

    @State private var options = ScrubOptions()
    @State private var outcome: ScrubOutcome?
    @State private var isProcessing = false
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            previewArea
            Divider()
            footer
        }
        .frame(minWidth: 960, minHeight: 640)
        .task(id: options) {
            await runPreview()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Scrub PII — \(item.fileName)")
                    .font(.headline)
                Text("Runs 100% locally via Apple Vision + NaturalLanguage. EXIF/GPS metadata is stripped on save.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding()
    }

    private var previewArea: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Toggle("Order / conf. codes", isOn: $options.redactOrderCodes)
                Toggle("Include dates", isOn: $options.includeDates)
                Toggle("Redact orgs", isOn: $options.redactOrgs)
                Toggle("Redact URLs", isOn: $options.redactURLs)
                Toggle("Keep places", isOn: $options.keepPlaces)
                Spacer()
                HStack(spacing: 6) {
                    Text("Padding: \(Int(options.padding))px")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(value: $options.padding, in: 0...14, step: 1)
                        .frame(width: 100)
                }
            }
            .padding(.horizontal)
            .padding(.top, 12)

            if let errorText {
                ContentUnavailableView("Preview Failed", systemImage: "exclamationmark.triangle", description: Text(errorText))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let outcome {
                HStack(spacing: 14) {
                    imageCard(title: "Original", cgImage: outcome.originalImage)
                    imageCard(title: "Scrubbed Preview", cgImage: outcome.redactedImage)
                }
                .padding(.horizontal)

                HStack(spacing: 16) {
                    Label(
                        "Redacted \(outcome.redactedTotal): \(ScrubOutcome.formatCounts(outcome.redactedCounts))",
                        systemImage: "checkmark.shield"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Spacer()

                    if outcome.remainingTotal > 0 {
                        Label(
                            "Still detected on re-scan: \(ScrubOutcome.formatCounts(outcome.remainingCounts))",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                    } else {
                        Label("Re-scan clean (0 PII detected)", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 10)
            } else {
                ProgressView("Analyzing locally with Vision OCR…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func imageCard(title: String, cgImage: CGImage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .underPageBackgroundColor))
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(8)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08))
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("OCR can miss blurry/handwritten text, faces, signatures, and QR/barcodes.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            if isProcessing {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            }

            Menu("Scrub, File & Trash Original") {
                ForEach(model.allDestinations) { dest in
                    Button("→ \(dest.name)") {
                        guard let outcome else { return }
                        model.saveScrubbed(
                            source: item,
                            redactedImage: outcome.redactedImage,
                            filingFolder: dest.name,
                            trashOriginal: true
                        )
                    }
                }
            }
            .disabled(outcome == nil || isProcessing)

            Button("Save Copy") {
                guard let outcome else { return }
                model.saveScrubbed(source: item, redactedImage: outcome.redactedImage, trashOriginal: false)
            }
            .disabled(outcome == nil || isProcessing)

            Button("Save & Trash Original") {
                guard let outcome else { return }
                model.saveScrubbed(source: item, redactedImage: outcome.redactedImage, trashOriginal: true)
            }
            .buttonStyle(.borderedProminent)
            .disabled(outcome == nil || isProcessing)
        }
        .padding()
    }

    private func runPreview() async {
        isProcessing = true
        errorText = nil
        let url = item.url
        let opts = options
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try PIIScrubber.scrubPreview(url: url, options: opts)
            }.value
            if !Task.isCancelled {
                outcome = result
            }
        } catch {
            if !Task.isCancelled {
                errorText = error.localizedDescription
            }
        }
        isProcessing = false
    }
}
