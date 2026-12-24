import AppKit
import NitroMTPCore
import SwiftUI
import UniformTypeIdentifiers

struct FileBrowserView: View {
    @Environment(AppModel.self) private var model
    @State private var isDropTargeted = false

    private let gridColumns = [GridItem(.adaptive(minimum: 110, maximum: 140), spacing: 16)]

    var body: some View {
        Group {
            if model.selectedDevice == nil {
                ContentUnavailableView(
                    "Connect an Android Device",
                    systemImage: "cable.connector",
                    description: Text("Plug in your phone via USB, unlock the screen, and choose \"File Transfer\" (MTP) in USB Preferences.")
                )
            } else if let error = model.statusError {
                ContentUnavailableView {
                    Label("Connection Issue", systemImage: "exclamationmark.triangle")
                } description: {
                    VStack(spacing: 6) {
                        Text(error.localizedDescription)
                        if let suggestion = error.recoverySuggestion {
                            Text(suggestion)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                } actions: {
                    Button("Retry Connection") {
                        if let device = model.selectedDevice {
                            Task { await model.connect(to: device) }
                        }
                    }
                }
            } else if model.filteredAndSortedObjects.isEmpty && !model.isLoadingDirectory {
                ContentUnavailableView(
                    model.searchQuery.isEmpty ? "Folder is Empty" : "No Matching Files",
                    systemImage: model.searchQuery.isEmpty ? "folder" : "magnifyingglass",
                    description: Text(model.searchQuery.isEmpty ? "Drag files here from Finder to upload." : "Try a different search term.")
                )
            } else {
                switch model.viewMode {
                case .list:
                    listView
                case .icons:
                    iconGridView
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.accentColor, lineWidth: 2)
                    .background(Color.accentColor.opacity(0.06))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard model.selectedStorageID != nil else { return false }
            Task {
                let urls = await FinderDragDropBridge.resolveFileURLs(from: providers)
                model.enqueueUploads(from: urls)
            }
            return true
        }
    }

    private var listView: some View {
        @Bindable var model = model
        return Table(model.filteredAndSortedObjects, selection: $model.selectedObjectHandles, sortOrder: sortOrderBinding) {
            TableColumn("Name", value: \.filename) { object in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(for: object.utType))
                        .resizable()
                        .frame(width: 18, height: 18)
                    Text(object.filename)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    if object.isFolder {
                        model.openFolder(object)
                    } else {
                        model.selectedObjectHandles = [object.handle]
                        model.previewSelectedObject()
                    }
                }
                .contextMenu { objectContextMenu(for: object) }
            }
            .width(min: 220, ideal: 320)

            TableColumn("Date Modified", value: \.sortableModificationDate) { object in
                Text(object.modificationDate?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    .foregroundStyle(.secondary)
            }
            .width(min: 140, ideal: 170)

            TableColumn("Size", value: \.size) { object in
                Text(object.isFolder ? "—" : ByteCountFormatter.string(fromByteCount: Int64(clamping: object.size), countStyle: .file))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100)

            TableColumn("Kind", value: \.sortableKind) { object in
                Text(object.isFolder ? "Folder" : (object.utType.localizedDescription ?? "File"))
                    .foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 130)
        }
    }

    private var sortOrderBinding: Binding<[KeyPathComparator<MTPObject>]> {
        Binding(
            get: {
                let order: SortOrder = model.sortAscending ? .forward : .reverse
                switch model.sortField {
                case .name:
                    return [KeyPathComparator(\.filename, order: order)]
                case .dateModified:
                    return [KeyPathComparator(\.sortableModificationDate, order: order)]
                case .size:
                    return [KeyPathComparator(\.size, order: order)]
                case .kind:
                    return [KeyPathComparator(\.sortableKind, order: order)]
                }
            },
            set: { comparators in
                guard let primary = comparators.first else { return }
                model.sortAscending = (primary.order == .forward)
                switch primary.keyPath {
                case \MTPObject.filename:
                    model.sortField = .name
                case \MTPObject.sortableModificationDate:
                    model.sortField = .dateModified
                case \MTPObject.size:
                    model.sortField = .size
                case \MTPObject.sortableKind:
                    model.sortField = .kind
                default:
                    break
                }
            }
        )
    }

    private var iconGridView: some View {
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: 18) {
                ForEach(model.filteredAndSortedObjects) { object in
                    let isSelected = model.selectedObjectHandles.contains(object.handle)
                    VStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(for: object.utType))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 56, height: 56)
                        Text(object.filename)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    .onTapGesture(count: 2) {
                        if object.isFolder {
                            model.openFolder(object)
                        } else {
                            model.selectedObjectHandles = [object.handle]
                            model.previewSelectedObject()
                        }
                    }
                    .onTapGesture {
                        model.selectedObjectHandles = [object.handle]
                    }
                    .contextMenu { objectContextMenu(for: object) }
                    .onDrag { makeDragProvider(for: object) }
                }
            }
            .padding(16)
        }
    }

    private func makeDragProvider(for object: MTPObject) -> NSItemProvider {
        let provider = NSItemProvider()
        guard !object.isFolder else { return provider }
        provider.suggestedName = object.filename
        let utType = object.utType
        provider.registerFileRepresentation(forTypeIdentifier: utType.identifier, fileOptions: [], visibility: .all) { completion in
            let progress = Progress(totalUnitCount: 1)
            Task {
                do {
                    let url = try await model.exportForDrag(object: object)
                    progress.completedUnitCount = 1
                    completion(url, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return progress
        }
        return provider
    }

    @ViewBuilder
    private func objectContextMenu(for object: MTPObject) -> some View {
        if object.isFolder {
            Button("Open Folder") {
                model.openFolder(object)
            }
            Button("Download Folder to Downloads") {
                model.enqueueDownloads(for: [object])
            }
            Button("Download Folder to…") {
                model.downloadWithFolderPicker(for: [object])
            }
        } else {
            Button("Quick Look") {
                model.selectedObjectHandles = [object.handle]
                model.previewSelectedObject()
            }
            Button("Download to Downloads") {
                model.enqueueDownloads(for: [object])
            }
            Button("Download to…") {
                model.downloadWithFolderPicker(for: [object])
            }
        }
        Divider()
        Button("Rename…") {
            model.beginRename(object)
        }
        Button("Get Info") {
            model.selectedObjectHandles = [object.handle]
            model.showInspector = true
        }
        Divider()
        Button("Delete", role: .destructive) {
            model.selectedObjectHandles = [object.handle]
            model.deleteSelectedObjects()
        }
    }
}
