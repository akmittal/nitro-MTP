import AppKit
import Foundation
import NitroMTPCore
import Observation

/// View mode for the Android file browser.
enum BrowserViewMode: String, CaseIterable, Identifiable {
    case list = "List"
    case icons = "Icons"
    var id: String { rawValue }
}

/// Sort criteria for items in the file browser.
enum BrowserSortField: String, CaseIterable, Identifiable {
    case name = "Name"
    case dateModified = "Date Modified"
    case size = "Size"
    case kind = "Kind"
    var id: String { rawValue }
}

/// Breadcrumb entry representing an open directory level.
struct BreadcrumbItem: Identifiable, Equatable {
    let handle: UInt32
    let name: String
    var id: UInt32 { handle }
}

extension MTPObject {
    var sortableModificationDate: Date {
        modificationDate ?? .distantPast
    }

    var sortableKind: String {
        isFolder ? "Folder" : (utType.localizedDescription ?? "File")
    }
}

/// Main-actor observable state coordinator for Nitro MTP.
@MainActor
@Observable
final class AppModel {
    // MARK: - Device & Storage State
    var connectedDevices: [USBDeviceDescriptor] = []
    var selectedDevice: USBDeviceDescriptor?
    var deviceInfo: MTPDeviceInfo?
    var storages: [MTPStorageInfo] = []
    var selectedStorageID: UInt32?
    var conflictingProcesses: [USBConflictingProcess] = []

    // MARK: - Browser State
    var breadcrumbs: [BreadcrumbItem] = [BreadcrumbItem(handle: MTPObject.rootParentHandle, name: "Root")]
    var currentObjects: [MTPObject] = []
    var selectedObjectHandles: Set<UInt32> = []
    var searchQuery = ""
    var viewMode: BrowserViewMode = .list
    var sortField: BrowserSortField = .name
    var sortAscending = true
    var isLoadingDirectory = false
    var statusError: MTPError?

    // MARK: - Layout & Sheets
    var showTransfersDrawer = true
    var showDualPane = false
    var showInspector = false
    var showNewFolderSheet = false
    var newFolderName = ""
    var pendingConflict: TransferConflict?
    var applyConflictToAll = false
    private var conflictContinuation: CheckedContinuation<ConflictResolution, Never>?
    private var sessionConflictOverride: ConflictResolution?

    // MARK: - Local Dual-Pane State
    var localCurrentURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    var localEntries: [URL] = []

    // MARK: - Settings
    var defaultDownloadFolder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    var defaultConflictPolicy: ConflictAction = .ask
    var chunkSizeMB: Int = 2
    var verifyChecksums = false
    var preventSleepDuringTransfers = true
    var autoOpenOnConnect = true

    // MARK: - Transfers
    var transferSnapshot = TransferQueueSnapshot(
        items: [],
        isPaused: false,
        isRunning: false,
        bytesPerSecond: 0,
        estimatedSecondsRemaining: nil
    )

    // MARK: - Services
    let previewCache = PreviewCache()
    private let discovery = USBDeviceDiscovery()
    private var discoveryTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var directoryLoadTask: Task<Void, Never>?
    private var activeSession: MTPDeviceSession?
    private var transferEngine: TransferQueueEngine?

    var currentParentHandle: UInt32 {
        breadcrumbs.last?.handle ?? MTPObject.rootParentHandle
    }

    var selectedStorage: MTPStorageInfo? {
        storages.first { $0.storageID == selectedStorageID }
    }

    var selectedObjects: [MTPObject] {
        currentObjects.filter { selectedObjectHandles.contains($0.handle) }
    }

    var filteredAndSortedObjects: [MTPObject] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty
            ? currentObjects
            : currentObjects.filter { $0.filename.localizedCaseInsensitiveContains(query) }

        return filtered.sorted { lhs, rhs in
            if lhs.isFolder != rhs.isFolder {
                return lhs.isFolder && !rhs.isFolder
            }
            let comparison: ComparisonResult
            switch sortField {
            case .name:
                comparison = lhs.filename.localizedStandardCompare(rhs.filename)
            case .dateModified:
                let ld = lhs.modificationDate ?? .distantPast
                let rd = rhs.modificationDate ?? .distantPast
                comparison = ld.compare(rd)
            case .size:
                if lhs.size == rhs.size {
                    comparison = lhs.filename.localizedStandardCompare(rhs.filename)
                } else {
                    comparison = lhs.size < rhs.size ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let lk = lhs.utType.localizedDescription ?? lhs.utType.identifier
                let rk = rhs.utType.localizedDescription ?? rhs.utType.identifier
                comparison = lk.localizedStandardCompare(rk)
            }
            return sortAscending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    init() {
        refreshLocalDirectory()
    }

    // MARK: - Lifecycle & Discovery

    func startDiscovery() {
        guard discoveryTask == nil else { return }
        refreshConflicts()
        discoveryTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.discovery.events()
            for await event in stream {
                await self.handleDiscoveryEvent(event)
            }
        }
    }

    func stopDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
        snapshotTask?.cancel()
        snapshotTask = nil
        directoryLoadTask?.cancel()
        directoryLoadTask = nil
        discovery.stop()
    }

    func refreshConflicts() {
        conflictingProcesses = USBConflictDetector.detectConflicts()
    }

    func releaseConflict(_ process: USBConflictingProcess) {
        USBConflictDetector.terminate(pid: process.pid)
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            refreshConflicts()
            if let device = selectedDevice, statusError != nil {
                await connect(to: device)
            }
        }
    }

    private func handleDiscoveryEvent(_ event: USBDeviceEvent) async {
        switch event {
        case .connected(let descriptor):
            if !connectedDevices.contains(where: { $0.registryEntryID == descriptor.registryEntryID }) {
                connectedDevices.append(descriptor)
            }
            if selectedDevice == nil && autoOpenOnConnect {
                await connect(to: descriptor)
            }
        case .disconnected(let registryEntryID):
            connectedDevices.removeAll { $0.registryEntryID == registryEntryID }
            if selectedDevice?.registryEntryID == registryEntryID {
                await disconnectCurrentDevice()
            }
        }
    }

    func connect(to descriptor: USBDeviceDescriptor) async {
        await disconnectCurrentDevice()
        selectedDevice = descriptor
        statusError = nil
        refreshConflicts()

        let transport = IOUSBHostTransport(descriptor: descriptor)
        let session = MTPDeviceSession(transport: transport)
        do {
            try await session.openSession()
            self.activeSession = session
            self.deviceInfo = await session.deviceInfo

            let storageIDs = try await session.getStorageIDs()
            var loadedStorages: [MTPStorageInfo] = []
            for id in storageIDs {
                if let info = try? await session.getStorageInfo(storageID: id) {
                    loadedStorages.append(info)
                }
            }
            self.storages = loadedStorages
            self.selectedStorageID = loadedStorages.first?.storageID

            let engine = TransferQueueEngine(
                session: session,
                conflictPolicy: defaultConflictPolicy,
                chunkSize: chunkSizeMB * 1024 * 1024
            ) { [weak self] conflict in
                guard let self else { return .keepBoth }
                return await self.promptConflict(conflict)
            }
            self.transferEngine = engine
            startObservingTransfers(engine)

            if let first = loadedStorages.first {
                breadcrumbs = [BreadcrumbItem(handle: MTPObject.rootParentHandle, name: first.storageDescription)]
                await loadCurrentDirectory(useCache: false)
            }
        } catch let error as MTPError {
            statusError = error
            refreshConflicts()
        } catch {
            statusError = .localIOError(error.localizedDescription)
        }
    }

    func disconnectCurrentDevice() async {
        snapshotTask?.cancel()
        snapshotTask = nil
        directoryLoadTask?.cancel()
        directoryLoadTask = nil
        if let session = activeSession {
            await session.closeSession()
        }
        activeSession = nil
        transferEngine = nil
        selectedDevice = nil
        deviceInfo = nil
        storages = []
        selectedStorageID = nil
        currentObjects = []
        selectedObjectHandles = []
        breadcrumbs = [BreadcrumbItem(handle: MTPObject.rootParentHandle, name: "Root")]
    }

    // MARK: - Navigation

    func selectStorage(_ storage: MTPStorageInfo) {
        selectedStorageID = storage.storageID
        breadcrumbs = [BreadcrumbItem(handle: MTPObject.rootParentHandle, name: storage.storageDescription)]
        selectedObjectHandles = []
        Task { await loadCurrentDirectory(useCache: true) }
    }

    func openFolder(_ object: MTPObject) {
        guard object.isFolder else { return }
        breadcrumbs.append(BreadcrumbItem(handle: object.handle, name: object.filename))
        selectedObjectHandles = []
        Task { await loadCurrentDirectory(useCache: true) }
    }

    func navigateToBreadcrumb(_ item: BreadcrumbItem) {
        guard let index = breadcrumbs.firstIndex(where: { $0.id == item.id }) else { return }
        breadcrumbs = Array(breadcrumbs.prefix(through: index))
        selectedObjectHandles = []
        Task { await loadCurrentDirectory(useCache: true) }
    }

    func navigateToFavorite(_ folderName: String) {
        guard let storageID = selectedStorageID else { return }
        Task {
            guard let session = activeSession else { return }
            do {
                let rootItems = try await session.listDirectory(storageID: storageID, parentHandle: MTPObject.rootParentHandle)
                if let match = rootItems.first(where: { $0.isFolder && $0.filename.localizedCaseInsensitiveCompare(folderName) == .orderedSame }) {
                    let storageName = selectedStorage?.storageDescription ?? "Storage"
                    breadcrumbs = [
                        BreadcrumbItem(handle: MTPObject.rootParentHandle, name: storageName),
                        BreadcrumbItem(handle: match.handle, name: match.filename)
                    ]
                    await loadCurrentDirectory(useCache: true)
                }
            } catch let error as MTPError {
                statusError = error
            } catch {
                statusError = .localIOError(error.localizedDescription)
            }
        }
    }

    func refreshCurrentDirectory() {
        Task { await loadCurrentDirectory(useCache: false) }
    }

    func loadCurrentDirectory(useCache: Bool) async {
        directoryLoadTask?.cancel()
        guard let session = activeSession, let storageID = selectedStorageID else { return }
        let parentHandle = currentParentHandle

        isLoadingDirectory = true
        statusError = nil
        currentObjects = []

        let task = Task { [weak self] in
            let model = self
            do {
                let objects = try await session.listDirectory(
                    storageID: storageID,
                    parentHandle: parentHandle,
                    useCache: useCache,
                    batchSize: 50
                ) { batch in
                    Task { @MainActor in
                        guard let model, model.currentParentHandle == parentHandle else { return }
                        model.currentObjects.append(contentsOf: batch)
                    }
                }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    model?.currentObjects = objects
                    model?.isLoadingDirectory = false
                }
            } catch is CancellationError {
                return
            } catch let error as MTPError {
                await MainActor.run {
                    model?.statusError = error
                    model?.isLoadingDirectory = false
                }
            } catch {
                await MainActor.run {
                    model?.statusError = .localIOError(error.localizedDescription)
                    model?.isLoadingDirectory = false
                }
            }
        }
        directoryLoadTask = task
        await task.value
    }

    // MARK: - Actions

    func createFolder(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let session = activeSession, let storageID = selectedStorageID else { return }
        let parent = currentParentHandle

        Task {
            do {
                _ = try await session.createDirectory(name: name, storageID: storageID, parentHandle: parent)
                await loadCurrentDirectory(useCache: false)
            } catch let error as MTPError {
                statusError = error
            } catch {
                statusError = .localIOError(error.localizedDescription)
            }
        }
    }

    func deleteSelectedObjects() {
        let targets = selectedObjects
        guard !targets.isEmpty, let session = activeSession else { return }

        Task {
            for obj in targets {
                do {
                    try await session.deleteObject(handle: obj.handle)
                } catch let error as MTPError {
                    statusError = error
                    break
                } catch {
                    statusError = .localIOError(error.localizedDescription)
                    break
                }
            }
            selectedObjectHandles = []
            await loadCurrentDirectory(useCache: false)
        }
    }

    func enqueueDownloads(for objects: [MTPObject], to directory: URL? = nil) {
        guard let engine = transferEngine else { return }
        let targetDir = directory ?? defaultDownloadFolder
        showTransfersDrawer = true
        sessionConflictOverride = nil
        Task {
            await engine.setConflictPolicy(defaultConflictPolicy)
            for object in objects where !object.isFolder {
                await engine.enqueueDownload(object: object, to: targetDir)
            }
        }
    }

    func enqueueUploads(from urls: [URL], parentHandle: UInt32? = nil) {
        guard let engine = transferEngine, let storageID = selectedStorageID else { return }
        let targetParent = parentHandle ?? currentParentHandle
        showTransfersDrawer = true
        sessionConflictOverride = nil
        Task {
            await engine.setConflictPolicy(defaultConflictPolicy)
            for url in urls {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                    await engine.enqueueUpload(fileURL: url, storageID: storageID, parentHandle: targetParent)
                }
            }
        }
    }

    func pauseTransfers() {
        Task { await transferEngine?.pause() }
    }

    func resumeTransfers() {
        Task { await transferEngine?.resume() }
    }

    func cancelTransfer(id: UUID) {
        Task { await transferEngine?.cancelItem(id: id) }
    }

    func cancelAllTransfers() {
        Task { await transferEngine?.cancelAll() }
    }

    func retryTransfer(id: UUID) {
        Task { await transferEngine?.retryItem(id: id) }
    }

    // MARK: - Quick Look

    func previewSelectedObject() {
        guard let object = selectedObjects.first, !object.isFolder, let session = activeSession else { return }
        Task {
            do {
                let previewURL = try await previewCache.fetchPreview(for: object, using: session)
                QuickLookController.shared.show(url: previewURL)
            } catch let error as MTPError {
                statusError = error
            } catch {
                statusError = .localIOError(error.localizedDescription)
            }
        }
    }

    // MARK: - Local Browser (Dual Pane)

    func refreshLocalDirectory() {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(
            at: localCurrentURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        localEntries = items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func navigateLocalUp() {
        let parent = localCurrentURL.deletingLastPathComponent()
        if parent.path != localCurrentURL.path {
            localCurrentURL = parent
            refreshLocalDirectory()
        }
    }

    // MARK: - Transfer Observation & Conflict Prompt

    private func startObservingTransfers(_ engine: TransferQueueEngine) {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            let stream = await engine.snapshots()
            for await snapshot in stream {
                await MainActor.run {
                    self?.transferSnapshot = snapshot
                }
            }
        }
    }

    private func promptConflict(_ conflict: TransferConflict) async -> ConflictResolution {
        if let override = sessionConflictOverride {
            return override
        }
        return await withCheckedContinuation { continuation in
            self.pendingConflict = conflict
            self.applyConflictToAll = false
            self.conflictContinuation = continuation
        }
    }

    func resolvePendingConflict(_ resolution: ConflictResolution) {
        if applyConflictToAll {
            sessionConflictOverride = resolution
        }
        let continuation = conflictContinuation
        conflictContinuation = nil
        pendingConflict = nil
        continuation?.resume(returning: resolution)
    }

    func exportDiagnostics() {
        DiagnosticsExporter.presentSavePanel(
            deviceInfo: deviceInfo,
            storages: storages,
            conflicts: conflictingProcesses
        )
    }
}
