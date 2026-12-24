import Foundation

/// MTP USB bulk container types (ISO 15740 / MTP 1.1).
public enum MTPContainerType: UInt16, Sendable, Equatable {
    case undefined = 0
    case command = 1
    case data = 2
    case response = 3
    case event = 4
}

/// Decoded header of a 12-byte MTP container.
public struct MTPContainerHeader: Sendable, Equatable {
    public let length: UInt32
    public let type: MTPContainerType
    public let code: UInt16
    public let transactionID: UInt32

    public init(length: UInt32, type: MTPContainerType, code: UInt16, transactionID: UInt32) {
        self.length = length
        self.type = type
        self.code = code
        self.transactionID = transactionID
    }

    /// True when the container uses the 4 GB+ streaming length sentinel (`0xFFFFFFFF`).
    public var usesLargePayloadSentinel: Bool {
        length == MTPContainer.largePayloadLengthSentinel
    }

    /// Expected payload byte count following the 12-byte header, or `nil` for `0xFFFFFFFF` streaming.
    public var payloadLength: Int? {
        guard !usesLargePayloadSentinel else { return nil }
        guard length >= UInt32(MTPContainer.headerSize) else { return nil }
        return Int(length) - MTPContainer.headerSize
    }
}

/// A 12-byte-framed MTP USB container (Command, Data, Response, or Event).
public struct MTPContainer: Sendable, Equatable {
    /// Fixed size of the MTP container header:
    /// `[length: UInt32][type: UInt16][code: UInt16][transactionID: UInt32]`.
    public static let headerSize = 12

    /// Sentinel length placed in the header when payload size is >= `0xFFFFFFFF - 12` bytes.
    public static let largePayloadLengthSentinel: UInt32 = 0xFFFF_FFFF

    /// Maximum number of 32-bit parameters in a command, response, or event container.
    public static let maxParameterCount = 5

    public let type: MTPContainerType
    public let code: UInt16
    public let transactionID: UInt32
    public let payload: Data

    public init(type: MTPContainerType, code: UInt16, transactionID: UInt32, payload: Data = Data()) {
        self.type = type
        self.code = code
        self.transactionID = transactionID
        self.payload = payload
    }

    public static func command(
        opcode: MTPOpcode,
        transactionID: UInt32,
        parameters: [UInt32] = []
    ) throws -> MTPContainer {
        guard parameters.count <= maxParameterCount else {
            throw MTPError.malformedPacket(
                reason: "MTP command supports at most \(maxParameterCount) parameters (got \(parameters.count))."
            )
        }
        var writer = MTPBinaryWriter(capacity: parameters.count * 4)
        for param in parameters {
            writer.writeUInt32(param)
        }
        return MTPContainer(type: .command, code: opcode.rawValue, transactionID: transactionID, payload: writer.data)
    }

    public static func data(
        opcode: MTPOpcode,
        transactionID: UInt32,
        payload: Data
    ) -> MTPContainer {
        MTPContainer(type: .data, code: opcode.rawValue, transactionID: transactionID, payload: payload)
    }

    public static func response(
        code: MTPResponseCode,
        transactionID: UInt32,
        parameters: [UInt32] = []
    ) throws -> MTPContainer {
        guard parameters.count <= maxParameterCount else {
            throw MTPError.malformedPacket(
                reason: "MTP response supports at most \(maxParameterCount) parameters (got \(parameters.count))."
            )
        }
        var writer = MTPBinaryWriter(capacity: parameters.count * 4)
        for param in parameters {
            writer.writeUInt32(param)
        }
        return MTPContainer(type: .response, code: code.rawValue, transactionID: transactionID, payload: writer.data)
    }

    public static func event(
        code: UInt16,
        transactionID: UInt32,
        parameters: [UInt32] = []
    ) throws -> MTPContainer {
        guard parameters.count <= maxParameterCount else {
            throw MTPError.malformedPacket(
                reason: "MTP event supports at most \(maxParameterCount) parameters (got \(parameters.count))."
            )
        }
        var writer = MTPBinaryWriter(capacity: parameters.count * 4)
        for param in parameters {
            writer.writeUInt32(param)
        }
        return MTPContainer(type: .event, code: code, transactionID: transactionID, payload: writer.data)
    }

    /// Encodes only the 12-byte header for streaming transfers.
    ///
    /// Pass the full `UInt64` payload size (excluding the 12-byte header). If `12 + totalPayloadSize >= 0xFFFFFFFF`,
    /// the header encodes `0xFFFFFFFF` as the sentinel length.
    public static func encodeHeader(
        type: MTPContainerType,
        code: UInt16,
        transactionID: UInt32,
        totalPayloadSize: UInt64
    ) -> Data {
        let totalLength = totalPayloadSize.addingReportingOverflow(UInt64(headerSize))
        let wireLength: UInt32
        if totalLength.overflow || totalLength.partialValue >= UInt64(largePayloadLengthSentinel) {
            wireLength = largePayloadLengthSentinel
        } else {
            wireLength = UInt32(totalLength.partialValue)
        }

        var writer = MTPBinaryWriter(capacity: headerSize)
        writer.writeUInt32(wireLength)
        writer.writeUInt16(type.rawValue)
        writer.writeUInt16(code)
        writer.writeUInt32(transactionID)
        return writer.data
    }

    /// Encodes this container (12-byte header + payload) into wire bytes.
    public func encode() -> Data {
        var result = Self.encodeHeader(
            type: type,
            code: code,
            transactionID: transactionID,
            totalPayloadSize: UInt64(payload.count)
        )
        result.append(payload)
        return result
    }

    /// Decodes a 12-byte container header from the start of `data`.
    public static func decodeHeader(from data: Data) throws -> MTPContainerHeader {
        guard data.count >= headerSize else {
            throw MTPError.malformedPacket(
                reason: "Container header too short: expected \(headerSize) bytes, got \(data.count)."
            )
        }

        var reader = MTPBinaryReader(data: data)
        let length = try reader.readUInt32()
        let rawType = try reader.readUInt16()
        let code = try reader.readUInt16()
        let transactionID = try reader.readUInt32()

        if length != largePayloadLengthSentinel && length < UInt32(headerSize) {
            throw MTPError.invalidContainerLength(length)
        }

        guard let type = MTPContainerType(rawValue: rawType) else {
            throw MTPError.malformedPacket(reason: "Unknown MTP container type: \(rawType).")
        }

        return MTPContainerHeader(length: length, type: type, code: code, transactionID: transactionID)
    }

    /// Decodes a complete container from wire bytes.
    ///
    /// For headers carrying the `0xFFFFFFFF` sentinel, all bytes following the 12-byte header
    /// are treated as the payload.
    public static func decode(from data: Data) throws -> MTPContainer {
        let header = try decodeHeader(from: data)
        let payloadStart = data.startIndex + headerSize

        if let expectedPayloadLength = header.payloadLength {
            let available = data.count - headerSize
            guard available >= expectedPayloadLength else {
                throw MTPError.malformedPacket(
                    reason: "Truncated container payload: expected \(expectedPayloadLength) bytes, got \(available)."
                )
            }
            let payloadEnd = payloadStart + expectedPayloadLength
            return MTPContainer(
                type: header.type,
                code: header.code,
                transactionID: header.transactionID,
                payload: data[payloadStart..<payloadEnd]
            )
        } else {
            return MTPContainer(
                type: header.type,
                code: header.code,
                transactionID: header.transactionID,
                payload: data[payloadStart..<data.endIndex]
            )
        }
    }

    /// Parses the payload as 32-bit little-endian command/response/event parameters.
    public func parameters() throws -> [UInt32] {
        guard payload.count % 4 == 0 else {
            throw MTPError.malformedPacket(
                reason: "Container parameter payload length (\(payload.count)) is not a multiple of 4."
            )
        }
        let count = payload.count / 4
        var reader = MTPBinaryReader(data: payload)
        var params: [UInt32] = []
        params.reserveCapacity(count)
        for _ in 0..<count {
            params.append(try reader.readUInt32())
        }
        return params
    }

    /// Interprets `code` as a known `MTPResponseCode` when `type == .response`.
    public var responseCode: MTPResponseCode? {
        guard type == .response else { return nil }
        return MTPResponseCode(rawValue: code)
    }

    /// Interprets `code` as a known `MTPOpcode` when `type == .command` or `.data`.
    public var opcode: MTPOpcode? {
        guard type == .command || type == .data else { return nil }
        return MTPOpcode(rawValue: code)
    }
}
