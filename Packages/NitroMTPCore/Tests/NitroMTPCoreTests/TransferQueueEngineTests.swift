import Foundation
import os
import Testing
@testable import NitroMTPCore

private final class MockSleepAssertion: SleepAssertionManaging, @unchecked Sendable {
    private struct State {
        var active = false
        var acquireCount = 0
        var releaseCount = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var isActive: Bool { state.withLock { $0.active } }
    var acquireCount: Int { state.withLock { $0.acquireCount } }
    var releaseCount: Int { state.withLock { $0.releaseCount } }

    func acquire(reason: String) {
        state.withLock { s in
            guard !s.active else { return }
            s.active = true
            s.acquireCount += 1
        }
    }

    func release() {
        state.withLock { s in
            guard s.active else { return }
            s.active = false
            s.releaseCount += 1
        }
    }
}

@Suite("TransferQueueEngine")
struct TransferQueueEngineTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nitromtp-queue-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Downloads and uploads execute sequentially and manage sleep assertion lifecycle")
    func sequentialTransfersAndSleepAssertion() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let localUpload = tempDir.appendingPathComponent("upload.bin")
        let uploadData = Data(repeating: 0x33, count: 2048)
        try uploadData.write(to: localUpload)

        let remoteObjData = Data(repeating: 0x77, count: 4096)
        let mock = MockUSBTransport(files: [
            .init(
                handle: 10,
                storageID: 0x0001_0001,
                parentHandle: MTPObject.rootParentHandle,
                objectFormat: MTPObjectFormat.jpeg.rawValue,
                filename: "photo.jpg",
                data: remoteObjData
            )
        ])
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()

        let sleep = MockSleepAssertion()
        let engine = TransferQueueEngine(session: session, sleepAssertion: sleep)

        let remoteObject = try await session.getObject(handle: 10)
        await engine.enqueueDownload(object: remoteObject, to: tempDir)
        await engine.enqueueUpload(fileURL: localUpload, storageID: 0x0001_0001)

        await engine.waitForIdle()

        let snapshot = await engine.currentSnapshot()
        #expect(snapshot.completedCount == 2)
        #expect(snapshot.failedCount == 0)
        #expect(snapshot.overallProgress == 1.0)
        #expect(sleep.acquireCount == 1)
        #expect(sleep.releaseCount == 1)
        #expect(!sleep.isActive)

        let downloaded = try Data(contentsOf: tempDir.appendingPathComponent("photo.jpg"))
        #expect(downloaded == remoteObjData)

        let sha = try TransferQueueEngine.sha256Hex(of: localUpload)
        #expect(sha.count == 64)

        await session.closeSession()
    }

    @Test("Conflict policies: skip, replace, and keepBoth")
    func conflictPolicies() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let existingPath = tempDir.appendingPathComponent("photo.jpg")
        try Data(repeating: 0x11, count: 100).write(to: existingPath)

        let newContent = Data(repeating: 0x99, count: 256)
        let mock = MockUSBTransport(files: [
            .init(
                handle: 20,
                storageID: 0x0001_0001,
                parentHandle: MTPObject.rootParentHandle,
                objectFormat: MTPObjectFormat.jpeg.rawValue,
                filename: "photo.jpg",
                data: newContent
            )
        ])
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()
        let remoteObject = try await session.getObject(handle: 20)

        // Skip keeps existing file untouched.
        let engineSkip = TransferQueueEngine(session: session, sleepAssertion: MockSleepAssertion(), conflictPolicy: .skip)
        let skipID = await engineSkip.enqueueDownload(object: remoteObject, to: tempDir)
        await engineSkip.waitForIdle()
        #expect(await engineSkip.currentSnapshot().items.first(where: { $0.id == skipID })?.status == .skipped)
        #expect(try Data(contentsOf: existingPath).count == 100)

        // KeepBoth writes "photo (2).jpg".
        let engineKeep = TransferQueueEngine(session: session, sleepAssertion: MockSleepAssertion(), conflictPolicy: .keepBoth)
        await engineKeep.enqueueDownload(object: remoteObject, to: tempDir)
        await engineKeep.waitForIdle()
        let secondPath = tempDir.appendingPathComponent("photo (2).jpg")
        #expect(FileManager.default.fileExists(atPath: secondPath.path))
        #expect(try Data(contentsOf: secondPath) == newContent)

        // Replace overwrites "photo.jpg".
        let engineReplace = TransferQueueEngine(session: session, sleepAssertion: MockSleepAssertion(), conflictPolicy: .replace)
        await engineReplace.enqueueDownload(object: remoteObject, to: tempDir)
        await engineReplace.waitForIdle()
        #expect(try Data(contentsOf: existingPath) == newContent)

        await session.closeSession()
    }

    @Test("ConflictNaming generates sequential unique filenames")
    func uniqueFilenameNaming() {
        let existing: Set<String> = ["photo.jpg", "photo (2).jpg", "README"]
        #expect(ConflictNaming.uniqueFilename(for: "photo.jpg", existingNames: existing) == "photo (3).jpg")
        #expect(ConflictNaming.uniqueFilename(for: "README", existingNames: existing) == "README (2)")
        #expect(ConflictNaming.uniqueFilename(for: "other.png", existingNames: existing) == "other.png")
    }

    @Test("Cancel queued item marks it cancelled without running")
    func cancelQueuedItem() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockUSBTransport(files: [
            .init(
                handle: 30,
                storageID: 0x0001_0001,
                parentHandle: MTPObject.rootParentHandle,
                objectFormat: MTPObjectFormat.jpeg.rawValue,
                filename: "a.jpg",
                data: Data(repeating: 0xAA, count: 64)
            )
        ])
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()
        let obj = try await session.getObject(handle: 30)

        let engine = TransferQueueEngine(session: session, sleepAssertion: MockSleepAssertion())
        await engine.pause()
        let id = await engine.enqueueDownload(object: obj, to: tempDir)
        await engine.cancelItem(id: id)

        #expect(await engine.currentSnapshot().items.first(where: { $0.id == id })?.status == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("a.jpg").path))

        await session.closeSession()
    }
}
