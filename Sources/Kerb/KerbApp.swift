import AppKit
import SwiftUI

private struct IsPDFScrubberFocusedKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var isPDFScrubberFocused: Bool? {
        get { self[IsPDFScrubberFocusedKey.self] }
        set { self[IsPDFScrubberFocusedKey.self] = newValue }
    }
}

@main
struct KerbApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var pdfScrubModel = PDFScrubModel()

    var body: some Scene {
        WindowGroup("Kerb") {
            ContentView()
                .environmentObject(model)
                .environmentObject(pdfScrubModel)
                .frame(minWidth: 960, minHeight: 640)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.flushCache()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1320, height: 860)
        .commands {
            KerbCommands(model: model, pdfScrubModel: pdfScrubModel)
        }

        Window("PII Scrubber", id: "pii-scrubber") {
            PDFScrubWindowView()
                .environmentObject(pdfScrubModel)
                .focusedSceneValue(\.isPDFScrubberFocused, true)
                .frame(minWidth: 880, minHeight: 580)
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1180, height: 780)
    }
}

private struct KerbCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var pdfScrubModel: PDFScrubModel
    @FocusedValue(\.isPDFScrubberFocused) private var isPDFScrubberFocused
    @Environment(\.openWindow) private var openWindow

    private var pdfFocused: Bool { isPDFScrubberFocused == true }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            if pdfFocused {
                Button("Open PDF…") {
                    pdfScrubModel.pickPDF()
                }
                .keyboardShortcut("o", modifiers: .command)
            } else {
                Button("Open Folder…") {
                    model.pickFolders()
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            Divider()

            Button("Open PII Scrubber Window") {
                openWindow(id: "pii-scrubber")
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Button("Scrub PDF…") {
                openWindow(id: "pii-scrubber")
                pdfScrubModel.pickPDF()
            }
        }

        CommandGroup(replacing: .undoRedo) {
            if pdfFocused {
                Button("Undo Redaction Box") {
                    pdfScrubModel.undoLastManualBox()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!pdfScrubModel.currentPageCanUndoBox)
            } else {
                Button(model.undoTitle) {
                    model.undoLastAction()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!model.canUndo)
            }
        }

        CommandMenu("Queue") {
            Button(model.viewMode == .queue ? "Switch to Grid View" : "Switch to Action Queue") {
                model.toggleViewMode()
            }
            .keyboardShortcut(" ", modifiers: [.option])
            .disabled(pdfFocused)

            Divider()

            Button("Keep") { model.keepActiveOrSelected() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(pdfFocused || model.actionTargetItems.isEmpty)

            Button("Skip Permanently") { model.skipActiveOrSelected() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(pdfFocused || model.actionTargetItems.isEmpty || model.filter == .skipped)

            Button("Scrub PII…") { model.openScrubSheet() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(pdfFocused || model.activeOrFirstSelected == nil)

            Button("Reveal in Finder") { model.revealInFinder() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(pdfFocused || model.activeOrFirstSelected == nil)

            Divider()

            Button("Move to Trash") { model.trashActiveOrSelected() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(pdfFocused || model.actionTargetItems.isEmpty)

            Button("Sweep Throwaways…") { model.showSweepSheet = true }
                .disabled(pdfFocused || model.folders.isEmpty)

            Divider()

            Button(model.showSidebar ? "Hide Sidebar" : "Show Sidebar") {
                withAnimation(.spring(duration: 0.24, bounce: 0.1)) {
                    model.showSidebar.toggle()
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(pdfFocused)

            Divider()

            Button("Rescan Current Folders") { model.reload(forceRescan: true) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(pdfFocused)
        }
    }
}
