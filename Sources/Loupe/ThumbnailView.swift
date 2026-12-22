import CoreGraphics
import LoupeCore
import SwiftUI

struct ThumbnailCellView: View {
    let item: ImageItem
    let size: Double
    let isSelected: Bool

    @State private var image: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))

                if let cg = image {
                    Image(decorative: cg, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(6)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }

                VStack {
                    HStack(spacing: 4) {
                        if let bucket = item.scan?.bucket {
                            BadgePill(text: bucket.label, tint: bucketTint(bucket))
                        }
                        Spacer()
                        if item.isScrubbedOutput {
                            BadgePill(text: "Scrubbed", tint: .green)
                        } else if let scan = item.scan, scan.hasPII {
                            BadgePill(text: "PII \(scan.totalPIICount)", tint: .orange)
                        }
                    }
                    .padding(8)
                    Spacer()
                }
            }
            .frame(height: size * 0.72)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 2.5 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(Formatting.fileSize(item.fileSize))
                    if let scan = item.scan {
                        Text("·")
                        Text("\(scan.pixelWidth)×\(scan.pixelHeight)")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .task(id: "\(item.url.path)::\(Int(size))") {
            let maxPx = max(320, Int(size * 2.2))
            if let hit = ThumbnailCache.shared.cachedThumbnail(for: item.url, maxPixelSize: maxPx) {
                self.image = hit
                return
            }
            let url = item.url
            let loaded = await Task.detached(priority: .userInitiated) {
                ThumbnailCache.shared.thumbnail(for: url, maxPixelSize: maxPx)
            }.value
            self.image = loaded
        }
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
            .background(tint.opacity(0.88), in: Capsule())
    }
}
