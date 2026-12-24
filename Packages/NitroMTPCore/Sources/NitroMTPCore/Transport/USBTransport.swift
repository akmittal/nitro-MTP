import Foundation

/// Abstraction over a USB bulk-endpoint transport used by `MTPDeviceSession`.
///
/// Conforming types must be safe to call from actor-isolated contexts (`Sendable`).
/// Sending an empty `Data()` via `writeBulk(_:timeout:)` transmits a USB Zero-Length Packet (ZLP),
/// and `readBulk(maxLength:timeout:)` returning empty `Data()` indicates a ZLP was received.
public protocol USBTransport: Sendable {
    var maxPacketSizeIn: Int { get }
    var maxPacketSizeOut: Int { get }
    var vendorID: UInt16 { get }
    var productID: UInt16 { get }

    func open() async throws
    func close() async
    func writeBulk(_ data: Data, timeout: Duration) async throws
    func readBulk(maxLength: Int, timeout: Duration) async throws -> Data
    func clearPipeStall() async throws
    func cancelAll() async
}
