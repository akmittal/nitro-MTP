import AppKit
import NitroMTPCore
import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Info")
                .font(.headline)

            if let object = model.selectedObjects.first {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(for: object.utType))
                        .resizable()
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(object.filename)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        Text(object.isFolder ? "Folder" : (object.utType.localizedDescription ?? "File"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        Text("Size").foregroundStyle(.secondary)
                        Text(object.isFolder ? "—" : ByteCountFormatter.string(fromByteCount: Int64(clamping: object.size), countStyle: .file))
                    }
                    GridRow {
                        Text("Modified").foregroundStyle(.secondary)
                        Text(object.modificationDate?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    }
                    GridRow {
                        Text("Handle").foregroundStyle(.secondary)
                        Text(String(format: "0x%08X", object.handle)).monospaced()
                    }
                    GridRow {
                        Text("Format").foregroundStyle(.secondary)
                        Text(String(format: "0x%04X", object.objectFormat)).monospaced()
                    }
                }
                .font(.caption)
            } else {
                Text("Select a file or folder to inspect its metadata.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(14)
        .frame(width: 240)
        .background(.regularMaterial)
    }
}
