# Nitro MTP Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` to implement this plan task-by-task.

**Goal:** Build **Nitro MTP**, a fast, reliable, native macOS Android file transfer application with a Finder-class SwiftUI/AppKit interface and a pure Swift MTP 1.1 protocol engine over Apple's `IOUSBHost` framework.

**Architecture:** Clean layered architecture splitting a zero-dependency Swift Package (`NitroMTPCore`) for USB transport, MTP protocol framing, session management, and streaming transfer queues from a native macOS app target (`NitroMTP`) built with SwiftUI + AppKit bridges (`NSDraggingSource`/`NSDraggingDestination`, Quick Look, native list/column/icon views). All USB I/O runs inside Swift actors off the main thread with a `USBTransport` protocol abstraction so the entire MTP stack is deterministically tested against a simulated Android responder before touching real hardware.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI + AppKit (macOS 14+ Sonoma, Universal `arm64`/`x86_64`), `IOUSBHost` (modern user-space USB), `UniformTypeIdentifiers`, `QuickLookUI`, `IOKit.pwr_mgt` (sleep assertion), `os.Logger`, Swift Testing / XCTest. Direct distribution (Developer ID signed + notarized DMG; non-sandboxed for raw USB bulk endpoint access).

---

## 1. Design Goals & Reliability Principles

Legacy macOS Android transfer tools (Google's discontinued Android File Transfer, wrappers around `libmtp`) fail for predictable reasons. Nitro MTP eliminates each failure mode by design:

| Failure Mode | Root Cause | Nitro MTP Solution |
| --- | --- | --- |
| "Could not connect to device" | `PTPCamera` / `icdd` / Android File Transfer Agent holds the USB interface | **USB Conflict Doctor** detects competing processes, prompts one-click release, and guides users when phone is in "Charging only" mode |
| Crashes or corruption on >4 GB videos | 32-bit `ObjectSize` truncation in legacy MTP code | Full 64-bit `ObjectPropValue` (`0xDC04`) size handling + `0xFFFFFFFF` sentinel support in `ObjectInfo` |
| High RAM usage / OOM on large copies | Buffering whole files in memory | Fixed 2 MB streaming chunk buffers for both `GetObject` and `SendObject` (constant ~4–8 MB memory footprint regardless of file size) |
| Broken/half-written files after unplug | Writing directly to final destination path | Atomic staging on macOS (`.nitromtp.part` → rename on verified byte count match); automatic cleanup on cancel/error |
| Frozen UI on large folders (e.g. `DCIM/Camera`) | Synchronous enumeration on main thread | Actor-isolated async directory loading with cancellation on navigation, incremental batching, and in-memory metadata cache |
| Dropped transfers when Mac sleeps | System idle sleep kills USB bulk pipes | `IOPMAssertionCreateWithName` active only while the transfer queue is non-empty |
| Untestable vendor quirks | Tight coupling to C libraries / hardware | `USBTransport` protocol + `MockUSBTransport` simulating Pixel, Samsung, OnePlus quirks, stalls, disconnects, and large files |

---

## 2. Project Layout & Module Structure

```text
nitro-MTP/
├── Package.swift                          # Workspace package or Xcode project referencing NitroMTPCore
├── docs/
│   └── plans/
│       └── 2026-12-24-nitro-mtp-implementation-plan.md
├── Packages/
│   └── NitroMTPCore/
│       ├── Package.swift
│       ├── Sources/
│       │   └── NitroMTPCore/
│       │       ├── Models/
│       │       │   ├── MTPDeviceInfo.swift
│       │       │   ├── MTPStorageInfo.swift
│       │       │   ├── MTPObject.swift
│       │       │   ├── MTPError.swift
│       │       │   └── TransferItem.swift
│       │       ├── Protocol/
│       │       │   ├── MTPOpcode.swift
│       │       │   ├── MTPResponseCode.swift
│       │       │   ├── MTPContainer.swift
│       │       │   ├── MTPBinaryReader.swift
│       │       │   ├── MTPBinaryWriter.swift
│       │       │   └── MTPDatasets.swift      # DeviceInfo, StorageInfo, ObjectInfo, ObjectPropValue
│       │       ├── Transport/
│       │       │   ├── USBTransport.swift     # Protocol abstraction
│       │       │   ├── IOUSBHostTransport.swift
│       │       │   ├── USBDeviceDiscovery.swift
│       │       │   └── USBConflictDetector.swift
│       │       ├── Session/
│       │       │   ├── MTPDeviceSession.swift # Actor: session lifecycle, op serialization, cancellation
│       │       │   ├── MTPDirectoryCache.swift
│       │       │   └── MTPQuirks.swift        # Vendor-specific timeouts/chunk sizes (Samsung, Pixel, etc.)
│       │       └── Transfer/
│       │           ├── TransferQueueEngine.swift
│       │           ├── ConflictPolicy.swift
│       │           └── SleepAssertion.swift
│       └── Tests/
│           └── NitroMTPCoreTests/
│               ├── MTPContainerTests.swift
│               ├── MTPDatasetsTests.swift
│               ├── MockUSBTransport.swift
│               ├── MTPDeviceSessionTests.swift
│               └── TransferQueueEngineTests.swift
└── NitroMTP/                              # macOS App Target (Xcode)
    ├── NitroMTPApp.swift
    ├── Info.plist
    ├── NitroMTP.entitlements              # Non-sandboxed for raw USB access
    ├── AppState/
    │   ├── AppModel.swift                 # @MainActor observable coordinator
    │   └── PreviewCache.swift             # Temp Quick Look streaming cache
    ├── Views/
    │   ├── MainWindowView.swift           # NavigationSplitView: sidebar + browser + transfer drawer
    │   ├── SidebarView.swift              # Devices, Storage volumes, Quick Favorites
    │   ├── BrowserToolbar.swift           # Path breadcrumbs, view mode, search, new folder, dual-pane toggle
    │   ├── FileBrowserView.swift          # List / Icon / Column views + empty/locked/error states
    │   ├── DualPaneBrowserView.swift      # Optional Mac ↔ Android split view
    │   ├── TransfersDrawerView.swift      # Queue progress, speed, ETA, retry/cancel controls
    │   ├── ConflictResolutionSheet.swift  # Replace / Skip / Keep Both / Apply to All
    │   ├── ConflictDoctorBanner.swift     # One-click release of PTPCamera / AFT agent
    │   ├── InspectorView.swift            # File metadata (Get Info)
    │   └── SettingsView.swift             # Buffer size, checksum verification, conflict defaults, diagnostics
    └── Platform/
        ├── FinderDragDropBridge.swift     # NSFilePromiseProvider / NSDraggingDestination
        ├── QuickLookController.swift      # QLPreviewPanel integration
        └── DiagnosticsExporter.swift      # Export sanitized os.Logger + USB descriptor report
```

---

## 3. Architecture Decision: `IOUSBHost` vs `libusb` vs `libmtp`

| Approach | Pros | Cons | Decision |
| --- | --- | --- | --- |
| **Pure Swift + `IOUSBHost`** | Zero external dylibs/Homebrew deps, Apple-native, modern Swift concurrency compatibility, full control over >4 GB streaming & error recovery | We write ~600 lines of MTP 1.1 framing + quirk handling ourselves | **Recommended (Primary)** |
| Swift + `libusb-1.0` | Battle-tested cross-platform USB handling | Requires bundling/signing dylib, C bridging overhead | Fallback option behind `USBTransport` protocol if specific hubs/legacy Android devices misbehave |
| Swift + `libmtp` | Fast initial prototype | Legacy global state, crashes, 4 GB & cancel bugs, poor Swift ergonomics | **Rejected** |

---

## 4. Bite-Sized Implementation Tasks

### Phase 1: Package Scaffold & Core MTP Protocol Layer

#### Task 1: Initialize Git Repository & `NitroMTPCore` Swift Package

**Files:**
- Create: `.gitignore`
- Create: `Packages/NitroMTPCore/Package.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Models/MTPError.swift`

**Step 1: Initialize git and Swift package**
- Run `git init` and create standard macOS/Swift `.gitignore`.
- Configure `Package.swift` targeting `.macOS(.v14)` with `swift-tools-version: 6.0`.

**Step 2: Define `MTPError` enum**
- Cover transport errors (`deviceDisconnected`, `interfaceClaimed(byProcess:)`, `timeout`, `pipeStalled`, `usbError(code:)`), protocol errors (`unexpectedResponse(MTPResponseCode)`, `malformedPacket`, `invalidContainerLength`), session errors (`deviceLocked`, `accessDenied`, `storageFull`, `objectNotFound`, `sessionNotOpen`, `cancelled`), and file errors (`verificationFailed(expected:actual:)`, `localIOError(String)`).
- Provide user-facing `errorDescription` and `recoverySuggestion` conforming to `LocalizedError`.

**Step 3: Build & test**
- Run: `swift test --package-path Packages/NitroMTPCore`
- Expected: Compiles cleanly with 0 warnings under Swift 6 strict concurrency.

**Step 4: Commit**
```bash
git add .gitignore Packages/NitroMTPCore
git commit -m "chore: scaffold NitroMTPCore Swift package and MTPError types"
```

---

#### Task 2: MTP Binary Reader & Writer (Little-Endian + UTF-16LE Strings)

**Files:**
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Protocol/MTPBinaryReader.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Protocol/MTPBinaryWriter.swift`
- Test: `Packages/NitroMTPCore/Tests/NitroMTPCoreTests/MTPBinaryTests.swift`

**Step 1: Write failing tests**
- Reading/writing `UInt8`, `UInt16`, `UInt32`, `UInt64` in little-endian.
- MTP strings: length-prefixed UTF-16LE with null terminator (`0x00` for empty string).
- Unicode edge cases: emojis (surrogate pairs), CJK characters, accented filenames (`café`).
- `UInt32` array parsing (used by `GetStorageIDs`, `GetObjectHandles`).
- Truncated buffer safely throws `MTPError.malformedPacket` (never traps/crashes).

**Step 2: Implement `MTPBinaryReader` & `MTPBinaryWriter`**
- Bounds-checked cursor over `Data` with zero force-unwraps.

**Step 3: Run tests & commit**
- Run: `swift test --package-path Packages/NitroMTPCore --filter MTPBinaryTests`
- Expected: PASS.

---

#### Task 3: MTP Opcodes, Response Codes, and 12-Byte Container Framing

**Files:**
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Protocol/MTPOpcode.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Protocol/MTPResponseCode.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Protocol/MTPContainer.swift`
- Test: `Packages/NitroMTPCore/Tests/NitroMTPCoreTests/MTPContainerTests.swift`

**Step 1: Write failing tests**
- Serialize/deserialize Command (`type = 1`), Data (`type = 2`), Response (`type = 3`), and Event (`type = 4`) containers.
- Verify exact 12-byte header layout: `[length: UInt32][type: UInt16][code: UInt16][transactionID: UInt32]`.
- Handle `length == 0xFFFFFFFF` sentinel for >4 GB streaming `SendObject` / `GetObject` transfers.
- Verify up to 5 command parameters (12–32 byte command blocks).

**Step 2: Define standard MTP 1.1 opcodes & response codes**
- Opcodes: `GetDeviceInfo (0x1001)`, `OpenSession (0x1002)`, `CloseSession (0x1003)`, `GetStorageIDs (0x1004)`, `GetStorageInfo (0x1005)`, `GetObjectHandles (0x1007)`, `GetObjectInfo (0x1008)`, `GetObject (0x1009)`, `DeleteObject (0x100B)`, `SendObjectInfo (0x100C)`, `SendObject (0x100D)`, `GetPartialObject (0x101B)`, `GetObjectPropValue (0x9803)`, `SetObjectPropValue (0x9804)`, `GetPartialObject64 (0x95C1)`, `MoveObject (0x1019)`.
- Responses: `OK (0x2001)`, `GeneralError (0x2002)`, `SessionNotOpen (0x2003)`, `OperationNotSupported (0x2005)`, `StoreFull (0x200C)`, `StoreReadOnly (0x200E)`, `AccessDenied (0x200F)`, `ObjectNotFound (0x2009)`, `StoreNotAvailable (0x2013)`, `InvalidObjectFormatCode (0x200B)`, `DeviceBusy (0x2019)`.

**Step 3: Run tests & commit**
- Run: `swift test --package-path Packages/NitroMTPCore --filter MTPContainerTests`
- Expected: PASS.

---

#### Task 4: MTP Datasets (`DeviceInfo`, `StorageInfo`, `ObjectInfo`, 64-Bit Size)

**Files:**
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Models/MTPDeviceInfo.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Models/MTPStorageInfo.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Models/MTPObject.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Protocol/MTPDatasets.swift`
- Test: `Packages/NitroMTPCore/Tests/NitroMTPCoreTests/MTPDatasetsTests.swift`

**Step 1: Write failing tests**
- Parse real-world byte fixtures for `DeviceInfo` (model, manufacturer, serial, supported opcodes, vendor extensions).
- Parse `StorageInfo` (maxCapacity, freeSpaceInBytes, description, volumeIdentifier).
- Parse `ObjectInfo` (storageID, objectFormat `0x3001` for folder, compressedSize, filename, captureDate, modificationDate parsed from MTP `yyyyMMdd'T'HHmmss` format).
- Encode `ObjectInfo` for `SendObjectInfo` including setting `objectCompressedSize = 0xFFFFFFFF` when `fileSize >= 0xFFFFFFFF`.

**Step 2: Implement dataset codecs**
- Include `MTPObject.isFolder` helper (`objectFormat == 0x3001`).
- Support `MTPObjectFormat` mapping to macOS `UTType` for accurate native file icons and Quick Look.

**Step 3: Run tests & commit**
- Run: `swift test --package-path Packages/NitroMTPCore --filter MTPDatasetsTests`
- Expected: PASS.

---

### Phase 2: USB Transport, Conflict Detection & Device Session Actor

#### Task 5: `USBTransport` Protocol & Deterministic `MockUSBTransport`

**Files:**
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Transport/USBTransport.swift`
- Create: `Packages/NitroMTPCore/Tests/NitroMTPCoreTests/MockUSBTransport.swift`

**Step 1: Define `USBTransport` protocol**
```swift
public protocol USBTransport: Sendable {
    var maxPacketSizeIn: Int { get }
    var maxPacketSizeOut: Int { get }
    var vendorID: UInt16 { get }
    var productID: UInt16 { get }

    func open() async throws
    func close() async
    func writeBulk(_ data: Data, timeout: Duration) async throws
    func readBulk(maxLength: Int, timeout: Duration) async throws -> Data
    func clearPipeStall() async throws
    func cancelAll() async
}
```

**Step 2: Build `MockUSBTransport`**
- Implements an in-memory Android MTP responder with virtual Internal Storage + SD Card, nested folders, >4 GB virtual file metadata, and injectable fault scenarios:
  - Transient USB pipe stall (recovers on retry)
  - Hard disconnect mid-transfer
  - `DeviceBusy` / `AccessDenied` (phone locked)
  - Slow directory with 10,000 objects
  - Exact ZLP (zero-length packet) boundary condition when payload is an exact multiple of `maxPacketSize` (512 bytes for USB 2.0, 1024 bytes for USB 3.0).

**Step 3: Commit**

---

#### Task 6: `MTPDeviceSession` Actor & Vendor Quirks

**Files:**
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Session/MTPQuirks.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Session/MTPDeviceSession.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Session/MTPDirectoryCache.swift`
- Test: `Packages/NitroMTPCore/Tests/NitroMTPCoreTests/MTPDeviceSessionTests.swift`

**Step 1: Write failing tests using `MockUSBTransport`**
- `openSession` → `getDeviceInfo` → `getStorageIDs` → `getStorageInfo` → `closeSession`.
- `listDirectory(storageID:parentHandle:)` handles empty directories, root (`0xFFFFFFFF`), and folders with 10,000+ handles (using batched `GetObjectInfo` with cancellation checks).
- `downloadFile(handle:to:progress:)` streams in 2 MB chunks directly to a `.nitromtp.part` file, verifies exact byte count, handles ZLP boundary correctly, and atomically renames to destination.
- `uploadFile(from:storageID:parentHandle:progress:)` sends `SendObjectInfo` + streams `SendObject` in 2 MB chunks, supports >4 GB sentinel.
- `createDirectory`, `renameObject`, `deleteObject`.
- Mid-transfer cancellation stops streaming immediately, cleans up `.nitromtp.part`, and leaves the session usable for the next command.
- Transient `pipeStalled` triggers `clearPipeStall()` + bounded retry.

**Step 2: Implement `MTPDeviceSession` actor**
- Strictly serialize all MTP transactions (USB bulk endpoints are single-transaction-at-a-time per session).
- Automatically track monotonically incrementing `transactionID` (starts at `1`).
- Use `MTPQuirks` keyed by `(vendorID, productID, manufacturer)` for known quirks (e.g., Samsung header splitting, Pixel sleep/unlock retries, `GetPartialObject64` preference).
- Implement `MTPDirectoryCache` keyed by `(storageID, parentHandle)` with explicit invalidation on upload/delete/rename/createFolder.

**Step 3: Run tests & commit**
- Run: `swift test --package-path Packages/NitroMTPCore --filter MTPDeviceSessionTests`
- Expected: PASS.

---

#### Task 7: Real macOS `IOUSBHost` Transport, Discovery & Conflict Doctor

**Files:**
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Transport/IOUSBHostTransport.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Transport/USBDeviceDiscovery.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Transport/USBConflictDetector.swift`

**Step 1: Implement `USBDeviceDiscovery`**
- Use `IOServiceAddMatchingNotification` with `IOUSBHostDevice` matching criteria.
- Identify MTP-capable interfaces by:
  1. Interface class `0x06`, subclass `0x01`, protocol `0x01` (PTP/MTP), OR
  2. Microsoft OS String Descriptor (`0xEE`) returning `"MTP"`, OR
  3. Interface string containing `"MTP"`.
- Emit `AsyncStream<USBDeviceEvent>` (`connected`, `disconnected`).

**Step 2: Implement `IOUSBHostTransport`**
- Open `IOUSBHostDevice` and claim the MTP interface exclusively (`IOUSBHostInterface`).
- Discover Bulk-IN, Bulk-OUT, and Interrupt-IN endpoints dynamically from the active configuration descriptor.
- Handle exact-multiple-of-`maxPacketSize` Zero-Length Packet (ZLP) on writes.
- Use bounded timeouts and map `IOReturn` error codes (`kIOReturnExclusiveAccess`, `kIOReturnAborted`, `kIOReturnNotResponding`, `kIOUSBPipeStalled`) cleanly to `MTPError`.
- Log sanitized USB descriptors and opcode traces to `os.Logger(subsystem: "com.nitromtp.core", category: "usb")`.

**Step 3: Implement `USBConflictDetector`**
- Inspect running processes via `NSRunningApplication` / `sysctl` for known MTP interface holders: `PTPCamera`, `Android File Transfer Agent`, `OpenMTP`, `MacDroid`, `Preview` / `Image Capture`.
- Return structured conflict list with display name, PID, and a safe `terminate(pid:)` action (user-triggered only, never silently kills processes without consent).

**Step 4: Build & commit**
- Verify compilation with `swift build --package-path Packages/NitroMTPCore`.

---

### Phase 3: Reliable Transfer Queue Engine

#### Task 8: `TransferQueueEngine`, Conflict Policies & Sleep Assertion

**Files:**
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Models/TransferItem.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Transfer/ConflictPolicy.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Transfer/SleepAssertion.swift`
- Create: `Packages/NitroMTPCore/Sources/NitroMTPCore/Transfer/TransferQueueEngine.swift`
- Test: `Packages/NitroMTPCore/Tests/NitroMTPCoreTests/TransferQueueEngineTests.swift`

**Step 1: Write failing tests**
- Enqueue single file, multiple files, and recursive folder trees (both Mac → Android and Android → Mac).
- Sequential execution respects single-transaction MTP constraint while reporting accurate aggregate progress, smoothed MB/s throughput (EMA), and ETA.
- Conflict policy handling: `ask`, `replace`, `skip`, `keepBoth` (generates `photo (2).jpg`).
- Pause/resume queue, cancel individual item, cancel all, retry failed item.
- `SleepAssertion` acquires when queue transitions idle → active and releases when active → idle.
- Post-transfer byte count mismatch triggers `MTPError.verificationFailed` and keeps `.part` cleaned up.

**Step 2: Implement `TransferQueueEngine` actor**
- Exposes `AsyncStream<TransferQueueSnapshot>` for smooth ~10 Hz UI updates (throttled so UI never jitters on fast SSD transfers).
- Supports optional SHA-256 verification after Mac-side staging when enabled in Settings.

**Step 3: Run tests & commit**
- Run: `swift test --package-path Packages/NitroMTPCore --filter TransferQueueEngineTests`
- Expected: PASS.

---

### Phase 4: Native macOS UI (`NitroMTP` App Target)

#### Task 9: Xcode App Target, Non-Sandboxed Entitlements & `AppModel`

**Files:**
- Create: `NitroMTP/NitroMTPApp.swift`
- Create: `NitroMTP/Info.plist`
- Create: `NitroMTP/NitroMTP.entitlements`
- Create: `NitroMTP/AppState/AppModel.swift`

**Step 1: Configure app target**
- Link local Swift Package `Packages/NitroMTPCore`.
- Disable App Sandbox (`com.apple.security.app-sandbox = false`) so direct `IOUSBHost` claiming works cleanly for Developer ID / DMG distribution.
- Configure standard macOS menu commands: `New Folder (⌘⇧N)`, `Delete (⌘⌫)`, `Get Info (⌘I)`, `Quick Look (Space)`, `Find (⌘F)`, `Refresh (⌘R)`, `Show/Hide Transfers (⌥⌘T)`, `Toggle Dual Pane (⌘D)`.

**Step 2: Implement `@MainActor @Observable final class AppModel`**
- Binds `USBDeviceDiscovery`, active `MTPDeviceSession`, `TransferQueueEngine`, navigation stack, selection, sort order, search query, and active error/conflict banners.

---

#### Task 10: Main Window, Sidebar, Toolbar & Native File Browser

**Files:**
- Create: `NitroMTP/Views/MainWindowView.swift`
- Create: `NitroMTP/Views/SidebarView.swift`
- Create: `NitroMTP/Views/BrowserToolbar.swift`
- Create: `NitroMTP/Views/FileBrowserView.swift`
- Create: `NitroMTP/Views/DualPaneBrowserView.swift`
- Create: `NitroMTP/Views/InspectorView.swift`

**Step 1: Native visual polish**
- Use `NavigationSplitView` with vibrancy sidebar (`SidebarView`) listing connected Android devices, each storage volume with a free-space bar, and smart Favorites (`Camera`, `Downloads`, `Documents`, `Music`, `Pictures`).
- Breadcrumb path bar with clickable parent segments and current folder refresh indicator.
- `FileBrowserView` supports **List view** (sortable columns: Name, Date Modified, Size, Kind), **Icon grid view** (lazy `LazyVGrid` with `NSWorkspace` native icons via `UTType`), and keyboard navigation (arrow keys, Enter to open, Space for Quick Look).
- Distinct, helpful empty/error states:
  - *No device connected* (subtle cable illustration + checklist)
  - *Phone locked / Charging only* (clear steps to switch USB Preferences → File Transfer)
  - *USB Conflict detected* (`ConflictDoctorBanner` with one-click Release button)
- Optional **Dual-Pane Mode** (`DualPaneBrowserView`): side-by-side macOS local folder and Android device folder with arrow transfer buttons (`→` / `←`).

---

#### Task 11: Native Finder Drag-and-Drop & Quick Look Integration

**Files:**
- Create: `NitroMTP/Platform/FinderDragDropBridge.swift`
- Create: `NitroMTP/Platform/QuickLookController.swift`
- Create: `NitroMTP/AppState/PreviewCache.swift`

**Step 1: Drag-and-drop**
- **Finder → Nitro MTP:** `.onDrop(of: [.fileURL])` accepts local files and folders, resolving URLs and queueing recursive uploads to the target folder (or hovered subfolder).
- **Nitro MTP → Finder:** `NSFilePromiseProvider` / `NSFilePromiseProviderDelegate` so users can drag Android files directly onto their Desktop or any Finder window without blocking the main thread.

**Step 2: Quick Look**
- Pressing `Space` on any selected file streams it to a bounded temp cache (`PreviewCache`, e.g., 500 MB LRU) and opens native `QLPreviewPanel`.

---

#### Task 12: Transfers Drawer, Conflict Sheet, Settings & Diagnostics

**Files:**
- Create: `NitroMTP/Views/TransfersDrawerView.swift`
- Create: `NitroMTP/Views/ConflictResolutionSheet.swift`
- Create: `NitroMTP/Views/SettingsView.swift`
- Create: `NitroMTP/Platform/DiagnosticsExporter.swift`

**Step 1: Build Transfers Drawer & Popover**
- Collapsible bottom drawer (plus toolbar progress pill) showing active transfer speed (`MB/s`), ETA, per-item status badges, Pause/Resume/Cancel/Retry buttons, and "Reveal in Finder" on completed downloads.

**Step 2: Build Conflict Resolution Sheet**
- Native macOS modal with side-by-side source vs destination size/date comparison, `Replace`, `Skip`, `Keep Both`, and `"Apply to all"` checkbox.

**Step 3: Build Settings & Diagnostics**
- Settings tabs: General (default download folder, auto-open on connect, conflict default), Reliability (chunk size 512 KB–4 MB, verify byte count / optional SHA-256, prevent sleep during transfers), Advanced (export sanitized diagnostic log zip via `DiagnosticsExporter`).

---

### Phase 5: Verification, Physical Device Matrix & Release Packaging

#### Task 13: Automated Test Suite & Memory/Concurrency Verification

- Run full `NitroMTPCore` unit + mock integration suite:
  `swift test --package-path Packages/NitroMTPCore`
- Run Address Sanitizer & Thread Sanitizer checks (`swift test --sanitize=thread`) on `MTPDeviceSession` and `TransferQueueEngine`.
- Verify zero Swift 6 concurrency warnings and zero retain cycles.

#### Task 14: Physical Android Device Compatibility Matrix

Test every item below across at least Pixel (stock Android), Samsung (One UI), and one additional OEM (OnePlus / Xiaomi / Motorola):

- [ ] Cold plug while phone is unlocked & set to File Transfer (MTP)
- [ ] Cold plug while phone is in Charging mode → user switches to MTP (hot re-enumeration)
- [ ] Cold plug while phone is locked → unlock phone → storage appears automatically
- [ ] `PTPCamera` / `Image Capture` conflict detected & resolved via Conflict Doctor
- [ ] Browse `DCIM/Camera` with 2,000+ photos without UI stutter
- [ ] Transfer 1,000 small files (recursive folder) Mac → Android and Android → Mac
- [ ] Transfer single >4 GB 4K video file (verify constant low RAM & exact byte match)
- [ ] Unicode / emoji filenames (`vacation 🏖️ 日本語.mp4`)
- [ ] Exact USB packet-size boundary file (e.g., 512 bytes, 1024 bytes, 1048576 bytes)
- [ ] Cancel mid-transfer → partial file cleaned up, subsequent transfer succeeds
- [ ] Physically unplug cable mid-transfer → graceful error, no crash, clean recovery on replug
- [ ] Drag-and-drop both ways with Finder (including Desktop)
- [ ] Quick Look preview (`Space`) for JPEG, HEIC, PNG, MP4, PDF

#### Task 15: Signing, Notarization & Release DMG

- Configure Universal Binary build (`arm64` + `x86_64`), Hardened Runtime enabled, App Sandbox disabled.
- Sign with Developer ID Application certificate (`codesign --deep --options runtime --timestamp`).
- Package into styled DMG (`hdiutil` / `create-dmg`) and notarize with `xcrun notarytool submit --wait` + `xcrun stapler staple`.

---

## 5. Status & Phase 2 Roadmap

### Completed Quick Wins (Post-v1.0)
- [x] `IOUSBHostInterface` race-free discovery + `kUSBString` fallback (verified on Pixel 10 Pro XL)
- [x] Automatic `SessionAlreadyOpen (0x201E)` recovery in `MTPDeviceSession.openSession()`
- [x] Combined 12-byte MTP `Data` header with first upload chunk & 64 KB aligned bulk-IN reads
- [x] Progressive batch loading for large folders with live `Loaded / Total` counter and Cancel button
- [x] Clickable column-header & toolbar sorting (Name, Date Modified, Size, Kind)
- [x] Finder-style Inspector with collapsible Technical Details & quick actions
- [x] Rename UI (context menu, inspector, and `⌘E` sheet)
- [x] Recursive folder upload & download + `"Download to…"` folder picker
- [x] Nitro MTP → Finder drag-out (`NSItemProvider` file representation)
- [x] Keyboard shortcuts (`Return` open folder, `⌘↑` enclosing folder, `⌘A` select all, `⌘F` focus search)
- [x] macOS squircle vector app icon, `.icns` bundle, and GitHub Actions release DMG workflow

### Phase 2 Roadmap
- **Wireless Transfer:** Optional Wi-Fi mode via local HTTP/WebSocket companion or ADB over Wi-Fi pairing.
- **One-Click Incremental Backup:** Sync `DCIM/Camera` or selected folders to Mac, skipping already-backed-up items.
- **Menu Bar Quick Drop:** Drop files onto menu bar icon to send directly to phone's `Download` folder.
- **Thumbnails in Icon View:** Lazy fetch via MTP `GetThumb (0x100A)` for photo folders.
- **Optional `libusb` Backend:** Drop-in secondary `USBTransport` implementation if edge-case USB hubs require it.
