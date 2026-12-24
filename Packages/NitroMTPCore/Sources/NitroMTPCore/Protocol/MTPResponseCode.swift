import Foundation

/// Standard MTP 1.1 / PTP (ISO 15740) response codes.
public enum MTPResponseCode: UInt16, Sendable, CaseIterable {
    case ok = 0x2001
    case generalError = 0x2002
    case sessionNotOpen = 0x2003
    case operationNotSupported = 0x2005
    case objectNotFound = 0x2009
    case invalidObjectFormatCode = 0x200B
    case storeFull = 0x200C
    case storeReadOnly = 0x200E
    case accessDenied = 0x200F
    case storeNotAvailable = 0x2013
    case deviceBusy = 0x2019
    case sessionAlreadyOpen = 0x201E

    /// Converts a non-OK response code into a user-facing `MTPError`.
    public func toMTPError() -> MTPError? {
        switch self {
        case .ok:
            return nil
        case .sessionNotOpen:
            return .sessionNotOpen
        case .objectNotFound:
            return .objectNotFound
        case .storeFull:
            return .storageFull
        case .accessDenied, .storeReadOnly:
            return .accessDenied
        case .storeNotAvailable:
            return .deviceLocked
        case .generalError, .operationNotSupported, .invalidObjectFormatCode, .deviceBusy, .sessionAlreadyOpen:
            return .unexpectedResponse(code: rawValue)
        }
    }
}
