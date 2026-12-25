import CoreGraphics
import KerbCore
import SwiftUI

struct SweepSheetView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let candidates = model.throwawayCandidates
        let totalBytes = candidates.reduce(Int64(0)) { $0 + $1.fileSize }

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sweep Throwaway Screenshots")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                    Text("Only macOS screenshots classified as UI / Chat and untouched past the age limit. Receipts, statements, documents, downloads, unscanned, and skipped images are never included.")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                EditorialCircleIconButton(symbol: "xmark", helpText: "Close") {
                    dismiss()
                }
            }

            HStack(spacing: 12) {
                Text("Older than")
                    .font(EditorialType.metaStrong)
                    .foregroundStyle(EditorialPalette.mutedText)
                EditorialMenuPill(label: model.throwawayAgeThreshold.label) {
                    ForEach(ThrowawayAgeThreshold.allCases) { threshold in
                        Button {
                            model.throwawayAgeThreshold = threshold
                        } label: {
                            HStack {
                                Text(threshold.label)
                                if model.throwawayAgeThreshold == threshold { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }

                Spacer()

                Text("\(candidates.count) screenshot\(candidates.count == 1 ? "" : "s") · \(Formatting.fileSize(totalBytes))")
                    .font(EditorialType.control)
                    .monospacedDigit()
            }

            if model.unscannedCount > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(EditorialPalette.mutedText)
                    Text("\(model.unscannedCount.formatted()) image\(model.unscannedCount == 1 ? "" : "s") not yet OCR'd — Kerb won't sweep unscanned files.")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                    Spacer()
                    EditorialActionPill(title: "Scan All", compact: true) {
                        model.startFullBackgroundScan()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(EditorialPalette.subtleFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(EditorialPalette.hairline, lineWidth: 0.75))
            }

            EditorialRule()

            if candidates.isEmpty {
                VStack(spacing: 10) {
                    EditorialIconTile(symbol: "checkmark", tint: EditorialPalette.emeraldText, size: 52)
                    Text("Nothing to sweep")
                        .font(EditorialType.sectionTitle)
                    Text("No scanned UI / Chat screenshots are older than \(model.throwawayAgeThreshold.label).")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(candidates) { item in
                            SweepCandidateRow(item: item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 180, maxHeight: 330)
            }

            EditorialRule()

            HStack {
                Text("Moves files to macOS Trash (recoverable).")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                Spacer()
                EditorialActionPill(title: "Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                EditorialActionPill(
                    title: candidates.isEmpty ? "Move to Trash" : "Move \(candidates.count) to Trash",
                    icon: "trash",
                    tint: AppTheme.terracotta,
                    disabled: candidates.isEmpty
                ) {
                    model.sweepThrowaways(candidates)
                }
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(EditorialPalette.canvasBase)
    }
}

private struct SweepCandidateRow: View {
    let item: ImageItem
    @State private var thumb: CGImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(EditorialPalette.mediaWell)
                if let thumb {
                    Image(decorative: thumb, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 13))
                        .foregroundStyle(EditorialPalette.mutedText.opacity(0.6))
                }
            }
            .frame(width: 46, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(EditorialPalette.hairline, lineWidth: 0.6)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(EditorialType.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(Formatting.date(item.createdAt))
                    EditorialDot()
                    Text(Formatting.fileSize(item.fileSize))
                }
                .font(EditorialType.meta)
                .foregroundStyle(EditorialPalette.mutedText)
                .monospacedDigit()
            }

            Spacer()

            EditorialBadgePill(text: "UI / Chat")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(EditorialPalette.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task(id: item.url) {
            if let hit = ThumbnailCache.shared.cachedThumbnail(for: item.url, maxPixelSize: 128) {
                thumb = hit
                return
            }
            thumb = await ThumbnailCache.shared.loadThumbnail(for: item.url, maxPixelSize: 128)
        }
    }
}
