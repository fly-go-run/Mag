import AppKit
import Foundation
import XCTest
@testable import Magpie

final class HistoryStoreIntegrationTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MagpieHistoryStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        AppPaths.rootDirectoryOverride = tempDirectory
    }

    override func tearDownWithError() throws {
        AppPaths.rootDirectoryOverride = nil
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        tempDirectory = nil
    }

    func test_saveTextClipAndFetchRecent_ReturnsNewestFirst() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)

        guard case .inserted = store.saveTextClip("first", settings: settings) else {
            XCTFail("Expected first insert to succeed")
            return
        }

        Thread.sleep(forTimeInterval: 0.02)

        guard case .inserted = store.saveTextClip("second", settings: settings) else {
            XCTFail("Expected second insert to succeed")
            return
        }

        let items = store.fetchRecent(limit: 10)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].textContent, "second")
        XCTAssertEqual(items[1].textContent, "first")
    }

    func test_saveTextClip_WhenDuplicateDetectionEnabled_BumpsExistingEntryToTop() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: true, ignoreWhitespaceText: true)

        guard case .inserted(let first) = store.saveTextClip("duplicate", settings: settings) else {
            XCTFail("Expected first insert to succeed")
            return
        }

        Thread.sleep(forTimeInterval: 0.02)

        guard case .inserted = store.saveTextClip("other", settings: settings) else {
            XCTFail("Expected second insert to succeed")
            return
        }

        Thread.sleep(forTimeInterval: 0.02)

        guard case .updated(let bumped) = store.saveTextClip("duplicate", settings: settings) else {
            XCTFail("Expected duplicate to bump the existing entry")
            return
        }

        XCTAssertEqual(bumped.id, first.id)

        let items = store.fetchRecent(limit: 10)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].textContent, "duplicate")
        XCTAssertEqual(items[0].id, first.id)
        XCTAssertEqual(items[1].textContent, "other")
    }

    func test_saveTextClip_WhenDuplicateWithNewSourceApp_UpdatesSourceMetadata() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: true, ignoreWhitespaceText: true)

        guard case .inserted = store.saveTextClip("duplicate", settings: settings) else {
            XCTFail("Expected first insert to succeed")
            return
        }

        let newSource = ClipSourceApp(bundleIdentifier: "com.apple.Notes", localizedName: "Notes")
        guard case .updated = store.saveTextClip("duplicate", settings: settings, sourceApp: newSource) else {
            XCTFail("Expected duplicate to bump the existing entry")
            return
        }

        let items = store.fetchRecent(limit: 10)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].sourceApp, newSource)
    }

    func test_saveTextClip_WithSourceApp_PersistsSourceMetadata() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)
        let sourceApp = ClipSourceApp(
            bundleIdentifier: "com.apple.Safari",
            localizedName: "Safari"
        )

        guard case .inserted = store.saveTextClip(
            "from safari",
            settings: settings,
            sourceApp: sourceApp
        ) else {
            XCTFail("Expected insert to succeed")
            return
        }

        let items = store.fetchRecent(limit: 10)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].sourceApp, sourceApp)
    }

    func test_searchClips_FindsMatchesAcrossFullHistory() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)

        let entries = [
            "let historyStore = HistoryStore()",
            "剪贴板历史工具的搜索测试",
            "unrelated content here",
            "SELECT * FROM clip_history;",
        ]
        for entry in entries {
            guard case .inserted = store.saveTextClip(entry, settings: settings) else {
                XCTFail("Expected insert to succeed")
                return
            }
            Thread.sleep(forTimeInterval: 0.01)
        }

        // FTS trigram path (>= 3 chars), case-insensitive.
        let ftsResults = store.search(keyword: "historystore")
        XCTAssertEqual(ftsResults.count, 1)
        XCTAssertEqual(ftsResults.first?.textContent, "let historyStore = HistoryStore()")

        // Short CJK query goes through the LIKE fallback.
        let cjkResults = store.search(keyword: "搜索")
        XCTAssertEqual(cjkResults.count, 1)
        XCTAssertEqual(cjkResults.first?.textContent, "剪贴板历史工具的搜索测试")

        // Longer CJK query uses FTS.
        let cjkFTSResults = store.search(keyword: "剪贴板历史")
        XCTAssertEqual(cjkFTSResults.count, 1)

        // No match.
        XCTAssertTrue(store.search(keyword: "nonexistent-keyword").isEmpty)
    }

    func test_setPinned_PinnedItemLoadsBeyondLimitAndSurvivesCleanup() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)

        guard case .inserted(let pinnedTarget) = store.saveTextClip("keep-me", settings: settings) else {
            XCTFail("Expected insert to succeed")
            return
        }

        Thread.sleep(forTimeInterval: 0.02)

        for index in 1...3 {
            guard case .inserted = store.saveTextClip("newer-\(index)", settings: settings) else {
                XCTFail("Expected insert \(index) to succeed")
                return
            }
            Thread.sleep(forTimeInterval: 0.01)
        }

        XCTAssertTrue(store.setPinned(id: pinnedTarget.id, pinned: true))

        // History stays chronological, and a pinned clip outside the recent
        // window is still loaded so the Pinned tab is complete.
        let items = store.fetchRecent(limit: 2)
        XCTAssertEqual(items.map(\.textContent), ["newer-3", "newer-2", "keep-me"])
        XCTAssertTrue(items.last?.pinned ?? false)

        // Cleanup keeps the pinned item even though it is the oldest and over the cap.
        _ = store.cleanup(maxItemCount: 2, maxRetentionDays: 365)
        let remaining = store.fetchRecent(limit: 10)
        XCTAssertEqual(remaining.count, 3)
        XCTAssertTrue(remaining.contains(where: { $0.id == pinnedTarget.id }))
    }

    func test_setPinned_NewPinsGoToTopAndSetPinOrderPersists() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)
        var ids: [UUID] = []
        for text in ["a", "b", "c"] {
            guard case .inserted(let item) = store.saveTextClip(text, settings: settings) else {
                XCTFail("Expected insert to succeed")
                return
            }
            ids.append(item.id)
            XCTAssertTrue(store.setPinned(id: item.id, pinned: true))
        }

        func pinnedOrder() -> [UUID] {
            store.fetchRecent(limit: 10)
                .filter(\.pinned)
                .sorted { ($0.pinOrder ?? 0) < ($1.pinOrder ?? 0) }
                .map(\.id)
        }

        XCTAssertEqual(pinnedOrder(), [ids[2], ids[1], ids[0]])

        XCTAssertTrue(store.setPinOrder(ids: [ids[0], ids[2], ids[1]]))
        XCTAssertEqual(pinnedOrder(), [ids[0], ids[2], ids[1]])

        XCTAssertTrue(store.setPinned(id: ids[2], pinned: false))
        let unpinned = try XCTUnwrap(store.fetchRecent(limit: 10).first { $0.id == ids[2] })
        XCTAssertNil(unpinned.pinOrder)
    }

    func test_setTitle_PersistsAndIsSearchable() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)
        guard case .inserted(let item) = store.saveTextClip("上海市徐汇区漕溪北路 88 号", settings: settings),
              case .inserted = store.saveTextClip("unrelated", settings: settings) else {
            XCTFail("Expected insert to succeed")
            return
        }

        XCTAssertTrue(store.setTitle(id: item.id, title: "Office address"))

        XCTAssertEqual(store.fetchRecent(limit: 10).first { $0.id == item.id }?.title, "Office address")
        // Both the trigram path (3+ chars) and the LIKE path (short keywords) match titles.
        XCTAssertEqual(store.search(keyword: "office", limit: 10).map(\.id), [item.id])
        XCTAssertEqual(store.search(keyword: "Of", limit: 10).map(\.id), [item.id])
    }

    func test_cleanup_WhenMaxItemCountExceeded_DeletesOverflow() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)

        for index in 1...5 {
            guard case .inserted = store.saveTextClip("item-\(index)", settings: settings) else {
                XCTFail("Expected insert \(index) to succeed")
                return
            }
            Thread.sleep(forTimeInterval: 0.01)
        }

        let deleted = store.cleanup(maxItemCount: 3, maxRetentionDays: 365)
        XCTAssertEqual(deleted, 2)

        let items = store.fetchRecent(limit: 10)
        XCTAssertEqual(items.count, 3)
    }

    func test_deleteClip_RemovesRecordAndPayloadFiles() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)

        guard case .inserted(let inserted) = store.saveTextClip("delete-me", settings: settings) else {
            XCTFail("Expected insert to succeed")
            return
        }

        let item = try XCTUnwrap(store.fetchRecent(limit: 10).first)
        XCTAssertEqual(item.id, inserted.id)

        let archiveURL = try XCTUnwrap(item.pasteboardPath).resolveAppPath()
        XCTAssertTrue(FileManager.default.fileExists(atPath: archiveURL.path))

        XCTAssertTrue(store.deleteClip(id: item.id))
        XCTAssertTrue(store.fetchRecent(limit: 10).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archiveURL.path))
    }

    func test_deleteUnpinnedClips_RemovesRecordsAndPayloadFiles() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)

        for text in ["first", "second"] {
            guard case .inserted = store.saveTextClip(text, settings: settings) else {
                XCTFail("Expected insert to succeed")
                return
            }
        }

        let items = store.fetchRecent(limit: 10)
        let archiveURLs = try items.map { try XCTUnwrap($0.pasteboardPath).resolveAppPath() }
        XCTAssertEqual(items.count, 2)

        XCTAssertEqual(store.deleteUnpinnedClips(), 2)
        XCTAssertTrue(store.fetchRecent(limit: 10).isEmpty)
        for archiveURL in archiveURLs {
            XCTAssertFalse(FileManager.default.fileExists(atPath: archiveURL.path))
        }
    }

    func test_deleteUnpinnedClips_KeepsPinnedClipsAndTheirFiles() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)

        for text in ["keep me", "drop me"] {
            guard case .inserted = store.saveTextClip(text, settings: settings) else {
                XCTFail("Expected insert to succeed")
                return
            }
        }

        let pinned = try XCTUnwrap(store.fetchRecent(limit: 10).first { $0.textContent == "keep me" })
        XCTAssertTrue(store.setPinned(id: pinned.id, pinned: true))
        let pinnedArchiveURL = try XCTUnwrap(pinned.pasteboardPath).resolveAppPath()

        XCTAssertEqual(store.deleteUnpinnedClips(), 1)

        let remaining = store.fetchRecent(limit: 10)
        XCTAssertEqual(remaining.map(\.id), [pinned.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: pinnedArchiveURL.path))
        XCTAssertEqual(store.deleteUnpinnedClips(), 0)
    }

    @MainActor
    func test_savePDFClipAndFetchRecent_PersistsPDFMetadataAndPaths() throws {
        let store = try makeStore()
        let settings = settings(ignoreConsecutiveDuplicates: false, ignoreWhitespaceText: true)
        let pdfData = makePDFData()

        guard case .inserted(let inserted) = store.savePDFClip(
            data: pdfData,
            width: 160,
            height: 90,
            settings: settings,
            sourceURL: URL(fileURLWithPath: "/tmp/report.pdf")
        ) else {
            XCTFail("Expected PDF insert to succeed")
            return
        }

        XCTAssertEqual(inserted.type, .pdf)
        XCTAssertEqual(inserted.textPreview, "report.pdf")
        XCTAssertNotNil(inserted.binaryPath)
        XCTAssertNil(inserted.pasteboardPath)

        let items = store.fetchRecent(limit: 10)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].type, .pdf)
        XCTAssertEqual(items[0].textPreview, "report.pdf")
        XCTAssertNotNil(items[0].binaryPath)
        XCTAssertNotNil(items[0].thumbnailPath)

        if let binaryPath = items[0].binaryPath {
            let url = try AppPaths.resolveRelativePath(binaryPath)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }

    private func makeStore() throws -> HistoryStore {
        try HistoryStore(databasePath: databasePath.path)
    }

    private var databasePath: URL {
        tempDirectory.appendingPathComponent("clips.sqlite", isDirectory: false)
    }

    private func settings(
        ignoreConsecutiveDuplicates: Bool,
        ignoreWhitespaceText: Bool
    ) -> AppSettings {
        var settings = AppSettings.default
        settings.ignoreConsecutiveDuplicates = ignoreConsecutiveDuplicates
        settings.ignoreWhitespaceText = ignoreWhitespaceText
        return settings
    }

    @MainActor
    private func makePDFData() -> Data {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 160, height: 90))
        return view.dataWithPDF(inside: view.bounds)
    }
}

private extension String {
    func resolveAppPath() throws -> URL {
        try AppPaths.resolveRelativePath(self)
    }
}
