import Foundation

/// Little-endian binary writer for MTP datasets and containers.
public struct MTPBinaryWriter: Sendable {
    public private(set) var data: Data

    public init(capacity: Int = 0) {
        self.data = Data(capacity: capacity)
    }

    public mutating func writeBytes(_ bytes: Data) {
        data.append(bytes)
    }

    public mutating func writeUInt8(_ value: UInt8) {
        data.append(value)
    }

    public mutating func writeUInt16(_ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    public mutating func writeUInt32(_ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    public mutating func writeUInt64(_ value: UInt64) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    /// Writes an MTP length-prefixed UTF-16LE null-terminated string.
    ///
    /// Empty strings are encoded as a single `0x00` byte.
    /// Non-empty strings encode `[utf16.count + 1][UTF-16LE units...][0x0000]`.
    public mutating func writeString(_ value: String) throws {
        if value.isEmpty {
            writeUInt8(0)
            return
        }

        let utf16 = Array(value.utf16)
        guard utf16.count < Int(UInt8.max) else {
            throw MTPError.malformedPacket(
                reason: "MTP string exceeds maximum length of 254 UTF-16 code units (got \(utf16.count))."
            )
        }

        writeUInt8(UInt8(utf16.count + 1))
        for unit in utf16 {
            writeUInt16(unit)
        }
        writeUInt16(0)
    }

    /// Writes an MTP array of `UInt16` prefixed with a 32-bit little-endian element count.
    public mutating func writeUInt16Array(_ values: [UInt16]) {
        writeUInt32(UInt32(values.count))
        for value in values {
            writeUInt16(value)
        }
    }

    /// Writes an MTP array of `UInt32` prefixed with a 32-bit little-endian element count.
    public mutating func writeUInt32Array(_ values: [UInt32]) {
        writeUInt32(UInt32(values.count))
        for value in values {
            writeUInt32(value)
        }
    }
}
