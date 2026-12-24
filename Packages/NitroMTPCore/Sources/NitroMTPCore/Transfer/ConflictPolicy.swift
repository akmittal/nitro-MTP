import Foundation

/// Default policy for handling filename collisions during transfers.
public enum ConflictAction: String, Sendable, Equatable, CaseIterable {
    case ask
    case replace
    case skip
    case keepBoth
}

/// Concrete resolution chosen for a single filename conflict.
public enum ConflictResolution: Sendable, Equatable {
    case replace
    case skip
    case keepBoth
}

/// Describes a filename collision between a source file and an existing destination file.
public struct TransferConflict: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let filename: String
    public let direction: TransferDirection
    public let sourceSize: UInt64
    public let destinationSize: UInt64?
    public let sourceDate: Date?
    public let destinationDate: Date?

    public init(
        id: UUID = UUID(),
        filename: String,
        direction: TransferDirection,
        sourceSize: UInt64,
        destinationSize: UInt64?,
        sourceDate: Date?,
        destinationDate: Date?
    ) {
        self.id = id
        self.filename = filename
        self.direction = direction
        self.sourceSize = sourceSize
        self.destinationSize = destinationSize
        self.sourceDate = sourceDate
        self.destinationDate = destinationDate
    }
}

/// Filename collision naming helpers.
public enum ConflictNaming {
    /// Generates a non-colliding filename such as `photo (2).jpg` or `README (2)`.
    public static func uniqueFilename(for original: String, existingNames: Set<String>) -> String {
        if !existingNames.contains(original) {
            return original
        }

        let ns = original as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? original : ns.deletingPathExtension

        var counter = 2
        while true {
            let candidate = ext.isEmpty
                ? "\(stem) (\(counter))"
                : "\(stem) (\(counter)).\(ext)"
            if !existingNames.contains(candidate) {
                return candidate
            }
            counter += 1
        }
    }
}
