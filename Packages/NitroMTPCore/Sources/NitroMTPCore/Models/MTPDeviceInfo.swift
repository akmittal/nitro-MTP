import Foundation

/// Parsed MTP `DeviceInfo` dataset returned by `GetDeviceInfo (0x1001)`.
public struct MTPDeviceInfo: Sendable, Equatable {
    public let standardVersion: UInt16
    public let vendorExtensionID: UInt32
    public let vendorExtensionVersion: UInt16
    public let vendorExtensionDesc: String
    public let functionalMode: UInt16
    public let operationsSupported: [UInt16]
    public let eventsSupported: [UInt16]
    public let devicePropertiesSupported: [UInt16]
    public let captureFormats: [UInt16]
    public let playbackFormats: [UInt16]
    public let manufacturer: String
    public let model: String
    public let deviceVersion: String
    public let serialNumber: String

    public init(
        standardVersion: UInt16 = 100,
        vendorExtensionID: UInt32 = 6,
        vendorExtensionVersion: UInt16 = 100,
        vendorExtensionDesc: String = "",
        functionalMode: UInt16 = 0,
        operationsSupported: [UInt16] = [],
        eventsSupported: [UInt16] = [],
        devicePropertiesSupported: [UInt16] = [],
        captureFormats: [UInt16] = [],
        playbackFormats: [UInt16] = [],
        manufacturer: String,
        model: String,
        deviceVersion: String = "",
        serialNumber: String = ""
    ) {
        self.standardVersion = standardVersion
        self.vendorExtensionID = vendorExtensionID
        self.vendorExtensionVersion = vendorExtensionVersion
        self.vendorExtensionDesc = vendorExtensionDesc
        self.functionalMode = functionalMode
        self.operationsSupported = operationsSupported
        self.eventsSupported = eventsSupported
        self.devicePropertiesSupported = devicePropertiesSupported
        self.captureFormats = captureFormats
        self.playbackFormats = playbackFormats
        self.manufacturer = manufacturer
        self.model = model
        self.deviceVersion = deviceVersion
        self.serialNumber = serialNumber
    }

    public func supports(_ opcode: MTPOpcode) -> Bool {
        operationsSupported.contains(opcode.rawValue)
    }
}
