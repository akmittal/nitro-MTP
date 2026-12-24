import AppKit
import NitroMTPCore
import SwiftUI

struct TransfersDrawerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snapshot = model.transferSnapshot
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Label("Transfers", systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))

                if snapshot.isRunning {
                    let mbps = snapshot.bytesPerSecond / (1024 * 1024)
                    Text(String(format: "%.1f MB/s", mbps))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let eta = snapshot.estimatedSecondsRemaining {
                        Text("ETA \(Int(eta.rounded()))s")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } else if snapshot.items.isEmpty {
                    Text("No active transfers")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if snapshot.isPaused {
                    Button("Resume") { model.resumeTransfers() }
                        .controlSize(.small)
                } else if snapshot.isRunning {
                    Button("Pause") { model.pauseTransfers() }
                        .controlSize(.small)
                }

                if snapshot.activeCount > 0 {
                    Button("Cancel All") { model.cancelAllTransfers() }
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)

            if !snapshot.items.isEmpty {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(snapshot.items.reversed()) { item in
                            HStack(spacing: 10) {
                                Image(systemName: item.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                                    .foregroundStyle(item.direction == .upload ? Color.blue : Color.green)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.filename)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    if item.status == .inProgress {
                                        ProgressView(value: item.fractionCompleted)
                                            .controlSize(.small)
                                    } else {
                                        Text(statusLabel(for: item.status))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                if item.status == .completed, item.direction == .download, let dest = item.destinationURL {
                                    Button("Reveal") {
                                        NSWorkspace.shared.activateFileViewerSelecting([dest])
                                    }
                                    .controlSize(.mini)
                                } else if case .failed = item.status {
                                    Button("Retry") {
                                        model.retryTransfer(id: item.id)
                                    }
                                    .controlSize(.mini)
                                } else if item.status == .queued || item.status == .inProgress {
                                    Button {
                                        model.cancelTransfer(id: item.id)
                                    } label: {
                                        Image(systemName: "xmark.circle")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 150)
            }
        }
        .background(.regularMaterial)
    }

    private func statusLabel(for status: TransferStatus) -> String {
        switch status {
        case .queued: return "Queued"
        case .inProgress: return "Transferring…"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .failed(let message): return "Failed: \(message)"
        case .cancelled: return "Cancelled"
        case .skipped: return "Skipped"
        }
    }
}
