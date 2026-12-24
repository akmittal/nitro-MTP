import Foundation

/// Wire-level representation of the MTP `ObjectInfo` dataset used by `GetObjectInfo` and `SendObjectInfo`.
public struct MTPObjectInfo: Sendable, Equatable {
    public let storageID: UInt32
    public let objectFormat: UInt16
    public let protectionStatus: UInt16
    public let objectCompressedSize: UInt32
    public let thumbFormat: UInt16
    public let thumbCompressedSize: UInt32
    public let thumbPixWidth: UInt32
    public let thumbPixHeight: UInt32
    public let imagePixWidth: UInt32
    public let imagePixHeight: UInt32
    public let imageBitDepth: UInt32
    public let parentObject: UInt32
    public let associationType: UInt16
    public let associationDesc: UInt32
    public let sequenceNumber: UInt32
    public let filename: String
    public let captureDateString: String
    public let modificationDateString: String
    public let keywords: String

    public var isFolder: Bool {
        objectFormat == MTPObjectFormat.association.rawValue
    }

    /// True when the file is >= `0xFFFFFFFF` bytes and requires `GetObjectPropValue (0xDC04)` for the true 64-bit size.
    public var requires64BitSizeLookup: Bool {
        objectCompressedSize == MTPObject.largeFileSizeSentinel
    }

    public init(
        storageID: UInt32,
        objectFormat: UInt16,
        protectionStatus: UInt16 = 0,
        objectCompressedSize: UInt32,
        thumbFormat: UInt16 = 0,
        thumbCompressedSize: UInt32 = 0,
        thumbPixWidth: UInt32 = 0,
        thumbPixHeight: UInt32 = 0,
        imagePixWidth: UInt32 = 0,
        imagePixHeight: UInt32 = 0,
        imageBitDepth: UInt32 = 0,
        parentObject: UInt32,
        associationType: UInt16 = 0,
        associationDesc: UInt32 = 0,
        sequenceNumber: UInt32 = 0,
        filename: String,
        captureDateString: String = "",
        modificationDateString: String = "",
        keywords: String = ""
    ) {
        self.storageID = storageID
        self.objectFormat = objectFormat
        self.protectionStatus = protectionStatus
        self.objectCompressedSize = objectCompressedSize
        self.thumbFormat = thumbFormat
        self.thumbCompressedSize = thumbCompressedSize
        self.thumbPixWidth = thumbPixWidth
        self.thumbPixHeight = thumbPixHeight
        self.imagePixWidth = imagePixWidth
        self.imagePixHeight = imagePixHeight
        self.imageBitDepth = imageBitDepth
        self.parentObject = parentObject
        self.associationType = associationType
        self.associationDesc = associationDesc
        self.sequenceNumber = sequenceNumber
        self.filename = filename
        self.captureDateString = captureDateString
        self.modificationDateString = modificationDateString
        self.keywords = keywords
    }

    /// Creates an `MTPObjectInfo` suitable for `SendObjectInfo`, clamping sizes >= 4 GB to `0xFFFFFFFF`.
    public static func forUpload(
        storageID: UInt32,
        parentObject: UInt32,
        filename: String,
        fileSize: UInt64,
        objectFormat: MTPObjectFormat? = nil,
        modificationDate: Date? = nil
    ) -> MTPObjectInfo {
        let format = objectFormat ?? MTPObjectFormat.from(filename: filename)
        let compressedSize: UInt32 = fileSize >= UInt64(MTPObject.largeFileSizeSentinel)
            ? MTPObject.largeFileSizeSentinel
            : UInt32(fileSize)
        let modString = modificationDate.map(MTPDatasets.formatMTPDate) ?? ""
        return MTPObjectInfo(
            storageID: storageID,
            objectFormat: format.rawValue,
            objectCompressedSize: compressedSize,
            parentObject: parentObject,
            filename: filename,
            modificationDateString: modString
        )
    }

    /// Creates an `MTPObjectInfo` suitable for creating a new folder via `SendObjectInfo`.
    public static func forFolder(
        storageID: UInt32,
        parentObject: UInt32,
        name: String
    ) -> MTPObjectInfo {
        MTPObjectInfo(
            storageID: storageID,
            objectFormat: MTPObjectFormat.association.rawValue,
            objectCompressedSize: 0,
            parentObject: parentObject,
            associationType: 0x0001, // GenericFolder
            filename: name
        )
    }

    /// Converts this wire-level `ObjectInfo` into an `MTPObject`.
    ///
    /// Pass `overrideSize` when the caller has resolved the true 64-bit size via `GetObjectPropValue (0xDC04)`.
    public func toObject(handle: UInt32, overrideSize: UInt64? = nil) -> MTPObject {
        MTPObject(
            handle: handle,
            storageID: storageID,
            parentHandle: parentObject,
            objectFormat: objectFormat,
            size: overrideSize ?? UInt64(objectCompressedSize),
            filename: filename,
            captureDate: MTPDatasets.parseMTPDate(captureDateString),
            modificationDate: MTPDatasets.parseMTPDate(modificationDateString)
        )
    }
}

/// Binary encoders and decoders for standard MTP 1.1 datasets.
public enum MTPDatasets {
    // MARK: - DeviceInfo

    public static func decodeDeviceInfo(from data: Data) throws -> MTPDeviceInfo {
        var reader = MTPBinaryReader(data: data)
        let standardVersion = try reader.readUInt16()
        let vendorExtensionID = try reader.readUInt32()
        let vendorExtensionVersion = try reader.readUInt16()
        let vendorExtensionDesc = try reader.readString()
        let functionalMode = try reader.readUInt16()
        let operationsSupported = try reader.readUInt16Array()
        let eventsSupported = try reader.readUInt16Array()
        let devicePropertiesSupported = try reader.readUInt16Array()
        let captureFormats = try reader.readUInt16Array()
        let playbackFormats = try reader.readUInt16Array()
        let manufacturer = try reader.readString()
        let model = try reader.readString()
        let deviceVersion = try reader.readString()
        let serialNumber = try reader.readString()

        return MTPDeviceInfo(
            standardVersion: standardVersion,
            vendorExtensionID: vendorExtensionID,
            vendorExtensionVersion: vendorExtensionVersion,
            vendorExtensionDesc: vendorExtensionDesc,
            functionalMode: functionalMode,
            operationsSupported: operationsSupported,
            eventsSupported: eventsSupported,
            devicePropertiesSupported: devicePropertiesSupported,
            captureFormats: captureFormats,
            playbackFormats: playbackFormats,
            manufacturer: manufacturer,
            model: model,
            deviceVersion: deviceVersion,
            serialNumber: serialNumber
        )
    }

    public static func encodeDeviceInfo(_ info: MTPDeviceInfo) throws -> Data {
        var writer = MTPBinaryWriter()
        writer.writeUInt16(info.standardVersion)
        writer.writeUInt32(info.vendorExtensionID)
        writer.writeUInt16(info.vendorExtensionVersion)
        try writer.writeString(info.vendorExtensionDesc)
        writer.writeUInt16(info.functionalMode)
        writer.writeUInt16Array(info.operationsSupported)
        writer.writeUInt16Array(info.eventsSupported)
        writer.writeUInt16Array(info.devicePropertiesSupported)
        writer.writeUInt16Array(info.captureFormats)
        writer.writeUInt16Array(info.playbackFormats)
        try writer.writeString(info.manufacturer)
        try writer.writeString(info.model)
        try writer.writeString(info.deviceVersion)
        try writer.writeString(info.serialNumber)
        return writer.data
    }

    // MARK: - StorageInfo

    public static func decodeStorageInfo(from data: Data, storageID: UInt32) throws -> MTPStorageInfo {
        var reader = MTPBinaryReader(data: data)
        let storageType = try reader.readUInt16()
        let filesystemType = try reader.readUInt16()
        let accessCapability = try reader.readUInt16()
        let maxCapacity = try reader.readUInt64()
        let freeSpaceInBytes = try reader.readUInt64()
        let freeSpaceInObjects = try reader.readUInt32()
        let storageDescription = try reader.readString()
        let volumeIdentifier = try reader.readString()

        return MTPStorageInfo(
            storageID: storageID,
            storageType: storageType,
            filesystemType: filesystemType,
            accessCapability: accessCapability,
            maxCapacity: maxCapacity,
            freeSpaceInBytes: freeSpaceInBytes,
            freeSpaceInObjects: freeSpaceInObjects,
            storageDescription: storageDescription,
            volumeIdentifier: volumeIdentifier
        )
    }

    public static func encodeStorageInfo(_ info: MTPStorageInfo) throws -> Data {
        var writer = MTPBinaryWriter()
        writer.writeUInt16(info.storageType)
        writer.writeUInt16(info.filesystemType)
        writer.writeUInt16(info.accessCapability)
        writer.writeUInt64(info.maxCapacity)
        writer.writeUInt64(info.freeSpaceInBytes)
        writer.writeUInt32(info.freeSpaceInObjects)
        try writer.writeString(info.storageDescription)
        try writer.writeString(info.volumeIdentifier)
        return writer.data
    }

    // MARK: - ObjectInfo

    public static func decodeObjectInfo(from data: Data) throws -> MTPObjectInfo {
        var reader = MTPBinaryReader(data: data)
        let storageID = try reader.readUInt32()
        let objectFormat = try reader.readUInt16()
        let protectionStatus = try reader.readUInt16()
        let objectCompressedSize = try reader.readUInt32()
        let thumbFormat = try reader.readUInt16()
        let thumbCompressedSize = try reader.readUInt32()
        let thumbPixWidth = try reader.readUInt32()
        let thumbPixHeight = try reader.readUInt32()
        let imagePixWidth = try reader.readUInt32()
        let imagePixHeight = try reader.readUInt32()
        let imageBitDepth = try reader.readUInt32()
        let parentObject = try reader.readUInt32()
        let associationType = try reader.readUInt16()
        let associationDesc = try reader.readUInt32()
        let sequenceNumber = try reader.readUInt32()
        let filename = try reader.readString()
        let captureDateString = try reader.readString()
        let modificationDateString = try reader.readString()
        let keywords = try reader.readString()

        return MTPObjectInfo(
            storageID: storageID,
            objectFormat: objectFormat,
            protectionStatus: protectionStatus,
            objectCompressedSize: objectCompressedSize,
            thumbFormat: thumbFormat,
            thumbCompressedSize: thumbCompressedSize,
            thumbPixWidth: thumbPixWidth,
            thumbPixHeight: thumbPixHeight,
            imagePixWidth: imagePixWidth,
            imagePixHeight: imagePixHeight,
            imageBitDepth: imageBitDepth,
            parentObject: parentObject,
            associationType: associationType,
            associationDesc: associationDesc,
            sequenceNumber: sequenceNumber,
            filename: filename,
            captureDateString: captureDateString,
            modificationDateString: modificationDateString,
            keywords: keywords
        )
    }

    public static func encodeObjectInfo(_ info: MTPObjectInfo) throws -> Data {
        var writer = MTPBinaryWriter()
        writer.writeUInt32(info.storageID)
        writer.writeUInt16(info.objectFormat)
        writer.writeUInt16(info.protectionStatus)
        writer.writeUInt32(info.objectCompressedSize)
        writer.writeUInt16(info.thumbFormat)
        writer.writeUInt32(info.thumbCompressedSize)
        writer.writeUInt32(info.thumbPixWidth)
        writer.writeUInt32(info.thumbPixHeight)
        writer.writeUInt32(info.imagePixWidth)
        writer.writeUInt32(info.imagePixHeight)
        writer.writeUInt32(info.imageBitDepth)
        writer.writeUInt32(info.parentObject)
        writer.writeUInt16(info.associationType)
        writer.writeUInt32(info.associationDesc)
        writer.writeUInt32(info.sequenceNumber)
        try writer.writeString(info.filename)
        try writer.writeString(info.captureDateString)
        try writer.writeString(info.modificationDateString)
        try writer.writeString(info.keywords)
        return writer.data
    }

    // MARK: - MTP DateTime (ISO 15740 §3.2.5)

    /// Parses an MTP timestamp string (`yyyyMMdd'T'HHmmss`, optional `.s` fraction and `Z`/`±HHmm` zone).
    public static func parseMTPDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 15 else { return nil }

        // Separate date/time core from optional fractional seconds and timezone.
        let dateTimePart: Substring
        var timezoneSuffix: Substring = ""

        if let zIndex = trimmed.firstIndex(of: "Z") {
            dateTimePart = trimmed[..<zIndex]
            timezoneSuffix = "Z"
        } else if let plusIndex = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 15)...].firstIndex(of: "+") {
            dateTimePart = trimmed[..<plusIndex]
            timezoneSuffix = trimmed[plusIndex...]
        } else if let minusIndex = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 15)...].firstIndex(of: "-") {
            dateTimePart = trimmed[..<minusIndex]
            timezoneSuffix = trimmed[minusIndex...]
        } else {
            dateTimePart = trimmed[...]
        }

        let core = dateTimePart.prefix(15)
        guard core.count == 15 else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"

        if timezoneSuffix == "Z" {
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
        } else if timezoneSuffix.count == 5,
                  let sign = timezoneSuffix.first == "-" ? -1 : (timezoneSuffix.first == "+" ? 1 : nil),
                  let hours = Int(timezoneSuffix.dropFirst().prefix(2)),
                  let minutes = Int(timezoneSuffix.dropFirst(3).prefix(2)) {
            formatter.timeZone = TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60))
        } else {
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
        }

        return formatter.date(from: String(core))
    }

    /// Formats a `Date` as an MTP UTC timestamp string (`yyyyMMdd'T'HHmmss`).
    public static func formatMTPDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        return formatter.string(from: date)
    }
}
