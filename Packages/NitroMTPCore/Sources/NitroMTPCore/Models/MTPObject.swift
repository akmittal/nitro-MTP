import Foundation
import UniformTypeIdentifiers

/// Common MTP / PTP object format codes.
public enum MTPObjectFormat: UInt16, Sendable {
    case undefined = 0x3000
    case association = 0x3001 // Folder / directory
    case text = 0x3004
    case html = 0x3005
    case wav = 0x3008
    case mp3 = 0x3009
    case avi = 0x300A
    case mpeg = 0x300B
    case jpeg = 0x3801
    case bmp = 0x3804
    case gif = 0x3807
    case png = 0x380B
    case tiff = 0x380D
    case wma = 0xB901
    case ogg = 0xB902
    case aac = 0xB903
    case flac = 0xB906
    case mp4 = 0xB982
    case m4a = 0xB984
    case xml = 0xBA82

    /// Infers a best-effort MTP object format code from a filename extension.
    public static func from(filename: String) -> MTPObjectFormat {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg": return .jpeg
        case "png": return .png
        case "gif": return .gif
        case "bmp": return .bmp
        case "tif", "tiff": return .tiff
        case "txt", "md", "log": return .text
        case "htm", "html": return .html
        case "xml": return .xml
        case "wav": return .wav
        case "mp3": return .mp3
        case "ogg": return .ogg
        case "aac": return .aac
        case "flac": return .flac
        case "wma": return .wma
        case "m4a": return .m4a
        case "avi": return .avi
        case "mpg", "mpeg": return .mpeg
        case "mp4", "m4v": return .mp4
        default: return .undefined
        }
    }

    /// Maps this MTP format code to a macOS `UTType` when known.
    public var utType: UTType? {
        switch self {
        case .association: return .folder
        case .text: return .plainText
        case .html: return .html
        case .xml: return .xml
        case .wav: return .wav
        case .mp3: return .mp3
        case .avi: return .avi
        case .mpeg: return .mpeg
        case .jpeg: return .jpeg
        case .bmp: return .bmp
        case .gif: return .gif
        case .png: return .png
        case .tiff: return .tiff
        case .mp4: return .mpeg4Movie
        case .m4a: return .mpeg4Audio
        case .aac: return UTType(filenameExtension: "aac")
        case .flac: return UTType(filenameExtension: "flac")
        case .ogg: return UTType(filenameExtension: "ogg")
        case .wma: return UTType(filenameExtension: "wma")
        case .undefined: return nil
        }
    }
}

/// Represents a file or folder on an Android MTP device.
public struct MTPObject: Sendable, Equatable, Identifiable {
    /// Handle representing the root directory of a storage volume.
    public static let rootParentHandle: UInt32 = 0xFFFF_FFFF

    /// MTP `ObjectSize` property code (`UInt64`), used when `ObjectInfo` reports `0xFFFFFFFF`.
    public static let objectSizePropertyCode: UInt16 = 0xDC04

    /// Sentinel written into `ObjectInfo.objectCompressedSize` for files >= `0xFFFFFFFF` bytes.
    public static let largeFileSizeSentinel: UInt32 = 0xFFFF_FFFF

    public let handle: UInt32
    public let storageID: UInt32
    public let parentHandle: UInt32
    public let objectFormat: UInt16
    public let size: UInt64
    public let filename: String
    public let captureDate: Date?
    public let modificationDate: Date?

    public var id: UInt32 { handle }

    public var isFolder: Bool {
        objectFormat == MTPObjectFormat.association.rawValue
    }

    public var utType: UTType {
        if isFolder {
            return .folder
        }
        let ext = (filename as NSString).pathExtension
        if !ext.isEmpty, let byExt = UTType(filenameExtension: ext) {
            return byExt
        }
        if let format = MTPObjectFormat(rawValue: objectFormat), let mapped = format.utType {
            return mapped
        }
        return .data
    }

    public init(
        handle: UInt32,
        storageID: UInt32,
        parentHandle: UInt32,
        objectFormat: UInt16,
        size: UInt64,
        filename: String,
        captureDate: Date? = nil,
        modificationDate: Date? = nil
    ) {
        self.handle = handle
        self.storageID = storageID
        self.parentHandle = parentHandle
        self.objectFormat = objectFormat
        self.size = size
        self.filename = filename
        self.captureDate = captureDate
        self.modificationDate = modificationDate
    }
}
