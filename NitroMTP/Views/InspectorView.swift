import AppKit
import NitroMTPCore
import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var model
    @State private var showTechnicalDetails = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Info")
                    .font(.headline)

                if let object = model.selectedObjects.first {
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(for: object.utType))
                            .resizable()
                            .frame(width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(object.filename)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(3)
                            Text(object.isFolder ? "Folder" : (object.utType.localizedDescription ?? "File"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Kind").foregroundStyle(.secondary)
                            Text(object.isFolder ? "Folder" : (object.utType.localizedDescription ?? "File"))
                        }
                        GridRow {
                            Text("Size").foregroundStyle(.secondary)
                            if object.isFolder {
                                Text("—")
                            } else {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: object.size), countStyle: .file))
                            }
                        }
                        GridRow {
                            Text("Where").foregroundStyle(.secondary)
                            Text(model.breadcrumbs.map(\.name).joined(separator: " ▸ "))
                                .lineLimit(2)
                        }
                        if let captureDate = object.captureDate {
                            GridRow {
                                Text("Captured").foregroundStyle(.secondary)
                                Text(captureDate.formatted(date: .abbreviated, time: .shortened))
                            }
                        }
                        GridRow {
                            Text("Modified").foregroundStyle(.secondary)
                            Text(object.modificationDate?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                        }
                    }
                    .font(.caption)

                    Divider()

                    if object.isFolder {
                        HStack(spacing: 8) {
                            Button {
                                model.openFolder(object)
                            } label: {
                                Label("Open", systemImage: "folder")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)

                            Button {
                                model.beginRename(object)
                            } label: {
                                Label("Rename", systemImage: "pencil")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)
                        }
                    } else {
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Button {
                                    model.previewSelectedObject()
                                } label: {
                                    Label("Preview", systemImage: "eye")
                                        .frame(maxWidth: .infinity)
                                }
                                .controlSize(.small)

                                Button {
                                    model.enqueueDownloads(for: [object])
                                } label: {
                                    Label("Download", systemImage: "arrow.down.circle")
                                        .frame(maxWidth: .infinity)
                                }
                                .controlSize(.small)
                            }

                            Button {
                                model.beginRename(object)
                            } label: {
                                Label("Rename…", systemImage: "pencil")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)
                        }
                    }

                    DisclosureGroup("Technical Details", isExpanded: $showTechnicalDetails) {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                            GridRow {
                                Text("Exact Size").foregroundStyle(.secondary)
                                Text("\(object.size.formatted()) bytes")
                            }
                            GridRow {
                                Text("MTP Type").foregroundStyle(.secondary)
                                Text(friendlyFormatName(for: object.objectFormat))
                            }
                            GridRow {
                                Text("Object ID").foregroundStyle(.secondary)
                                Text(String(format: "0x%08X", object.handle)).monospaced()
                            }
                        }
                        .font(.caption2)
                        .padding(.top, 6)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text("Select a file or folder to inspect its details.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(14)
        }
        .frame(width: 260)
        .background(.regularMaterial)
    }

    private func friendlyFormatName(for code: UInt16) -> String {
        switch MTPObjectFormat(rawValue: code) {
        case .association: return "Folder"
        case .jpeg: return "JPEG Image"
        case .png: return "PNG Image"
        case .gif: return "GIF Image"
        case .bmp: return "Bitmap Image"
        case .tiff: return "TIFF Image"
        case .mp4: return "MP4 Video"
        case .avi: return "AVI Video"
        case .mpeg: return "MPEG Video"
        case .mp3: return "MP3 Audio"
        case .m4a: return "M4A Audio"
        case .aac: return "AAC Audio"
        case .flac: return "FLAC Audio"
        case .wav: return "WAV Audio"
        case .ogg: return "OGG Audio"
        case .wma: return "WMA Audio"
        case .text: return "Plain Text"
        case .html: return "HTML Document"
        case .xml: return "XML Document"
        default: return "File"
        }
    }
}
