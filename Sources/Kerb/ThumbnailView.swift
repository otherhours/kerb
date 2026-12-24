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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))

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
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isSelected ? 2.5 : 1)
            )

            // Keep metadata and badges below the image so they never obscure screenshot text.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.fileName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if let bucket = item.scan?.bucket {
                        BadgePill(text: bucket.label, tint: bucketTint(bucket))
                    }
                    if item.isScrubbedOutput {
                        BadgePill(text: "Scrubbed", tint: .green)
                    } else if let scan = item.scan, scan.hasPII {
                        BadgePill(text: "PII \(scan.totalPIICount)", tint: .orange)
                    }
                }
                HStack(spacing: 6) {
                    Text(Formatting.fileSize(item.fileSize))
                    if let scan = item.scan {
                        Text("·")
                        Text("\(scan.pixelWidth)×\(scan.pixelHeight)")
                    }
                    if item.isScreenCapture {
                        Text("·")
                        Label("Screenshot", systemImage: "camera.viewfinder")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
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
        // Bucket resolution so tiny slider nudges reuse cached thumbnails while large cards stay Retina-sharp.
        let target = Int(size * 2.4)
        let buckets = [512, 768, 1024, 1536, 2048, 2560]
        return buckets.first(where: { $0 >= target }) ?? 2560
    }

    private func bucketTint(_ bucket: ImageBucket) -> Color {
        switch bucket {
        case .receipt: return .teal
        case .statement: return .blue
        case .uiChat: return .secondary
        case .document: return .indigo
        case .image: return .gray
        }
    }
}

struct BadgePill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.90), in: Capsule())
    }
}
