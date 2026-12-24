import AppKit
import Foundation
import NitroMTPCore
import UniformTypeIdentifiers

/// Helpers for dragging files between Finder and Nitro MTP.
enum FinderDragDropBridge {
    /// Extracts local file URLs from SwiftUI drop `NSItemProvider`s.
    @MainActor
    static func resolveFileURLs(from providers: [NSItemProvider]) async -> [URL] {
        var resolved: [URL] = []
        for provider in providers {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
            if let url = await loadFileURL(from: provider) {
                resolved.append(url)
            }
        }
        return resolved
    }

    @MainActor
    private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Creates an `NSFilePromiseProvider` for dragging an MTP file directly to Finder.
    static func makeFilePromise(
        for object: MTPObject,
        delegate: any NSFilePromiseProviderDelegate
    ) -> NSFilePromiseProvider {
        let provider = NSFilePromiseProvider(
            fileType: object.utType.identifier,
            delegate: delegate
        )
        provider.userInfo = object.handle
        return provider
    }
}
