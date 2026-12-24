import CoreGraphics
import KerbCore
import SwiftUI

struct SweepSheetView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let candidates = model.throwawayCandidates
        let totalBytes = candidates.reduce(Int64(0)) { $0 + $1.fileSize }

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sweep Throwaway Screenshots")
                        .font(.title3.weight(.semibold))
                    Text("Only macOS screenshots classified as UI / Chat and untouched past the age limit. Receipts, statements, documents, downloads, unscanned, and skipped images are never included.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                Picker("Older than", selection: $model.throwawayAgeThreshold) {
                    ForEach(ThrowawayAgeThreshold.allCases) { threshold in
                        Text(threshold.label).tag(threshold)
                    }
                }
                .frame(width: 190)

                Spacer()

                Text("\(candidates.count) screenshot\(candidates.count == 1 ? "" : "s") · \(Formatting.fileSize(totalBytes))")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }

            if model.unscannedCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("\(model.unscannedCount.formatted()) image\(model.unscannedCount == 1 ? "" : "s") not yet OCR'd — Kerb won't sweep unscanned files.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Scan All") {
                        model.startFullBackgroundScan()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            if candidates.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.green)
                    Text("Nothing to sweep")
                        .font(.headline)
                    Text("No scanned UI / Chat screenshots are older than \(model.throwawayAgeThreshold.label).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(candidates) { item in
                            SweepCandidateRow(item: item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 180, maxHeight: 340)
            }

            Divider()

            HStack {
                Text("Moves files to macOS Trash (recoverable).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    model.sweepThrowaways(candidates)
                } label: {
                    Label(
                        candidates.isEmpty
                            ? "Move to Trash"
                            : "Move \(candidates.count) to Trash",
                        systemImage: "trash"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(candidates.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}

private struct SweepCandidateRow: View {
    let item: ImageItem
    @State private var thumb: CGImage?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                if let thumb {
                    Image(decorative: thumb, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "camera.viewfinder")
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 44, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08))
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(Formatting.date(item.createdAt))
                    Text("·")
                    Text(Formatting.fileSize(item.fileSize))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer()

            BadgePill(text: "UI / Chat", tint: .secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
        .task(id: item.url) {
            if let hit = ThumbnailCache.shared.cachedThumbnail(for: item.url, maxPixelSize: 128) {
                thumb = hit
                return
            }
            thumb = await ThumbnailCache.shared.loadThumbnail(for: item.url, maxPixelSize: 128)
        }
    }
}
