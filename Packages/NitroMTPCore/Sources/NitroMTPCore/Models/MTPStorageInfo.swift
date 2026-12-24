import Foundation

/// Parsed MTP `StorageInfo` dataset returned by `GetStorageInfo (0x1005)`.
public struct MTPStorageInfo: Sendable, Equatable, Identifiable {
    public let storageID: UInt32
    public let storageType: UInt16
    public let filesystemType: UInt16
    public let accessCapability: UInt16
    public let maxCapacity: UInt64
    public let freeSpaceInBytes: UInt64
    public let freeSpaceInObjects: UInt32
    public let storageDescription: String
    public let volumeIdentifier: String

    public var id: UInt32 { storageID }

    public var usedSpaceInBytes: UInt64 {
        maxCapacity >= freeSpaceInBytes ? maxCapacity - freeSpaceInBytes : 0
    }

    public var isReadOnly: Bool {
        accessCapability == 0x0001 || accessCapability == 0x0002
    }

    public init(
        storageID: UInt32,
        storageType: UInt16 = 0x0003,
        filesystemType: UInt16 = 0x0002,
        accessCapability: UInt16 = 0x0000,
        maxCapacity: UInt64,
        freeSpaceInBytes: UInt64,
        freeSpaceInObjects: UInt32 = 0xFFFF_FFFF,
        storageDescription: String,
        volumeIdentifier: String = ""
    ) {
        self.storageID = storageID
        self.storageType = storageType
        self.filesystemType = filesystemType
        self.accessCapability = accessCapability
        self.maxCapacity = maxCapacity
        self.freeSpaceInBytes = freeSpaceInBytes
        self.freeSpaceInObjects = freeSpaceInObjects
        self.storageDescription = storageDescription
        self.volumeIdentifier = volumeIdentifier
    }
}
