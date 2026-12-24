import NitroMTPCore
import SwiftUI

struct BrowserToolbar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            if model.breadcrumbs.count > 1 {
                Button {
                    model.navigateUp()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .help("Enclosing Folder (⌘↑)")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(model.breadcrumbs.enumerated()), id: \.element.id) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Button(crumb.name) {
                            model.navigateToBreadcrumb(crumb)
                        }
                        .buttonStyle(.plain)
                        .fontWeight(index == model.breadcrumbs.count - 1 ? .semibold : .regular)
                        .foregroundStyle(index == model.breadcrumbs.count - 1 ? .primary : .secondary)
                    }
                }
            }

            Spacer()

            if model.isLoadingDirectory {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    if model.loadingProgressTotal > 0 {
                        Text("Loading \(model.loadingProgressLoaded) / \(model.loadingProgressTotal)…")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Loading…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        model.cancelDirectoryLoad()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel loading")
                }
            }

            TextField("Search", text: $model.searchQuery)
                .textFieldStyle(.roundedBorder)
                .frame(width: 170)
                .focused($isSearchFocused)
                .onChange(of: model.searchFocusToken) { _, _ in
                    isSearchFocused = true
                }

            Picker("View", selection: $model.viewMode) {
                Image(systemName: "list.bullet").tag(BrowserViewMode.list)
                Image(systemName: "square.grid.2x2").tag(BrowserViewMode.icons)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 68)
            .help("Switch between List and Icon view")

            Menu {
                ForEach(BrowserSortField.allCases) { field in
                    Button {
                        if model.sortField == field {
                            model.sortAscending.toggle()
                        } else {
                            model.sortField = field
                            model.sortAscending = true
                        }
                    } label: {
                        HStack {
                            Text(field.rawValue)
                            if model.sortField == field {
                                Image(systemName: model.sortAscending ? "chevron.up" : "chevron.down")
                            }
                        }
                    }
                }
                Divider()
                Button {
                    model.sortAscending = true
                } label: {
                    HStack {
                        Text("Ascending")
                        if model.sortAscending { Image(systemName: "checkmark") }
                    }
                }
                Button {
                    model.sortAscending = false
                } label: {
                    HStack {
                        Text("Descending")
                        if !model.sortAscending { Image(systemName: "checkmark") }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .menuIndicator(.hidden)
            .help("Sort by \(model.sortField.rawValue) (\(model.sortAscending ? "Ascending" : "Descending"))")

            Button {
                model.newFolderName = ""
                model.showNewFolderSheet = true
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .help("New Folder (⇧⌘N)")
            .disabled(model.selectedStorageID == nil)

            Button {
                model.refreshCurrentDirectory()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Refresh (⌘R)")
            .disabled(model.selectedStorageID == nil)

            Button {
                model.showDualPane.toggle()
            } label: {
                Image(systemName: "rectangle.split.2x1")
            }
            .help("Toggle Dual Pane (⌘D)")

            Button {
                model.showInspector.toggle()
            } label: {
                Image(systemName: "info.circle")
            }
            .help("Get Info (⌘I)")

            Button {
                model.showTransfersDrawer.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down.circle")
                    if model.transferSnapshot.activeCount > 0 {
                        Text("\(model.transferSnapshot.activeCount)")
                            .font(.caption2.monospacedDigit())
                    }
                }
            }
            .help("Show/Hide Transfers (⌥⌘T)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
