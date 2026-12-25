import CoreGraphics
import KerbCore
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
            EditorialRule(opacity: 0.7)
            optionsBar
            EditorialRule(opacity: 0.7)
            previewArea
            EditorialRule(opacity: 0.7)
            footer
        }
        .background(EditorialPalette.canvasBase)
        .frame(minWidth: 960, minHeight: 620)
        .task(id: options) {
            await runPreview()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Scrub PII — \(item.fileName)")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Runs 100% locally via Apple Vision + NaturalLanguage. EXIF/GPS metadata is stripped on save.")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
            }
            Spacer()
            EditorialActionPill(title: "Close", compact: true) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var optionsBar: some View {
        HStack(spacing: 8) {
            EditorialTogglePill(
                title: "Order / conf. codes",
                isOn: $options.redactOrderCodes,
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "Dates",
                isOn: $options.includeDates,
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "Orgs",
                isOn: $options.redactOrgs,
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "URLs",
                isOn: $options.redactURLs,
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "Keep places",
                isOn: $options.keepPlaces,
                tint: AppTheme.emerald,
                textTint: EditorialPalette.emeraldText
            )
            Spacer()
            HStack(spacing: 8) {
                Text("Padding \(Int(options.padding))px")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                    .monospacedDigit()
                Slider(value: $options.padding, in: 0...14, step: 1)
                    .tint(EditorialPalette.emeraldBright)
                    .frame(width: 96)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(EditorialPalette.sidebarBase.opacity(0.55))
    }

    private var previewArea: some View {
        VStack(spacing: 12) {
            if let errorText {
                ContentUnavailableView("Preview Failed", systemImage: "exclamationmark.triangle", description: Text(errorText))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let outcome {
                HStack(spacing: 16) {
                    imageCard(title: "Original", cgImage: outcome.originalImage)
                    imageCard(title: "Scrubbed Preview", cgImage: outcome.redactedImage)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                HStack(spacing: 10) {
                    EditorialBadgePill(
                        text: "Redacted \(outcome.redactedTotal): \(ScrubOutcome.formatCounts(outcome.redactedCounts))",
                        tint: AppTheme.terracotta,
                        textColor: EditorialPalette.terracottaText
                    )

                    Spacer()

                    if outcome.remainingTotal > 0 {
                        EditorialBadgePill(
                            text: "Still detected: \(ScrubOutcome.formatCounts(outcome.remainingCounts))",
                            tint: AppTheme.terracotta,
                            textColor: EditorialPalette.terracottaText
                        )
                    } else {
                        EditorialBadgePill(
                            text: "Re-scan clean (0 PII)",
                            tint: AppTheme.emerald,
                            textColor: EditorialPalette.emeraldText
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            } else {
                ProgressView("Analyzing locally with Vision OCR…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func imageCard(title: String, cgImage: CGImage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(EditorialType.metaStrong)
                .foregroundStyle(EditorialPalette.mutedText)
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(EditorialPalette.mediaWell)
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(10)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(EditorialPalette.hairline, lineWidth: 0.75)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("OCR can miss blurry/handwritten text, faces, signatures, and QR/barcodes.")
                .font(EditorialType.meta)
                .foregroundStyle(EditorialPalette.mutedText)
            Spacer()
            if isProcessing {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            }

            EditorialActionPill(title: "Save Copy", disabled: outcome == nil || isProcessing) {
                guard let outcome else { return }
                model.saveScrubbed(source: item, redactedImage: outcome.redactedImage, trashOriginal: false)
            }

            EditorialActionPill(title: "Save & Trash Original", disabled: outcome == nil || isProcessing) {
                guard let outcome else { return }
                model.saveScrubbed(source: item, redactedImage: outcome.redactedImage, trashOriginal: true)
            }

            EditorialActionPill(
                title: "Save to Keep & Trash Original",
                icon: "checkmark.shield",
                tint: AppTheme.emerald,
                disabled: outcome == nil || isProcessing
            ) {
                guard let outcome else { return }
                model.saveScrubbed(
                    source: item,
                    redactedImage: outcome.redactedImage,
                    filingFolder: FilingDestination.keep.rawValue,
                    trashOriginal: true
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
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
