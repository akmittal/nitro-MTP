import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure a proper Dock tile and app icon even when launched as a raw SwiftPM executable.
        NSApplication.shared.setActivationPolicy(.regular)
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png", subdirectory: "Assets")
            ?? Bundle.module.url(forResource: "AppIcon", withExtension: "icns", subdirectory: "Assets"),
           let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

@main
struct NitroMTPApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
                Button("Open Selected Folder") {
                    model.openSelectedFolder()
                }
                .keyboardShortcut(.return, modifiers: [])
                .disabled(model.selectedObjects.first?.isFolder != true)

                Button("Enclosing Folder") {
                    model.navigateUp()
                }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(model.breadcrumbs.count <= 1)

                Button("Rename…") {
                    if let target = model.selectedObjects.first {
                        model.beginRename(target)
                    }
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(model.selectedObjects.count != 1)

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

                Button("Select All") {
                    model.selectAllVisible()
                }
                .keyboardShortcut("a", modifiers: .command)
                .disabled(model.filteredAndSortedObjects.isEmpty)

                Button("Find") {
                    model.focusSearch()
                }
                .keyboardShortcut("f", modifiers: .command)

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
