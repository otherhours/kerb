import AppKit
import SwiftUI

@main
struct KerbApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Kerb") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 960, minHeight: 640)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.flushCache()
                }
        }
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") {
                    model.pickFolders()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .undoRedo) {
                Button(model.undoTitle) {
                    model.undoLastAction()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!model.canUndo)
            }
            CommandMenu("Queue") {
                Button(model.viewMode == .queue ? "Switch to Grid View" : "Switch to Action Queue") {
                    model.toggleViewMode()
                }
                .keyboardShortcut(" ", modifiers: [.option])

                Divider()

                Button("Keep") { model.keepActiveOrSelected() }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(model.actionTargetItems.isEmpty)

                Button("Skip Permanently") { model.skipActiveOrSelected() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(model.actionTargetItems.isEmpty || model.filter == .skipped)

                Button("Scrub PII…") { model.openScrubSheet() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.activeOrFirstSelected == nil)

                Button("Reveal in Finder") { model.revealInFinder() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(model.activeOrFirstSelected == nil)

                Divider()

                Button("Move to Trash") { model.trashActiveOrSelected() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(model.actionTargetItems.isEmpty)

                Button("Sweep Throwaways…") { model.showSweepSheet = true }
                    .disabled(model.folders.isEmpty)

                Divider()

                Button("Rescan Current Folders") { model.reload(forceRescan: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}
