import Foundation

/// Vendor-specific MTP protocol quirks and tuning parameters.
public struct MTPQuirks: Sendable, Equatable {
    /// Default streaming chunk size in bytes (2 MB).
    public var preferredChunkSize: Int

    /// Timeout for standard metadata commands (e.g., `GetObjectInfo`).
    public var commandTimeout: Duration

    /// Timeout for bulk file data transfers.
    public var transferTimeout: Duration

    /// Maximum retries after a transient USB pipe stall.
    public var maxStallRetries: Int

    /// Whether to prefer `GetPartialObject64 (0x95C1)` when supported by the device.
    public var prefersGetPartialObject64: Bool

    /// Whether to send a Zero-Length Packet (ZLP) after writes that land on an exact packet boundary.
    public var sendsZLPOnPacketBoundary: Bool

    /// Optional extra delay after opening a session on devices that need time to settle after unlock.
    public var postOpenSessionDelay: Duration

    public init(
        preferredChunkSize: Int = 2 * 1024 * 1024,
        commandTimeout: Duration = .seconds(10),
        transferTimeout: Duration = .seconds(30),
        maxStallRetries: Int = 2,
        prefersGetPartialObject64: Bool = true,
        sendsZLPOnPacketBoundary: Bool = true,
        postOpenSessionDelay: Duration = .zero
    ) {
        self.preferredChunkSize = preferredChunkSize
        self.commandTimeout = commandTimeout
        self.transferTimeout = transferTimeout
        self.maxStallRetries = maxStallRetries
        self.prefersGetPartialObject64 = prefersGetPartialObject64
        self.sendsZLPOnPacketBoundary = sendsZLPOnPacketBoundary
        self.postOpenSessionDelay = postOpenSessionDelay
    }

    public static let `default` = MTPQuirks()

    /// Resolves known quirks for a connected Android device.
    public static func resolve(
        vendorID: UInt16,
        productID: UInt16,
        manufacturer: String = ""
    ) -> MTPQuirks {
        let lowerManufacturer = manufacturer.lowercased()

        // Samsung (0x04E8) — occasionally needs a slightly longer command timeout on huge folders.
        if vendorID == 0x04E8 || lowerManufacturer.contains("samsung") {
            return MTPQuirks(
                preferredChunkSize: 2 * 1024 * 1024,
                commandTimeout: .seconds(15),
                transferTimeout: .seconds(45),
                maxStallRetries: 3,
                prefersGetPartialObject64: true,
                sendsZLPOnPacketBoundary: true
            )
        }

        // Google Pixel (0x18D1) — fast bulk endpoints, allow a couple of retries on wake/unlock.
        if vendorID == 0x18D1 || lowerManufacturer.contains("google") {
            return MTPQuirks(
                preferredChunkSize: 2 * 1024 * 1024,
                commandTimeout: .seconds(10),
                transferTimeout: .seconds(30),
                maxStallRetries: 3,
                prefersGetPartialObject64: true,
                sendsZLPOnPacketBoundary: true
            )
        }

        // OnePlus / OPPO / Realme (0x2A70 / 0x22D9)
        if vendorID == 0x2A70 || vendorID == 0x22D9 || lowerManufacturer.contains("oneplus") {
            return MTPQuirks(
                preferredChunkSize: 1 * 1024 * 1024,
                commandTimeout: .seconds(12),
                transferTimeout: .seconds(30),
                maxStallRetries: 2,
                prefersGetPartialObject64: true,
                sendsZLPOnPacketBoundary: true
            )
        }

        return .default
    }
}
