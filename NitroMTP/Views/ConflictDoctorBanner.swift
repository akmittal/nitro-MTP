import NitroMTPCore
import SwiftUI

struct ConflictDoctorBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.conflictingProcesses.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("USB Conflict Detected")
                        .font(.callout.weight(.semibold))
                    Text("\(model.conflictingProcesses.map(\.displayName).joined(separator: ", ")) may block access to your Android device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                ForEach(model.conflictingProcesses.prefix(2)) { process in
                    Button("Release \(process.name)") {
                        model.releaseConflict(process)
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.12))
        }
    }
}
