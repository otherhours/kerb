import AppKit
import CoreGraphics
import KerbCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            ZStack(alignment: .bottom) {
                mainArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let toast = model.toastMessage {
                    Text(toast)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                        .padding(.bottom, model.viewMode == .queue ? 84 : 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: model.toastMessage)
        }
        .searchable(text: $model.searchQuery, prompt: "Search filename or OCR text")
        .toolbar { toolbarContent }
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
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List {
            Section("Views") {
                ForEach(SidebarFilter.allCases) { f in
                    Button {
                        model.filter = f
                    } label: {
                        HStack {
                            Label(f.label, systemImage: f.systemImage)
                            Spacer()
                            Text("\(model.count(for: f))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .background(
                        model.filter == f ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                }
            }

            Section {
                if model.folders.isEmpty {
                    Text("No folders added yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.folders, id: \.self) { url in
                        HStack(spacing: 6) {
                            Image(systemName: "folder")
                                .foregroundStyle(.secondary)
                            Text(url.lastPathComponent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(url.path)
                            Spacer()
                            Button {
                                model.removeFolder(url)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Button {
                    model.pickFolders()
                } label: {
                    Label("Add Folder…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Folders")
            }

            Section("Keep & Skip") {
                HStack {
                    Text("Keep in:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(model.customArchiveRoot.map { "\($0.lastPathComponent)/Keep" } ?? "Source/Keep") {
                        model.pickArchiveRoot()
                    }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    if model.customArchiveRoot != nil {
                        Button {
                            model.clearArchiveRoot()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Toggle("Include subfolders", isOn: $model.includeSubfolders)
                    .font(.caption)
                    .onChange(of: model.includeSubfolders) { _, _ in model.reload() }

                Toggle("Skip dev/build folders", isOn: $model.pruneDevDirectories)
                    .font(.caption)
                    .padding(.leading, 14)
                    .disabled(!model.includeSubfolders)
                    .help("Skip node_modules, target, dist, build, DerivedData, Pods, vendor, venv, and similar folders.")
                    .onChange(of: model.pruneDevDirectories) { _, _ in
                        if model.includeSubfolders { model.reload() }
                    }

                Toggle("Hide .scrubbed files", isOn: $model.hideScrubbed)
                    .font(.caption)
                    .onChange(of: model.hideScrubbed) { _, _ in model.reload() }

                if model.totalSkippedInLoadedFolders > 0 {
                    Button("Reset \(model.totalSkippedInLoadedFolders) Skipped") {
                        model.resetAllSkipped()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }

                sidebarScanStatus
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 300)
    }

    // MARK: - Sidebar Scan Status

    @ViewBuilder
    private var sidebarScanStatus: some View {
        if model.isDiscovering {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Scanning folders…")
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    Button("Stop") { model.stopDiscovery() }
                        .controlSize(.mini)
                }
                Text(discoverySummaryText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.top, 4)
        } else if model.isScanning {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(model.scannedCount), total: Double(max(1, model.scanTotal)))
                HStack {
                    Text("Indexing OCR \(model.scannedCount)/\(model.scanTotal)…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button("Pause") { model.pauseBackgroundScan() }
                        .controlSize(.mini)
                }
            }
            .padding(.top, 4)
        } else if model.isScanPaused && model.unscannedCount > 0 {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(model.scannedCount), total: Double(max(1, model.scanTotal)))
                HStack {
                    Text("OCR paused (\(model.scannedCount)/\(model.scanTotal))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button("Resume") { model.resumeBackgroundScan() }
                        .controlSize(.mini)
                }
            }
            .padding(.top, 4)
        } else if model.isLazyOCRMode && model.unscannedCount > 0 {
            VStack(alignment: .leading, spacing: 4) {
                Text("OCR on demand (\(model.scannedCount)/\(model.scanTotal) indexed)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if model.isDemandScanning {
                    Text("Scanning visible items…")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Button("Scan All Remaining (\(model.unscannedCount))") {
                    model.startFullBackgroundScan()
                }
                .controlSize(.mini)
            }
            .padding(.top, 4)
        } else if model.isDemandScanning {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Scanning visible items…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
    }

    private var discoverySummaryText: String {
        var parts = [
            "\(model.discoveredCheckedEntries.formatted()) files checked",
            "\(model.discoveredFoundImages.formatted()) images found",
        ]
        if model.discoveredSkippedDirs > 0 {
            parts.append("\(model.discoveredSkippedDirs.formatted()) dev dirs skipped")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Picker("Mode", selection: $model.viewMode) {
                Label("Queue", systemImage: "rectangle.stack").tag(ViewMode.queue)
                Label("Grid", systemImage: "square.grid.2x2").tag(ViewMode.grid)
            }
            .pickerStyle(.segmented)
            .help("Switch between Action Queue and Grid view (⌥Space)")
        }

        if model.viewMode == .grid {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Image(systemName: "photo.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Slider(value: $model.thumbnailSize, in: 160...960)
                        .frame(width: 140)
                    Image(systemName: "photo.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .help("Thumbnail size (drag right for full-width 1-column previews)")
            }
        }

        ToolbarItemGroup(placement: .automatic) {
            if model.viewMode == .grid {
                Toggle(isOn: $model.showPreviewPane) {
                    Label("Preview", systemImage: "sidebar.right")
                }
                .toggleStyle(.button)
                .help("Show large preview pane next to grid")
            }

            Picker("Sort", selection: $model.sortOrder) {
                ForEach(SortOrder.allCases) { s in
                    Text(s.label).tag(s)
                }
            }
            .frame(width: 130)

            if model.viewMode == .grid {
                Menu {
                    Button("Select All Visible") { model.selectAllVisible() }
                    Button("Select UI / Chat Screenshots") { model.selectUIChat() }
                    Button("Clear Selection") { model.clearSelection() }
                } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
            }

            if model.count(for: .throwaways) > 0 {
                Button {
                    model.showSweepSheet = true
                } label: {
                    Label("Sweep \(model.count(for: .throwaways))", systemImage: "trash.circle")
                }
                .help("Review and move old UI / Chat screenshots to Trash")
            }

            Button {
                model.undoLastAction()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo)
            .help(model.undoTitle)

            Button {
                model.reload(forceRescan: true)
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .help("Rescan all images offline (⇧⌘R)")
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
                Image(systemName: "trash.circle")
                    .foregroundStyle(.secondary)
                Text("macOS screenshots classified as UI / Chat and untouched older than:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Older than", selection: $model.throwawayAgeThreshold) {
                    ForEach(ThrowawayAgeThreshold.allCases) { threshold in
                        Text(threshold.label).tag(threshold)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 100)
                Spacer()
                if model.unscannedCount > 0 {
                    Button("Scan All (\(model.unscannedCount))") {
                        model.startFullBackgroundScan()
                    }
                    .controlSize(.small)
                }
                Button(role: .destructive) {
                    model.showSweepSheet = true
                } label: {
                    Label("Sweep \(model.count(for: .throwaways))…", systemImage: "trash")
                }
                .controlSize(.small)
                .disabled(model.count(for: .throwaways) == 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.bar)
            Divider()
        }
    }

    @ViewBuilder
    private var largeFolderBanner: some View {
        if !model.debouncedSearchQuery.isEmpty && model.isLazyOCRMode && model.unscannedCount > 0 {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text("Matching filenames + \(model.scannedCount.formatted()) indexed images (\(model.unscannedCount.formatted()) not yet OCR'd).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Scan All") {
                    model.startFullBackgroundScan()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.bar)
            Divider()
        } else if model.isLazyOCRMode && !model.dismissedLargeFolderBanner && model.unscannedCount > 0 && !model.isScanning {
            HStack(spacing: 10) {
                Image(systemName: "bolt.shield")
                    .foregroundStyle(.secondary)
                Text("OCR runs on demand for the current image and next \(AppModel.queueOCRLookahead) — no background indexing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Scan All") {
                    model.startFullBackgroundScan()
                }
                .controlSize(.small)
                Button {
                    model.dismissedLargeFolderBanner = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.bar)
            Divider()
        }
    }

    private var discoveringState: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Scanning folders…")
                .font(.title3.weight(.semibold))
            Text(discoverySummaryText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button("Stop Scanning") {
                model.stopDiscovery()
            }
            .controlSize(.regular)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noSearchResultsState: some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.secondary)
            Text("No matching images")
                .font(.title2.weight(.semibold))
            Text(model.isLazyOCRMode && model.unscannedCount > 0
                ? "No matches among filenames or \(model.scannedCount.formatted()) indexed images. \(model.unscannedCount.formatted()) images haven't been OCR'd yet."
                : "Try a different filename or OCR keyword.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            HStack(spacing: 10) {
                Button("Clear Search") {
                    model.clearSearch()
                }
                if model.isLazyOCRMode && model.unscannedCount > 0 {
                    Button("Scan All Remaining") {
                        model.startFullBackgroundScan()
                    }
                    .buttonStyle(.borderedProminent)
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
            default: return "checkmark.circle"
            }
        }()
        let title: String = {
            switch model.filter {
            case .skipped: return "No Skipped Images"
            case .screenshots: return "No Screenshots Found"
            case .throwaways: return "No Throwaway Screenshots"
            default: return "Queue Clear"
            }
        }()
        let message: String = {
            switch model.filter {
            case .skipped:
                return "Images you permanently skip from the queue will show up here so you can revisit them anytime."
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
        return VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(model.filter == .skipped || model.filter == .screenshots ? Color.secondary : Color.green)
            Text(title)
                .font(.title2.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                if model.filter == .throwaways && model.unscannedCount > 0 {
                    Button("Scan All Remaining") {
                        model.startFullBackgroundScan()
                    }
                    .buttonStyle(.borderedProminent)
                }
                if skippedCount > 0 && model.filter != .skipped {
                    Button("Review Skipped (\(skippedCount))") {
                        model.filter = .skipped
                    }
                    Button("Reset Skipped") {
                        model.resetAllSkipped()
                    }
                }
                if model.filter != .all {
                    Button("Back to Queue") { model.filter = .all }
                }
                Button("Add Folder…") { model.pickFolders() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(40)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "viewfinder.circle")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text("Pick a screenshot folder to start your queue")
                .font(.title2.weight(.semibold))
            Text("Kerb auto-selects one full-size image at a time, runs offline Vision OCR to flag receipts, statements, and PII, and lets you file, scrub, trash, or permanently skip each one.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
            HStack(spacing: 12) {
                Button("Add Folder…") { model.pickFolders() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                Button("Use Downloads") {
                    model.addFolders([FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")])
                }
                .controlSize(.large)
                Button("Use Desktop") {
                    model.addFolders([FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")])
                }
                .controlSize(.large)
            }
        }
        .padding(40)
    }

    private func gridView(_ visible: [ImageItem]) -> some View {
        HSplitView {
            VStack(spacing: 0) {
                if !model.selection.isEmpty {
                    batchActionBar
                    Divider()
                }

                ScrollView {
                    if model.thumbnailSize >= 760 {
                        LazyVStack(spacing: 24) {
                            gridTiles(visible, effectiveSize: model.thumbnailSize, singleColumn: true)
                        }
                        .padding(20)
                    } else {
                        let columns = [GridItem(.adaptive(minimum: model.thumbnailSize, maximum: model.thumbnailSize + 140), spacing: 18)]
                        LazyVGrid(columns: columns, spacing: 20) {
                            gridTiles(visible, effectiveSize: model.thumbnailSize, singleColumn: false)
                        }
                        .padding(20)
                    }
                }
            }
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)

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
                .font(.callout.weight(.semibold))
            Spacer()
            Button {
                model.keepActiveOrSelected()
            } label: {
                Label("Keep", systemImage: FilingDestination.keep.systemImage)
            }
            if !model.customMoveDestinations.isEmpty {
                Menu("Move to…") {
                    ForEach(model.customMoveDestinations, id: \.self) { folder in
                        Button(folder) {
                            model.fileActiveOrSelected(intoFolderNamed: folder)
                        }
                    }
                }
            }
            if model.filter != .skipped {
                Button {
                    model.skipActiveOrSelected()
                } label: {
                    Label("Skip", systemImage: "forward.end")
                }
            }
            if model.selection.count == 1 {
                Button {
                    model.openScrubSheet()
                } label: {
                    Label("Scrub PII", systemImage: "shield.lefthalf.filled")
                }
            }
            Button(role: .destructive) {
                model.trashActiveOrSelected()
            } label: {
                Label("Trash", systemImage: "trash")
            }
            Button("Clear") { model.clearSelection() }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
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
                    model.addFolders([url])
                }
            }
        }
        return true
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
                Divider()
                canvas
                Divider()
                actionBar
            }
            .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)

            inspector
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)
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
            Text(model.filter == .skipped ? "Skipped Review" : "Action Queue")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text("\(remainingCount) remaining")
                .font(.caption.weight(.semibold))
                .monospacedDigit()

            if model.sessionHandledCount > 0 {
                Text("· \(model.sessionHandledCount) done this session")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if skipped > 0 {
                Text("· \(skipped) skipped")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            ProgressView(value: Double(model.sessionHandledCount), total: Double(totalProgress))
                .frame(maxWidth: 180)

            Spacer()

            Button(actualSize ? "Fit" : "100%") { actualSize.toggle() }
                .controlSize(.small)

            Button {
                showAddAction = true
            } label: {
                Label("Subfolders…", systemImage: "folder.badge.plus")
            }
            .controlSize(.small)
            .popover(isPresented: $showAddAction) {
                customActionsPopover
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var canvas: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)

            if let cg = fullImage {
                if actualSize {
                    ScrollView([.horizontal, .vertical]) {
                        Image(decorative: cg, scale: 1.0)
                            .padding(20)
                    }
                } else {
                    Image(decorative: cg, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(16)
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
            Button { model.step(by: -1) } label: {
                Image(systemName: "chevron.left")
            }
            .help("Previous (←)")

            Button {
                model.keepActiveOrSelected()
            } label: {
                Label("Keep (K)", systemImage: FilingDestination.keep.systemImage)
            }
            .buttonStyle(.borderedProminent)
            .help("Move to Keep/ and advance (K or ⌘K)")

            if !model.customMoveDestinations.isEmpty {
                Menu {
                    ForEach(model.customMoveDestinations, id: \.self) { folder in
                        Button(folder) {
                            model.fileActiveOrSelected(intoFolderNamed: folder)
                        }
                    }
                    Divider()
                    Button("Manage Subfolders…") {
                        showAddAction = true
                    }
                } label: {
                    Label("Move to…", systemImage: "folder")
                }
            }

            Divider()
                .frame(height: 18)

            Button {
                model.openScrubSheet()
            } label: {
                Label("Scrub PII (S)", systemImage: "shield.lefthalf.filled")
            }
            .help("Side action: redact PII and strip metadata")

            Spacer(minLength: 4)

            if model.isSkipped(item) {
                Button {
                    model.unskip(item)
                } label: {
                    Label("Un-skip", systemImage: "arrow.uturn.left")
                }
            } else {
                Button {
                    model.skipActiveOrSelected()
                } label: {
                    Label("Skip (Space)", systemImage: "forward.end.fill")
                }
                .help("Leave file in place and permanently hide from Queue")
            }

            Button(role: .destructive) {
                model.trashActiveOrSelected()
            } label: {
                Label("Trash (⌫)", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var customActionsPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Optional Subfolders")
                .font(.headline)
            Text("By default Keep moves photos to Keep/ (ready for Capacities). Add extra subfolders here if you want a one-off Move to… option.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField("e.g. Taxes, Medical, Work", text: $newActionName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addNewAction() }
                Button("Add") { addNewAction() }
                    .disabled(newActionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !model.customDestinations.isEmpty {
                Divider()
                ForEach(model.customDestinations, id: \.self) { name in
                    HStack {
                        Label(name, systemImage: "folder.fill")
                            .font(.callout)
                        Spacer()
                        Button {
                            model.removeCustomDestination(name)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func addNewAction() {
        model.addCustomDestination(newActionName)
        newActionName = ""
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(item.fileName)
                    .font(.headline)
                    .textSelection(.enabled)

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        Text("Size").foregroundStyle(.secondary)
                        Text(Formatting.fileSize(item.fileSize))
                    }
                    if let scan = item.scan {
                        GridRow {
                            Text("Dimensions").foregroundStyle(.secondary)
                            Text("\(scan.pixelWidth) × \(scan.pixelHeight)")
                        }
                        GridRow {
                            Text("Bucket").foregroundStyle(.secondary)
                            Label(scan.bucket.label, systemImage: scan.bucket.systemImage)
                        }
                    }
                    GridRow {
                        Text("Source").foregroundStyle(.secondary)
                        Label(
                            item.isScreenCapture ? "Screenshot" : "Image file",
                            systemImage: item.isScreenCapture ? "camera.viewfinder" : "photo"
                        )
                    }
                    GridRow {
                        Text("Modified").foregroundStyle(.secondary)
                        Text(Formatting.date(item.modifiedAt))
                    }
                }
                .font(.caption)

                Divider()

                if let scan = item.scan {
                    let suggestions = model.nameSuggestions(for: item)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(scan.imageLabels?.isEmpty == false && scan.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).count < 20
                             ? "Suggested Name (Scene)"
                             : "Suggested Name (OCR)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("Filename", text: $draftStem)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .focused($isRenameFocused)
                            .onSubmit {
                                model.renameItem(item, toStem: draftStem)
                                isRenameFocused = false
                                isFocused = true
                            }
                        if suggestions.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 4) {
                                    ForEach(suggestions) { suggestion in
                                        Button {
                                            draftStem = suggestion.stem
                                        } label: {
                                            Text(suggestion.label)
                                                .font(.caption2.weight(.medium))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(
                                                    Capsule()
                                                        .fill(draftStem == suggestion.stem
                                                              ? Color.accentColor.opacity(0.2)
                                                              : Color.secondary.opacity(0.12))
                                                )
                                        }
                                        .buttonStyle(.plain)
                                        .help(suggestion.stem)
                                    }
                                }
                            }
                        }
                        HStack(spacing: 6) {
                            Button("Rename") {
                                model.renameItem(item, toStem: draftStem)
                                isRenameFocused = false
                                isFocused = true
                            }
                            .controlSize(.small)
                            .disabled(draftStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftStem == item.stem)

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
                                    if isGeneratingAIName {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Label("AI", systemImage: "sparkles")
                                    }
                                }
                                .controlSize(.small)
                                .disabled(isGeneratingAIName)
                                .help("Suggest name with Apple's on-device model (100% offline)")
                            }

                            Button("Reset") {
                                draftStem = model.suggestedStem(for: item)
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderless)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Detected PII")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if scan.hasPII {
                            Text(scan.piiSummary)
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Text("Counts only — press S to preview and redact (or scrub & file in one step).")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Label("No PII detected offline", systemImage: "checkmark.circle")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }

                    Divider()

                    DisclosureGroup("OCR Text Preview", isExpanded: $showOCR) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(scan.ocrText.isEmpty ? "(No readable text)" : scan.ocrText)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if !scan.ocrText.isEmpty {
                                Button("Copy OCR Text") { model.copyOCRText(item) }
                                    .controlSize(.small)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption.weight(.semibold))
                } else {
                    if model.isOCRInFlight(item.url) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Scanning with Vision OCR…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Text("Not yet scanned")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Scan Now") {
                                model.requestOnDemandOCR(for: [item.url], urgent: true)
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Divider()

                Button {
                    model.revealInFinder()
                } label: {
                    Label("Reveal in Finder (O)", systemImage: "arrow.up.right.square")
                }
                .controlSize(.small)

                Text("Keys: K keep · Space skip permanently · ⌫ trash · S scrub PII · O Finder · ←/→ browse · G grid · ⌘Z undo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            .padding(16)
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
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(Formatting.fileSize(item.fileSize))
                        if let scan = item.scan {
                            Text("·")
                            Text("\(scan.pixelWidth)×\(scan.pixelHeight)")
                            Text("·")
                            Text(scan.bucket.label)
                            if scan.hasPII {
                                Text("·")
                                Text("PII \(scan.totalPIICount)")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(actualSize ? "Fit" : "100%") { actualSize.toggle() }
                    .controlSize(.small)
                Button("Open in Queue") { model.openInQueue(item) }
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if let cg = fullImage {
                    if actualSize {
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: cg, scale: 1.0)
                                .padding(12)
                        }
                    } else {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(12)
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onTapGesture(count: 2) { actualSize.toggle() }

            Divider()

            HStack(spacing: 8) {
                Button {
                    model.selection = [item.url]
                    model.keepActiveOrSelected()
                } label: {
                    Label("Keep", systemImage: FilingDestination.keep.systemImage)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                if !model.customMoveDestinations.isEmpty {
                    Menu("Move to…") {
                        ForEach(model.customMoveDestinations, id: \.self) { folder in
                            Button(folder) {
                                model.selection = [item.url]
                                model.fileActiveOrSelected(intoFolderNamed: folder)
                            }
                        }
                    }
                    .controlSize(.small)
                }
                Button {
                    model.activeURL = item.url
                    model.openScrubSheet()
                } label: {
                    Label("Scrub", systemImage: "shield.lefthalf.filled")
                }
                .controlSize(.small)
                Spacer()
                if !model.isSkipped(item) {
                    Button {
                        model.selection = [item.url]
                        model.skipActiveOrSelected()
                    } label: {
                        Label("Skip", systemImage: "forward.end")
                    }
                    .controlSize(.small)
                }
                Button(role: .destructive) {
                    model.selection = [item.url]
                    model.trashActiveOrSelected()
                } label: {
                    Label("Trash", systemImage: "trash")
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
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
