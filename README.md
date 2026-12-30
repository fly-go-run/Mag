# Mag

Mag is a lightweight macOS menu bar clipboard history manager built with Swift, SwiftUI, and AppKit. Short for magpie, it collects the small things you copy and hands them back when you need them.

Formerly named ClipLite; on first launch Mag copies the old ClipLite data and settings over automatically.

## Highlights

- Runs as a menu bar app with no Dock icon
- Monitors clipboard history for text, images, PDFs, and copied files
- Shows a non-activating quick-paste panel via global hotkey
- Pinned clips live in their own tab, can be named and reordered, and never expire
- Persists history with SQLite plus file storage for visual assets and pasteboard archives
- Includes cleanup, thumbnail generation, startup options, and regression tests

## Install

Download the latest `Mag-<version>.dmg` from [Releases](https://github.com/fly-go-run/Mag/releases/latest), open it and drag Mag to Applications. The app is signed and notarized by Apple, and runs on Apple silicon and Intel Macs with macOS 13 or later.

Auto-paste needs the Accessibility permission: System Settings → Privacy & Security → Accessibility.

## Development

Needs the Swift 6.2 toolchain.

```bash
swift build
swift build -c release
swift test
```

Run the app after a debug build:

```bash
.build/debug/Mag
```

Create an unsigned app bundle and zip artifact locally:

```bash
./scripts/package_app.sh
```

Build, sign with your Apple Development certificate and install to `/Applications` (keeps the Accessibility grant across rebuilds):

```bash
./scripts/install_local.sh
```

Build the signed and notarized disk image for a release (needs a Developer ID certificate and an App Store Connect API key, see the script header):

```bash
./scripts/release-dmg.sh
```

## Documentation

- `docs/architecture.md` — current architecture, storage model, permissions, and known limitations

## Project Layout

- `Mag/App` — app lifecycle and coordination
- `Mag/Core` — clipboard, storage, panel, settings, permissions, hotkey, image services
- `Mag/UI` — menu bar, panel, and settings UI
- `Mag/Models` — shared models
- `Mag/Utilities` — helpers and supporting utilities
- `Tests/MagTests` — XCTest coverage
- `docs/` — project documentation

## Notes

- `dist/` and `.build/` are local build/package artifacts and are intentionally ignored from Git.
- The app uses `sqlite3` from the system library.
