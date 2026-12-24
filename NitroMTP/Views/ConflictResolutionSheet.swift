import NitroMTPCore
import SwiftUI

struct ConflictResolutionSheet: View {
    @Environment(AppModel.self) private var model
    let conflict: TransferConflict

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("A file named \"\(conflict.filename)\" already exists.")
                        .font(.headline)
                    Text("Choose how to resolve this conflict.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Source").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: conflict.sourceSize), countStyle: .file))
                    if let date = conflict.sourceDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption2)
                    }
                }
                Divider().frame(height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Existing").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if let destSize = conflict.destinationSize {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: destSize), countStyle: .file))
                    } else {
                        Text("Unknown size")
                    }
                    if let date = conflict.destinationDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption2)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

            Toggle("Apply to all remaining conflicts", isOn: $model.applyConflictToAll)

            HStack {
                Button("Skip") { model.resolvePendingConflict(.skip) }
                Spacer()
                Button("Keep Both") { model.resolvePendingConflict(.keepBoth) }
                Button("Replace") { model.resolvePendingConflict(.replace) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
