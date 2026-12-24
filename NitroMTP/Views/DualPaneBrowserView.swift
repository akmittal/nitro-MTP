import AppKit
import NitroMTPCore
import SwiftUI

struct DualPaneBrowserView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedLocalURLs: Set<URL> = []

    var body: some View {
        HSplitView {
            // Left pane: Local Mac
            VStack(spacing: 0) {
                HStack {
                    Button {
                        model.navigateLocalUp()
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.borderless)

                    Text(model.localCurrentURL.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)

                    Spacer()

                    Button {
                        model.refreshLocalDirectory()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.bar)

                Divider()

                List(model.localEntries, id: \.self, selection: $selectedLocalURLs) { url in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(url.lastPathComponent)
                            .lineLimit(1)
                    }
                    .onTapGesture(count: 2) {
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                            model.localCurrentURL = url
                            model.refreshLocalDirectory()
                        }
                    }
                }
            }
            .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)

            // Center transfer buttons
            VStack(spacing: 12) {
                Button {
                    model.enqueueUploads(from: Array(selectedLocalURLs))
                } label: {
                    Image(systemName: "arrow.right")
                }
                .help("Upload selected Mac files to Android")
                .disabled(selectedLocalURLs.isEmpty || model.selectedStorageID == nil)

                Button {
                    model.enqueueDownloads(for: model.selectedObjects, to: model.localCurrentURL)
                } label: {
                    Image(systemName: "arrow.left")
                }
                .help("Download selected Android files to Mac folder")
                .disabled(model.selectedObjects.isEmpty)
            }
            .padding(6)
            .frame(maxHeight: .infinity)

            // Right pane: Android
            FileBrowserView()
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
