import AppKit
import Darwin
import Foundation

/// A running process known to hold exclusive claims on Android MTP USB interfaces.
public struct USBConflictingProcess: Sendable, Equatable, Identifiable {
    public let pid: Int32
    public let name: String
    public let displayName: String

    public var id: Int32 { pid }

    public init(pid: Int32, name: String, displayName: String) {
        self.pid = pid
        self.name = name
        self.displayName = displayName
    }
}

/// Detects and (when explicitly requested by the user) terminates processes competing for USB MTP interfaces.
public enum USBConflictDetector {
    /// Known macOS processes and third-party apps that claim PTP/MTP USB interfaces.
    private static let knownConflicts: [(match: String, displayName: String)] = [
        ("PTPCamera", "macOS Camera Helper (PTPCamera)"),
        ("Android File Transfer Agent", "Android File Transfer Agent"),
        ("OpenMTP", "OpenMTP"),
        ("MacDroid", "MacDroid"),
        ("Image Capture", "Image Capture"),
        ("Preview", "Preview")
    ]

    /// Inspects running processes via `NSWorkspace` and `sysctl` for known MTP interface holders.
    public static func detectConflicts() -> [USBConflictingProcess] {
        var found: [Int32: USBConflictingProcess] = [:]

        for app in NSWorkspace.shared.runningApplications {
            let candidates = [app.localizedName, app.executableURL?.lastPathComponent].compactMap { $0 }
            for candidate in candidates {
                if let match = knownConflicts.first(where: { candidate.localizedCaseInsensitiveContains($0.match) }) {
                    found[app.processIdentifier] = USBConflictingProcess(
                        pid: app.processIdentifier,
                        name: candidate,
                        displayName: match.displayName
                    )
                    break
                }
            }
        }

        for (pid, name) in listBSDProcesses() {
            guard found[pid] == nil else { continue }
            if let match = knownConflicts.first(where: { name.localizedCaseInsensitiveContains($0.match) }) {
                found[pid] = USBConflictingProcess(
                    pid: pid,
                    name: name,
                    displayName: match.displayName
                )
            }
        }

        return found.values.sorted { $0.displayName < $1.displayName }
    }

    /// Requests termination of a conflicting process. Should only be invoked after explicit user confirmation.
    @discardableResult
    public static func terminate(pid: Int32, force: Bool = false) -> Bool {
        if let app = NSRunningApplication(processIdentifier: pid) {
            return force ? app.forceTerminate() : app.terminate()
        }
        return Darwin.kill(pid, force ? SIGKILL : SIGTERM) == 0
    }

    private static func listBSDProcesses() -> [(pid: Int32, name: String)] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size: Int = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else {
            return []
        }

        let count = size / MemoryLayout<kinfo_proc>.stride
        var procs = Array(repeating: kinfo_proc(), count: count)
        guard sysctl(&mib, UInt32(mib.count), &procs, &size, nil, 0) == 0 else {
            return []
        }

        let actualCount = size / MemoryLayout<kinfo_proc>.stride
        var results: [(pid: Int32, name: String)] = []
        results.reserveCapacity(actualCount)

        for i in 0..<actualCount {
            let pid = procs[i].kp_proc.p_pid
            guard pid > 0 else { continue }
            let name = withUnsafePointer(to: &procs[i].kp_proc.p_comm) { ptr -> String in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { cStr in
                    String(cString: cStr)
                }
            }
            if !name.isEmpty {
                results.append((pid: pid, name: name))
            }
        }
        return results
    }
}
