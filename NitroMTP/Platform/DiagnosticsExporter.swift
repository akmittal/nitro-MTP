import AppKit
import Foundation
import NitroMTPCore
import UniformTypeIdentifiers

/// Exports a sanitized diagnostic report (device metadata, storage summary, and USB conflicts).
@MainActor
enum DiagnosticsExporter {
    static func generateReport(
        deviceInfo: MTPDeviceInfo?,
        storages: [MTPStorageInfo],
        conflicts: [USBConflictingProcess]
    ) -> String {
        var lines: [String] = []
        lines.append("Nitro MTP Diagnostic Report")
        lines.append("Generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("")

        lines.append("== Device Info ==")
        if let info = deviceInfo {
            lines.append("Manufacturer: \(info.manufacturer)")
            lines.append("Model: \(info.model)")
            lines.append("Device Version: \(info.deviceVersion)")
            lines.append("Standard Version: \(info.standardVersion)")
            lines.append("Vendor Extension: \(info.vendorExtensionDesc)")
            lines.append("Supported Opcodes: \(info.operationsSupported.count)")
        } else {
            lines.append("No device connected.")
        }
        lines.append("")

        lines.append("== Storages ==")
        if storages.isEmpty {
            lines.append("None")
        } else {
            for s in storages {
                lines.append("- \(s.storageDescription) (0x\(String(s.storageID, radix: 16))): \(s.freeSpaceInBytes) / \(s.maxCapacity) bytes free")
            }
        }
        lines.append("")

        lines.append("== USB Conflicting Processes ==")
        if conflicts.isEmpty {
            lines.append("None detected")
        } else {
            for c in conflicts {
                lines.append("- \(c.displayName) (PID \(c.pid))")
            }
        }

        return lines.joined(separator: "\n")
    }

    static func presentSavePanel(
        deviceInfo: MTPDeviceInfo?,
        storages: [MTPStorageInfo],
        conflicts: [USBConflictingProcess]
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "NitroMTP-Diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let report = generateReport(deviceInfo: deviceInfo, storages: storages, conflicts: conflicts)
        try? report.write(to: url, atomically: true, encoding: .utf8)
    }
}
