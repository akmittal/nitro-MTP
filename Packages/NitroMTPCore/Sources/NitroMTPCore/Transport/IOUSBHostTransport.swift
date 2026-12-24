import Foundation
import IOKit
import IOKit.usb
import IOUSBHost
import os

/// Real macOS USB bulk transport built on Apple's `IOUSBHost` framework.
public actor IOUSBHostTransport: USBTransport {
    private let logger = Logger(subsystem: "com.nitromtp.core", category: "usb")

    public let registryEntryID: UInt64
    public nonisolated let vendorID: UInt16
    public nonisolated let productID: UInt16
    public nonisolated var maxPacketSizeIn: Int {
        packetSizes.withLock { $0.inSize }
    }
    public nonisolated var maxPacketSizeOut: Int {
        packetSizes.withLock { $0.outSize }
    }

    private let packetSizes = OSAllocatedUnfairLock(initialState: (inSize: 512, outSize: 512))

    private var hostDevice: IOUSBHostDevice?
    private var hostInterface: IOUSBHostInterface?
    private var bulkInPipe: IOUSBHostPipe?
    private var bulkOutPipe: IOUSBHostPipe?
    private var interruptInPipe: IOUSBHostPipe?

    public init(descriptor: USBDeviceDescriptor) {
        self.registryEntryID = descriptor.registryEntryID
        self.vendorID = descriptor.vendorID
        self.productID = descriptor.productID
    }

    public func open() async throws {
        let matching = IORegistryEntryIDMatching(registryEntryID)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else {
            throw MTPError.deviceDisconnected
        }
        defer { IOObjectRelease(service) }

        do {
            let device = try IOUSBHostDevice(
                __ioService: service,
                options: [],
                queue: nil,
                interestHandler: nil
            )
            self.hostDevice = device

            guard let interface = try findAndClaimMTPInterface(on: device) else {
                device.destroy()
                self.hostDevice = nil
                throw MTPError.usbError(code: kIOReturnNotFound)
            }
            self.hostInterface = interface

            try discoverPipes(on: interface)
            logger.info("Opened IOUSBHostTransport for \(String(format: "%04X:%04X", self.vendorID, self.productID), privacy: .public) (in=\(self.maxPacketSizeIn), out=\(self.maxPacketSizeOut))")
        } catch let error as MTPError {
            await close()
            throw error
        } catch let nsError as NSError {
            await close()
            throw mapIOReturn(IOReturn(truncatingIfNeeded: nsError.code))
        }
    }

    public func close() async {
        bulkInPipe = nil
        bulkOutPipe = nil
        interruptInPipe = nil
        hostInterface?.destroy()
        hostInterface = nil
        hostDevice?.destroy()
        hostDevice = nil
    }

    public func writeBulk(_ data: Data, timeout: Duration) async throws {
        guard let pipe = bulkOutPipe else {
            throw MTPError.deviceDisconnected
        }
        let timeoutSeconds = durationToSeconds(timeout)

        do {
            if data.isEmpty {
                var bytesTransferred = 0
                try pipe.__sendIORequest(with: nil, bytesTransferred: &bytesTransferred, completionTimeout: timeoutSeconds)
                return
            }

            let buffer = NSMutableData(data: data)
            var bytesTransferred = 0
            try pipe.__sendIORequest(with: buffer, bytesTransferred: &bytesTransferred, completionTimeout: timeoutSeconds)
        } catch let nsError as NSError {
            throw mapIOReturn(IOReturn(truncatingIfNeeded: nsError.code))
        }
    }

    public func readBulk(maxLength: Int, timeout: Duration) async throws -> Data {
        guard let pipe = bulkInPipe else {
            throw MTPError.deviceDisconnected
        }
        let timeoutSeconds = durationToSeconds(timeout)
        guard let buffer = NSMutableData(length: maxLength) else {
            throw MTPError.localIOError("Failed to allocate USB read buffer of \(maxLength) bytes.")
        }

        do {
            var bytesTransferred = 0
            try pipe.__sendIORequest(with: buffer, bytesTransferred: &bytesTransferred, completionTimeout: timeoutSeconds)
            guard bytesTransferred > 0 else {
                return Data()
            }
            return Data(bytes: buffer.bytes, count: bytesTransferred)
        } catch let nsError as NSError {
            throw mapIOReturn(IOReturn(truncatingIfNeeded: nsError.code))
        }
    }

    public func clearPipeStall() async throws {
        do {
            try bulkInPipe?.clearStall()
            try bulkOutPipe?.clearStall()
        } catch let nsError as NSError {
            throw mapIOReturn(IOReturn(truncatingIfNeeded: nsError.code))
        }
    }

    public func cancelAll() async {
        try? bulkInPipe?.__abort(with: .synchronous)
        try? bulkOutPipe?.__abort(with: .synchronous)
        try? interruptInPipe?.__abort(with: .synchronous)
    }

    // MARK: - Interface & Endpoint Discovery

    private func findAndClaimMTPInterface(on device: IOUSBHostDevice) throws -> IOUSBHostInterface? {
        guard let configDesc = device.configurationDescriptor else {
            return nil
        }

        let service = device.ioService
        var childIterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(
            service,
            kIOServicePlane,
            IOOptionBits(kIORegistryIterateRecursively),
            &childIterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(childIterator) }

        while true {
            let child = IOIteratorNext(childIterator)
            guard child != 0 else { break }
            defer { IOObjectRelease(child) }

            guard IOObjectConformsTo(child, kIOUSBHostInterfaceClassName) != 0 else {
                continue
            }

            let cls = intProperty(child, key: "bInterfaceClass")
            let sub = intProperty(child, key: "bInterfaceSubClass")
            let proto = intProperty(child, key: "bInterfaceProtocol")
            let name = stringProperty(child, key: "USB Interface Name")
                ?? stringProperty(child, key: "kUSBString")
                ?? ""

            let isMTP = (cls == 0x06 && sub == 0x01 && proto == 0x01)
                || name.localizedCaseInsensitiveContains("MTP")
            guard isMTP else { continue }

            _ = configDesc
            do {
                return try IOUSBHostInterface(
                    __ioService: child,
                    options: [],
                    queue: nil,
                    interestHandler: nil
                )
            } catch let nsError as NSError {
                let code = IOReturn(truncatingIfNeeded: nsError.code)
                if code == kIOReturnExclusiveAccess {
                    let holder = USBConflictDetector.detectConflicts().first?.displayName
                    throw MTPError.interfaceClaimed(byProcess: holder)
                }
                throw mapIOReturn(code)
            }
        }
        return nil
    }

    private func discoverPipes(on interface: IOUSBHostInterface) throws {
        let interfaceDesc = interface.interfaceDescriptor
        let configDesc = interface.configurationDescriptor

        var currentEndpoint = IOUSBGetNextEndpointDescriptor(configDesc, interfaceDesc, nil)
        while let ep = currentEndpoint {
            let address = ep.pointee.bEndpointAddress
            let attributes = ep.pointee.bmAttributes & 0x03
            let isIn = (address & 0x80) != 0
            let maxPacket = Int(ep.pointee.wMaxPacketSize & 0x07FF)

            if attributes == 0x02 { // Bulk
                let pipe = try interface.copyPipe(withAddress: Int(address))
                if isIn {
                    self.bulkInPipe = pipe
                    let size = maxPacket > 0 ? maxPacket : 512
                    packetSizes.withLock { $0.inSize = size }
                } else {
                    self.bulkOutPipe = pipe
                    let size = maxPacket > 0 ? maxPacket : 512
                    packetSizes.withLock { $0.outSize = size }
                }
            } else if attributes == 0x03 && isIn { // Interrupt IN
                self.interruptInPipe = try? interface.copyPipe(withAddress: Int(address))
            }

            currentEndpoint = UnsafeRawPointer(ep).withMemoryRebound(to: IOUSBDescriptorHeader.self, capacity: 1) { header in
                IOUSBGetNextEndpointDescriptor(configDesc, interfaceDesc, header)
            }
        }

        guard bulkInPipe != nil, bulkOutPipe != nil else {
            throw MTPError.malformedPacket(reason: "MTP interface is missing bulk IN or bulk OUT endpoint.")
        }
    }

    private func mapIOReturn(_ code: IOReturn) -> MTPError {
        switch code {
        case kIOReturnExclusiveAccess:
            let holder = USBConflictDetector.detectConflicts().first?.displayName
            return .interfaceClaimed(byProcess: holder)
        case kIOReturnAborted:
            return .cancelled
        case kIOReturnNotResponding, kIOReturnNoDevice:
            return .deviceDisconnected
        case kIOReturnTimeout:
            return .timeout
        case IOReturn(bitPattern: 0xE000_404F): // kIOUSBPipeStalled
            return .pipeStalled
        default:
            return .usbError(code: code)
        }
    }

    private func durationToSeconds(_ duration: Duration) -> TimeInterval {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    private func intProperty(_ service: io_service_t, key: String) -> Int? {
        guard let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return (cf as? NSNumber)?.intValue
    }

    private func stringProperty(_ service: io_service_t, key: String) -> String? {
        guard let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return cf as? String
    }
}
