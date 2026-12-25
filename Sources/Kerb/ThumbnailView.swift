import CoreGraphics
import KerbCore
import SwiftUI

struct ThumbnailCellView: View {
    let item: ImageItem
    let size: Double
    let isSelected: Bool
    var singleColumn: Bool = false
    var onRequestOCR: (() -> Void)?
    var onCancelOCR: (() -> Void)?

    @State private var image: CGImage?
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(EditorialPalette.mediaWell)

                if let cg = image {
                    Image(decorative: cg, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: singleColumn ? nil : cardHeight)
            .frame(maxHeight: singleColumn ? 900 : nil)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? EditorialPalette.emeraldBright
                            : (isHovered ? EditorialPalette.mutedText.opacity(0.35) : EditorialPalette.hairline),
                        lineWidth: isSelected ? 2 : 0.75
                    )
            )

            // Keep metadata and badges below the image so they never obscure screenshot text.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.fileName)
                        .font(EditorialType.control)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if let bucket = item.scan?.bucket {
                        let accent = EditorialPalette.bucketAccent(bucket)
                        EditorialBadgePill(text: bucket.label, tint: accent.bg, textColor: accent.text)
                    }
                    if item.isScrubbedOutput {
                        EditorialBadgePill(text: "Scrubbed", tint: AppTheme.emerald, textColor: EditorialPalette.emeraldText)
                    } else if let scan = item.scan, scan.hasPII {
                        EditorialBadgePill(text: "PII \(scan.totalPIICount)", tint: AppTheme.terracotta, textColor: EditorialPalette.terracottaText)
                    }
                }
                HStack(spacing: 6) {
                    Text(Formatting.fileSize(item.fileSize))
                    if let scan = item.scan {
                        EditorialDot()
                        Text("\(scan.pixelWidth)×\(scan.pixelHeight)")
                    }
                    if item.isScreenCapture {
                        EditorialDot()
                        Label("Screenshot", systemImage: "camera.viewfinder")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .font(EditorialType.meta)
                .foregroundStyle(EditorialPalette.mutedText)
                .monospacedDigit()
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .task(id: "\(item.url.path)::\(requestedPixelSize)") {
            let maxPx = requestedPixelSize
            if let hit = ThumbnailCache.shared.cachedThumbnail(for: item.url, maxPixelSize: maxPx) {
                self.image = hit
                return
            }
            let loaded = await ThumbnailCache.shared.loadThumbnail(for: item.url, maxPixelSize: maxPx)
            guard !Task.isCancelled else { return }
            self.image = loaded
        }
        .task(id: item.url) {
            guard item.scan == nil, let onRequestOCR else { return }
            // Short dwell avoids triggering Vision OCR for tiles flashed past during fast scrolling.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            onRequestOCR()
        }
        .onDisappear {
            onCancelOCR?()
        }
    }

    private var cardHeight: CGFloat {
        if let scan = item.scan, scan.pixelWidth > 0, scan.pixelHeight > 0 {
            let aspect = CGFloat(scan.pixelHeight) / CGFloat(scan.pixelWidth)
            let ideal = CGFloat(size) * aspect
            return min(max(ideal, 120), CGFloat(size) * 0.85)
        }
        return CGFloat(size) * 0.62
    }

    private var requestedPixelSize: Int {
        let target = Int(size * 2.4)
        let buckets = [512, 768, 1024, 1536, 2048, 2560]
        return buckets.first(where: { $0 >= target }) ?? 2560
    }
}
