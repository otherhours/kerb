import SwiftUI

@main
struct LoupeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Loupe") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 960, minHeight: 640)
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

                Button("Skip Permanently") { model.skipActiveOrSelected() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(model.actionTargetItems.isEmpty || model.filter == .skipped)

                Button("File to Receipts") { model.fileActiveOrSelected(into: .receipts) }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(model.actionTargetItems.isEmpty)

                Button("File to Statements") { model.fileActiveOrSelected(into: .statements) }
                    .keyboardShortcut("2", modifiers: .command)
                    .disabled(model.actionTargetItems.isEmpty)

                Button("File to Keep") { model.fileActiveOrSelected(into: .keep) }
                    .keyboardShortcut("3", modifiers: .command)
                    .disabled(model.actionTargetItems.isEmpty)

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

                Divider()

                Button("Rescan Current Folders") { model.reload(forceRescan: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}
