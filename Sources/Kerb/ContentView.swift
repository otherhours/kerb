import AppKit
import CoreGraphics
import KerbCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var pdfScrubModel: PDFScrubModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var navNS
    @Namespace private var modeNS
    @FocusState private var isSearchFocused: Bool

    @State private var sidebarWidth: CGFloat = 228
    @State private var dragStartWidth: CGFloat? = nil
    @State private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            if model.showSidebar {
                editorialSidebar
                    .frame(width: sidebarWidth)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Sidebar navigation")

                // Resizable hairline divider (200–300pt) matching Pica
                Rectangle()
                    .fill(EditorialPalette.hairline)
                    .frame(width: 1)
                    .padding(.horizontal, 2)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let base = dragStartWidth ?? sidebarWidth
                                if dragStartWidth == nil { dragStartWidth = sidebarWidth }
                                sidebarWidth = min(300, max(200, base + value.translation.width))
                            }
                            .onEnded { _ in
                                dragStartWidth = nil
                            }
                    )
                    .ignoresSafeArea()
                    .padding(.horizontal, -2)
            }

            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    topChromeBar

                    mainArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(EditorialPalette.canvasBase)

                if isDropTargeted {
                    EditorialDropOverlay(
                        icon: "tray.and.arrow.down.fill",
                        title: "Drop folders or a PDF to open locally",
                        subtitle: "Processed offline · nothing leaves this Mac"
                    )
                }

                if let toast = model.toastMessage {
                    EditorialToast(message: toast)
                        .padding(.bottom, model.viewMode == .queue && !model.folders.isEmpty ? 76 : 22)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(editorialMotion(.spring(duration: 0.28), reduceMotion: reduceMotion), value: model.toastMessage)
        }
        .animation(editorialMotion(.spring(duration: 0.24, bounce: 0.1), reduceMotion: reduceMotion), value: model.showSidebar)
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $model.scrubSheetItem) { item in
            ScrubSheetView(item: item)
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showSweepSheet) {
            SweepSheetView()
                .environmentObject(model)
        }
        .alert(
            "Action Failed",
            isPresented: Binding(
                get: { model.lastError != nil },
                set: { if !$0 { model.lastError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFolderDrop(providers)
        }
    }

    // MARK: - Editorial Sidebar (matching Pica)

    private var editorialSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 36)

            // SF Pro Rounded lowercase wordmark with terracotta dot
            HStack(alignment: .center, spacing: 5.5) {
                Text("kerb")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .tracking(-0.5)
                    .foregroundStyle(.primary)
                Circle()
                    .fill(EditorialPalette.terracottaBright)
                    .frame(width: 5.5, height: 5.5)
                    .offset(y: 2)
                    .accessibilityHidden(true)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Kerb")

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 2) {
                        ForEach(SidebarFilter.allCases) { f in
                            SidebarFilterRow(
                                filter: f,
                                count: model.count(for: f),
                                isSelected: model.filter == f,
                                namespace: navNS
                            ) {
                                withAnimation(editorialMotion(.spring(duration: 0.24, bounce: 0.14), reduceMotion: reduceMotion)) {
                                    model.filter = f
                                }
                            }
                        }
                    }

                    EditorialRule(opacity: 0.55)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 12)

                    sidebarSectionHeader("Tools")
                    SidebarToolRow(
                        title: "PII Scrubber",
                        systemImage: "doc.viewfinder",
                        trailingSystemImage: "arrow.up.forward.square",
                        tint: EditorialPalette.terracottaText,
                        helpText: "Open dedicated PDF PII Scrubber window (⇧⌘P)"
                    ) {
                        openWindow(id: "pii-scrubber")
                    }

                    EditorialRule(opacity: 0.55)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 12)

                    HStack {
                        sidebarSectionHeader("Folders")
                        Spacer()
                        Button {
                            model.pickFolders()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(EditorialPalette.mutedText)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(EditorialPalette.subtleFill))
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 8)
                        .help("Add folder (⌘O)")
                        .accessibilityLabel("Add folder")
                    }

                    if model.folders.isEmpty {
                        Text("No folders added yet.")
                            .font(EditorialType.meta)
                            .foregroundStyle(EditorialPalette.mutedText.opacity(0.8))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 2) {
                            ForEach(model.folders, id: \.self) { url in
                                HStack(spacing: 8) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(EditorialPalette.mutedText)
                                        .frame(width: 16)
                                    Text(url.lastPathComponent)
                                        .font(EditorialType.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(url.path)
                                    Spacer()
                                    Button {
                                        model.removeFolder(url)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(EditorialPalette.mutedText.opacity(0.7))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove \(url.lastPathComponent)")
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(EditorialPalette.hoverFill)
                                )
                            }
                        }
                        .padding(.top, 2)
                    }

                    EditorialRule(opacity: 0.55)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 12)

                    sidebarSectionHeader("Keep & Skip")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Keep in")
                                .font(EditorialType.meta)
                                .foregroundStyle(EditorialPalette.mutedText)
                            Spacer()
                            Button(model.customArchiveRoot.map { "\($0.lastPathComponent)/Keep" } ?? "Source/Keep") {
                                model.pickArchiveRoot()
                            }
                            .buttonStyle(.plain)
                            .font(EditorialType.metaStrong)
                            .foregroundStyle(EditorialPalette.emeraldText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            if model.customArchiveRoot != nil {
                                Button {
                                    model.clearArchiveRoot()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(EditorialPalette.mutedText)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        sidebarCheckbox("Include subfolders", isOn: $model.includeSubfolders) {
                            model.reload()
                        }

                        if model.includeSubfolders {
                            sidebarCheckbox("Skip dev/build folders", isOn: $model.pruneDevDirectories) {
                                model.reload()
                            }
                            .padding(.leading, 18)
                            .help("Skip node_modules, target, dist, build, DerivedData, Pods, vendor, venv, and similar folders.")
                        }

                        sidebarCheckbox("Hide .scrubbed files", isOn: $model.hideScrubbed) {
                            model.reload()
                        }

                        if model.totalSkippedInLoadedFolders > 0 {
                            Button("Reset \(model.totalSkippedInLoadedFolders) Skipped") {
                                model.resetAllSkipped()
                            }
                            .buttonStyle(.plain)
                            .font(EditorialType.metaStrong)
                            .foregroundStyle(EditorialPalette.terracottaText)
                            .padding(.top, 2)
                        }

                        sidebarScanStatus
                    }
                    .padding(.horizontal, 11)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }

            EditorialOfflineBadge()
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
                .padding(.top, 6)
        }
        .background(EditorialPalette.sidebarBase.ignoresSafeArea())
    }

    private func sidebarSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(EditorialType.metaStrong)
            .foregroundStyle(EditorialPalette.mutedText.opacity(0.75))
            .padding(.horizontal, 11)
            .padding(.bottom, 4)
    }

    private func sidebarCheckbox(_ title: String, isOn: Binding<Bool>, onChange: @escaping () -> Void) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            onChange()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isOn.wrappedValue ? EditorialPalette.emeraldBright : EditorialPalette.mutedText.opacity(0.75))
                Text(title)
                    .font(EditorialType.meta)
                    .foregroundStyle(isOn.wrappedValue ? .primary : EditorialPalette.mutedText)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? [.isSelected] : [])
    }

    // MARK: - Sidebar Scan Status

    @ViewBuilder
    private var sidebarScanStatus: some View {
        if model.isDiscovering {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Scanning folders…")
                        .font(EditorialType.metaStrong)
                    Spacer()
                    Button("Stop") { model.stopDiscovery() }
                        .buttonStyle(.plain)
                        .font(EditorialType.metaStrong)
                        .foregroundStyle(EditorialPalette.terracottaText)
                }
                Text(discoverySummaryText)
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                    .monospacedDigit()
            }
            .padding(.top, 6)
        } else if model.isScanning {
            VStack(alignment: .leading, spacing: 5) {
                ProgressView(value: Double(model.scannedCount), total: Double(max(1, model.scanTotal)))
                    .tint(EditorialPalette.emeraldBright)
                HStack {
                    Text("OCR \(model.scannedCount)/\(model.scanTotal)…")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                        .monospacedDigit()
                    Spacer()
                    Button("Pause") { model.pauseBackgroundScan() }
                        .buttonStyle(.plain)
                        .font(EditorialType.metaStrong)
                        .foregroundStyle(EditorialPalette.terracottaText)
                }
            }
            .padding(.top, 6)
        } else if model.isScanPaused && model.unscannedCount > 0 {
            VStack(alignment: .leading, spacing: 5) {
                ProgressView(value: Double(model.scannedCount), total: Double(max(1, model.scanTotal)))
                    .tint(EditorialPalette.mutedText)
                HStack {
                    Text("Paused \(model.scannedCount)/\(model.scanTotal)")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText)
                        .monospacedDigit()
                    Spacer()
                    Button("Resume") { model.resumeBackgroundScan() }
                        .buttonStyle(.plain)
                        .font(EditorialType.metaStrong)
                        .foregroundStyle(EditorialPalette.emeraldText)
                }
            }
            .padding(.top, 6)
        } else if model.isLazyOCRMode && model.unscannedCount > 0 {
            VStack(alignment: .leading, spacing: 5) {
                Text("OCR on demand (\(model.scannedCount)/\(model.scanTotal))")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                    .monospacedDigit()
                if model.isDemandScanning {
                    Text("Scanning visible items…")
                        .font(EditorialType.meta)
                        .foregroundStyle(EditorialPalette.mutedText.opacity(0.75))
                }
                EditorialActionPill(title: "Scan All (\(model.unscannedCount))", compact: true) {
                    model.startFullBackgroundScan()
                }
            }
            .padding(.top, 6)
        } else if model.isDemandScanning {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Scanning visible…")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
            }
            .padding(.top, 6)
        }
    }

    private var discoverySummaryText: String {
        var parts = [
            "\(model.discoveredCheckedEntries.formatted()) files",
            "\(model.discoveredFoundImages.formatted()) images",
        ]
        if model.discoveredSkippedDirs > 0 {
            parts.append("\(model.discoveredSkippedDirs.formatted()) dev dirs skipped")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Minimal Integrated Top Chrome Bar (matching Pica)

    private var topChromeBar: some View {
        HStack(spacing: 10) {
            if !model.showSidebar {
                Spacer().frame(width: 62)
            }

            EditorialCircleIconButton(
                symbol: "sidebar.left",
                helpText: model.showSidebar ? "Hide sidebar (⌃⌘S)" : "Show sidebar (⌃⌘S)"
            ) {
                withAnimation(editorialMotion(.spring(duration: 0.24, bounce: 0.1), reduceMotion: reduceMotion)) {
                    model.showSidebar.toggle()
                }
            }

            Text(model.filter.label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if !model.folders.isEmpty {
                EditorialSlidingTabs(
                    options: ViewMode.allCases,
                    selection: $model.viewMode,
                    label: { $0 == .queue ? "Queue" : "Grid" },
                    namespace: modeNS,
                    idPrefix: "viewMode",
                    horizontalPadding: 11,
                    verticalPadding: 4.5
                )
            }

            if model.viewMode == .grid && !model.folders.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(.system(size: 10.5))
                        .foregroundStyle(EditorialPalette.mutedText)
                    Slider(value: $model.thumbnailSize, in: 160...960)
                        .tint(EditorialPalette.emeraldBright)
                        .frame(width: 110)
                    Image(systemName: "photo")
                        .font(.system(size: 13))
                        .foregroundStyle(EditorialPalette.mutedText)
                }
                .help("Thumbnail size (drag right for full-width 1-column previews)")
            }

            Spacer(minLength: 8)

            if !model.folders.isEmpty {
                EditorialSearchField(
                    placeholder: "Search filename or OCR…",
                    text: $model.searchQuery,
                    focus: $isSearchFocused
                )
                .frame(maxWidth: 230)

                if model.viewMode == .grid {
                    EditorialCircleIconButton(
                        symbol: "sidebar.right",
                        active: model.showPreviewPane,
                        activeTint: AppTheme.slate,
                        activeForeground: EditorialPalette.slateBright,
                        helpText: "Toggle inline preview pane"
                    ) {
                        model.showPreviewPane.toggle()
                    }

                    EditorialMenuPill(label: "Select", icon: "checkmark.circle") {
                        Button("Select All Visible") { model.selectAllVisible() }
                        Button("Select UI / Chat Screenshots") { model.selectUIChat() }
                        Button("Clear Selection") { model.clearSelection() }
                    }
                }

                EditorialMenuPill(label: model.sortOrder.label, icon: "arrow.up.arrow.down") {
                    ForEach(SortOrder.allCases) { s in
                        Button {
                            model.sortOrder = s
                        } label: {
                            HStack {
                                Text(s.label)
                                if model.sortOrder == s { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }

                if model.count(for: .throwaways) > 0 {
                    EditorialActionPill(
                        title: "Sweep \(model.count(for: .throwaways))",
                        icon: "trash.circle",
                        tint: AppTheme.terracotta.opacity(0.16),
                        foreground: EditorialPalette.terracottaText,
                        compact: true
                    ) {
                        model.showSweepSheet = true
                    }
                    .help("Review and move old UI / Chat screenshots to Trash")
                }

                EditorialCircleIconButton(
                    symbol: "arrow.uturn.backward",
                    disabled: !model.canUndo,
                    helpText: model.undoTitle
                ) {
                    model.undoLastAction()
                }

                EditorialCircleIconButton(
                    symbol: "arrow.clockwise",
                    helpText: "Rescan all images offline (⇧⌘R)"
                ) {
                    model.reload(forceRescan: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(EditorialPalette.canvasBase.opacity(0.88))
        .overlay(alignment: .bottom) {
            EditorialRule(opacity: 0.7)
        }
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainArea: some View {
        if model.folders.isEmpty {
            emptyState
        } else {
            let visible = model.filteredItems
            VStack(spacing: 0) {
                throwawaysBanner
                largeFolderBanner

                if visible.isEmpty {
                    if model.isDiscovering {
                        discoveringState
                    } else if !model.debouncedSearchQuery.isEmpty {
                        noSearchResultsState
                    } else {
                        queueClearState
                    }
                } else {
                    switch model.viewMode {
                    case .queue:
                        if let active = model.activeItem {
                            ActionQueueView(item: active, remainingCount: visible.count)
                        }
                    case .grid:
                        gridView(visible)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var throwawaysBanner: some View {
        if model.filter == .throwaways {
            HStack(spacing: 10) {
                EditorialIconTile(symbol: "trash.circle", tint: EditorialPalette.terracottaText, size: 28)
                Text("macOS UI / Chat screenshots untouched older than:")
                    .font(EditorialType.meta)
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
                if model.unscannedCount > 0 {
                    EditorialActionPill(title: "Scan All (\(model.unscannedCount))", compact: true) {
                        model.startFullBackgroundScan()
                    }
                }
                EditorialActionPill(
                    title: "Sweep \(model.count(for: .throwaways))…",
                    icon: "trash",
                    tint: AppTheme.terracotta,
                    compact: true,
                    disabled: model.count(for: .throwaways) == 0
                ) {
                    model.showSweepSheet = true
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(EditorialPalette.sidebarBase.opacity(0.65))
            .overlay(alignment: .bottom) { EditorialRule(opacity: 0.7) }
        }
    }

    @ViewBuilder
    private var largeFolderBanner: some View {
        if !model.debouncedSearchQuery.isEmpty && model.isLazyOCRMode && model.unscannedCount > 0 {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(EditorialPalette.mutedText)
                Text("Matching filenames + \(model.scannedCount.formatted()) indexed images (\(model.unscannedCount.formatted()) not yet OCR'd).")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                Spacer()
                EditorialActionPill(title: "Scan All", compact: true) {
                    model.startFullBackgroundScan()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(EditorialPalette.sidebarBase.opacity(0.55))
            .overlay(alignment: .bottom) { EditorialRule(opacity: 0.65) }
        } else if model.isLazyOCRMode && !model.dismissedLargeFolderBanner && model.unscannedCount > 0 && !model.isScanning {
            HStack(spacing: 10) {
                Image(systemName: "bolt.shield")
                    .font(.system(size: 12))
                    .foregroundStyle(EditorialPalette.emeraldText)
                Text("OCR runs on demand for the current image and next \(AppModel.queueOCRLookahead) — zero background indexing.")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                Spacer()
                EditorialActionPill(title: "Scan All", compact: true) {
                    model.startFullBackgroundScan()
                }
                Button {
                    model.dismissedLargeFolderBanner = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(EditorialPalette.mutedText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss banner")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(EditorialPalette.sidebarBase.opacity(0.55))
            .overlay(alignment: .bottom) { EditorialRule(opacity: 0.65) }
        }
    }

    private var discoveringState: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Scanning folders…")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
            Text(discoverySummaryText)
                .font(EditorialType.body)
                .foregroundStyle(EditorialPalette.mutedText)
                .monospacedDigit()
            EditorialActionPill(title: "Stop Scanning") {
                model.stopDiscovery()
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noSearchResultsState: some View {
        VStack(spacing: 16) {
            EditorialIconTile(symbol: "magnifyingglass", tint: EditorialPalette.mutedText, size: 58)
            Text("No matching images")
                .font(.system(size: 24, weight: .semibold, design: .rounded))
            Text(model.isLazyOCRMode && model.unscannedCount > 0
                ? "No matches among filenames or \(model.scannedCount.formatted()) indexed images. \(model.unscannedCount.formatted()) images haven't been OCR'd yet."
                : "Try a different filename or OCR keyword.")
                .font(EditorialType.body)
                .foregroundStyle(EditorialPalette.mutedText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            HStack(spacing: 10) {
                EditorialActionPill(title: "Clear Search") {
                    model.clearSearch()
                }
                if model.isLazyOCRMode && model.unscannedCount > 0 {
                    EditorialActionPill(title: "Scan All Remaining", tint: AppTheme.emerald) {
                        model.startFullBackgroundScan()
                    }
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var queueClearState: some View {
        let skippedCount = model.totalSkippedInLoadedFolders
        let icon: String = {
            switch model.filter {
            case .skipped: return "forward.end"
            case .screenshots: return "camera.viewfinder"
            case .throwaways: return "trash.circle"
            default: return "checkmark"
            }
        }()
        let tint: Color = (model.filter == .skipped || model.filter == .screenshots)
            ? EditorialPalette.mutedText
            : EditorialPalette.emeraldText
        let title: String = {
            switch model.filter {
            case .skipped: return "No skipped images"
            case .screenshots: return "No screenshots found"
            case .throwaways: return "No throwaways"
            default: return "Queue clear"
            }
        }()
        let message: String = {
            switch model.filter {
            case .skipped:
                return "Images you permanently skip from the queue appear here so you can revisit them anytime."
            case .screenshots:
                return "No images in the current folders carry macOS screenshot metadata (kMDItemIsScreenCapture)."
            case .throwaways:
                let base = "Only scanned macOS screenshots classified as UI / Chat and untouched older than \(model.throwawayAgeThreshold.label) appear here."
                if model.unscannedCount > 0 {
                    return "\(base) \(model.unscannedCount.formatted()) image(s) haven't been OCR'd yet."
                }
                return base
            default:
                return "Everything in this view has been handled\(skippedCount > 0 ? " (\(skippedCount) skipped permanently)" : "")."
            }
        }()
        return ZStack {
            EditorialCanvas(primaryGlow: AppTheme.emerald, secondaryGlow: AppTheme.slate, glowX: 0.5)
            VStack(spacing: 16) {
                EditorialIconTile(symbol: icon, tint: tint, size: 60)
                Text(title)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .tracking(-0.5)
                Text(message)
                    .font(EditorialType.body)
                    .foregroundStyle(EditorialPalette.mutedText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                HStack(spacing: 10) {
                    if model.filter == .throwaways && model.unscannedCount > 0 {
                        EditorialActionPill(title: "Scan All Remaining", tint: AppTheme.emerald) {
                            model.startFullBackgroundScan()
                        }
                    }
                    if skippedCount > 0 && model.filter != .skipped {
                        EditorialActionPill(title: "Review Skipped (\(skippedCount))") {
                            model.filter = .skipped
                        }
                        EditorialActionPill(title: "Reset Skipped") {
                            model.resetAllSkipped()
                        }
                    }
                    if model.filter != .all {
                        EditorialActionPill(title: "Back to Queue") { model.filter = .all }
                    }
                    EditorialActionPill(title: "Add Folder…", icon: "folder.badge.plus", tint: AppTheme.emerald) {
                        model.pickFolders()
                    }
                }
            }
            .padding(40)
        }
    }

    private var emptyState: some View {
        ZStack {
            EditorialCanvas(
                primaryGlow: AppTheme.emerald,
                secondaryGlow: AppTheme.terracotta,
                glowX: 0.5
            )

            VStack(spacing: 22) {
                EditorialIconTile(symbol: "viewfinder", tint: EditorialPalette.emeraldText, size: 68)

                VStack(spacing: 8) {
                    Text("Your screenshots stay on this Mac.")
                        .font(.system(size: EditorialType.heroTitle, weight: .semibold, design: .rounded))
                        .tracking(-0.6)
                    Text("Drop a folder to triage screenshots one at a time, run offline Vision OCR to spot receipts & PII,\nor drop a PDF straight into the PII Scrubber.")
                        .font(.system(size: 14))
                        .foregroundStyle(EditorialPalette.mutedText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 490)
                }

                HStack(spacing: 10) {
                    EditorialActionPill(title: "Add Folder…", icon: "folder.badge.plus", tint: AppTheme.emerald) {
                        model.pickFolders()
                    }
                    EditorialActionPill(title: "Downloads", icon: "arrow.down.circle") {
                        model.addFolders([FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")])
                    }
                    EditorialActionPill(title: "Desktop", icon: "desktopcomputer") {
                        model.addFolders([FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")])
                    }
                    EditorialActionPill(title: "Scrub a PDF…", icon: "doc.viewfinder") {
                        openWindow(id: "pii-scrubber")
                    }
                }
                .padding(.top, 2)

                HStack(spacing: 14) {
                    Label("100% offline Vision OCR", systemImage: "wifi.slash")
                    EditorialDot()
                    Label("Zero dependencies", systemImage: "shippingbox")
                    EditorialDot()
                    Label("Local PII redaction", systemImage: "lock.shield")
                }
                .font(EditorialType.meta)
                .foregroundStyle(EditorialPalette.mutedText)
                .padding(.top, 6)
            }
            .padding(44)
        }
    }

    private func gridView(_ visible: [ImageItem]) -> some View {
        HSplitView {
            VStack(spacing: 0) {
                if !model.selection.isEmpty {
                    batchActionBar
                    EditorialRule(opacity: 0.7)
                }

                ScrollView {
                    if model.thumbnailSize >= 760 {
                        LazyVStack(spacing: 26) {
                            gridTiles(visible, effectiveSize: model.thumbnailSize, singleColumn: true)
                        }
                        .padding(24)
                    } else {
                        let columns = [GridItem(.adaptive(minimum: model.thumbnailSize, maximum: model.thumbnailSize + 140), spacing: 20)]
                        LazyVGrid(columns: columns, spacing: 22) {
                            gridTiles(visible, effectiveSize: model.thumbnailSize, singleColumn: false)
                        }
                        .padding(24)
                    }
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
            .background(EditorialPalette.canvasBase)

            if model.showPreviewPane, let previewItem = model.activeOrFirstSelected {
                InlinePreviewPane(item: previewItem)
                    .frame(minWidth: 420, idealWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func gridTiles(_ visible: [ImageItem], effectiveSize: Double, singleColumn: Bool) -> some View {
        ForEach(visible) { item in
            ThumbnailCellView(
                item: item,
                size: effectiveSize,
                isSelected: model.selection.contains(item.url),
                singleColumn: singleColumn,
                onRequestOCR: {
                    if !model.isScanPaused {
                        model.requestOnDemandOCR(for: [item.url], urgent: false)
                    }
                },
                onCancelOCR: {
                    model.cancelDemandOCR(for: item.url)
                }
            )
            .onTapGesture(count: 2) {
                model.openInQueue(item)
            }
            .onTapGesture {
                handleTileClick(item, in: visible)
            }
            .contextMenu {
                Button("Open in Queue") { model.openInQueue(item) }
                Button("Scrub PII…") {
                    model.activeURL = item.url
                    model.openScrubSheet()
                }
                Divider()
                Button("Keep") {
                    model.selection = [item.url]
                    model.keepActiveOrSelected()
                }
                if !model.customMoveDestinations.isEmpty {
                    Menu("Move to…") {
                        ForEach(model.customMoveDestinations, id: \.self) { folder in
                            Button(folder) {
                                model.selection = [item.url]
                                model.fileActiveOrSelected(intoFolderNamed: folder)
                            }
                        }
                    }
                }
                Divider()
                if model.isSkipped(item) {
                    Button("Un-skip (Return to Queue)") {
                        model.unskip(item)
                    }
                } else {
                    Button("Skip Permanently") {
                        model.selection = [item.url]
                        model.skipActiveOrSelected()
                    }
                }
                Button("Reveal in Finder") {
                    model.activeURL = item.url
                    model.revealInFinder()
                }
                Button("Move to Trash", role: .destructive) {
                    model.selection = [item.url]
                    model.trashActiveOrSelected()
                }
            }
        }
    }

    private var batchActionBar: some View {
        HStack(spacing: 10) {
            Text("\(model.selection.count) selected")
                .font(EditorialType.control)
                .monospacedDigit()
            Spacer()
            EditorialActionPill(title: "Keep", icon: FilingDestination.keep.systemImage, tint: AppTheme.emerald, compact: true) {
                model.keepActiveOrSelected()
            }
            if !model.customMoveDestinations.isEmpty {
                EditorialMenuPill(label: "Move to…", icon: "folder") {
                    ForEach(model.customMoveDestinations, id: \.self) { folder in
                        Button(folder) {
                            model.fileActiveOrSelected(intoFolderNamed: folder)
                        }
                    }
                }
            }
            if model.filter != .skipped {
                EditorialActionPill(title: "Skip", icon: "forward.end", compact: true) {
                    model.skipActiveOrSelected()
                }
            }
            if model.selection.count == 1 {
                EditorialActionPill(title: "Scrub PII", icon: "shield.lefthalf.filled", compact: true) {
                    model.openScrubSheet()
                }
            }
            EditorialActionPill(title: "Trash", icon: "trash", tint: AppTheme.terracotta, compact: true) {
                model.trashActiveOrSelected()
            }
            Button("Clear") { model.clearSelection() }
                .buttonStyle(.plain)
                .font(EditorialType.controlRegular)
                .foregroundStyle(EditorialPalette.mutedText)
                .padding(.leading, 4)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(EditorialPalette.sidebarBase.opacity(0.75))
    }

    private func handleTileClick(_ item: ImageItem, in visible: [ImageItem]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if model.selection.contains(item.url) {
                model.selection.remove(item.url)
            } else {
                model.selection.insert(item.url)
            }
            model.activeURL = item.url
        } else if flags.contains(.shift),
                  let anchor = model.activeURL,
                  let aIdx = visible.firstIndex(where: { $0.url == anchor }),
                  let bIdx = visible.firstIndex(where: { $0.url == item.url }) {
            let range = min(aIdx, bIdx)...max(aIdx, bIdx)
            model.selection.formUnion(visible[range].map(\.url))
            model.activeURL = item.url
        } else {
            model.selection = [item.url]
            model.activeURL = item.url
        }
    }

    private func handleFolderDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        for provider in fileProviders {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                guard let urlData = data as? Data,
                      let url = URL(dataRepresentation: urlData, relativeTo: nil) else { return }
                Task { @MainActor in
                    if PDFPIIScrubber.isPDF(url: url) {
                        pdfScrubModel.loadPDF(url: url)
                        openWindow(id: "pii-scrubber")
                    } else {
                        model.addFolders([url])
                    }
                }
            }
        }
        return true
    }
}

// MARK: - Sidebar Row Primitives (matching Pica)

private struct SidebarFilterRow: View {
    let filter: SidebarFilter
    let count: Int
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: filter.systemImage)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? activeAccent : EditorialPalette.mutedText)
                    .frame(width: 18)
                    .accessibilityHidden(true)

                Text(filter.label)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : EditorialPalette.mutedText)
                    .lineLimit(1)

                Spacer()

                if filter == .hasPII && count > 0 {
                    Text("\(count)")
                        .font(EditorialType.badge.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(AppTheme.terracotta.opacity(0.18)))
                        .foregroundStyle(EditorialPalette.terracottaText)
                } else {
                    Text("\(count)")
                        .font(EditorialType.meta)
                        .monospacedDigit()
                        .foregroundStyle(EditorialPalette.mutedText.opacity(count == 0 ? 0.55 : 0.9))
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(EditorialPalette.subtleFill.opacity(1.8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(EditorialPalette.hairline, lineWidth: 0.6)
                        )
                        .matchedGeometryEffect(id: "sidebarSelection", in: namespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(EditorialPalette.hoverFill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var activeAccent: Color {
        switch filter {
        case .hasPII, .throwaways: return EditorialPalette.terracottaText
        case .all, .financial: return EditorialPalette.emeraldText
        case .screenshots, .uiChat, .document: return EditorialPalette.slateBright
        case .image, .unscanned, .skipped: return EditorialPalette.mutedText
        }
    }
}

private struct SidebarToolRow: View {
    let title: String
    let systemImage: String
    let trailingSystemImage: String
    let tint: Color
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isHovered ? tint : EditorialPalette.mutedText)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isHovered ? .primary : EditorialPalette.mutedText)
                Spacer()
                Image(systemName: trailingSystemImage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(EditorialPalette.mutedText.opacity(0.75))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? EditorialPalette.hoverFill.opacity(1.5) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

// MARK: - Single-Photo Action Queue View

struct ActionQueueView: View {
    @EnvironmentObject private var model: AppModel
    let item: ImageItem
    let remainingCount: Int

    @State private var fullImage: CGImage?
    @State private var actualSize = false
    @State private var showOCR = false
    @State private var showAddAction = false
    @State private var newActionName = ""
    @State private var draftStem = ""
    @State private var isGeneratingAIName = false
    @FocusState private var isFocused: Bool
    @FocusState private var isRenameFocused: Bool

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                queueHeader
                EditorialRule(opacity: 0.7)
                canvas
                EditorialRule(opacity: 0.7)
                actionBar
            }
            .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
            .background(EditorialPalette.canvasBase)

            inspector
                .frame(minWidth: 268, idealWidth: 296, maxWidth: 360)
                .background(EditorialPalette.sidebarBase.opacity(0.55))
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress { press in
            guard !showAddAction && !isRenameFocused else { return .ignored }
            switch press.key {
            case .leftArrow:
                model.step(by: -1)
                return .handled
            case .rightArrow:
                model.step(by: 1)
                return .handled
            case .delete:
                model.trashActiveOrSelected()
                return .handled
            case .space:
                if model.filter != .skipped {
                    model.skipActiveOrSelected()
                } else {
                    model.step(by: 1)
                }
                return .handled
            case "k":
                model.keepActiveOrSelected()
                return .handled
            case "s":
                model.openScrubSheet()
                return .handled
            case "o":
                model.revealInFinder()
                return .handled
            case "g":
                model.viewMode = .grid
                return .handled
            default:
                return .ignored
            }
        }
        .task(id: item.url) {
            actualSize = false
            isGeneratingAIName = false
            draftStem = model.suggestedStem(for: item)
            if !showAddAction && !isRenameFocused { isFocused = true }
            model.requestOnDemandOCR(for: model.queuePrefetchURLs(around: item.url), urgent: true)
            let url = item.url
            fullImage = await Task.detached(priority: .userInitiated) {
                try? PIIScrubber.loadCleanImage(url: url, maxPixelSize: 2560)
            }.value
        }
        .onChange(of: actualSize) { _, isActual in
            guard isActual else { return }
            let url = item.url
            Task {
                let decoded = await Task.detached(priority: .userInitiated) {
                    try? PIIScrubber.loadCleanImage(url: url, maxPixelSize: nil)
                }.value
                if item.url == url, actualSize, let decoded {
                    fullImage = decoded
                }
            }
        }
        .onChange(of: item.scan) { _, _ in
            if !isRenameFocused {
                draftStem = model.suggestedStem(for: item)
            }
        }
    }

    private var queueHeader: some View {
        let totalProgress = max(1, remainingCount + model.sessionHandledCount)
        let skipped = model.totalSkippedInLoadedFolders
        return HStack(spacing: 12) {
            Text("\(remainingCount) remaining")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .monospacedDigit()

            if model.sessionHandledCount > 0 {
                EditorialDot()
                Text("\(model.sessionHandledCount) done")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                    .monospacedDigit()
            }

            if skipped > 0 {
                EditorialDot()
                Text("\(skipped) skipped")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                    .monospacedDigit()
            }

            ProgressView(value: Double(model.sessionHandledCount), total: Double(totalProgress))
                .tint(EditorialPalette.emeraldBright)
                .frame(maxWidth: 160)

            Spacer()

            EditorialActionPill(title: actualSize ? "Fit" : "100%", compact: true) {
                actualSize.toggle()
            }

            EditorialActionPill(title: "Subfolders…", icon: "folder.badge.plus", compact: true) {
                showAddAction = true
            }
            .popover(isPresented: $showAddAction) {
                customActionsPopover
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(EditorialPalette.canvasBase.opacity(0.85))
    }

    private var canvas: some View {
        ZStack {
            EditorialPalette.mediaWell

            if let cg = fullImage {
                if actualSize {
                    ScrollView([.horizontal, .vertical]) {
                        Image(decorative: cg, scale: 1.0)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(24)
                    }
                } else {
                    Image(decorative: cg, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(EditorialPalette.hairline, lineWidth: 0.75)
                        )
                        .padding(20)
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onTapGesture(count: 2) { actualSize.toggle() }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            EditorialCircleIconButton(symbol: "chevron.left", helpText: "Previous (←)") {
                model.step(by: -1)
            }

            EditorialActionPill(
                title: "Keep (K)",
                icon: FilingDestination.keep.systemImage,
                tint: AppTheme.emerald
            ) {
                model.keepActiveOrSelected()
            }
            .help("Move to Keep/ and advance (K or ⌘K)")

            if !model.customMoveDestinations.isEmpty {
                EditorialMenuPill(label: "Move to…", icon: "folder") {
                    ForEach(model.customMoveDestinations, id: \.self) { folder in
                        Button(folder) {
                            model.fileActiveOrSelected(intoFolderNamed: folder)
                        }
                    }
                    Divider()
                    Button("Manage Subfolders…") {
                        showAddAction = true
                    }
                }
            }

            Rectangle()
                .fill(EditorialPalette.hairline)
                .frame(width: 1, height: 18)
                .padding(.horizontal, 2)

            EditorialActionPill(title: "Scrub PII (S)", icon: "shield.lefthalf.filled") {
                model.openScrubSheet()
            }
            .help("Side action: redact PII and strip metadata")

            Spacer(minLength: 4)

            if model.isSkipped(item) {
                EditorialActionPill(title: "Un-skip", icon: "arrow.uturn.left") {
                    model.unskip(item)
                }
            } else {
                EditorialActionPill(title: "Skip (Space)", icon: "forward.end.fill") {
                    model.skipActiveOrSelected()
                }
                .help("Leave file in place and permanently hide from Queue")
            }

            EditorialActionPill(title: "Trash (⌫)", icon: "trash", tint: AppTheme.terracotta) {
                model.trashActiveOrSelected()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(EditorialPalette.canvasBase.opacity(0.92))
    }

    private var customActionsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Optional Subfolders")
                .font(EditorialType.sectionTitle)
            Text("By default Keep moves photos to Keep/. Add extra subfolders here if you want a one-off Move to… option.")
                .font(EditorialType.meta)
                .foregroundStyle(EditorialPalette.mutedText)

            HStack(spacing: 8) {
                TextField("e.g. Taxes, Medical, Work", text: $newActionName)
                    .textFieldStyle(.plain)
                    .font(EditorialType.body)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(EditorialPalette.subtleFill))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(EditorialPalette.hairline, lineWidth: 0.75))
                    .onSubmit { addNewAction() }
                EditorialActionPill(
                    title: "Add",
                    tint: AppTheme.emerald,
                    compact: true,
                    disabled: newActionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    addNewAction()
                }
            }

            if !model.customDestinations.isEmpty {
                EditorialRule()
                VStack(spacing: 6) {
                    ForEach(model.customDestinations, id: \.self) { name in
                        HStack {
                            Label(name, systemImage: "folder.fill")
                                .font(EditorialType.body)
                            Spacer()
                            Button {
                                model.removeCustomDestination(name)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(EditorialPalette.mutedText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 310)
        .background(EditorialPalette.canvasBase)
    }

    private func addNewAction() {
        model.addCustomDestination(newActionName)
        newActionName = ""
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(item.fileName)
                    .font(EditorialType.sectionTitle)
                    .textSelection(.enabled)

                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                    GridRow {
                        Text("Size").foregroundStyle(EditorialPalette.mutedText)
                        Text(Formatting.fileSize(item.fileSize)).monospacedDigit()
                    }
                    if let scan = item.scan {
                        GridRow {
                            Text("Dimensions").foregroundStyle(EditorialPalette.mutedText)
                            Text("\(scan.pixelWidth) × \(scan.pixelHeight)").monospacedDigit()
                        }
                        GridRow {
                            Text("Bucket").foregroundStyle(EditorialPalette.mutedText)
                            let accent = EditorialPalette.bucketAccent(scan.bucket)
                            EditorialBadgePill(text: scan.bucket.label, tint: accent.bg, textColor: accent.text)
                        }
                    }
                    GridRow {
                        Text("Source").foregroundStyle(EditorialPalette.mutedText)
                        Label(
                            item.isScreenCapture ? "Screenshot" : "Image file",
                            systemImage: item.isScreenCapture ? "camera.viewfinder" : "photo"
                        )
                    }
                    GridRow {
                        Text("Modified").foregroundStyle(EditorialPalette.mutedText)
                        Text(Formatting.date(item.modifiedAt))
                    }
                }
                .font(EditorialType.meta)

                EditorialRule()

                if let scan = item.scan {
                    let suggestions = model.nameSuggestions(for: item)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(scan.imageLabels?.isEmpty == false && scan.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).count < 20
                             ? "Suggested Name (Scene)"
                             : "Suggested Name (OCR)")
                            .font(EditorialType.metaStrong)
                            .foregroundStyle(EditorialPalette.mutedText)

                        TextField("Filename", text: $draftStem)
                            .textFieldStyle(.plain)
                            .font(EditorialType.mono)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(EditorialPalette.subtleFill))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(EditorialPalette.hairline, lineWidth: 0.75))
                            .focused($isRenameFocused)
                            .onSubmit {
                                model.renameItem(item, toStem: draftStem)
                                isRenameFocused = false
                                isFocused = true
                            }

                        if suggestions.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(suggestions) { suggestion in
                                        let active = draftStem == suggestion.stem
                                        Button {
                                            draftStem = suggestion.stem
                                        } label: {
                                            Text(suggestion.label)
                                                .font(EditorialType.badge)
                                                .foregroundStyle(active ? EditorialPalette.emeraldText : EditorialPalette.mutedText)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 3)
                                                .background(
                                                    Capsule().fill(active ? AppTheme.emerald.opacity(0.16) : EditorialPalette.subtleFill)
                                                )
                                                .overlay(
                                                    Capsule().strokeBorder(active ? AppTheme.emerald.opacity(0.35) : EditorialPalette.hairline, lineWidth: 0.6)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                        .help(suggestion.stem)
                                    }
                                }
                            }
                        }

                        HStack(spacing: 6) {
                            EditorialActionPill(
                                title: "Rename",
                                tint: AppTheme.emerald,
                                compact: true,
                                disabled: draftStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftStem == item.stem
                            ) {
                                model.renameItem(item, toStem: draftStem)
                                isRenameFocused = false
                                isFocused = true
                            }

                            if model.isOnDeviceAIAvailable {
                                Button {
                                    guard !isGeneratingAIName else { return }
                                    let target = item
                                    isGeneratingAIName = true
                                    Task {
                                        let generated = await model.generateOnDeviceAIStem(for: target)
                                        if item.url == target.url, let generated {
                                            draftStem = generated
                                        }
                                        isGeneratingAIName = false
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        if isGeneratingAIName {
                                            ProgressView().controlSize(.mini)
                                        } else {
                                            Image(systemName: "sparkles")
                                                .font(.system(size: 11, weight: .semibold))
                                            Text("AI")
                                                .font(EditorialType.control)
                                        }
                                    }
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5.5)
                                    .background(Capsule().fill(EditorialPalette.subtleFill))
                                    .overlay(Capsule().strokeBorder(EditorialPalette.hairline, lineWidth: 0.75))
                                }
                                .buttonStyle(.plain)
                                .disabled(isGeneratingAIName)
                                .help("Suggest name with Apple's on-device model (100% offline)")
                            }

                            Button("Reset") {
                                draftStem = model.suggestedStem(for: item)
                            }
                            .buttonStyle(.plain)
                            .font(EditorialType.controlRegular)
                            .foregroundStyle(EditorialPalette.mutedText)
                            .padding(.leading, 2)
                        }
                    }

                    EditorialRule()

                    VStack(alignment: .leading, spacing: 7) {
                        Text("Detected PII")
                            .font(EditorialType.metaStrong)
                            .foregroundStyle(EditorialPalette.mutedText)
                        if scan.hasPII {
                            EditorialBadgePill(text: scan.piiSummary, tint: AppTheme.terracotta, textColor: EditorialPalette.terracottaText)
                            Text("Press S to preview and redact (or scrub & file in one step).")
                                .font(EditorialType.meta)
                                .foregroundStyle(EditorialPalette.mutedText)
                        } else {
                            Label("No PII detected offline", systemImage: "checkmark.circle.fill")
                                .font(EditorialType.metaStrong)
                                .foregroundStyle(EditorialPalette.emeraldText)
                        }
                    }

                    EditorialRule()

                    DisclosureGroup(isExpanded: $showOCR) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(scan.ocrText.isEmpty ? "(No readable text)" : scan.ocrText)
                                .font(EditorialType.mono)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(EditorialPalette.subtleFill))
                            if !scan.ocrText.isEmpty {
                                EditorialActionPill(title: "Copy OCR Text", icon: "doc.on.doc", compact: true) {
                                    model.copyOCRText(item)
                                }
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        Text("OCR Text Preview")
                            .font(EditorialType.metaStrong)
                            .foregroundStyle(EditorialPalette.mutedText)
                    }
                } else {
                    if model.isOCRInFlight(item.url) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Scanning with Vision OCR…")
                                .font(EditorialType.meta)
                                .foregroundStyle(EditorialPalette.mutedText)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Text("Not yet scanned")
                                .font(EditorialType.meta)
                                .foregroundStyle(EditorialPalette.mutedText)
                            Spacer()
                            EditorialActionPill(title: "Scan Now", compact: true) {
                                model.requestOnDemandOCR(for: [item.url], urgent: true)
                            }
                        }
                    }
                }

                EditorialRule()

                EditorialActionPill(title: "Reveal in Finder (O)", icon: "arrow.up.right.square", compact: true) {
                    model.revealInFinder()
                }

                Text("Keys: K keep · Space skip · ⌫ trash · S scrub · O Finder · ←/→ browse · G grid · ⌘Z undo")
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText.opacity(0.8))
                    .padding(.top, 4)
            }
            .padding(18)
        }
    }
}

// MARK: - Inline Quick Preview Pane (Grid mode)

struct InlinePreviewPane: View {
    @EnvironmentObject private var model: AppModel
    let item: ImageItem

    @State private var fullImage: CGImage?
    @State private var actualSize = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName)
                        .font(EditorialType.rowTitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(Formatting.fileSize(item.fileSize))
                        if let scan = item.scan {
                            EditorialDot()
                            Text("\(scan.pixelWidth)×\(scan.pixelHeight)")
                            EditorialDot()
                            Text(scan.bucket.label)
                            if scan.hasPII {
                                EditorialDot()
                                Text("PII \(scan.totalPIICount)")
                                    .foregroundStyle(EditorialPalette.terracottaText)
                            }
                        }
                    }
                    .font(EditorialType.meta)
                    .foregroundStyle(EditorialPalette.mutedText)
                }
                Spacer()
                EditorialActionPill(title: actualSize ? "Fit" : "100%", compact: true) {
                    actualSize.toggle()
                }
                EditorialActionPill(title: "Open in Queue", compact: true) {
                    model.openInQueue(item)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(EditorialPalette.canvasBase.opacity(0.92))

            EditorialRule(opacity: 0.7)

            ZStack {
                EditorialPalette.mediaWell
                if let cg = fullImage {
                    if actualSize {
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: cg, scale: 1.0)
                                .padding(14)
                        }
                    } else {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(14)
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onTapGesture(count: 2) { actualSize.toggle() }

            EditorialRule(opacity: 0.7)

            HStack(spacing: 8) {
                EditorialActionPill(title: "Keep", icon: FilingDestination.keep.systemImage, tint: AppTheme.emerald, compact: true) {
                    model.selection = [item.url]
                    model.keepActiveOrSelected()
                }
                if !model.customMoveDestinations.isEmpty {
                    EditorialMenuPill(label: "Move to…", icon: "folder") {
                        ForEach(model.customMoveDestinations, id: \.self) { folder in
                            Button(folder) {
                                model.selection = [item.url]
                                model.fileActiveOrSelected(intoFolderNamed: folder)
                            }
                        }
                    }
                }
                EditorialActionPill(title: "Scrub", icon: "shield.lefthalf.filled", compact: true) {
                    model.activeURL = item.url
                    model.openScrubSheet()
                }
                Spacer()
                if !model.isSkipped(item) {
                    EditorialActionPill(title: "Skip", icon: "forward.end", compact: true) {
                        model.selection = [item.url]
                        model.skipActiveOrSelected()
                    }
                }
                EditorialActionPill(title: "Trash", icon: "trash", tint: AppTheme.terracotta, compact: true) {
                    model.selection = [item.url]
                    model.trashActiveOrSelected()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(EditorialPalette.canvasBase.opacity(0.92))
        }
        .task(id: item.url) {
            actualSize = false
            model.requestOnDemandOCR(for: [item.url], urgent: true)
            let url = item.url
            fullImage = await Task.detached(priority: .userInitiated) {
                try? PIIScrubber.loadCleanImage(url: url, maxPixelSize: 2048)
            }.value
        }
        .onChange(of: actualSize) { _, isActual in
            guard isActual else { return }
            let url = item.url
            Task {
                let decoded = await Task.detached(priority: .userInitiated) {
                    try? PIIScrubber.loadCleanImage(url: url, maxPixelSize: nil)
                }.value
                if item.url == url, actualSize, let decoded {
                    fullImage = decoded
                }
            }
        }
    }
}
