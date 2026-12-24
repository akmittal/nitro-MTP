import Foundation
@testable import NitroMTPCore

/// Deterministic in-memory Android MTP responder implementing `USBTransport`.
public actor MockUSBTransport: USBTransport {
    public struct VirtualFile: Sendable {
        public var handle: UInt32
        public var storageID: UInt32
        public var parentHandle: UInt32
        public var objectFormat: UInt16
        public var filename: String
        public var data: Data
        /// Allows simulating >4 GB files without allocating gigabytes of RAM.
        public var virtualSizeOverride: UInt64?
        public var modificationDate: Date?

        public var reportedSize: UInt64 {
            virtualSizeOverride ?? UInt64(data.count)
        }

        public var isFolder: Bool {
            objectFormat == MTPObjectFormat.association.rawValue
        }

        public init(
            handle: UInt32,
            storageID: UInt32,
            parentHandle: UInt32,
            objectFormat: UInt16,
            filename: String,
            data: Data = Data(),
            virtualSizeOverride: UInt64? = nil,
            modificationDate: Date? = nil
        ) {
            self.handle = handle
            self.storageID = storageID
            self.parentHandle = parentHandle
            self.objectFormat = objectFormat
            self.filename = filename
            self.data = data
            self.virtualSizeOverride = virtualSizeOverride
            self.modificationDate = modificationDate
        }
    }

    public nonisolated let maxPacketSizeIn: Int
    public nonisolated let maxPacketSizeOut: Int
    public nonisolated let vendorID: UInt16
    public nonisolated let productID: UInt16

    private var isOpen = false
    private var sessionOpen = false
    private var deviceInfo: MTPDeviceInfo
    private var storages: [UInt32: MTPStorageInfo]
    private var objects: [UInt32: VirtualFile]
    private var nextHandle: UInt32 = 1000

    // Transport buffers
    private var readQueue = Data()
    private var pendingCommandOpcode: MTPOpcode?
    private var pendingTransactionID: UInt32 = 0
    private var pendingDataBuffer = Data()
    private var pendingExpectedDataLength: Int?
    private var pendingSendObjectTarget: (storageID: UInt32, parentHandle: UInt32, info: MTPObjectInfo)?
    private var stagedUploadHandle: UInt32?

    // Fault injection
    private var transientStallsRemaining = 0
    private var pipeStalled = false
    private var forcedResponseCode: MTPResponseCode?
    private var disconnectOnNextWrite = false
    private var disconnectAfterBytesRead: Int?
    private var bytesReadSoFar = 0
    private var clearStallCount = 0
    private var zlpCount = 0
    private var lastWriteEndedAtPacketBoundary = false
    private var commandHistory: [MTPOpcode] = []

    public init(
        vendorID: UInt16 = 0x18D1, // Google
        productID: UInt16 = 0x4EE1, // Pixel MTP
        maxPacketSizeIn: Int = 512,
        maxPacketSizeOut: Int = 512,
        deviceInfo: MTPDeviceInfo? = nil,
        storages: [MTPStorageInfo]? = nil,
        files: [VirtualFile] = []
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.maxPacketSizeIn = maxPacketSizeIn
        self.maxPacketSizeOut = maxPacketSizeOut

        self.deviceInfo = deviceInfo ?? MTPDeviceInfo(
            standardVersion: 100,
            vendorExtensionID: 6,
            vendorExtensionVersion: 100,
            vendorExtensionDesc: "microsoft.com: 1.0;",
            operationsSupported: MTPOpcode.allCases.map(\.rawValue),
            manufacturer: "Google",
            model: "Pixel 9 Pro",
            deviceVersion: "15.0",
            serialNumber: "MOCK-PIXEL-001"
        )

        let defaultStorages = storages ?? [
            MTPStorageInfo(
                storageID: 0x0001_0001,
                maxCapacity: 256 * 1024 * 1024 * 1024,
                freeSpaceInBytes: 120 * 1024 * 1024 * 1024,
                storageDescription: "Internal shared storage"
            ),
            MTPStorageInfo(
                storageID: 0x0002_0001,
                maxCapacity: 128 * 1024 * 1024 * 1024,
                freeSpaceInBytes: 64 * 1024 * 1024 * 1024,
                storageDescription: "SD Card"
            )
        ]
        self.storages = Dictionary(uniqueKeysWithValues: defaultStorages.map { ($0.storageID, $0) })

        var map: [UInt32: VirtualFile] = [:]
        var maxH: UInt32 = 1000
        for file in files {
            map[file.handle] = file
            maxH = max(maxH, file.handle + 1)
        }
        self.objects = map
        self.nextHandle = maxH
    }

    // MARK: - Test Helpers

    public func addFile(_ file: VirtualFile) {
        objects[file.handle] = file
        nextHandle = max(nextHandle, file.handle + 1)
    }

    public func populateLargeDirectory(count: Int, storageID: UInt32, parentHandle: UInt32) {
        for i in 0..<count {
            let handle = nextHandle
            nextHandle += 1
            objects[handle] = VirtualFile(
                handle: handle,
                storageID: storageID,
                parentHandle: parentHandle,
                objectFormat: MTPObjectFormat.jpeg.rawValue,
                filename: String(format: "IMG_%05d.jpg", i),
                data: Data([0xFF, 0xD8, 0xFF, 0xD9])
            )
        }
    }

    public func file(handle: UInt32) -> VirtualFile? {
        objects[handle]
    }

    public func filesIn(storageID: UInt32, parentHandle: UInt32) -> [VirtualFile] {
        objects.values
            .filter { $0.storageID == storageID && $0.parentHandle == parentHandle }
            .sorted { $0.handle < $1.handle }
    }

    public func injectTransientStalls(_ count: Int) {
        transientStallsRemaining = count
    }

    public func setForcedResponseCode(_ code: MTPResponseCode?) {
        forcedResponseCode = code
    }

    public func injectDisconnectOnNextWrite() {
        disconnectOnNextWrite = true
    }

    public func injectDisconnectAfterBytesRead(_ limit: Int?) {
        disconnectAfterBytesRead = limit
        bytesReadSoFar = 0
    }

    public func recordedCommands() -> [MTPOpcode] {
        commandHistory
    }

    public func recordedClearStallCount() -> Int {
        clearStallCount
    }

    public func recordedZLPCount() -> Int {
        zlpCount
    }

    public func didReceiveZLPAfterPacketBoundary() -> Bool {
        zlpCount > 0 || lastWriteEndedAtPacketBoundary
    }

    // MARK: - USBTransport

    public func open() async throws {
        isOpen = true
    }

    public func close() async {
        isOpen = false
        sessionOpen = false
        readQueue.removeAll()
        pendingCommandOpcode = nil
        pendingDataBuffer.removeAll()
        pendingExpectedDataLength = nil
    }

    public func clearPipeStall() async throws {
        guard isOpen else { throw MTPError.deviceDisconnected }
        clearStallCount += 1
        pipeStalled = false
    }

    public func cancelAll() async {
        readQueue.removeAll()
        pendingCommandOpcode = nil
        pendingDataBuffer.removeAll()
        pendingExpectedDataLength = nil
    }

    public func writeBulk(_ data: Data, timeout: Duration) async throws {
        guard isOpen else { throw MTPError.deviceDisconnected }
        if disconnectOnNextWrite {
            disconnectOnNextWrite = false
            isOpen = false
            throw MTPError.deviceDisconnected
        }
        if pipeStalled {
            throw MTPError.pipeStalled
        }
        if transientStallsRemaining > 0 {
            transientStallsRemaining -= 1
            pipeStalled = true
            throw MTPError.pipeStalled
        }

        if data.isEmpty {
            zlpCount += 1
            return
        }

        lastWriteEndedAtPacketBoundary = (data.count % maxPacketSizeOut == 0)

        if let opcode = pendingCommandOpcode {
            // We are receiving the Data container phase for a data-out command.
            pendingDataBuffer.append(data)
            if pendingExpectedDataLength == nil, pendingDataBuffer.count >= MTPContainer.headerSize {
                let header = try MTPContainer.decodeHeader(from: pendingDataBuffer)
                if let expectedPayload = header.payloadLength {
                    pendingExpectedDataLength = MTPContainer.headerSize + expectedPayload
                } else {
                    // Sentinel 0xFFFFFFFF streaming: expect known file size from pendingSendObjectTarget.
                    if let target = pendingSendObjectTarget {
                        pendingExpectedDataLength = MTPContainer.headerSize + Int(target.info.objectCompressedSize)
                    }
                }
            }
            if let expected = pendingExpectedDataLength, pendingDataBuffer.count >= expected {
                let fullData = pendingDataBuffer.prefix(expected)
                let payload = fullData.dropFirst(MTPContainer.headerSize)
                let txID = pendingTransactionID
                pendingCommandOpcode = nil
                pendingDataBuffer.removeAll()
                pendingExpectedDataLength = nil
                try handleDataOutCommand(opcode: opcode, transactionID: txID, payload: Data(payload))
            }
            return
        }

        // Otherwise, this is a Command container.
        let container = try MTPContainer.decode(from: data)
        guard container.type == .command, let opcode = container.opcode else {
            throw MTPError.malformedPacket(reason: "Expected MTP command container in mock responder.")
        }
        commandHistory.append(opcode)
        try handleCommand(opcode: opcode, transactionID: container.transactionID, parameters: try container.parameters())
    }

    public func readBulk(maxLength: Int, timeout: Duration) async throws -> Data {
        guard isOpen else { throw MTPError.deviceDisconnected }
        if pipeStalled {
            throw MTPError.pipeStalled
        }
        if let limit = disconnectAfterBytesRead, bytesReadSoFar >= limit {
            isOpen = false
            throw MTPError.deviceDisconnected
        }
        guard !readQueue.isEmpty else {
            // Simulate a ZLP when nothing is queued.
            return Data()
        }
        let count = min(maxLength, readQueue.count)
        let chunk = readQueue.prefix(count)
        readQueue.removeFirst(count)
        bytesReadSoFar += chunk.count
        return Data(chunk)
    }

    // MARK: - Protocol State Machine

    private func enqueueResponse(_ code: MTPResponseCode, transactionID: UInt32, parameters: [UInt32] = []) throws {
        let resp = try MTPContainer.response(code: code, transactionID: transactionID, parameters: parameters)
        readQueue.append(resp.encode())
    }

    private func enqueueData(opcode: MTPOpcode, transactionID: UInt32, payload: Data) {
        let dataContainer = MTPContainer.data(opcode: opcode, transactionID: transactionID, payload: payload)
        readQueue.append(dataContainer.encode())
    }

    private func handleCommand(opcode: MTPOpcode, transactionID: UInt32, parameters: [UInt32]) throws {
        if let forced = forcedResponseCode {
            try enqueueResponse(forced, transactionID: transactionID)
            return
        }

        switch opcode {
        case .getDeviceInfo:
            let payload = try MTPDatasets.encodeDeviceInfo(deviceInfo)
            enqueueData(opcode: opcode, transactionID: transactionID, payload: payload)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .openSession:
            sessionOpen = true
            try enqueueResponse(.ok, transactionID: transactionID)

        case .closeSession:
            sessionOpen = false
            try enqueueResponse(.ok, transactionID: transactionID)

        case .getStorageIDs:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            var writer = MTPBinaryWriter()
            writer.writeUInt32Array(storages.keys.sorted())
            enqueueData(opcode: opcode, transactionID: transactionID, payload: writer.data)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .getStorageInfo:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard let storageID = parameters.first, let info = storages[storageID] else {
                try enqueueResponse(.storeNotAvailable, transactionID: transactionID)
                return
            }
            let payload = try MTPDatasets.encodeStorageInfo(info)
            enqueueData(opcode: opcode, transactionID: transactionID, payload: payload)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .getNumObjects:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            let storageID = parameters.count > 0 ? parameters[0] : 0xFFFF_FFFF
            let parent = parameters.count > 2 ? parameters[2] : MTPObject.rootParentHandle
            let count = matchingHandles(storageID: storageID, parentHandle: parent).count
            try enqueueResponse(.ok, transactionID: transactionID, parameters: [UInt32(count)])

        case .getObjectHandles:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            let storageID = parameters.count > 0 ? parameters[0] : 0xFFFF_FFFF
            let parent = parameters.count > 2 ? parameters[2] : MTPObject.rootParentHandle
            let handles = matchingHandles(storageID: storageID, parentHandle: parent)
            var writer = MTPBinaryWriter()
            writer.writeUInt32Array(handles)
            enqueueData(opcode: opcode, transactionID: transactionID, payload: writer.data)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .getObjectInfo:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard let handle = parameters.first, let file = objects[handle] else {
                try enqueueResponse(.objectNotFound, transactionID: transactionID)
                return
            }
            let size32: UInt32 = file.reportedSize >= UInt64(MTPObject.largeFileSizeSentinel)
                ? MTPObject.largeFileSizeSentinel
                : UInt32(file.reportedSize)
            let info = MTPObjectInfo(
                storageID: file.storageID,
                objectFormat: file.objectFormat,
                objectCompressedSize: size32,
                parentObject: file.parentHandle,
                filename: file.filename,
                modificationDateString: file.modificationDate.map(MTPDatasets.formatMTPDate) ?? ""
            )
            let payload = try MTPDatasets.encodeObjectInfo(info)
            enqueueData(opcode: opcode, transactionID: transactionID, payload: payload)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .getObject:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard let handle = parameters.first, let file = objects[handle] else {
                try enqueueResponse(.objectNotFound, transactionID: transactionID)
                return
            }
            enqueueData(opcode: opcode, transactionID: transactionID, payload: file.data)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .getPartialObject:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard parameters.count >= 3, let file = objects[parameters[0]] else {
                try enqueueResponse(.objectNotFound, transactionID: transactionID)
                return
            }
            let offset = Int(parameters[1])
            let maxBytes = Int(parameters[2])
            let slice = sliceData(file.data, offset: offset, length: maxBytes)
            enqueueData(opcode: opcode, transactionID: transactionID, payload: slice)
            try enqueueResponse(.ok, transactionID: transactionID, parameters: [UInt32(slice.count)])

        case .getPartialObject64:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard parameters.count >= 4, let file = objects[parameters[0]] else {
                try enqueueResponse(.objectNotFound, transactionID: transactionID)
                return
            }
            let offset64 = UInt64(parameters[1]) | (UInt64(parameters[2]) << 32)
            let maxBytes = Int(parameters[3])
            let slice = sliceData(file.data, offset: Int(offset64), length: maxBytes)
            enqueueData(opcode: opcode, transactionID: transactionID, payload: slice)
            try enqueueResponse(.ok, transactionID: transactionID, parameters: [UInt32(slice.count)])

        case .deleteObject:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard let handle = parameters.first, objects[handle] != nil else {
                try enqueueResponse(.objectNotFound, transactionID: transactionID)
                return
            }
            objects.removeValue(forKey: handle)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .sendObjectInfo:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            let storageID = parameters.count > 0 ? parameters[0] : 0x0001_0001
            let parent = parameters.count > 1 ? parameters[1] : MTPObject.rootParentHandle
            pendingCommandOpcode = .sendObjectInfo
            pendingTransactionID = transactionID
            pendingDataBuffer.removeAll()
            pendingExpectedDataLength = nil
            pendingSendObjectTarget = (
                storageID: storageID,
                parentHandle: parent,
                info: MTPObjectInfo(storageID: storageID, objectFormat: 0, objectCompressedSize: 0, parentObject: parent, filename: "")
            )

        case .sendObject:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            pendingCommandOpcode = .sendObject
            pendingTransactionID = transactionID
            pendingDataBuffer.removeAll()
            pendingExpectedDataLength = nil

        case .getObjectPropValue:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard parameters.count >= 2, let file = objects[parameters[0]] else {
                try enqueueResponse(.objectNotFound, transactionID: transactionID)
                return
            }
            let propCode = UInt16(parameters[1] & 0xFFFF)
            var writer = MTPBinaryWriter()
            switch propCode {
            case MTPObject.objectSizePropertyCode:
                writer.writeUInt64(file.reportedSize)
            case 0xDC07: // ObjectFileName
                try writer.writeString(file.filename)
            default:
                try enqueueResponse(.operationNotSupported, transactionID: transactionID)
                return
            }
            enqueueData(opcode: opcode, transactionID: transactionID, payload: writer.data)
            try enqueueResponse(.ok, transactionID: transactionID)

        case .setObjectPropValue:
            guard sessionOpen else {
                try enqueueResponse(.sessionNotOpen, transactionID: transactionID)
                return
            }
            guard parameters.count >= 2, let handle = parameters.first, objects[handle] != nil else {
                try enqueueResponse(.objectNotFound, transactionID: transactionID)
                return
            }
            stagedUploadHandle = handle
            pendingCommandOpcode = .setObjectPropValue
            pendingTransactionID = transactionID
            pendingDataBuffer.removeAll()
            pendingExpectedDataLength = nil

        default:
            try enqueueResponse(.operationNotSupported, transactionID: transactionID)
        }
    }

    private func handleDataOutCommand(opcode: MTPOpcode, transactionID: UInt32, payload: Data) throws {
        switch opcode {
        case .sendObjectInfo:
            let info = try MTPDatasets.decodeObjectInfo(from: payload)
            let target = pendingSendObjectTarget
            let storageID = target?.storageID ?? info.storageID
            let parent = target?.parentHandle ?? info.parentObject
            let newHandle = nextHandle
            nextHandle += 1
            objects[newHandle] = VirtualFile(
                handle: newHandle,
                storageID: storageID,
                parentHandle: parent,
                objectFormat: info.objectFormat,
                filename: info.filename,
                data: Data(),
                modificationDate: MTPDatasets.parseMTPDate(info.modificationDateString)
            )
            stagedUploadHandle = newHandle
            pendingSendObjectTarget = (storageID: storageID, parentHandle: parent, info: info)
            try enqueueResponse(.ok, transactionID: transactionID, parameters: [storageID, parent, newHandle])

        case .sendObject:
            if let handle = stagedUploadHandle, var file = objects[handle] {
                file.data = payload
                objects[handle] = file
            }
            stagedUploadHandle = nil
            pendingSendObjectTarget = nil
            try enqueueResponse(.ok, transactionID: transactionID)

        case .setObjectPropValue:
            if let handle = stagedUploadHandle, var file = objects[handle] {
                var reader = MTPBinaryReader(data: payload)
                file.filename = try reader.readString()
                objects[handle] = file
            }
            stagedUploadHandle = nil
            try enqueueResponse(.ok, transactionID: transactionID)

        default:
            try enqueueResponse(.operationNotSupported, transactionID: transactionID)
        }
    }

    private func matchingHandles(storageID: UInt32, parentHandle: UInt32) -> [UInt32] {
        objects.values
            .filter { file in
                let matchesStorage = (storageID == 0xFFFF_FFFF) || (file.storageID == storageID)
                let matchesParent: Bool
                if parentHandle == 0 {
                    matchesParent = true
                } else if parentHandle == MTPObject.rootParentHandle {
                    matchesParent = (file.parentHandle == MTPObject.rootParentHandle || file.parentHandle == 0)
                } else {
                    matchesParent = (file.parentHandle == parentHandle)
                }
                return matchesStorage && matchesParent
            }
            .map(\.handle)
            .sorted()
    }

    private func sliceData(_ data: Data, offset: Int, length: Int) -> Data {
        guard offset < data.count, length > 0 else { return Data() }
        let start = data.startIndex + offset
        let end = min(start + length, data.endIndex)
        return Data(data[start..<end])
    }
}
