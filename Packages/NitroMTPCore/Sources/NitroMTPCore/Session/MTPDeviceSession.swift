import Foundation

/// Progress callback emitted during streaming file uploads and downloads.
public struct MTPTransferProgress: Sendable, Equatable {
    public let bytesTransferred: UInt64
    public let totalBytes: UInt64

    public init(bytesTransferred: UInt64, totalBytes: UInt64) {
        self.bytesTransferred = bytesTransferred
        self.totalBytes = totalBytes
    }
}

/// Actor managing a single MTP 1.1 session over a `USBTransport`.
///
/// All USB bulk transactions are strictly serialized inside this actor with a monotonically
/// incrementing `transactionID`.
public actor MTPDeviceSession {
    public let transport: any USBTransport
    public private(set) var quirks: MTPQuirks
    public private(set) var isSessionOpen = false
    public private(set) var deviceInfo: MTPDeviceInfo?

    private var nextTransactionID: UInt32 = 1
    private var readBuffer = Data()
    private var directoryCache = MTPDirectoryCache()
    private let sessionID: UInt32 = 1

    public init(transport: any USBTransport, quirks: MTPQuirks? = nil) {
        self.transport = transport
        self.quirks = quirks ?? MTPQuirks.resolve(
            vendorID: transport.vendorID,
            productID: transport.productID
        )
    }

    // MARK: - Lifecycle

    public func openSession() async throws {
        try await transport.open()
        readBuffer.removeAll()
        nextTransactionID = 1

        // DeviceInfo is permitted before OpenSession per ISO 15740.
        let info = try await fetchDeviceInfo()
        self.deviceInfo = info
        self.quirks = MTPQuirks.resolve(
            vendorID: transport.vendorID,
            productID: transport.productID,
            manufacturer: info.manufacturer
        )

        var response = try await sendCommand(
            opcode: .openSession,
            parameters: [sessionID]
        )
        if response.responseCode == .sessionAlreadyOpen {
            // A previous connection exited without closing the session; reset and reopen cleanly.
            _ = try? await sendCommand(opcode: .closeSession, parameters: [])
            nextTransactionID = 1
            response = try await sendCommand(opcode: .openSession, parameters: [sessionID])
            if response.responseCode == .sessionAlreadyOpen {
                // Some Android stacks keep session 1 active; continue using it.
                isSessionOpen = true
            } else {
                try checkResponse(response)
                isSessionOpen = true
            }
        } else {
            try checkResponse(response)
            isSessionOpen = true
        }
        directoryCache.invalidateAll()

        if quirks.postOpenSessionDelay > .zero {
            try await Task.sleep(for: quirks.postOpenSessionDelay)
        }
    }

    public func closeSession() async {
        if isSessionOpen {
            _ = try? await sendCommand(opcode: .closeSession, parameters: [])
            isSessionOpen = false
        }
        directoryCache.invalidateAll()
        readBuffer.removeAll()
        await transport.close()
    }

    // MARK: - Device & Storage Info

    public func getDeviceInfo() async throws -> MTPDeviceInfo {
        let info = try await fetchDeviceInfo()
        self.deviceInfo = info
        return info
    }

    private func fetchDeviceInfo() async throws -> MTPDeviceInfo {
        let (data, response) = try await performDataInTransaction(opcode: .getDeviceInfo, parameters: [])
        try checkResponse(response)
        return try MTPDatasets.decodeDeviceInfo(from: data)
    }

    public func getStorageIDs() async throws -> [UInt32] {
        try requireOpenSession()
        let (data, response) = try await performDataInTransaction(opcode: .getStorageIDs, parameters: [])
        try checkResponse(response)
        var reader = MTPBinaryReader(data: data)
        return try reader.readUInt32Array()
    }

    public func getStorageInfo(storageID: UInt32) async throws -> MTPStorageInfo {
        try requireOpenSession()
        let (data, response) = try await performDataInTransaction(
            opcode: .getStorageInfo,
            parameters: [storageID]
        )
        try checkResponse(response)
        return try MTPDatasets.decodeStorageInfo(from: data, storageID: storageID)
    }

    // MARK: - Directory Enumeration & Cache

    public func listDirectory(
        storageID: UInt32,
        parentHandle: UInt32 = MTPObject.rootParentHandle,
        useCache: Bool = true,
        batchSize: Int = 50,
        onBatch: (@Sendable ([MTPObject], Int, Int) -> Void)? = nil
    ) async throws -> [MTPObject] {
        try requireOpenSession()
        if useCache, let cached = directoryCache.objects(storageID: storageID, parentHandle: parentHandle) {
            return cached
        }

        let (handlesData, handlesResponse) = try await performDataInTransaction(
            opcode: .getObjectHandles,
            parameters: [storageID, 0x0000_0000, parentHandle]
        )
        try checkResponse(handlesResponse)

        var reader = MTPBinaryReader(data: handlesData)
        let handles = try reader.readUInt32Array()
        let totalCount = handles.count

        var objects: [MTPObject] = []
        objects.reserveCapacity(totalCount)

        var pendingBatch: [MTPObject] = []
        let firstBatchLimit = min(25, max(1, batchSize))
        var emittedFirstBatch = false

        for handle in handles {
            try Task.checkCancellation()
            let object = try await getObject(handle: handle)
            objects.append(object)

            if let onBatch {
                pendingBatch.append(object)
                let limit = emittedFirstBatch ? max(1, batchSize) : firstBatchLimit
                if pendingBatch.count >= limit {
                    onBatch(pendingBatch, objects.count, totalCount)
                    pendingBatch.removeAll(keepingCapacity: true)
                    emittedFirstBatch = true
                }
            }
        }

        if let onBatch, !pendingBatch.isEmpty {
            onBatch(pendingBatch, objects.count, totalCount)
        }

        directoryCache.store(objects, storageID: storageID, parentHandle: parentHandle)
        return objects
    }

    public func invalidateDirectoryCache(storageID: UInt32, parentHandle: UInt32) {
        directoryCache.invalidate(storageID: storageID, parentHandle: parentHandle)
    }

    public func clearDirectoryCache() {
        directoryCache.invalidateAll()
    }

    public func getObject(handle: UInt32) async throws -> MTPObject {
        try requireOpenSession()
        let (infoData, infoResponse) = try await performDataInTransaction(
            opcode: .getObjectInfo,
            parameters: [handle]
        )
        try checkResponse(infoResponse)

        let info = try MTPDatasets.decodeObjectInfo(from: infoData)
        let fullSize: UInt64?
        if info.requires64BitSizeLookup {
            fullSize = try await getObjectSize64(handle: handle)
        } else {
            fullSize = nil
        }
        return info.toObject(handle: handle, overrideSize: fullSize)
    }

    public func getObjectSize64(handle: UInt32) async throws -> UInt64 {
        try requireOpenSession()
        let (propData, propResponse) = try await performDataInTransaction(
            opcode: .getObjectPropValue,
            parameters: [handle, UInt32(MTPObject.objectSizePropertyCode)]
        )
        try checkResponse(propResponse)
        var reader = MTPBinaryReader(data: propData)
        return try reader.readUInt64()
    }

    // MARK: - Streaming File Transfer

    /// Streams an MTP object to `destinationURL` using an atomic `.nitromtp.part` staging file.
    @discardableResult
    public func downloadFile(
        handle: UInt32,
        to destinationURL: URL,
        chunkSize: Int? = nil,
        progress: (@Sendable (MTPTransferProgress) -> Void)? = nil
    ) async throws -> UInt64 {
        try requireOpenSession()
        let metadata = try await getObject(handle: handle)
        let effectiveChunkSize = max(transport.maxPacketSizeIn, chunkSize ?? quirks.preferredChunkSize)

        let fileManager = FileManager.default
        let partURL = destinationURL.appendingPathExtension("nitromtp.part")
        if fileManager.fileExists(atPath: partURL.path) {
            try? fileManager.removeItem(at: partURL)
        }

        guard fileManager.createFile(atPath: partURL.path, contents: nil) else {
            throw MTPError.localIOError("Could not create temporary file at \(partURL.path).")
        }

        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forWritingTo: partURL)
        } catch {
            try? fileManager.removeItem(at: partURL)
            throw MTPError.localIOError(error.localizedDescription)
        }

        var totalWritten: UInt64 = 0
        do {
            let txID = allocateTransactionID()
            try await sendCommandContainer(
                opcode: .getObject,
                transactionID: txID,
                parameters: [handle]
            )

            let header = try await readContainerHeader(timeout: quirks.transferTimeout)
            guard header.type == .data else {
                if header.type == .response {
                    let resp = try await readContainer(afterHeader: header, timeout: quirks.commandTimeout)
                    try checkResponse(resp)
                }
                throw MTPError.malformedPacket(reason: "Expected Data container for GetObject.")
            }

            let expectedPayload = header.payloadLength.map(UInt64.init) ?? metadata.size

            var remaining = expectedPayload
            while remaining > 0 {
                try Task.checkCancellation()
                let toRead = Int(min(UInt64(effectiveChunkSize), remaining))
                let chunk = try await readExactBytes(count: toRead, timeout: quirks.transferTimeout)
                try fileHandle.write(contentsOf: chunk)
                totalWritten += UInt64(chunk.count)
                remaining -= UInt64(chunk.count)
                progress?(MTPTransferProgress(bytesTransferred: totalWritten, totalBytes: expectedPayload))
            }

            let responseContainer = try await readContainer(timeout: quirks.commandTimeout)
            try checkResponse(responseContainer)

            try fileHandle.close()

            guard totalWritten == expectedPayload else {
                try? fileManager.removeItem(at: partURL)
                throw MTPError.verificationFailed(expected: expectedPayload, actual: totalWritten)
            }

            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            try fileManager.moveItem(at: partURL, to: destinationURL)
            return totalWritten
        } catch is CancellationError {
            try? fileHandle.close()
            try? fileManager.removeItem(at: partURL)
            await transport.cancelAll()
            readBuffer.removeAll()
            throw MTPError.cancelled
        } catch {
            try? fileHandle.close()
            try? fileManager.removeItem(at: partURL)
            throw error
        }
    }

    /// Streams a local file to the Android device using `SendObjectInfo` + chunked `SendObject`.
    @discardableResult
    public func uploadFile(
        from sourceURL: URL,
        storageID: UInt32,
        parentHandle: UInt32 = MTPObject.rootParentHandle,
        chunkSize: Int? = nil,
        progress: (@Sendable (MTPTransferProgress) -> Void)? = nil
    ) async throws -> UInt32 {
        try requireOpenSession()
        let attrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
        guard let sizeNumber = attrs[.size] as? NSNumber else {
            throw MTPError.localIOError("Unable to determine file size for \(sourceURL.lastPathComponent).")
        }
        let fileSize = sizeNumber.uint64Value
        let modDate = attrs[.modificationDate] as? Date
        let effectiveChunkSize = max(transport.maxPacketSizeOut, chunkSize ?? quirks.preferredChunkSize)

        let objectInfo = MTPObjectInfo.forUpload(
            storageID: storageID,
            parentObject: parentHandle,
            filename: sourceURL.lastPathComponent,
            fileSize: fileSize,
            modificationDate: modDate
        )
        let infoPayload = try MTPDatasets.encodeObjectInfo(objectInfo)

        let sendInfoResp = try await performDataOutTransaction(
            opcode: .sendObjectInfo,
            parameters: [storageID, parentHandle],
            payload: infoPayload
        )
        try checkResponse(sendInfoResp)
        let respParams = try sendInfoResp.parameters()
        let assignedHandle = respParams.count >= 3 ? respParams[2] : 0

        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forReadingFrom: sourceURL)
        } catch {
            throw MTPError.localIOError(error.localizedDescription)
        }
        defer { try? fileHandle.close() }

        let txID = allocateTransactionID()
        try await sendCommandContainer(
            opcode: .sendObject,
            transactionID: txID,
            parameters: []
        )

        let dataHeader = MTPContainer.encodeHeader(
            type: .data,
            code: MTPOpcode.sendObject.rawValue,
            transactionID: txID,
            totalPayloadSize: fileSize
        )

        var totalBytesOnWire: UInt64 = 0
        var bytesSent: UInt64 = 0
        var isFirstChunk = true

        do {
            while true {
                try Task.checkCancellation()
                let readLimit = isFirstChunk
                    ? max(1, effectiveChunkSize - dataHeader.count)
                    : effectiveChunkSize
                let chunk = (try fileHandle.read(upToCount: readLimit)) ?? Data()

                if chunk.isEmpty {
                    if isFirstChunk {
                        // Zero-byte file: send just the 12-byte Data container header.
                        try await writeWithRetry(dataHeader, timeout: quirks.transferTimeout)
                        totalBytesOnWire += UInt64(dataHeader.count)
                        isFirstChunk = false
                    }
                    break
                }

                if isFirstChunk {
                    // Combine the 12-byte MTP Data header with the first payload chunk so USB
                    // does not treat a standalone 12-byte packet as a short-packet end-of-transfer.
                    var combined = Data(capacity: dataHeader.count + chunk.count)
                    combined.append(dataHeader)
                    combined.append(chunk)
                    try await writeWithRetry(combined, timeout: quirks.transferTimeout)
                    totalBytesOnWire += UInt64(combined.count)
                    isFirstChunk = false
                } else {
                    try await writeWithRetry(chunk, timeout: quirks.transferTimeout)
                    totalBytesOnWire += UInt64(chunk.count)
                }

                bytesSent += UInt64(chunk.count)
                progress?(MTPTransferProgress(bytesTransferred: bytesSent, totalBytes: fileSize))
            }

            if quirks.sendsZLPOnPacketBoundary,
               transport.maxPacketSizeOut > 0,
               totalBytesOnWire % UInt64(transport.maxPacketSizeOut) == 0 {
                try await transport.writeBulk(Data(), timeout: quirks.commandTimeout)
            }

            let response = try await readContainer(timeout: quirks.transferTimeout)
            try checkResponse(response)
            directoryCache.invalidate(storageID: storageID, parentHandle: parentHandle)
            return assignedHandle
        } catch is CancellationError {
            await transport.cancelAll()
            readBuffer.removeAll()
            throw MTPError.cancelled
        }
    }

    // MARK: - Folder & Object Management

    @discardableResult
    public func createDirectory(
        name: String,
        storageID: UInt32,
        parentHandle: UInt32 = MTPObject.rootParentHandle
    ) async throws -> UInt32 {
        try requireOpenSession()
        let folderInfo = MTPObjectInfo.forFolder(
            storageID: storageID,
            parentObject: parentHandle,
            name: name
        )
        let payload = try MTPDatasets.encodeObjectInfo(folderInfo)
        let response = try await performDataOutTransaction(
            opcode: .sendObjectInfo,
            parameters: [storageID, parentHandle],
            payload: payload
        )
        try checkResponse(response)
        let params = try response.parameters()
        directoryCache.invalidate(storageID: storageID, parentHandle: parentHandle)
        return params.count >= 3 ? params[2] : 0
    }

    public func renameObject(handle: UInt32, newName: String) async throws {
        try requireOpenSession()
        var writer = MTPBinaryWriter()
        try writer.writeString(newName)
        let response = try await performDataOutTransaction(
            opcode: .setObjectPropValue,
            parameters: [handle, 0xDC07], // ObjectFileName
            payload: writer.data
        )
        try checkResponse(response)
        directoryCache.invalidateAll()
    }

    public func deleteObject(handle: UInt32) async throws {
        try requireOpenSession()
        _ = try await sendCommandExpectingOK(opcode: .deleteObject, parameters: [handle])
        directoryCache.invalidateAll()
    }

    // MARK: - Low-Level Transaction Helpers

    private func requireOpenSession() throws {
        guard isSessionOpen else {
            throw MTPError.sessionNotOpen
        }
    }

    private func allocateTransactionID() -> UInt32 {
        let id = nextTransactionID
        nextTransactionID = (nextTransactionID == UInt32.max) ? 1 : (nextTransactionID + 1)
        return id
    }

    private func sendCommand(opcode: MTPOpcode, parameters: [UInt32]) async throws -> MTPContainer {
        let txID = allocateTransactionID()
        try await sendCommandContainer(opcode: opcode, transactionID: txID, parameters: parameters)
        return try await readContainer(timeout: quirks.commandTimeout)
    }

    private func sendCommandExpectingOK(opcode: MTPOpcode, parameters: [UInt32]) async throws -> MTPContainer {
        let response = try await sendCommand(opcode: opcode, parameters: parameters)
        try checkResponse(response)
        return response
    }

    private func performDataInTransaction(
        opcode: MTPOpcode,
        parameters: [UInt32]
    ) async throws -> (Data, MTPContainer) {
        let txID = allocateTransactionID()
        try await sendCommandContainer(opcode: opcode, transactionID: txID, parameters: parameters)
        let firstHeader = try await readContainerHeader(timeout: quirks.commandTimeout)
        if firstHeader.type == .response {
            let resp = try await readContainer(afterHeader: firstHeader, timeout: quirks.commandTimeout)
            return (Data(), resp)
        }
        guard firstHeader.type == .data else {
            throw MTPError.malformedPacket(reason: "Expected Data or Response container, got \(firstHeader.type).")
        }
        let dataContainer = try await readContainer(afterHeader: firstHeader, timeout: quirks.commandTimeout)
        let response = try await readContainer(timeout: quirks.commandTimeout)
        return (dataContainer.payload, response)
    }

    private func performDataOutTransaction(
        opcode: MTPOpcode,
        parameters: [UInt32],
        payload: Data
    ) async throws -> MTPContainer {
        let txID = allocateTransactionID()
        try await sendCommandContainer(opcode: opcode, transactionID: txID, parameters: parameters)
        let dataContainer = MTPContainer.data(opcode: opcode, transactionID: txID, payload: payload)
        let wire = dataContainer.encode()
        try await writeWithRetry(wire, timeout: quirks.commandTimeout)
        if quirks.sendsZLPOnPacketBoundary,
           transport.maxPacketSizeOut > 0,
           wire.count % transport.maxPacketSizeOut == 0 {
            try await transport.writeBulk(Data(), timeout: quirks.commandTimeout)
        }
        return try await readContainer(timeout: quirks.commandTimeout)
    }

    private func sendCommandContainer(
        opcode: MTPOpcode,
        transactionID: UInt32,
        parameters: [UInt32]
    ) async throws {
        let container = try MTPContainer.command(
            opcode: opcode,
            transactionID: transactionID,
            parameters: parameters
        )
        let wire = container.encode()
        try await writeWithRetry(wire, timeout: quirks.commandTimeout)
        if quirks.sendsZLPOnPacketBoundary,
           transport.maxPacketSizeOut > 0,
           wire.count % transport.maxPacketSizeOut == 0 {
            try await transport.writeBulk(Data(), timeout: quirks.commandTimeout)
        }
    }

    private func writeWithRetry(_ data: Data, timeout: Duration) async throws {
        var attempts = 0
        while true {
            do {
                try await transport.writeBulk(data, timeout: timeout)
                return
            } catch MTPError.pipeStalled where attempts < quirks.maxStallRetries {
                attempts += 1
                try await transport.clearPipeStall()
            }
        }
    }

    private func readContainer(timeout: Duration) async throws -> MTPContainer {
        let header = try await readContainerHeader(timeout: timeout)
        return try await readContainer(afterHeader: header, timeout: timeout)
    }

    private func readContainerHeader(timeout: Duration) async throws -> MTPContainerHeader {
        let headerBytes = try await readExactBytes(count: MTPContainer.headerSize, timeout: timeout)
        return try MTPContainer.decodeHeader(from: headerBytes)
    }

    private func readContainer(afterHeader header: MTPContainerHeader, timeout: Duration) async throws -> MTPContainer {
        guard let payloadLength = header.payloadLength else {
            throw MTPError.malformedPacket(reason: "Unexpected streaming sentinel in control container.")
        }
        let payload = payloadLength == 0 ? Data() : try await readExactBytes(count: payloadLength, timeout: timeout)
        return MTPContainer(
            type: header.type,
            code: header.code,
            transactionID: header.transactionID,
            payload: payload
        )
    }

    private func readExactBytes(count: Int, timeout: Duration) async throws -> Data {
        guard count > 0 else { return Data() }
        let packetSize = max(1, transport.maxPacketSizeIn)
        // Use bounded USB bulk-IN reads aligned to wMaxPacketSize to prevent XHCI/FunctionFS timeouts.
        let maxUSBReadSize = max(packetSize, 64 * 1024)
        var attempts = 0
        while readBuffer.count < count {
            do {
                let needed = count - readBuffer.count
                let capped = min(needed, maxUSBReadSize)
                let remainder = capped % packetSize
                let alignedSize = remainder == 0 ? capped : (capped + (packetSize - remainder))
                let chunk = try await transport.readBulk(maxLength: alignedSize, timeout: timeout)
                if chunk.isEmpty {
                    // ZLP received before expected byte count; avoid infinite spin.
                    if readBuffer.count < count {
                        throw MTPError.malformedPacket(
                            reason: "Unexpected end of stream: needed \(count) bytes, received \(readBuffer.count)."
                        )
                    }
                    break
                }
                readBuffer.append(chunk)
            } catch MTPError.pipeStalled where attempts < quirks.maxStallRetries {
                attempts += 1
                try await transport.clearPipeStall()
            }
        }

        let result = Data(readBuffer.prefix(count))
        readBuffer.removeFirst(count)
        return result
    }

    private func checkResponse(_ container: MTPContainer) throws {
        guard container.type == .response else {
            throw MTPError.malformedPacket(reason: "Expected Response container, got \(container.type).")
        }
        guard let code = container.responseCode else {
            throw MTPError.unexpectedResponse(code: container.code)
        }
        if let error = code.toMTPError() {
            throw error
        }
    }
}
