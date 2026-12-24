import Foundation
import Testing
import UniformTypeIdentifiers
@testable import NitroMTPCore

@Suite("MTPDatasets & Models")
struct MTPDatasetsTests {
    @Test("DeviceInfo dataset round-trips with opcodes and vendor extension metadata")
    func deviceInfoRoundTrip() throws {
        let expected = MTPDeviceInfo(
            standardVersion: 100,
            vendorExtensionID: 6,
            vendorExtensionVersion: 100,
            vendorExtensionDesc: "microsoft.com: 1.0;",
            functionalMode: 0,
            operationsSupported: [
                MTPOpcode.getDeviceInfo.rawValue,
                MTPOpcode.openSession.rawValue,
                MTPOpcode.getObjectHandles.rawValue,
                MTPOpcode.getPartialObject64.rawValue
            ],
            eventsSupported: [0x4002, 0x4003],
            devicePropertiesSupported: [0x5001],
            captureFormats: [MTPObjectFormat.jpeg.rawValue],
            playbackFormats: [MTPObjectFormat.association.rawValue, MTPObjectFormat.mp4.rawValue],
            manufacturer: "Google",
            model: "Pixel 9 Pro",
            deviceVersion: "15.0",
            serialNumber: "ABC123XYZ"
        )

        let wire = try MTPDatasets.encodeDeviceInfo(expected)
        let decoded = try MTPDatasets.decodeDeviceInfo(from: wire)
        #expect(decoded == expected)
        #expect(decoded.supports(.getPartialObject64))
        #expect(!decoded.supports(.moveObject))
    }

    @Test("StorageInfo dataset round-trips 64-bit capacities and read-only flag")
    func storageInfoRoundTrip() throws {
        let total: UInt64 = 256 * 1024 * 1024 * 1024
        let free: UInt64 = 128 * 1024 * 1024 * 1024
        let expected = MTPStorageInfo(
            storageID: 0x0001_0001,
            storageType: 0x0003,
            filesystemType: 0x0002,
            accessCapability: 0x0000,
            maxCapacity: total,
            freeSpaceInBytes: free,
            freeSpaceInObjects: 0xFFFF_FFFF,
            storageDescription: "Internal shared storage",
            volumeIdentifier: "VOL-1"
        )

        let wire = try MTPDatasets.encodeStorageInfo(expected)
        let decoded = try MTPDatasets.decodeStorageInfo(from: wire, storageID: 0x0001_0001)
        #expect(decoded == expected)
        #expect(decoded.usedSpaceInBytes == total - free)
        #expect(!decoded.isReadOnly)
    }

    @Test("ObjectInfo decodes folder and parses MTP date strings")
    func objectInfoFolderAndDates() throws {
        let folderInfo = MTPObjectInfo.forFolder(
            storageID: 0x0001_0001,
            parentObject: MTPObject.rootParentHandle,
            name: "DCIM"
        )
        let wire = try MTPDatasets.encodeObjectInfo(folderInfo)
        let decoded = try MTPDatasets.decodeObjectInfo(from: wire)
        #expect(decoded == folderInfo)
        #expect(decoded.isFolder)
        #expect(!decoded.requires64BitSizeLookup)

        let folderObj = decoded.toObject(handle: 42)
        #expect(folderObj.isFolder)
        #expect(folderObj.utType == .folder)
        #expect(folderObj.handle == 42)

        let fileInfo = MTPObjectInfo(
            storageID: 0x0001_0001,
            objectFormat: MTPObjectFormat.jpeg.rawValue,
            objectCompressedSize: 4_250_000,
            parentObject: 42,
            filename: "IMG_0001.jpg",
            captureDateString: "20261224T083015",
            modificationDateString: "20261224T083500Z"
        )
        let fileDecoded = try MTPDatasets.decodeObjectInfo(from: try MTPDatasets.encodeObjectInfo(fileInfo))
        let fileObj = fileDecoded.toObject(handle: 100)
        #expect(!fileObj.isFolder)
        #expect(fileObj.size == 4_250_000)
        #expect(fileObj.utType == .jpeg)
        #expect(fileObj.captureDate != nil)
        #expect(fileObj.modificationDate != nil)
    }

    @Test("ObjectInfo for >= 4 GB upload sets 0xFFFFFFFF sentinel and preserves 64-bit override")
    func largeFileObjectInfo() throws {
        let fiveGB: UInt64 = 5 * 1024 * 1024 * 1024
        let uploadInfo = MTPObjectInfo.forUpload(
            storageID: 0x0001_0001,
            parentObject: 10,
            filename: "4k_video.mp4",
            fileSize: fiveGB
        )
        #expect(uploadInfo.objectCompressedSize == MTPObject.largeFileSizeSentinel)
        #expect(uploadInfo.requires64BitSizeLookup)
        #expect(uploadInfo.objectFormat == MTPObjectFormat.mp4.rawValue)

        let wire = try MTPDatasets.encodeObjectInfo(uploadInfo)
        let decoded = try MTPDatasets.decodeObjectInfo(from: wire)
        #expect(decoded.requires64BitSizeLookup)

        let object = decoded.toObject(handle: 999, overrideSize: fiveGB)
        #expect(object.size == fiveGB)
        #expect(object.utType == .mpeg4Movie)
    }

    @Test("MTP date parsing handles timezone offsets and rejects malformed strings")
    func dateParsing() {
        let utc = MTPDatasets.parseMTPDate("20261224T083000Z")
        let plus530 = MTPDatasets.parseMTPDate("20261224T140000+0530")
        #expect(utc != nil)
        #expect(utc == plus530)

        let formatted = utc.map(MTPDatasets.formatMTPDate)
        #expect(formatted == "20261224T083000")

        #expect(MTPDatasets.parseMTPDate("") == nil)
        #expect(MTPDatasets.parseMTPDate("invalid") == nil)
    }

    @Test("Truncated dataset payloads throw malformedPacket")
    func truncatedDatasets() {
        #expect(throws: MTPError.self) {
            _ = try MTPDatasets.decodeDeviceInfo(from: Data([0x01, 0x02]))
        }
        #expect(throws: MTPError.self) {
            _ = try MTPDatasets.decodeStorageInfo(from: Data([0x01, 0x02]), storageID: 1)
        }
        #expect(throws: MTPError.self) {
            _ = try MTPDatasets.decodeObjectInfo(from: Data([0x01, 0x02]))
        }
    }
}
