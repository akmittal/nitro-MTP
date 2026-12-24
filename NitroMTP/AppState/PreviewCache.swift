import Foundation
import NitroMTPCore

/// Bounded temporary disk cache for streaming MTP files before opening them in Quick Look.
actor PreviewCache {
    private let cacheDirectory: URL
    private let maxBytes: UInt64
    private var entries: [UInt32: (url: URL, size: UInt64, lastAccess: Date)] = [:]

    init(maxBytes: UInt64 = 500 * 1024 * 1024) {
        self.maxBytes = maxBytes
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NitroMTPQuickLookCache", isDirectory: true)
        self.cacheDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func fetchPreview(for object: MTPObject, using session: MTPDeviceSession) async throws -> URL {
        let fm = FileManager.default
        if let existing = entries[object.handle], fm.fileExists(atPath: existing.url.path) {
            entries[object.handle] = (existing.url, existing.size, Date())
            return existing.url
        }

        let targetURL = cacheDirectory
            .appendingPathComponent("\(object.handle)-\(object.filename)")
        let bytes = try await session.downloadFile(handle: object.handle, to: targetURL)
        entries[object.handle] = (targetURL, bytes, Date())
        evictIfNeeded()
        return targetURL
    }

    func clear() {
        for entry in entries.values {
            try? FileManager.default.removeItem(at: entry.url)
        }
        entries.removeAll()
    }

    private func evictIfNeeded() {
        var total = entries.values.reduce(UInt64(0)) { $0 + $1.size }
        guard total > maxBytes else { return }

        let sorted = entries.sorted { $0.value.lastAccess < $1.value.lastAccess }
        for (handle, entry) in sorted {
            guard total > maxBytes else { break }
            try? FileManager.default.removeItem(at: entry.url)
            entries.removeValue(forKey: handle)
            total = total >= entry.size ? total - entry.size : 0
        }
    }
}
