import Foundation

/// Errors produced by the Nitro MTP USB transport, protocol codec, session, or transfer layers.
public enum MTPError: Error, Sendable, Equatable {
    // MARK: - Transport Errors
    case deviceDisconnected
    case interfaceClaimed(byProcess: String?)
    case timeout
    case pipeStalled
    case usbError(code: Int32)

    // MARK: - Protocol Errors
    case unexpectedResponse(code: UInt16)
    case malformedPacket(reason: String)
    case invalidContainerLength(UInt32)

    // MARK: - Session Errors
    case deviceLocked
    case accessDenied
    case storageFull
    case objectNotFound
    case sessionNotOpen
    case cancelled

    // MARK: - File Errors
    case verificationFailed(expected: UInt64, actual: UInt64)
    case localIOError(String)
}

extension MTPError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .deviceDisconnected:
            return "The Android device was disconnected."
        case .interfaceClaimed(let process):
            if let process, !process.isEmpty {
                return "Another app (\(process)) is currently using the USB connection."
            }
            return "Another app is currently using the USB connection."
        case .timeout:
            return "The USB transfer timed out."
        case .pipeStalled:
            return "The USB connection stalled while communicating with the device."
        case .usbError(let code):
            return String(format: "A USB error occurred (0x%08X).", UInt32(bitPattern: code))
        case .unexpectedResponse(let code):
            return String(format: "The device returned an unexpected MTP response (0x%04X).", code)
        case .malformedPacket(let reason):
            return "Received a malformed MTP packet: \(reason)"
        case .invalidContainerLength(let length):
            return "Invalid MTP container length: \(length) bytes."
        case .deviceLocked:
            return "Your Android device is locked."
        case .accessDenied:
            return "Access to the file or folder was denied by the device."
        case .storageFull:
            return "There is not enough free space on the destination storage."
        case .objectNotFound:
            return "The requested file or folder could not be found on the device."
        case .sessionNotOpen:
            return "No active MTP session is open with the device."
        case .cancelled:
            return "The operation was cancelled."
        case .verificationFailed(let expected, let actual):
            return "File verification failed: expected \(expected) bytes, received \(actual) bytes."
        case .localIOError(let message):
            return "Local file error: \(message)"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .deviceDisconnected:
            return "Reconnect the USB cable and make sure the device is unlocked and set to File Transfer mode."
        case .interfaceClaimed(let process):
            if let process, !process.isEmpty {
                return "Quit \(process) and try connecting again."
            }
            return "Close Image Capture, Android File Transfer, or any other USB transfer tool, then try again."
        case .timeout:
            return "Unlock the device, check the USB cable, and retry the operation."
        case .pipeStalled:
            return "Try the operation again. If it keeps happening, reconnect using a direct USB port."
        case .usbError:
            return "Reconnect the device to a different USB port or cable."
        case .unexpectedResponse:
            return "Refresh the folder or reconnect the device."
        case .malformedPacket, .invalidContainerLength:
            return "Reconnect the device and retry. If the issue persists, export a diagnostic report."
        case .deviceLocked:
            return "Unlock your phone and set USB Preferences to \"File Transfer\" (MTP)."
        case .accessDenied:
            return "Unlock your phone and confirm it allows file access over USB."
        case .storageFull:
            return "Free up space on the destination volume and try again."
        case .objectNotFound:
            return "Refresh the folder to view the latest contents."
        case .sessionNotOpen:
            return "Reconnect to the device to start a new session."
        case .cancelled:
            return nil
        case .verificationFailed:
            return "Retry the transfer. The incomplete file has been discarded."
        case .localIOError:
            return "Check that the destination folder exists and is writable."
        }
    }
}
