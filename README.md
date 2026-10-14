# Magpie

Magpie is a lightweight macOS menu bar clipboard history manager built with Swift, SwiftUI, and AppKit. Like its namesake bird, it collects the small things you copy and hands them back when you need them.

Formerly named ClipLite; on first launch Magpie copies the old ClipLite data and settings over automatically.

## Highlights

- Runs as a menu bar app with no Dock icon
- Monitors clipboard history for text, images, PDFs, and copied files
- Shows a non-activating quick-paste panel via global hotkey
- Pinned clips live in their own tab, can be named and reordered, and never expire
- Persists history with SQLite plus file storage for visual assets and pasteboard archives
- Includes cleanup, thumbnail generation, startup options, and regression tests

## Requirements

- macOS 13+
- Swift 6.2 toolchain

## Development

```bash
swift build
swift build -c release
swift test
```

Run the app after a debug build:

```bash
.build/debug/Magpie
```

Create an unsigned app bundle and zip artifact locally:

```bash
./scripts/package_app.sh
```

## Documentation

- `docs/architecture.md` — current architecture, storage model, permissions, and known limitations

## Project Layout

- `Magpie/App` — app lifecycle and coordination
- `Magpie/Core` — clipboard, storage, panel, settings, permissions, hotkey, image services
- `Magpie/UI` — menu bar, panel, and settings UI
- `Magpie/Models` — shared models
- `Magpie/Utilities` — helpers and supporting utilities
- `Tests/MagpieTests` — XCTest coverage
- `docs/` — project documentation

## Notes

- `dist/` and `.build/` are local build/package artifacts and are intentionally ignored from Git.
- The app uses `sqlite3` from the system library.
