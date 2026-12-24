<p align="center">
  <img src="NitroMTP/Assets/AppIcon.png" alt="Nitro MTP icon" width="144" height="144" />
</p>

# Nitro MTP

A fast, reliable, native macOS Android file transfer app built with **Swift 6**, **SwiftUI/AppKit**, and a pure Swift **MTP 1.1** engine over Apple's **`IOUSBHost`** framework — with zero external dylibs or `libmtp` dependencies.

<p align="center">
  <img src="docs/screenshots/main-window.png" alt="Nitro MTP connected to a Google Pixel 10 Pro XL" width="880" />
</p>

## Features

- **Native `IOUSBHost` MTP 1.1 Engine** — Pure Swift protocol framing, container codec, and strict-concurrency actor-isolated device sessions (`NitroMTPCore`).
- **Large File Safe (>4 GB)** — Full 64-bit `ObjectSize` (`0xDC04`) handling and `0xFFFFFFFF` container/dataset sentinels.
- **Constant-Memory Streaming** — Fixed 2 MB chunked streaming for uploads and downloads with atomic `.nitromtp.part` staging and automatic cleanup on error or cancellation.
- **Zero-Length Packet (ZLP) & Stall Recovery** — Handles exact USB packet-size boundaries, bounded pipe-stall retries, and automatic `SessionAlreadyOpen (0x201E)` recovery.
- **USB Conflict Doctor** — Detects competing macOS processes (`PTPCamera`, `Android File Transfer Agent`, `Image Capture`, etc.) and offers one-click release.
- **Native macOS UI** — `NavigationSplitView` sidebar with storage usage bars and quick favorites, List/Icon browser modes, sortable columns & toolbar sort menu, progressive folder loading with live item counter and cancel button, live search (`⌘F`), rename (`⌘E`), recursive folder upload/download, dual-pane Mac ↔ Android mode, Finder-style Inspector with collapsible Technical Details, Quick Look (`Space`), two-way Finder drag-and-drop, and a collapsible Transfers drawer with speed, ETA, pause/resume, retry, and conflict resolution sheet.
- **Sleep Prevention** — Automatically holds an `IOPMAssertion` while transfers are active so idle sleep doesn't drop USB bulk transfers.

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 6.0+ / Xcode 16+
- An Android device unlocked and set to **File Transfer (MTP)** in USB Preferences

## Project Layout

```text
nitro-MTP/
├── Package.swift                  # Root workspace building the NitroMTP macOS app
├── Packages/
│   └── NitroMTPCore/              # Zero-dependency Swift package (MTP engine + USB transport)
│       ├── Sources/NitroMTPCore/
│       │   ├── Models/            # MTPError, MTPDeviceInfo, MTPStorageInfo, MTPObject, TransferItem
│       │   ├── Protocol/          # Binary reader/writer, opcodes, response codes, containers, datasets
│       │   ├── Transport/         # USBTransport, IOUSBHostTransport, USBDeviceDiscovery, USBConflictDetector
│       │   ├── Session/           # MTPDeviceSession actor, MTPDirectoryCache, MTPQuirks
│       │   └── Transfer/          # TransferQueueEngine actor, ConflictPolicy, SleepAssertion
│       └── Tests/NitroMTPCoreTests/
└── NitroMTP/                      # Native macOS SwiftUI/AppKit app target
    ├── AppState/                  # AppModel, PreviewCache
    ├── Platform/                  # FinderDragDropBridge, QuickLookController, DiagnosticsExporter
    └── Views/                     # MainWindow, Sidebar, Toolbar, FileBrowser, DualPane, Transfers, Settings
```

## Install from Releases

Download the latest `NitroMTP-<version>-macOS.dmg` from [GitHub Releases](https://github.com/akmittal/nitro-MTP/releases) and drag **NitroMTP.app** into **Applications**.

> **First launch (unsigned / ad-hoc build):** Until the DMG is signed with a paid Apple Developer ID certificate, macOS Gatekeeper may block the first launch. Either **right-click `NitroMTP.app` → Open → Open**, or run this once in Terminal:
> ```bash
> xattr -cr /Applications/NitroMTP.app
> ```

## Build & Run

Build and launch the macOS app:

```bash
swift build
swift run NitroMTP
```

Run the core unit and mock-responder test suite:

```bash
swift test --package-path Packages/NitroMTPCore
```

Run with Thread Sanitizer:

```bash
swift test --package-path Packages/NitroMTPCore --sanitize=thread
```

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| New Folder | `⇧⌘N` |
| Open Selected Folder | `Return` |
| Enclosing Folder | `⌘↑` |
| Rename Selected | `⌘E` |
| Delete Selected | `⌘⌫` |
| Quick Look | `Space` |
| Get Info | `⌘I` |
| Select All | `⌘A` |
| Find | `⌘F` |
| Refresh | `⌘R` |
| Show / Hide Transfers | `⌥⌘T` |
| Toggle Dual Pane | `⌘D` |

## Tested Devices

- Google Pixel 10 Pro XL (`0x18D1:0x4EE1`) on macOS — discovery, session recovery (`0x201E`), browsing, progressive loading, upload & download transfers verified.

## Troubleshooting

- **Device not detected:** Ensure your Android phone is unlocked and USB mode is set to **File Transfer (MTP)** rather than Charging only.
- **Connection blocked by another app:** Check the **USB Conflict Doctor** banner in the app to release `PTPCamera`, Image Capture, or Android File Transfer Agent.

## License

All rights reserved. Update this section with your preferred open-source license before distributing.
