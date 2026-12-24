import NitroMTPCore
import SwiftUI

struct MainWindowView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
        } detail: {
            VStack(spacing: 0) {
                ConflictDoctorBanner()
                BrowserToolbar()
                Divider()

                HStack(spacing: 0) {
                    if model.showDualPane {
                        DualPaneBrowserView()
                    } else {
                        FileBrowserView()
                    }

                    if model.showInspector {
                        Divider()
                        InspectorView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if model.showTransfersDrawer {
                    TransfersDrawerView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .sheet(isPresented: $model.showNewFolderSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Folder")
                    .font(.headline)
                TextField("Folder name", text: $model.newFolderName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                HStack {
                    Spacer()
                    Button("Cancel") {
                        model.showNewFolderSheet = false
                    }
                    Button("Create") {
                        model.createFolder(named: model.newFolderName)
                        model.showNewFolderSheet = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
        }
        .sheet(item: $model.pendingConflict) { conflict in
            ConflictResolutionSheet(conflict: conflict)
        }
    }
}
