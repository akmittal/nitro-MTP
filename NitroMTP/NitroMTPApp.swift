import AppKit
import SwiftUI

@main
struct NitroMTPApp: App {
    @State private var model = AppModel()

    init() {
        // Set the Dock icon when launched as a SwiftPM executable outside an .app bundle.
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "icns", subdirectory: "Assets")
            ?? Bundle.module.url(forResource: "AppIcon", withExtension: "png", subdirectory: "Assets"),
           let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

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
