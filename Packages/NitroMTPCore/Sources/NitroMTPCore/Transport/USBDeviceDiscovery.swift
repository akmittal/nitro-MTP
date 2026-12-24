import Foundation
import IOKit
import IOKit.usb
import IOUSBHost
import os

/// Basic descriptor information for a discovered MTP-capable USB device.
public struct USBDeviceDescriptor: Sendable, Equatable, Identifiable {
    public let registryEntryID: UInt64
    public let vendorID: UInt16
    public let productID: UInt16
    public let manufacturer: String?
    public let productName: String?
    public let serialNumber: String?

    public var id: UInt64 { registryEntryID }

    public var displayName: String {
        if let productName, !productName.isEmpty {
            return productName
        }
        return String(format: "USB Device (%04X:%04X)", vendorID, productID)
    }

    public init(
        registryEntryID: UInt64,
        vendorID: UInt16,
        productID: UInt16,
        manufacturer: String? = nil,
        productName: String? = nil,
        serialNumber: String? = nil
    ) {
        self.registryEntryID = registryEntryID
        self.vendorID = vendorID
        self.productID = productID
        self.manufacturer = manufacturer
        self.productName = productName
        self.serialNumber = serialNumber
    }
}

/// Hot-plug events emitted by `USBDeviceDiscovery`.
public enum USBDeviceEvent: Sendable, Equatable {
    case connected(USBDeviceDescriptor)
    case disconnected(registryEntryID: UInt64)
}

/// Monitors macOS IOKit for connected and disconnected MTP-capable Android USB devices.
public final class USBDeviceDiscovery: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.nitromtp.core", category: "discovery")
    private let queue = DispatchQueue(label: "com.nitromtp.core.usb-discovery")
    private var notificationPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var continuation: AsyncStream<USBDeviceEvent>.Continuation?

    public init() {}

    deinit {
        stop()
    }

    /// Starts observing USB device attach/detach events and returns an `AsyncStream`.
    public func events() -> AsyncStream<USBDeviceEvent> {
        stop()
        return AsyncStream { [weak self] continuation in
            guard let self else {
                continuation.finish()
                return
            }
            self.continuation = continuation
            self.queue.async {
                self.startNotifications()
            }
            continuation.onTermination = { [weak self] _ in
                self?.stop()
            }
        }
    }

    public func stop() {
        queue.sync {
            if addedIterator != 0 {
                IOObjectRelease(addedIterator)
                addedIterator = 0
            }
            if removedIterator != 0 {
                IOObjectRelease(removedIterator)
                removedIterator = 0
            }
            if let port = notificationPort {
                IONotificationPortDestroy(port)
                notificationPort = nil
            }
            trackedDeviceEntryIDs.removeAll()
            continuation?.finish()
            continuation = nil
        }
    }

    private var trackedDeviceEntryIDs: Set<UInt64> = []

    private func startNotifications() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            logger.error("Failed to create IONotificationPort.")
            continuation?.finish()
            return
        }
        IONotificationPortSetDispatchQueue(port, queue)
        self.notificationPort = port

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        // Match IOUSBHostInterface directly so hot-plug fires only after bInterfaceClass/SubClass/Protocol
        // are published (avoids the race where IOUSBHostDevice registers before its child interfaces).
        if let addMatching = IOServiceMatching(kIOUSBHostInterfaceClassName) {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOFirstMatchNotification,
                addMatching,
                { refCon, iterator in
                    guard let refCon else { return }
                    let discovery = Unmanaged<USBDeviceDiscovery>.fromOpaque(refCon).takeUnretainedValue()
                    discovery.handleInterfacesAdded(iterator)
                },
                selfPtr,
                &addedIterator
            )
            if kr == KERN_SUCCESS {
                handleInterfacesAdded(addedIterator)
            } else {
                logger.error("IOServiceAddMatchingNotification(added) failed: \(kr)")
            }
        }

        if let removeMatching = IOServiceMatching(kIOUSBHostDeviceClassName) {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOTerminatedNotification,
                removeMatching,
                { refCon, iterator in
                    guard let refCon else { return }
                    let discovery = Unmanaged<USBDeviceDiscovery>.fromOpaque(refCon).takeUnretainedValue()
                    discovery.handleDevicesRemoved(iterator)
                },
                selfPtr,
                &removedIterator
            )
            if kr == KERN_SUCCESS {
                handleDevicesRemoved(removedIterator)
            } else {
                logger.error("IOServiceAddMatchingNotification(removed) failed: \(kr)")
            }
        }
    }

    private func handleInterfacesAdded(_ iterator: io_iterator_t) {
        while true {
            let interfaceService = IOIteratorNext(iterator)
            guard interfaceService != 0 else { break }
            defer { IOObjectRelease(interfaceService) }

            guard isMTPInterface(interfaceService) else { continue }

            // Walk up to the owning IOUSBHostDevice so descriptor IDs match IOUSBHostTransport.
            var parentDevice: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(interfaceService, kIOServicePlane, &parentDevice) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(parentDevice) }

            guard let descriptor = buildDescriptor(fromDevice: parentDevice) else { continue }
            guard !trackedDeviceEntryIDs.contains(descriptor.registryEntryID) else { continue }
            trackedDeviceEntryIDs.insert(descriptor.registryEntryID)

            logger.info("Detected MTP USB device: \(descriptor.displayName, privacy: .public) (\(String(format: "%04X:%04X", descriptor.vendorID, descriptor.productID), privacy: .public))")
            continuation?.yield(.connected(descriptor))
        }
    }

    private func handleDevicesRemoved(_ iterator: io_iterator_t) {
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            var entryID: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS {
                if trackedDeviceEntryIDs.remove(entryID) != nil {
                    continuation?.yield(.disconnected(registryEntryID: entryID))
                }
            }
        }
    }

    private func buildDescriptor(fromDevice service: io_service_t) -> USBDeviceDescriptor? {
        var entryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS else {
            return nil
        }

        guard let vendorID = intProperty(service, key: "idVendor").map(UInt16.init(truncatingIfNeeded:)),
              let productID = intProperty(service, key: "idProduct").map(UInt16.init(truncatingIfNeeded:)) else {
            return nil
        }

        // Ignore Apple internal USB devices (0x05AC).
        if vendorID == 0x05AC {
            return nil
        }

        return USBDeviceDescriptor(
            registryEntryID: entryID,
            vendorID: vendorID,
            productID: productID,
            manufacturer: stringProperty(service, key: "USB Vendor Name")
                ?? stringProperty(service, key: "kUSBVendorString"),
            productName: stringProperty(service, key: "USB Product Name")
                ?? stringProperty(service, key: "kUSBProductString"),
            serialNumber: stringProperty(service, key: "USB Serial Number")
                ?? stringProperty(service, key: "kUSBSerialNumberString")
        )
    }

    private func isMTPInterface(_ service: io_service_t) -> Bool {
        let ifaceClass = intProperty(service, key: "bInterfaceClass")
        let ifaceSubClass = intProperty(service, key: "bInterfaceSubClass")
        let ifaceProtocol = intProperty(service, key: "bInterfaceProtocol")

        // Standard PTP/MTP class triplet: 0x06 / 0x01 / 0x01.
        if ifaceClass == 0x06 && ifaceSubClass == 0x01 && ifaceProtocol == 0x01 {
            return true
        }

        for key in ["USB Interface Name", "kUSBString"] {
            if let ifaceName = stringProperty(service, key: key),
               ifaceName.localizedCaseInsensitiveContains("MTP") {
                return true
            }
        }
        return false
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
