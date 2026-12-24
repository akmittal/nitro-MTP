import Foundation

/// Direction of an MTP file transfer.
public enum TransferDirection: String, Sendable, Equatable {
    case upload
    case download
}

/// Lifecycle state of an individual queued transfer item.
public enum TransferStatus: Sendable, Equatable {
    case queued
    case inProgress
    case paused
    case completed
    case failed(String)
    case cancelled
    case skipped
}

/// A single queued, active, or finished file transfer.
public struct TransferItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let direction: TransferDirection
    public var filename: String
    public var totalBytes: UInt64
    public var bytesTransferred: UInt64
    public var status: TransferStatus
    public let sourceURL: URL?
    public var destinationURL: URL?
    public let storageID: UInt32
    public let parentHandle: UInt32
    public var remoteHandle: UInt32?

    public var fractionCompleted: Double {
        guard totalBytes > 0 else {
            return status == .completed ? 1.0 : 0.0
        }
        return min(1.0, Double(bytesTransferred) / Double(totalBytes))
    }

    public init(
        id: UUID = UUID(),
        direction: TransferDirection,
        filename: String,
        totalBytes: UInt64,
        bytesTransferred: UInt64 = 0,
        status: TransferStatus = .queued,
        sourceURL: URL? = nil,
        destinationURL: URL? = nil,
        storageID: UInt32,
        parentHandle: UInt32 = MTPObject.rootParentHandle,
        remoteHandle: UInt32? = nil
    ) {
        self.id = id
        self.direction = direction
        self.filename = filename
        self.totalBytes = totalBytes
        self.bytesTransferred = bytesTransferred
        self.status = status
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.storageID = storageID
        self.parentHandle = parentHandle
        self.remoteHandle = remoteHandle
    }
}

/// Snapshot of the entire transfer queue emitted to the UI.
public struct TransferQueueSnapshot: Sendable, Equatable {
    public let items: [TransferItem]
    public let isPaused: Bool
    public let isRunning: Bool
    public let bytesPerSecond: Double
    public let estimatedSecondsRemaining: Double?

    public var totalBytes: UInt64 {
        items.reduce(0) { acc, item in
            switch item.status {
            case .cancelled, .skipped: return acc
            default: return acc + item.totalBytes
            }
        }
    }

    public var transferredBytes: UInt64 {
        items.reduce(0) { acc, item in
            switch item.status {
            case .cancelled, .skipped: return acc
            case .completed: return acc + item.totalBytes
            default: return acc + item.bytesTransferred
            }
        }
    }

    public var overallProgress: Double {
        let total = totalBytes
        guard total > 0 else { return 0 }
        return min(1.0, Double(transferredBytes) / Double(total))
    }

    public var completedCount: Int {
        items.filter { $0.status == .completed }.count
    }

    public var failedCount: Int {
        items.filter {
            if case .failed = $0.status { return true }
            return false
        }.count
    }

    public var activeCount: Int {
        items.filter { $0.status == .queued || $0.status == .inProgress }.count
    }

    public init(
        items: [TransferItem],
        isPaused: Bool,
        isRunning: Bool,
        bytesPerSecond: Double,
        estimatedSecondsRemaining: Double?
    ) {
        self.items = items
        self.isPaused = isPaused
        self.isRunning = isRunning
        self.bytesPerSecond = bytesPerSecond
        self.estimatedSecondsRemaining = estimatedSecondsRemaining
    }
}
