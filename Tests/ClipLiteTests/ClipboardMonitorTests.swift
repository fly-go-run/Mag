import AppKit
import Foundation
import XCTest
@testable import ClipLite

final class ClipboardMonitorTests: XCTestCase {
    func test_burstPolling_CapturesRapidConsecutiveCopies() {
        let source = MockClipboardSource()
        let savedState = SavedTextState()

        let monitor = ClipboardMonitor(
            clipboardSource: source,
            capturePayload: {
                source.currentArchive
            },
            classifyPayload: { archive in
                ClipboardParser().parse(archive: archive)
            },
            sourceAppProvider: {
                ClipSourceApp(bundleIdentifier: "com.example.Source", localizedName: "Source")
            },
            savePayload: { payload, _, sourceApp in
                guard case .text(let text) = payload else {
                    return .ignored("Unexpected payload type")
                }

                savedState.append(text.text)
                savedState.appendSource(sourceApp?.localizedName)

                let item = ClipItem(
                    type: .text,
                    hashValue: Hashing.sha256(text.text + UUID().uuidString),
                    sourceApp: sourceApp,
                    textContent: text.text,
                    textPreview: text.text
                )
                return .inserted(item)
            },
            pollingInterval: 10.0,
            burstPollingInterval: 0.01,
            burstPollIterations: 40
        )
        monitor.settingsProvider = { AppSettings.default }
        monitor.start()
        defer { monitor.stop() }

        source.copyText("A")
        monitor.pollNowForTesting()

        source.copyText("B")
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        source.copyText("C")

        let deadline = Date().addingTimeInterval(1.0)
        while savedState.count < 3, Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }

        XCTAssertEqual(savedState.snapshot(), ["A", "B", "C"])
        XCTAssertEqual(savedState.sourceSnapshot(), ["Source", "Source", "Source"])
    }
}

private final class MockClipboardSource: ClipboardChangeSource, @unchecked Sendable {
    private let lock = NSLock()
    private var internalChangeCount = 0
    private var internalArchive: PasteboardArchive?

    var changeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return internalChangeCount
    }

    var currentArchive: PasteboardArchive? {
        lock.lock()
        defer { lock.unlock() }
        return internalArchive
    }

    func copyText(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        internalChangeCount += 1
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(text, forType: .string)
        let archivedItem = ArchivedPasteboardItem(pasteboardItem: pasteboardItem)
        internalArchive = archivedItem.map {
            PasteboardArchive(items: [$0])
        }
    }
}

private final class SavedTextState: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    private var sources: [String?] = []

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }

    func append(_ value: String) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    func appendSource(_ value: String?) {
        lock.lock()
        sources.append(value)
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }

    func sourceSnapshot() -> [String?] {
        lock.lock()
        defer { lock.unlock() }
        return sources
    }
}
