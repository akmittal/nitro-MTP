import Foundation

/// Bounds-checked little-endian binary reader for MTP datasets and containers.
public struct MTPBinaryReader: Sendable {
    public let data: Data
    public private(set) var offset: Int

    public init(data: Data) {
        self.data = data
        self.offset = 0
    }

    /// Number of unread bytes remaining in the buffer.
    public var remainingCount: Int {
        data.count - offset
    }

    /// Whether the cursor has reached the end of the buffer.
    public var isAtEnd: Bool {
        offset >= data.count
    }

    private mutating func ensureAvailable(_ count: Int, context: String) throws {
        guard count >= 0, remainingCount >= count else {
            throw MTPError.malformedPacket(
                reason: "Truncated buffer while reading \(context): need \(count) bytes, have \(remainingCount)."
            )
        }
    }

    public mutating func skip(_ count: Int) throws {
        try ensureAvailable(count, context: "skip")
        offset += count
    }

    public mutating func readBytes(count: Int) throws -> Data {
        try ensureAvailable(count, context: "\(count) raw bytes")
        let start = data.startIndex + offset
        let end = start + count
        offset += count
        return data[start..<end]
    }

    public mutating func readRemainingBytes() -> Data {
        let start = data.startIndex + offset
        offset = data.count
        return data[start..<data.endIndex]
    }

    public mutating func readUInt8() throws -> UInt8 {
        try ensureAvailable(1, context: "UInt8")
        let value = data[data.startIndex + offset]
        offset += 1
        return value
    }

    public mutating func readUInt16() throws -> UInt16 {
        try ensureAvailable(2, context: "UInt16")
        let base = data.startIndex + offset
        let value = UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
        offset += 2
        return value
    }

    public mutating func readUInt32() throws -> UInt32 {
        try ensureAvailable(4, context: "UInt32")
        let base = data.startIndex + offset
        let b0 = UInt32(data[base])
        let b1 = UInt32(data[base + 1]) << 8
        let b2 = UInt32(data[base + 2]) << 16
        let b3 = UInt32(data[base + 3]) << 24
        offset += 4
        return b0 | b1 | b2 | b3
    }

    public mutating func readUInt64() throws -> UInt64 {
        let low = try readUInt32()
        let high = try readUInt32()
        return UInt64(low) | (UInt64(high) << 32)
    }

    /// Reads an MTP length-prefixed UTF-16LE null-terminated string.
    ///
    /// Wire format: `[numChars: UInt8][UTF-16LE code units * numChars]`.
    /// When `numChars == 0`, the string is empty with no following bytes.
    public mutating func readString() throws -> String {
        let charCount = Int(try readUInt8())
        guard charCount > 0 else {
            return ""
        }

        let byteCount = charCount * 2
        try ensureAvailable(byteCount, context: "MTP string (\(charCount) UTF-16 code units)")

        var codeUnits: [UInt16] = []
        codeUnits.reserveCapacity(charCount)
        for _ in 0..<charCount {
            codeUnits.append(try readUInt16())
        }

        // Strip trailing null terminator(s) per MTP specification.
        while codeUnits.last == 0 {
            codeUnits.removeLast()
        }

        guard let string = String(utf16CodeUnits: codeUnits, count: codeUnits.count) as String? else {
            throw MTPError.malformedPacket(reason: "Invalid UTF-16LE string sequence.")
        }
        return string
    }

    /// Reads an MTP array of `UInt16` prefixed with a 32-bit little-endian element count.
    public mutating func readUInt16Array() throws -> [UInt16] {
        let count = Int(try readUInt32())
        guard count >= 0, count <= remainingCount / 2 else {
            throw MTPError.malformedPacket(
                reason: "Truncated UInt16 array: declared \(count) elements, only \(remainingCount) bytes available."
            )
        }
        var result: [UInt16] = []
        result.reserveCapacity(count)
        for _ in 0..<count {
            result.append(try readUInt16())
        }
        return result
    }

    /// Reads an MTP array of `UInt32` prefixed with a 32-bit little-endian element count.
    public mutating func readUInt32Array() throws -> [UInt32] {
        let count = Int(try readUInt32())
        guard count >= 0, count <= remainingCount / 4 else {
            throw MTPError.malformedPacket(
                reason: "Truncated UInt32 array: declared \(count) elements, only \(remainingCount) bytes available."
            )
        }
        var result: [UInt32] = []
        result.reserveCapacity(count)
        for _ in 0..<count {
            result.append(try readUInt32())
        }
        return result
    }
}
