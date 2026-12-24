import NitroMTPCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    private let favorites: [(name: String, folder: String, icon: String)] = [
        ("Camera", "DCIM", "camera"),
        ("Downloads", "Download", "arrow.down.circle"),
        ("Documents", "Documents", "doc.text"),
        ("Music", "Music", "music.note"),
        ("Pictures", "Pictures", "photo.on.rectangle")
    ]

    var body: some View {
        List {
            Section("Devices") {
                if model.connectedDevices.isEmpty {
                    Label("No device connected", systemImage: "cable.connector")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(model.connectedDevices) { device in
                        Button {
                            Task { await model.connect(to: device) }
                        } label: {
                            Label(device.displayName, systemImage: "iphone")
                                .fontWeight(model.selectedDevice?.id == device.id ? .semibold : .regular)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !model.storages.isEmpty {
                Section("Storage") {
                    ForEach(model.storages) { storage in
                        Button {
                            model.selectStorage(storage)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(storage.storageDescription, systemImage: "internaldrive")
                                    .fontWeight(model.selectedStorageID == storage.id ? .semibold : .regular)
                                if storage.maxCapacity > 0 {
                                    ProgressView(value: Double(storage.usedSpaceInBytes), total: Double(storage.maxCapacity))
                                        .controlSize(.small)
                                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(clamping: storage.freeSpaceInBytes), countStyle: .file)) free")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section("Favorites") {
                    ForEach(favorites, id: \.folder) { fav in
                        Button {
                            model.navigateToFavorite(fav.folder)
                        } label: {
                            Label(fav.name, systemImage: fav.icon)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
    }
}
