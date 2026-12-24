import AppKit
import NitroMTPCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView {
            Form {
                Toggle("Auto-open connected Android devices", isOn: $model.autoOpenOnConnect)
                Picker("Default conflict action", selection: $model.defaultConflictPolicy) {
                    Text("Ask").tag(ConflictAction.ask)
                    Text("Replace").tag(ConflictAction.replace)
                    Text("Skip").tag(ConflictAction.skip)
                    Text("Keep Both").tag(ConflictAction.keepBoth)
                }
                LabeledContent("Download folder") {
                    HStack {
                        Text(model.defaultDownloadFolder.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url {
                                model.defaultDownloadFolder = url
                            }
                        }
                    }
                }
            }
            .padding(20)
            .tabItem { Label("General", systemImage: "gear") }

            Form {
                Picker("Streaming buffer size", selection: $model.chunkSizeMB) {
                    Text("512 KB").tag(1)
                    Text("2 MB (Recommended)").tag(2)
                    Text("4 MB").tag(4)
                }
                Toggle("Verify SHA-256 checksum after transfer", isOn: $model.verifyChecksums)
                Toggle("Prevent Mac from sleeping during transfers", isOn: $model.preventSleepDuringTransfers)
            }
            .padding(20)
            .tabItem { Label("Reliability", systemImage: "checkmark.shield") }

            Form {
                Button("Export Diagnostic Report…") {
                    model.exportDiagnostics()
                }
                Text("Exports device metadata, storage capacities, and detected USB conflicts with no personal file names.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 480, height: 240)
    }
}
