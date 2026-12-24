import CryptoKit
import Foundation

/// Serializes MTP file uploads and downloads with progress smoothing, conflict handling,
/// retry/cancel support, and automatic macOS idle-sleep prevention.
public actor TransferQueueEngine {
    public let session: MTPDeviceSession
    private let sleepAssertion: any SleepAssertionManaging
    private var conflictPolicy: ConflictAction
    private var conflictHandler: (@Sendable (TransferConflict) async -> ConflictResolution)?
    private var chunkSize: Int

    private var items: [TransferItem] = []
    private var isPaused = false
    private var isRunning = false
    private var workerTask: Task<Void, Never>?
    private var currentTransferTask: Task<Void, Error>?
    private var currentItemID: UUID?

    // Throughput EMA
    private var smoothedBytesPerSecond: Double = 0
    private var lastSampleTime: ContinuousClock.Instant?
    private var lastSampleBytes: UInt64 = 0
    private let emaAlpha: Double = 0.3

    // Snapshot streaming
    private var continuations: [UUID: AsyncStream<TransferQueueSnapshot>.Continuation] = [:]
    private let clock = ContinuousClock()

    public init(
        session: MTPDeviceSession,
        sleepAssertion: any SleepAssertionManaging = SleepAssertion(),
        conflictPolicy: ConflictAction = .ask,
        chunkSize: Int = 2 * 1024 * 1024,
        conflictHandler: (@Sendable (TransferConflict) async -> ConflictResolution)? = nil
    ) {
        self.session = session
        self.sleepAssertion = sleepAssertion
        self.conflictPolicy = conflictPolicy
        self.chunkSize = chunkSize
        self.conflictHandler = conflictHandler
    }

    // MARK: - Configuration & Snapshots

    public func setConflictPolicy(_ policy: ConflictAction) {
        self.conflictPolicy = policy
    }

    public func setConflictHandler(_ handler: (@Sendable (TransferConflict) async -> ConflictResolution)?) {
        self.conflictHandler = handler
    }

    public func setChunkSize(_ bytes: Int) {
        self.chunkSize = max(512 * 1024, bytes)
    }

    public func currentSnapshot() -> TransferQueueSnapshot {
        let remaining = items.reduce(UInt64(0)) { acc, item in
            switch item.status {
            case .queued:
                return acc + item.totalBytes
            case .inProgress:
                return acc + (item.totalBytes >= item.bytesTransferred ? item.totalBytes - item.bytesTransferred : 0)
            default:
                return acc
            }
        }
        let eta: Double?
        if smoothedBytesPerSecond > 1, remaining > 0 {
            eta = Double(remaining) / smoothedBytesPerSecond
        } else {
            eta = nil
        }

        return TransferQueueSnapshot(
            items: items,
            isPaused: isPaused,
            isRunning: isRunning,
            bytesPerSecond: smoothedBytesPerSecond,
            estimatedSecondsRemaining: eta
        )
    }

    public func snapshots() -> AsyncStream<TransferQueueSnapshot> {
        let id = UUID()
        let initial = currentSnapshot()
        return AsyncStream { continuation in
            continuation.yield(initial)
            self.addContinuation(id: id, continuation: continuation)
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeContinuation(id: id)
                }
            }
        }
    }

    private func addContinuation(id: UUID, continuation: AsyncStream<TransferQueueSnapshot>.Continuation) {
        continuations[id] = continuation
    }

    private func removeContinuation(id: UUID) {
        continuations.removeValue(forKey: id)
    }

    private func broadcastSnapshot() {
        let snapshot = currentSnapshot()
        for continuation in continuations.values {
            continuation.yield(snapshot)
        }
    }

    // MARK: - Enqueueing

    @discardableResult
    public func enqueueDownload(object: MTPObject, to destinationDirectory: URL) -> UUID {
        let destinationURL = destinationDirectory.appendingPathComponent(object.filename)
        let item = TransferItem(
            direction: .download,
            filename: object.filename,
            totalBytes: object.size,
            destinationURL: destinationURL,
            storageID: object.storageID,
            parentHandle: object.parentHandle,
            remoteHandle: object.handle
        )
        items.append(item)
        broadcastSnapshot()
        startProcessingIfNeeded()
        return item.id
    }

    @discardableResult
    public func enqueueUpload(
        fileURL: URL,
        storageID: UInt32,
        parentHandle: UInt32 = MTPObject.rootParentHandle
    ) -> UUID {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        let item = TransferItem(
            direction: .upload,
            filename: fileURL.lastPathComponent,
            totalBytes: size,
            sourceURL: fileURL,
            storageID: storageID,
            parentHandle: parentHandle
        )
        items.append(item)
        broadcastSnapshot()
        startProcessingIfNeeded()
        return item.id
    }

    // MARK: - Queue Controls

    public func pause() {
        isPaused = true
        broadcastSnapshot()
    }

    public func resume() {
        isPaused = false
        broadcastSnapshot()
        startProcessingIfNeeded()
    }

    public func cancelItem(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if items[idx].status == .inProgress {
            currentTransferTask?.cancel()
        } else if items[idx].status == .queued {
            items[idx].status = .cancelled
            broadcastSnapshot()
        }
    }

    public func cancelAll() {
        for idx in items.indices where items[idx].status == .queued {
            items[idx].status = .cancelled
        }
        currentTransferTask?.cancel()
        broadcastSnapshot()
    }

    public func retryItem(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        switch items[idx].status {
        case .failed, .cancelled:
            items[idx].status = .queued
            items[idx].bytesTransferred = 0
            broadcastSnapshot()
            startProcessingIfNeeded()
        default:
            break
        }
    }

    /// Waits until all currently queued and active transfers finish (useful in tests).
    public func waitForIdle() async {
        while isRunning {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - Verification Helper

    /// Computes SHA-256 hex digest of a local file in bounded chunks.
    public static func sha256Hex(of fileURL: URL, chunkSize: Int = 2 * 1024 * 1024) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Worker Loop

    private func startProcessingIfNeeded() {
        guard !isRunning, !isPaused else { return }
        guard items.contains(where: { $0.status == .queued }) else { return }

        isRunning = true
        sleepAssertion.acquire(reason: "Nitro MTP file transfer in progress")
        broadcastSnapshot()

        workerTask = Task { [weak self] in
            await self?.runLoop()
        }
    }

    private func runLoop() async {
        defer {
            isRunning = false
            currentItemID = nil
            currentTransferTask = nil
            lastSampleTime = nil
            lastSampleBytes = 0
            smoothedBytesPerSecond = 0
            sleepAssertion.release()
            broadcastSnapshot()
        }

        while !isPaused {
            guard let nextIndex = items.firstIndex(where: { $0.status == .queued }) else {
                break
            }

            let item = items[nextIndex]
            currentItemID = item.id
            items[nextIndex].status = .inProgress
            lastSampleTime = clock.now
            lastSampleBytes = 0
            broadcastSnapshot()

            do {
                try await execute(itemID: item.id)
            } catch MTPError.cancelled {
                if let idx = items.firstIndex(where: { $0.id == item.id }) {
                    items[idx].status = .cancelled
                }
            } catch is CancellationError {
                if let idx = items.firstIndex(where: { $0.id == item.id }) {
                    items[idx].status = .cancelled
                }
            } catch {
                if let idx = items.firstIndex(where: { $0.id == item.id }) {
                    items[idx].status = .failed(error.localizedDescription)
                }
            }

            broadcastSnapshot()
        }
    }

    private func execute(itemID: UUID) async throws {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        var item = items[idx]

        switch item.direction {
        case .download:
            guard let remoteHandle = item.remoteHandle,
                  var destinationURL = item.destinationURL else {
                throw MTPError.localIOError("Missing download handle or destination path.")
            }

            let destinationDir = destinationURL.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                let attrs = try? FileManager.default.attributesOfItem(atPath: destinationURL.path)
                let destSize = (attrs?[.size] as? NSNumber)?.uint64Value
                let destDate = attrs?[.modificationDate] as? Date
                let resolution = await resolveConflict(
                    TransferConflict(
                        filename: item.filename,
                        direction: .download,
                        sourceSize: item.totalBytes,
                        destinationSize: destSize,
                        sourceDate: nil,
                        destinationDate: destDate
                    )
                )
                switch resolution {
                case .skip:
                    items[idx].status = .skipped
                    return
                case .replace:
                    break
                case .keepBoth:
                    let existing = (try? FileManager.default.contentsOfDirectory(atPath: destinationDir.path)) ?? []
                    let unique = ConflictNaming.uniqueFilename(for: item.filename, existingNames: Set(existing))
                    destinationURL = destinationDir.appendingPathComponent(unique)
                    item.filename = unique
                    items[idx].filename = unique
                    items[idx].destinationURL = destinationURL
                }
            }

            let session = self.session
            let chunk = self.chunkSize
            let task = Task<Void, Error> { [weak self] in
                let engine = self
                try await session.downloadFile(
                    handle: remoteHandle,
                    to: destinationURL,
                    chunkSize: chunk
                ) { progress in
                    Task { await engine?.recordProgress(itemID: itemID, bytes: progress.bytesTransferred) }
                }
            }
            currentTransferTask = task
            try await task.value

            if let doneIdx = items.firstIndex(where: { $0.id == itemID }) {
                items[doneIdx].bytesTransferred = items[doneIdx].totalBytes
                items[doneIdx].status = .completed
            }

        case .upload:
            guard let sourceURL = item.sourceURL else {
                throw MTPError.localIOError("Missing upload source URL.")
            }

            let session = self.session
            let chunk = self.chunkSize
            let storageID = item.storageID
            let parentHandle = item.parentHandle

            let task = Task<Void, Error> { [weak self] in
                let engine = self
                let newHandle = try await session.uploadFile(
                    from: sourceURL,
                    storageID: storageID,
                    parentHandle: parentHandle,
                    chunkSize: chunk
                ) { progress in
                    Task { await engine?.recordProgress(itemID: itemID, bytes: progress.bytesTransferred) }
                }
                await engine?.recordUploadedHandle(itemID: itemID, handle: newHandle)
            }
            currentTransferTask = task
            try await task.value

            if let doneIdx = items.firstIndex(where: { $0.id == itemID }) {
                items[doneIdx].bytesTransferred = items[doneIdx].totalBytes
                items[doneIdx].status = .completed
            }
        }
    }

    private func resolveConflict(_ conflict: TransferConflict) async -> ConflictResolution {
        switch conflictPolicy {
        case .replace:
            return .replace
        case .skip:
            return .skip
        case .keepBoth:
            return .keepBoth
        case .ask:
            if let handler = conflictHandler {
                return await handler(conflict)
            }
            return .keepBoth
        }
    }

    private func recordUploadedHandle(itemID: UUID, handle: UInt32) {
        if let idx = items.firstIndex(where: { $0.id == itemID }) {
            items[idx].remoteHandle = handle
        }
    }

    private func recordProgress(itemID: UUID, bytes: UInt64) {
        if let idx = items.firstIndex(where: { $0.id == itemID }) {
            items[idx].bytesTransferred = bytes
        }

        let now = clock.now
        if let lastTime = lastSampleTime {
            let elapsed = lastTime.duration(to: now)
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            if seconds >= 0.05 && bytes >= lastSampleBytes {
                let instantRate = Double(bytes - lastSampleBytes) / seconds
                if smoothedBytesPerSecond == 0 {
                    smoothedBytesPerSecond = instantRate
                } else {
                    smoothedBytesPerSecond = (emaAlpha * instantRate) + ((1 - emaAlpha) * smoothedBytesPerSecond)
                }
                lastSampleTime = now
                lastSampleBytes = bytes
                broadcastSnapshot()
            }
        }
    }
}
