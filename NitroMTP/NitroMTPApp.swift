import SwiftUI

@main
struct NitroMTPApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            MainWindowView()
                .environment(model)
                .frame(minWidth: 880, minHeight: 540)
                .onAppear {
                    model.startDiscovery()
                }
                .onDisappear {
                    model.stopDiscovery()
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Folder") {
                    model.newFolderName = ""
                    model.showNewFolderSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.selectedStorageID == nil)
            }

            CommandMenu("File Actions") {
                Button("Delete Selected") {
                    model.deleteSelectedObjects()
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.selectedObjectHandles.isEmpty)

                Button("Quick Look") {
                    model.previewSelectedObject()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(model.selectedObjects.first?.isFolder != false)

                Button("Get Info") {
                    model.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: .command)

                Divider()

                Button("Refresh") {
                    model.refreshCurrentDirectory()
                }
                .keyboardShortcut("r", modifiers: .command)
            }

            CommandMenu("View") {
                Button(model.showTransfersDrawer ? "Hide Transfers" : "Show Transfers") {
                    model.showTransfersDrawer.toggle()
                }
                .keyboardShortcut("t", modifiers: [.option, .command])

                Button(model.showDualPane ? "Hide Dual Pane" : "Show Dual Pane") {
                    model.showDualPane.toggle()
                }
                .keyboardShortcut("d", modifiers: .command)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
