import AppKit
import CoreGraphics
import KerbCore
import SwiftUI
import UniformTypeIdentifiers

struct PDFScrubWindowView: View {
    @EnvironmentObject private var model: PDFScrubModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var layoutNS
    @State private var isDropTargeted = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topChromeBar

                Group {
                    if let info = model.documentInfo {
                        loadedContent(info: info)
                    } else {
                        emptyState
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(EditorialPalette.canvasBase)

            if isDropTargeted {
                EditorialDropOverlay(
                    icon: "doc.viewfinder",
                    title: "Drop PDF to scrub PII locally",
                    subtitle: "Flattened to redacted pixels · metadata & text layers stripped"
                )
            }

            if let toast = model.toastMessage {
                EditorialToast(message: toast)
                    .padding(.bottom, 74)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .animation(editorialMotion(.spring(duration: 0.28), reduceMotion: reduceMotion), value: model.toastMessage)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handlePDFDrop(providers)
        }
        .alert(
            "PDF Scrubber Error",
            isPresented: Binding(
                get: { model.lastError != nil },
                set: { if !$0 { model.lastError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            model.stepPage(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            model.stepPage(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            model.stepPage(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            model.stepPage(by: 1)
            return .handled
        }
    }

    // MARK: - Integrated Top Chrome Bar (matching Pica)

    private var topChromeBar: some View {
        HStack(spacing: 12) {
            Spacer().frame(width: 62)

            HStack(alignment: .center, spacing: 5) {
                Text("pii scrubber")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .tracking(-0.4)
                    .foregroundStyle(.primary)
                Circle()
                    .fill(EditorialPalette.terracottaBright)
                    .frame(width: 5, height: 5)
                    .offset(y: 1.5)
                    .accessibilityHidden(true)
            }
            .fixedSize()

            if let info = model.documentInfo {
                Rectangle()
                    .fill(EditorialPalette.hairline)
                    .frame(width: 1, height: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(info.url.lastPathComponent)
                        .font(EditorialType.rowTitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text("\(info.pageCount) \(info.pageCount == 1 ? "page" : "pages")")
                        EditorialDot()
                        Text(Formatting.fileSize(info.fileSize))
                        if !info.metadataKeys.isEmpty {
                            EditorialDot()
                            Text("Strips \(info.metadataKeys.joined(separator: ", "))")
                                .foregroundStyle(EditorialPalette.terracottaText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else {
                            EditorialDot()
                            Text("No source metadata")
                        }
                    }
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                }

                Spacer(minLength: 8)

                EditorialSlidingTabs(
                    options: PDFPreviewLayout.allCases,
                    selection: $model.previewLayout,
                    label: { $0.label },
                    namespace: layoutNS,
                    idPrefix: "pdfLayout",
                    horizontalPadding: 11,
                    verticalPadding: 4.5
                )

                EditorialMenuPill(label: model.dpi.label) {
                    ForEach(PDFRenderDPI.allCases) { dpi in
                        Button {
                            model.changeDPI(dpi)
                        } label: {
                            HStack {
                                Text(dpi.label)
                                if model.dpi == dpi { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                .help("Rasterization resolution for OCR and exported PDF")

                EditorialCircleIconButton(
                    symbol: "arrow.clockwise",
                    disabled: model.isScanning || model.isExporting,
                    helpText: "Rescan PDF"
                ) {
                    model.rescan()
                }

                EditorialActionPill(title: "Open…", compact: true, disabled: model.isExporting) {
                    model.pickPDF()
                }

                EditorialCircleIconButton(
                    symbol: "xmark",
                    disabled: model.isExporting,
                    helpText: "Close PDF"
                ) {
                    model.clearDocument()
                }
            } else {
                Spacer()
                EditorialOfflineBadge(label: "Offline · Local Only")
                    .fixedSize()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(EditorialPalette.canvasBase.opacity(0.90))
        .overlay(alignment: .bottom) {
            EditorialRule(opacity: 0.7)
        }
    }

    // MARK: - Empty Drop State

    private var emptyState: some View {
        ZStack {
            EditorialCanvas(
                primaryGlow: AppTheme.terracotta,
                secondaryGlow: AppTheme.emerald,
                glowX: 0.5
            )

            VStack(spacing: 22) {
                EditorialIconTile(symbol: "doc.viewfinder", tint: EditorialPalette.terracottaText, size: 68)

                VStack(spacing: 8) {
                    Text("Drop a PDF to scrub PII.")
                        .font(.system(size: EditorialType.heroTitle, weight: .semibold, design: .rounded))
                        .tracking(-0.6)
                    Text("Every page is scanned offline with Apple Vision & NaturalLanguage, flattened to redacted pixels,\nand rebuilt into a clean PDF with zero hidden text, annotations, or metadata.")
                        .font(.system(size: 14))
                        .foregroundStyle(EditorialPalette.mutedText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }

                EditorialActionPill(
                    title: "Open PDF…",
                    icon: "doc.badge.plus",
                    tint: AppTheme.emerald
                ) {
                    model.pickPDF()
                }
                .padding(.top, 2)

                HStack(spacing: 14) {
                    Label("Flattened pixels", systemImage: "square.stack.3d.down.right")
                    EditorialDot()
                    Label("Metadata stripped", systemImage: "shield.slash")
                    EditorialDot()
                    Label("Drag-to-redact boxes", systemImage: "rectangle.dashed")
                }
                .font(EditorialType.meta)
                .foregroundStyle(EditorialPalette.mutedText)
                .padding(.top, 6)
            }
            .padding(44)
        }
    }

    // MARK: - Loaded Workspace

    private func loadedContent(info: PDFDocumentInfo) -> some View {
        VStack(spacing: 0) {
            optionsBar
            EditorialRule(opacity: 0.7)
            HStack(spacing: 0) {
                if info.pageCount > 1 {
                    pageSidebar(pageCount: info.pageCount)
                    Rectangle()
                        .fill(EditorialPalette.hairline)
                        .frame(width: 1)
                }
                previewWorkspace(pageCount: info.pageCount)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            EditorialRule(opacity: 0.7)
            footerBar
        }
    }

    private var optionsBar: some View {
        HStack(spacing: 8) {
            EditorialTogglePill(
                title: "Order / conf. codes",
                isOn: Binding(
                    get: { model.options.redactOrderCodes },
                    set: { model.options.redactOrderCodes = $0; model.detectionOptionsDidChange() }
                ),
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "Dates",
                isOn: Binding(
                    get: { model.options.includeDates },
                    set: { model.options.includeDates = $0; model.detectionOptionsDidChange() }
                ),
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "Orgs",
                isOn: Binding(
                    get: { model.options.redactOrgs },
                    set: { model.options.redactOrgs = $0; model.detectionOptionsDidChange() }
                ),
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "URLs",
                isOn: Binding(
                    get: { model.options.redactURLs },
                    set: { model.options.redactURLs = $0; model.detectionOptionsDidChange() }
                ),
                tint: AppTheme.terracotta,
                textTint: EditorialPalette.terracottaText
            )
            EditorialTogglePill(
                title: "Keep places",
                isOn: Binding(
                    get: { model.options.keepPlaces },
                    set: { model.options.keepPlaces = $0; model.detectionOptionsDidChange() }
                ),
                tint: AppTheme.emerald,
                textTint: EditorialPalette.emeraldText
            )

            Spacer()

            HStack(spacing: 8) {
                Text("Padding \(Int(model.options.padding))px")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                    .monospacedDigit()
                Slider(value: $model.options.padding, in: 0...14, step: 1)
                    .tint(EditorialPalette.emeraldBright)
                    .frame(width: 96)
                    .onChange(of: model.options.padding) { _, _ in model.paddingDidChange() }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(EditorialPalette.sidebarBase.opacity(0.55))
    }

    // MARK: - Page Thumbnail Rail

    private func pageSidebar(pageCount: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        pageThumbnailCell(index: index)
                            .id(index)
                    }
                }
                .padding(12)
            }
            .onChange(of: model.selectedPageIndex) { _, newIndex in
                withAnimation(editorialMotion(.easeInOut(duration: 0.15), reduceMotion: reduceMotion)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
        }
        .frame(width: 152)
        .background(EditorialPalette.sidebarBase)
    }

    private func pageThumbnailCell(index: Int) -> some View {
        let isSelected = model.selectedPageIndex == index
        let page = model.pages.indices.contains(index) ? model.pages[index] : nil

        return Button {
            model.selectPage(index)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 112, height: 142)
                        .overlay {
                            if let thumb = page?.thumbnail {
                                Image(decorative: thumb, scale: 1.0)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .padding(3)
                            } else {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isSelected ? EditorialPalette.emeraldBright : EditorialPalette.hairline,
                                    lineWidth: isSelected ? 2 : 0.75
                                )
                        )

                    if let page {
                        pageBadge(page: page)
                            .padding(5)
                    }
                }

                HStack(spacing: 4) {
                    Text("Page \(index + 1)")
                        .font(EditorialType.meta.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : EditorialPalette.mutedText)
                    if let page, page.totalRedactedCount > 0 {
                        Text("· \(page.totalRedactedCount)")
                            .font(EditorialType.meta)
                            .foregroundStyle(EditorialPalette.mutedText)
                            .monospacedDigit()
                    }
                }
            }
            .padding(6)
            .background(
                isSelected ? EditorialPalette.subtleFill.opacity(1.8) : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? EditorialPalette.hairline : .clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func pageBadge(page: PDFPageScanResult) -> some View {
        if page.remainingTotal > 0 {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(EditorialPalette.terracottaText)
                .padding(4)
                .background(EditorialPalette.elevatedSurface, in: Circle())
                .overlay(Circle().strokeBorder(EditorialPalette.hairline, lineWidth: 0.6))
        } else if page.totalRedactedCount > 0 {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 11))
                .foregroundStyle(EditorialPalette.emeraldText)
                .padding(4)
                .background(EditorialPalette.elevatedSurface, in: Circle())
                .overlay(Circle().strokeBorder(EditorialPalette.hairline, lineWidth: 0.6))
        }
    }

    // MARK: - Preview Workspace

    private func previewWorkspace(pageCount: Int) -> some View {
        VStack(spacing: 12) {
            pageStatusBar(pageCount: pageCount)

            if let original = model.activeOriginalImage,
               let redacted = model.activeRedactedImage {
                Group {
                    switch model.previewLayout {
                    case .sideBySide:
                        HStack(spacing: 16) {
                            imagePane(title: "Original", cgImage: original, interactive: false)
                            imagePane(
                                title: model.drawModeEnabled ? "Scrubbed Preview · drag to redact" : "Scrubbed Preview",
                                cgImage: redacted,
                                interactive: model.drawModeEnabled
                            )
                        }
                    case .scrubbedOnly:
                        imagePane(
                            title: model.drawModeEnabled ? "Scrubbed Preview · drag to redact" : "Scrubbed Preview",
                            cgImage: redacted,
                            interactive: model.drawModeEnabled
                        )
                    case .originalOnly:
                        imagePane(title: "Original", cgImage: original, interactive: false)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
            } else if model.isScanning || model.isLoadingActivePage {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(model.isScanning
                         ? "Scanning page \(min(model.scanCompletedPages + 1, max(1, model.scanTotalPages))) of \(model.scanTotalPages)…"
                         : "Rendering page…")
                        .font(EditorialType.body)
                        .foregroundStyle(EditorialPalette.mutedText)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No Preview", systemImage: "doc", description: Text("Select a scanned page to inspect."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EditorialPalette.canvasBase)
    }

    private func pageStatusBar(pageCount: Int) -> some View {
        HStack(spacing: 10) {
            if pageCount > 1 {
                HStack(spacing: 6) {
                    EditorialCircleIconButton(
                        symbol: "chevron.left",
                        disabled: model.selectedPageIndex == 0,
                        helpText: "Previous page (←)"
                    ) {
                        model.stepPage(by: -1)
                    }

                    Text("\(model.selectedPageIndex + 1) / \(pageCount)")
                        .font(EditorialType.control)
                        .monospacedDigit()
                        .frame(minWidth: 44)

                    EditorialCircleIconButton(
                        symbol: "chevron.right",
                        disabled: model.selectedPageIndex >= pageCount - 1,
                        helpText: "Next page (→)"
                    ) {
                        model.stepPage(by: 1)
                    }
                }

                Rectangle()
                    .fill(EditorialPalette.hairline)
                    .frame(width: 1, height: 16)
            }

            if let page = model.currentPage {
                if page.totalRedactedCount > 0 {
                    EditorialBadgePill(
                        text: "Redacted \(page.totalRedactedCount): \(ScrubOutcome.formatCounts(page.allCounts))",
                        tint: AppTheme.terracotta,
                        textColor: EditorialPalette.terracottaText
                    )
                } else {
                    Text("No PII detected on this page")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                }

                if page.remainingTotal > 0 {
                    EditorialBadgePill(
                        text: "Re-scan: \(ScrubOutcome.formatCounts(page.remainingCounts))",
                        tint: AppTheme.terracotta,
                        textColor: EditorialPalette.terracottaText
                    )
                } else {
                    EditorialBadgePill(
                        text: "Re-scan clean",
                        tint: AppTheme.emerald,
                        textColor: EditorialPalette.emeraldText
                    )
                }
            }

            Spacer(minLength: 4)

            EditorialTogglePill(
                title: "Draw Box",
                icon: "rectangle.dashed",
                isOn: $model.drawModeEnabled,
                tint: AppTheme.slate,
                textTint: EditorialPalette.slateBright
            )
            .help("Click and drag on the scrubbed preview to add a manual redaction box")

            EditorialActionPill(
                title: "Undo Box",
                compact: true,
                disabled: !model.currentPageCanUndoBox
            ) {
                model.undoLastManualBox()
            }

            if let page = model.currentPage, !page.manualRects.isEmpty {
                Button("Clear (\(page.manualRects.count))") {
                    model.clearManualBoxesOnCurrentPage()
                }
                .buttonStyle(.plain)
                .font(EditorialType.controlRegular)
                .foregroundStyle(EditorialPalette.mutedText)
            }
        }
        .padding(.horizontal, 18)
    }

    private func imagePane(title: String, cgImage: CGImage, interactive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(EditorialType.metaStrong)
                .foregroundStyle(EditorialPalette.mutedText)

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(EditorialPalette.mediaWell)

                if interactive {
                    RedactableImageCanvas(cgImage: cgImage) { normalizedRect in
                        model.addManualBox(normalizedRect)
                    }
                } else {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(10)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(EditorialPalette.hairline, lineWidth: 0.75)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 12) {
            if model.isScanning {
                HStack(spacing: 10) {
                    ProgressView(value: Double(model.scanCompletedPages), total: Double(max(1, model.scanTotalPages)))
                        .tint(EditorialPalette.emeraldBright)
                        .frame(width: 140)
                    Text("Scanning page \(min(model.scanCompletedPages + 1, max(1, model.scanTotalPages))) of \(model.scanTotalPages)…")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                        .monospacedDigit()
                }
            } else if model.isExporting {
                HStack(spacing: 10) {
                    ProgressView(value: Double(model.exportCompletedPages), total: Double(max(1, model.exportTotalPages)))
                        .tint(EditorialPalette.emeraldBright)
                        .frame(width: 140)
                    Text("Exporting page \(min(model.exportCompletedPages + 1, max(1, model.exportTotalPages))) of \(model.exportTotalPages)…")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                        .monospacedDigit()
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("\(model.totalRedactedCount) redacted")
                            .font(EditorialType.control)
                            .monospacedDigit()
                        if model.totalManualBoxes > 0 {
                            EditorialDot()
                            Text("\(model.totalManualBoxes) manual")
                                .font(EditorialType.meta)
                                .foregroundStyle(EditorialPalette.mutedText)
                        }
                        if model.totalRemainingCount > 0 {
                            EditorialDot()
                            Text("\(model.totalRemainingCount) flagged on re-scan")
                                .font(EditorialType.metaStrong)
                                .foregroundStyle(EditorialPalette.terracottaText)
                        }
                    }
                    Text("Flattens pages into pixels and strips text layers, annotations, form fields, and metadata. Always inspect visually before sharing.")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                }
            }

            Spacer(minLength: 8)

            if model.lastSavedURL != nil {
                EditorialActionPill(title: "Reveal Saved", icon: "arrow.up.right.square", disabled: model.isExporting) {
                    model.revealLastSaved()
                }
            }

            EditorialActionPill(
                title: "Save Scrubbed PDF…",
                icon: "checkmark.shield",
                tint: AppTheme.emerald,
                disabled: model.pages.isEmpty || model.isScanning || model.isExporting
            ) {
                model.exportPDF()
            }
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(EditorialPalette.canvasBase.opacity(0.92))
    }

    // MARK: - Drop Handling

    private func handlePDFDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        for provider in fileProviders {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                guard let urlData = data as? Data,
                      let url = URL(dataRepresentation: urlData, relativeTo: nil) else { return }
                Task { @MainActor in
                    model.loadPDF(url: url)
                }
            }
        }
        return true
    }
}

// MARK: - Drag-to-Redact Canvas

private struct RedactableImageCanvas: View {
    let cgImage: CGImage
    let onAddBox: (CGRect) -> Void

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var isHovering = false

    var body: some View {
        GeometryReader { geo in
            let insetBounds = CGRect(origin: .zero, size: geo.size).insetBy(dx: 10, dy: 10)
            let fitted = aspectFitRect(
                imageSize: CGSize(width: cgImage.width, height: cgImage.height),
                in: insetBounds
            )

            ZStack(alignment: .topLeading) {
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .frame(width: fitted.width, height: fitted.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .position(x: fitted.midX, y: fitted.midY)

                if let activeRect = currentSelectionRect(clampedTo: fitted) {
                    Rectangle()
                        .fill(Color.black.opacity(0.68))
                        .overlay(
                            Rectangle()
                                .strokeBorder(EditorialPalette.terracottaBright, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        )
                        .frame(width: activeRect.width, height: activeRect.height)
                        .position(x: activeRect.midX, y: activeRect.midY)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        let start = clamp(value.startLocation, to: fitted)
                        let current = clamp(value.location, to: fitted)
                        dragStart = start
                        dragCurrent = current
                    }
                    .onEnded { value in
                        let start = clamp(value.startLocation, to: fitted)
                        let current = clamp(value.location, to: fitted)
                        dragStart = nil
                        dragCurrent = nil

                        guard fitted.width > 0, fitted.height > 0 else { return }
                        let minX = min(start.x, current.x)
                        let maxX = max(start.x, current.x)
                        let minY = min(start.y, current.y)
                        let maxY = max(start.y, current.y)
                        let width = maxX - minX
                        let height = maxY - minY
                        guard width >= 4, height >= 4 else { return }

                        // Convert top-left SwiftUI coords into bottom-left normalized CGImage coords.
                        let normX = (minX - fitted.minX) / fitted.width
                        let normW = width / fitted.width
                        let normY = 1.0 - ((maxY - fitted.minY) / fitted.height)
                        let normH = height / fitted.height
                        onAddBox(CGRect(x: normX, y: normY, width: normW, height: normH))
                    }
            )
            .onHover { hovering in
                if hovering && !isHovering {
                    isHovering = true
                    NSCursor.crosshair.push()
                } else if !hovering && isHovering {
                    isHovering = false
                    NSCursor.pop()
                }
            }
            .onDisappear {
                if isHovering {
                    isHovering = false
                    NSCursor.pop()
                }
            }
        }
    }

    private func currentSelectionRect(clampedTo fitted: CGRect) -> CGRect? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        let s = clamp(start, to: fitted)
        let c = clamp(current, to: fitted)
        let rect = CGRect(
            x: min(s.x, c.x),
            y: min(s.y, c.y),
            width: abs(c.x - s.x),
            height: abs(c.y - s.y)
        )
        return rect.width > 1 && rect.height > 1 ? rect : nil
    }

    private func clamp(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }

    private func aspectFitRect(imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: bounds.midX - w * 0.5,
            y: bounds.midY - h * 0.5,
            width: w,
            height: h
        )
    }
}
