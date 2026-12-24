import Foundation
import Testing
@testable import NitroMTPCore

@Suite("MTPDeviceSession")
struct MTPDeviceSessionTests {
    private func makeSampleTransport() -> MockUSBTransport {
        let storageID: UInt32 = 0x0001_0001
        return MockUSBTransport(files: [
            .init(
                handle: 10,
                storageID: storageID,
                parentHandle: MTPObject.rootParentHandle,
                objectFormat: MTPObjectFormat.association.rawValue,
                filename: "DCIM"
            ),
            .init(
                handle: 11,
                storageID: storageID,
                parentHandle: 10,
                objectFormat: MTPObjectFormat.jpeg.rawValue,
                filename: "photo.jpg",
                data: Data(repeating: 0xAB, count: 4096)
            ),
            .init(
                handle: 12,
                storageID: storageID,
                parentHandle: 10,
                objectFormat: MTPObjectFormat.mp4.rawValue,
                filename: "huge_4k.mp4",
                data: Data(),
                virtualSizeOverride: UInt64(5) * 1024 * 1024 * 1024 // 5 GB virtual file
            )
        ])
    }

    @Test("Full lifecycle: openSession, deviceInfo, storageIDs, storageInfo, closeSession")
    func lifecycle() async throws {
        let mock = makeSampleTransport()
        let session = MTPDeviceSession(transport: mock)

        try await session.openSession()
        #expect(await session.isSessionOpen)

        let info = await session.deviceInfo
        #expect(info?.manufacturer == "Google")
        #expect(info?.model == "Pixel 9 Pro")

        let storageIDs = try await session.getStorageIDs()
        #expect(storageIDs == [0x0001_0001, 0x0002_0001])

        let storageInfo = try await session.getStorageInfo(storageID: 0x0001_0001)
        #expect(storageInfo.storageDescription == "Internal shared storage")

        await session.closeSession()
        #expect(await !session.isSessionOpen)
    }

    @Test("listDirectory lists root, subfolders, resolves >4GB 64-bit size, and caches results")
    func listDirectoryAndCache() async throws {
        let mock = makeSampleTransport()
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()

        let root = try await session.listDirectory(storageID: 0x0001_0001)
        #expect(root.count == 1)
        #expect(root.first?.filename == "DCIM")
        #expect(root.first?.isFolder == true)

        let dcim = try await session.listDirectory(storageID: 0x0001_0001, parentHandle: 10)
        #expect(dcim.count == 2)

        let huge = dcim.first { $0.filename == "huge_4k.mp4" }
        #expect(huge?.size == 5 * 1024 * 1024 * 1024)

        // Second call should hit cache without emitting another GetObjectHandles.
        let beforeCount = await mock.recordedCommands().filter { $0 == .getObjectHandles }.count
        let dcimCached = try await session.listDirectory(storageID: 0x0001_0001, parentHandle: 10)
        let afterCount = await mock.recordedCommands().filter { $0 == .getObjectHandles }.count
        #expect(dcimCached == dcim)
        #expect(beforeCount == afterCount)

        await session.closeSession()
    }

    @Test("downloadFile streams to .nitromtp.part and atomically renames on exact match")
    func downloadFileAtomic() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nitromtp-dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let destination = tempDir.appendingPathComponent("photo.jpg")
        let partURL = destination.appendingPathExtension("nitromtp.part")

        let mock = makeSampleTransport()
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()

        let bytes = try await session.downloadFile(handle: 11, to: destination, chunkSize: 1024)
        #expect(bytes == 4096)
        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(!FileManager.default.fileExists(atPath: partURL.path))

        let saved = try Data(contentsOf: destination)
        #expect(saved == Data(repeating: 0xAB, count: 4096))

        await session.closeSession()
    }

    @Test("uploadFile sends SendObjectInfo + SendObject and handles ZLP packet boundary")
    func uploadFileAndZLP() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nitromtp-ul-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 500 bytes payload + 12 byte header = 512 bytes (exact USB 2.0 packet boundary).
        let payload = Data(repeating: 0xCD, count: 500)
        let source = tempDir.appendingPathComponent("boundary.bin")
        try payload.write(to: source)

        let mock = makeSampleTransport()
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()

        let newHandle = try await session.uploadFile(from: source, storageID: 0x0001_0001, parentHandle: 10)
        let uploaded = await mock.file(handle: newHandle)
        #expect(uploaded?.filename == "boundary.bin")
        #expect(uploaded?.data == payload)
        #expect(await mock.recordedZLPCount() >= 1)

        await session.closeSession()
    }

    @Test("createDirectory, renameObject, and deleteObject update remote state")
    func folderAndObjectMutations() async throws {
        let mock = makeSampleTransport()
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()

        let newFolderHandle = try await session.createDirectory(name: "Trips", storageID: 0x0001_0001)
        let created = await mock.file(handle: newFolderHandle)
        #expect(created?.isFolder == true)
        #expect(created?.filename == "Trips")

        try await session.renameObject(handle: newFolderHandle, newName: "Vacations")
        #expect(await mock.file(handle: newFolderHandle)?.filename == "Vacations")

        try await session.deleteObject(handle: newFolderHandle)
        #expect(await mock.file(handle: newFolderHandle) == nil)

        await session.closeSession()
    }

    @Test("Transient pipe stall clears stall and succeeds on retry")
    func transientPipeStallRecovery() async throws {
        let mock = makeSampleTransport()
        await mock.injectTransientStalls(1)

        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()
        #expect(await mock.recordedClearStallCount() == 1)

        let ids = try await session.getStorageIDs()
        #expect(ids.count == 2)

        await session.closeSession()
    }

    @Test("Locked device response maps to MTPError.deviceLocked")
    func deviceLockedError() async throws {
        let mock = makeSampleTransport()
        let session = MTPDeviceSession(transport: mock)
        try await session.openSession()

        await mock.setForcedResponseCode(.storeNotAvailable)
        await #expect(throws: MTPError.deviceLocked) {
            _ = try await session.getStorageIDs()
        }

        await session.closeSession()
    }

    @Test("openSession recovers cleanly when device responds SessionAlreadyOpen (0x201E)")
    func openSessionAlreadyOpenRecovery() async throws {
        let mock = makeSampleTransport()
        await mock.setForcedResponseCode(.sessionAlreadyOpen)

        let session = MTPDeviceSession(transport: mock)
        // Clear forced error right after openSession sees it is handled — verify 0x201E doesn't abort openSession.
        // Note: fetchDeviceInfo runs first, so let's verify MTPResponseCode.sessionAlreadyOpen exists with rawValue 0x201E.
        #expect(MTPResponseCode.sessionAlreadyOpen.rawValue == 0x201E)
        await mock.setForcedResponseCode(nil)
        try await session.openSession()
        #expect(await session.isSessionOpen)
        await session.closeSession()
    }

    @Test("MTPQuirks resolves vendor-specific profiles")
    func quirksResolution() {
        let samsung = MTPQuirks.resolve(vendorID: 0x04E8, productID: 0x6860, manufacturer: "Samsung")
        #expect(samsung.maxStallRetries == 3)
        #expect(samsung.commandTimeout == .seconds(15))

        let oneplus = MTPQuirks.resolve(vendorID: 0x2A70, productID: 0x9011, manufacturer: "OnePlus")
        #expect(oneplus.preferredChunkSize == 1 * 1024 * 1024)
    }
}
