import Foundation
import Testing
@testable import NitroMTPCore

@Suite("MTPBinaryReader & MTPBinaryWriter")
struct MTPBinaryTests {
    @Test("Round-trip little-endian integer primitives")
    func integerRoundTrip() throws {
        var writer = MTPBinaryWriter()
        writer.writeUInt8(0xAB)
        writer.writeUInt16(0x1234)
        writer.writeUInt32(0x89AB_CDEF)
        writer.writeUInt64(0x0123_4567_89AB_CDEF)

        let expectedBytes: [UInt8] = [
            0xAB,
            0x34, 0x12,
            0xEF, 0xCD, 0xAB, 0x89,
            0xEF, 0xCD, 0xAB, 0x89, 0x67, 0x45, 0x23, 0x01
        ]
        #expect(Array(writer.data) == expectedBytes)

        var reader = MTPBinaryReader(data: writer.data)
        #expect(try reader.readUInt8() == 0xAB)
        #expect(try reader.readUInt16() == 0x1234)
        #expect(try reader.readUInt32() == 0x89AB_CDEF)
        #expect(try reader.readUInt64() == 0x0123_4567_89AB_CDEF)
        #expect(reader.isAtEnd)
        #expect(reader.remainingCount == 0)
    }

    @Test("Empty MTP string encodes as a single zero byte")
    func emptyString() throws {
        var writer = MTPBinaryWriter()
        try writer.writeString("")
        #expect(Array(writer.data) == [0x00])

        var reader = MTPBinaryReader(data: writer.data)
        #expect(try reader.readString() == "")
        #expect(reader.isAtEnd)
    }

    @Test("Unicode strings including accents, CJK, and emoji surrogate pairs round-trip")
    func unicodeStrings() throws {
        let samples = [
            "hello.jpg",
            "café.mp4",
            "日本語ファイル.pdf",
            "vacation 🏖️ 2026.mov",
            "A\u{00E9}中🚀"
        ]

        var writer = MTPBinaryWriter()
        for sample in samples {
            try writer.writeString(sample)
        }

        var reader = MTPBinaryReader(data: writer.data)
        for sample in samples {
            #expect(try reader.readString() == sample)
        }
        #expect(reader.isAtEnd)
    }

    @Test("UInt16 and UInt32 arrays round-trip")
    func arrayRoundTrip() throws {
        var writer = MTPBinaryWriter()
        writer.writeUInt16Array([0x1001, 0x1002, 0x9803])
        writer.writeUInt32Array([0x0001_0001, 0x0002_0002])
        writer.writeUInt32Array([])

        var reader = MTPBinaryReader(data: writer.data)
        #expect(try reader.readUInt16Array() == [0x1001, 0x1002, 0x9803])
        #expect(try reader.readUInt32Array() == [0x0001_0001, 0x0002_0002])
        #expect(try reader.readUInt32Array() == [])
        #expect(reader.isAtEnd)
    }

    @Test("Overly long MTP string throws malformedPacket")
    func stringTooLong() {
        let tooLong = String(repeating: "a", count: 255)
        var writer = MTPBinaryWriter()
        #expect(throws: MTPError.self) {
            try writer.writeString(tooLong)
        }
    }

    @Test("Truncated buffers safely throw malformedPacket instead of crashing")
    func truncatedReads() {
        var r1 = MTPBinaryReader(data: Data([0x01]))
        #expect(throws: MTPError.self) { _ = try r1.readUInt16() }

        var r2 = MTPBinaryReader(data: Data([0x01, 0x02, 0x03]))
        #expect(throws: MTPError.self) { _ = try r2.readUInt32() }

        var r3 = MTPBinaryReader(data: Data([0x01, 0x02, 0x03, 0x04]))
        #expect(throws: MTPError.self) { _ = try r3.readUInt64() }

        // String claims 5 UTF-16 code units (10 bytes) but only 2 bytes follow.
        var r4 = MTPBinaryReader(data: Data([0x05, 0x41, 0x00]))
        #expect(throws: MTPError.self) { _ = try r4.readString() }

        // UInt32 array claims 100 elements on a 4-byte buffer.
        var r5 = MTPBinaryReader(data: Data([0x64, 0x00, 0x00, 0x00]))
        #expect(throws: MTPError.self) { _ = try r5.readUInt32Array() }

        // UInt32 array with huge count must not overflow or trap.
        var r6 = MTPBinaryReader(data: Data([0xFF, 0xFF, 0xFF, 0xFF]))
        #expect(throws: MTPError.self) { _ = try r6.readUInt32Array() }
    }
}
