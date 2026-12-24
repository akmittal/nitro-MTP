import Foundation
import Testing
@testable import NitroMTPCore

@Suite("MTPContainer, Opcodes & Response Codes")
struct MTPContainerTests {
    @Test("Command container encodes exact 12-byte header and up to 5 parameters")
    func commandRoundTrip() throws {
        let params: [UInt32] = [0x0001_0001, 0x0000_0000, 0xFFFF_FFFF, 0x1234_5678, 0xCAFE_BABE]
        let container = try MTPContainer.command(
            opcode: .getObjectHandles,
            transactionID: 7,
            parameters: params
        )
        let bytes = container.encode()
        #expect(bytes.count == 12 + 20)

        let expectedHeader: [UInt8] = [
            0x20, 0x00, 0x00, 0x00, // length = 32
            0x01, 0x00,             // type = Command (1)
            0x07, 0x10,             // code = GetObjectHandles (0x1007)
            0x07, 0x00, 0x00, 0x00  // transactionID = 7
        ]
        #expect(Array(bytes.prefix(12)) == expectedHeader)

        let decoded = try MTPContainer.decode(from: bytes)
        #expect(decoded.type == .command)
        #expect(decoded.opcode == .getObjectHandles)
        #expect(decoded.transactionID == 7)
        #expect(try decoded.parameters() == params)
    }

    @Test("Data, Response, and Event containers round-trip")
    func containerTypesRoundTrip() throws {
        let payload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x01])
        let dataContainer = MTPContainer.data(opcode: .getObject, transactionID: 42, payload: payload)
        let decodedData = try MTPContainer.decode(from: dataContainer.encode())
        #expect(decodedData.type == .data)
        #expect(decodedData.opcode == .getObject)
        #expect(decodedData.transactionID == 42)
        #expect(decodedData.payload == payload)

        let response = try MTPContainer.response(code: .ok, transactionID: 42, parameters: [0x0001_0001])
        let decodedResponse = try MTPContainer.decode(from: response.encode())
        #expect(decodedResponse.type == .response)
        #expect(decodedResponse.responseCode == .ok)
        #expect(decodedResponse.transactionID == 42)
        #expect(try decodedResponse.parameters() == [0x0001_0001])

        let event = try MTPContainer.event(code: 0x4002, transactionID: 0xFFFF_FFFF, parameters: [0x1234])
        let decodedEvent = try MTPContainer.decode(from: event.encode())
        #expect(decodedEvent.type == .event)
        #expect(decodedEvent.code == 0x4002)
        #expect(decodedEvent.transactionID == 0xFFFF_FFFF)
        #expect(try decodedEvent.parameters() == [0x1234])
    }

    @Test("Large payload >= 4 GB uses 0xFFFFFFFF header length sentinel")
    func largePayloadSentinel() throws {
        let fiveGB: UInt64 = 5 * 1024 * 1024 * 1024
        let headerBytes = MTPContainer.encodeHeader(
            type: .data,
            code: MTPOpcode.sendObject.rawValue,
            transactionID: 99,
            totalPayloadSize: fiveGB
        )
        #expect(headerBytes.count == 12)

        let header = try MTPContainer.decodeHeader(from: headerBytes)
        #expect(header.length == MTPContainer.largePayloadLengthSentinel)
        #expect(header.usesLargePayloadSentinel)
        #expect(header.payloadLength == nil)
        #expect(header.type == .data)
        #expect(header.code == MTPOpcode.sendObject.rawValue)
        #expect(header.transactionID == 99)

        // Decoding a container with sentinel length returns all remaining bytes as payload.
        var wire = headerBytes
        wire.append(Data([0x01, 0x02, 0x03]))
        let decoded = try MTPContainer.decode(from: wire)
        #expect(decoded.payload == Data([0x01, 0x02, 0x03]))
    }

    @Test("Invalid command parameter count and malformed headers throw")
    func invalidContainers() {
        #expect(throws: MTPError.self) {
            _ = try MTPContainer.command(opcode: .openSession, transactionID: 1, parameters: [1, 2, 3, 4, 5, 6])
        }

        // Shorter than 12 bytes
        #expect(throws: MTPError.self) {
            _ = try MTPContainer.decodeHeader(from: Data(repeating: 0, count: 11))
        }

        // Length field < 12
        let shortLength = Data([0x08, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x10, 0x01, 0x00, 0x00, 0x00])
        #expect(throws: MTPError.invalidContainerLength(8)) {
            _ = try MTPContainer.decodeHeader(from: shortLength)
        }

        // Unknown container type 9
        let badType = Data([0x0C, 0x00, 0x00, 0x00, 0x09, 0x00, 0x01, 0x10, 0x01, 0x00, 0x00, 0x00])
        #expect(throws: MTPError.self) {
            _ = try MTPContainer.decodeHeader(from: badType)
        }

        // Header declares 16 bytes total, only 12 bytes present
        let truncatedPayload = Data([0x10, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x10, 0x01, 0x00, 0x00, 0x00])
        #expect(throws: MTPError.self) {
            _ = try MTPContainer.decode(from: truncatedPayload)
        }
    }

    @Test("Response codes map cleanly to MTPError")
    func responseCodeMapping() {
        #expect(MTPResponseCode.ok.toMTPError() == nil)
        #expect(MTPResponseCode.sessionNotOpen.toMTPError() == .sessionNotOpen)
        #expect(MTPResponseCode.objectNotFound.toMTPError() == .objectNotFound)
        #expect(MTPResponseCode.storeFull.toMTPError() == .storageFull)
        #expect(MTPResponseCode.storeReadOnly.toMTPError() == .accessDenied)
        #expect(MTPResponseCode.accessDenied.toMTPError() == .accessDenied)
        #expect(MTPResponseCode.storeNotAvailable.toMTPError() == .deviceLocked)
        #expect(MTPResponseCode.deviceBusy.toMTPError() == .unexpectedResponse(code: MTPResponseCode.deviceBusy.rawValue))
    }
}
