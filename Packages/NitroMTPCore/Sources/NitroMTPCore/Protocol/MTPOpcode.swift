import Foundation

/// Standard MTP 1.1 / PTP (ISO 15740) operation codes.
public enum MTPOpcode: UInt16, Sendable, CaseIterable {
    case getDeviceInfo = 0x1001
    case openSession = 0x1002
    case closeSession = 0x1003
    case getStorageIDs = 0x1004
    case getStorageInfo = 0x1005
    case getNumObjects = 0x1006
    case getObjectHandles = 0x1007
    case getObjectInfo = 0x1008
    case getObject = 0x1009
    case getThumb = 0x100A
    case deleteObject = 0x100B
    case sendObjectInfo = 0x100C
    case sendObject = 0x100D
    case moveObject = 0x1019
    case getPartialObject = 0x101B

    // Android / MTP 1.1 Extensions
    case getPartialObject64 = 0x95C1
    case getObjectPropsSupported = 0x9801
    case getObjectPropDesc = 0x9802
    case getObjectPropValue = 0x9803
    case setObjectPropValue = 0x9804
}
