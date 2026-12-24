import Foundation

/// In-memory cache of enumerated MTP directories keyed by `(storageID, parentHandle)`.
public struct MTPDirectoryCache: Sendable {
    public struct Key: Hashable, Sendable {
        public let storageID: UInt32
        public let parentHandle: UInt32

        public init(storageID: UInt32, parentHandle: UInt32) {
            self.storageID = storageID
            self.parentHandle = parentHandle
        }
    }

    private var entries: [Key: [MTPObject]] = [:]

    public init() {}

    public func objects(storageID: UInt32, parentHandle: UInt32) -> [MTPObject]? {
        entries[Key(storageID: storageID, parentHandle: parentHandle)]
    }

    public mutating func store(_ objects: [MTPObject], storageID: UInt32, parentHandle: UInt32) {
        entries[Key(storageID: storageID, parentHandle: parentHandle)] = objects
    }

    public mutating func invalidate(storageID: UInt32, parentHandle: UInt32) {
        entries.removeValue(forKey: Key(storageID: storageID, parentHandle: parentHandle))
    }

    public mutating func invalidateAll() {
        entries.removeAll()
    }
}
