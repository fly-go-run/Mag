import AppKit
import Foundation
import XCTest
@testable import ClipLite

@MainActor
final class ClipboardArchivePipelineTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipLiteArchiveTests-\(UUID().uuidString)", isDirectory: true)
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

    func test_parse_WhenPasteboardContainsTextAndPDF_PrefersTextAndPreservesPDFArchive() throws {
        let pdfData = makePDFData()
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString("hello from pdf", forType: .string))
        XCTAssertTrue(item.setData(pdfData, forType: .pdf))

        let parser = ClipboardParser()
        let pasteboard = MockClipboardReadingPasteboard(items: [item])

        guard case .text(let payload) = parser.parse(from: pasteboard) else {
            XCTFail("Expected text payload")
            return
        }

        XCTAssertEqual(payload.text, "hello from pdf")
        XCTAssertEqual(payload.archive.firstData(matching: PasteboardArchive.pdfTypes), pdfData)
    }

    func test_parse_WhenPasteboardContainsGenericFileURLs_IsIgnored() {
        let firstURL = URL(fileURLWithPath: "/tmp/archive-pipeline-first.zip")
        let secondURL = URL(fileURLWithPath: "/tmp/archive-pipeline-second.txt")
        let firstItem = NSPasteboardItem()
        let secondItem = NSPasteboardItem()

        XCTAssertTrue(firstItem.setString(firstURL.absoluteString, forType: .fileURL))
        XCTAssertTrue(secondItem.setString(secondURL.absoluteString, forType: .fileURL))

        let parser = ClipboardParser()
        let pasteboard = MockClipboardReadingPasteboard(items: [firstItem, secondItem])

        XCTAssertNil(parser.parse(from: pasteboard))
    }

    func test_parse_WhenPasteboardContainsSingleMarkdownFileURL_ReturnsTextPayload() throws {
        let markdown = "# Title\n\nSome **markdown** body.\n"
        let mdURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-pipeline-\(UUID().uuidString).md")
        try markdown.write(to: mdURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: mdURL) }

        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString(mdURL.absoluteString, forType: .fileURL))

        let parser = ClipboardParser()
        let pasteboard = MockClipboardReadingPasteboard(items: [item])

        guard case .text(let payload) = parser.parse(from: pasteboard) else {
            XCTFail("Expected text payload for markdown file")
            return
        }

        XCTAssertEqual(payload.text, markdown)
        // The rebuilt archive pastes the document text, not the file reference.
        XCTAssertEqual(payload.archive.plainText, markdown)
        XCTAssertTrue(payload.archive.fileURLs.isEmpty)
    }

    func test_parse_WhenPasteboardContainsSinglePDFFileURL_ReturnsPDFPayload() throws {
        let pdfData = makePDFData()
        let pdfURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-pipeline-\(UUID().uuidString).pdf")
        try pdfData.write(to: pdfURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: pdfURL) }

        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString(pdfURL.absoluteString, forType: .fileURL))

        let parser = ClipboardParser()
        let pasteboard = MockClipboardReadingPasteboard(items: [item])

        guard case .pdf(let payload) = parser.parse(from: pasteboard) else {
            XCTFail("Expected PDF payload")
            return
        }

        XCTAssertEqual(payload.data, pdfData)
        XCTAssertEqual(payload.sourceURL, pdfURL.standardizedFileURL)
        XCTAssertEqual(payload.archive.fileURLs, [pdfURL])
    }

    func test_parse_WhenPasteboardContainsIgnoredPrivacyMarker_ReturnsNil() {
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString("secret", forType: .string))
        XCTAssertTrue(item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")))

        let parser = ClipboardParser()
        let pasteboard = MockClipboardReadingPasteboard(items: [item])

        XCTAssertNil(parser.parse(from: pasteboard))
    }

    func test_parse_WhenTopLevelPasteboardContainsIgnoredPrivacyMarker_ReturnsNil() {
        let markerType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        let pasteboard = MockClipboardReadingPasteboard(
            topLevelTypes: [.string, markerType],
            strings: [.string: "temporary"]
        )

        XCTAssertNil(ClipboardParser().parse(from: pasteboard))
    }

    func test_writeToPasteboard_WhenArchiveExists_RestoresOriginalRepresentations() throws {
        let pdfData = makePDFData()
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString("hello from pdf", forType: .string))
        XCTAssertTrue(item.setData(pdfData, forType: .pdf))

        let archive = try makeArchive(from: [item])
        let archiveURL = try persistArchive(archive)
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let clipItem = ClipItem(
            type: .text,
            hashValue: Hashing.sha256("hello from pdf"),
            textContent: "hello from pdf",
            textPreview: "hello from pdf",
            pasteboardPath: try AppPaths.makeRelativePath(from: archiveURL)
        )

        let pasteboard = MockClipboardWritingPasteboard()
        let executor = PasteExecutor(
            permissionService: AccessibilityPermissionService(),
            pasteboard: pasteboard
        )

        XCTAssertTrue(executor.writeToPasteboard(item: clipItem))
        XCTAssertEqual(pasteboard.writtenItems.count, 1)
        XCTAssertEqual(pasteboard.stringValue(forType: .string, at: 0), "hello from pdf")
        XCTAssertEqual(pasteboard.dataValue(forType: .pdf, at: 0), pdfData)
    }

    func test_writePlainTextToPasteboard_WhenArchiveExists_WritesOnlyStringRepresentation() throws {
        let pdfData = makePDFData()
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString("hello from pdf", forType: .string))
        XCTAssertTrue(item.setData(pdfData, forType: .pdf))

        let archive = try makeArchive(from: [item])
        let archiveURL = try persistArchive(archive)
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let clipItem = ClipItem(
            type: .text,
            hashValue: Hashing.sha256("hello from pdf"),
            textContent: "hello from pdf",
            textPreview: "hello from pdf",
            pasteboardPath: try AppPaths.makeRelativePath(from: archiveURL)
        )

        let pasteboard = MockClipboardWritingPasteboard()
        let executor = PasteExecutor(
            permissionService: AccessibilityPermissionService(),
            pasteboard: pasteboard
        )

        XCTAssertTrue(executor.writePlainTextToPasteboard(item: clipItem))
        XCTAssertEqual(pasteboard.writtenItems.count, 1)
        XCTAssertEqual(pasteboard.stringValue(forType: .string, at: 0), "hello from pdf")
        XCTAssertNil(pasteboard.dataValue(forType: .pdf, at: 0))
    }

    func test_writeToPasteboard_WhenFileArchiveExists_WritesFileURLItems() throws {
        let firstURL = URL(fileURLWithPath: "/tmp/archive-write-first.pdf")
        let secondURL = URL(fileURLWithPath: "/tmp/archive-write-second.txt")
        let firstItem = NSPasteboardItem()
        let secondItem = NSPasteboardItem()

        XCTAssertTrue(firstItem.setString(firstURL.absoluteString, forType: .fileURL))
        XCTAssertTrue(secondItem.setString(secondURL.absoluteString, forType: .fileURL))

        let archive = try makeArchive(from: [firstItem, secondItem])
        let archiveURL = try persistArchive(archive)
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let clipItem = ClipItem(
            type: .file,
            hashValue: Hashing.sha256("files"),
            textContent: ClipItem.encodeFileURLs([firstURL, secondURL]),
            textPreview: "archive-write-first.pdf +1 files",
            pasteboardPath: try AppPaths.makeRelativePath(from: archiveURL)
        )

        let pasteboard = MockClipboardWritingPasteboard()
        let executor = PasteExecutor(
            permissionService: AccessibilityPermissionService(),
            pasteboard: pasteboard
        )

        XCTAssertTrue(executor.writeToPasteboard(item: clipItem))
        XCTAssertEqual(pasteboard.writtenItems.count, 2)
        XCTAssertEqual(pasteboard.stringValue(forType: .fileURL, at: 0), firstURL.absoluteString)
        XCTAssertEqual(pasteboard.stringValue(forType: .fileURL, at: 1), secondURL.absoluteString)
    }

    private func makeArchive(from items: [NSPasteboardItem]) throws -> PasteboardArchive {
        let archivedItems = items.compactMap(ArchivedPasteboardItem.init(pasteboardItem:))
        XCTAssertEqual(archivedItems.count, items.count)
        return PasteboardArchive(items: archivedItems)
    }

    private func persistArchive(_ archive: PasteboardArchive) throws -> URL {
        let archiveURL = try AppPaths.pasteboardArchivesDirectory()
            .appendingPathComponent("ClipboardArchivePipelineTests-\(UUID().uuidString).json")
        try archive.encodedData().write(to: archiveURL, options: .atomic)
        return archiveURL
    }

    private func makePDFData() -> Data {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 60))
        return view.dataWithPDF(inside: view.bounds)
    }
}

private final class MockClipboardReadingPasteboard: ClipboardReadingPasteboard {
    let pasteboardItems: [NSPasteboardItem]?
    let types: [NSPasteboard.PasteboardType]?
    private let dataByType: [NSPasteboard.PasteboardType: Data]
    private let stringsByType: [NSPasteboard.PasteboardType: String]

    init(
        items: [NSPasteboardItem],
        topLevelTypes: [NSPasteboard.PasteboardType]? = nil,
        data: [NSPasteboard.PasteboardType: Data] = [:],
        strings: [NSPasteboard.PasteboardType: String] = [:]
    ) {
        self.pasteboardItems = items
        self.types = topLevelTypes
        self.dataByType = data
        self.stringsByType = strings
    }

    init(
        topLevelTypes: [NSPasteboard.PasteboardType],
        data: [NSPasteboard.PasteboardType: Data] = [:],
        strings: [NSPasteboard.PasteboardType: String] = [:]
    ) {
        self.pasteboardItems = nil
        self.types = topLevelTypes
        self.dataByType = data
        self.stringsByType = strings
    }

    func data(forType dataType: NSPasteboard.PasteboardType) -> Data? {
        dataByType[dataType]
    }

    func string(forType dataType: NSPasteboard.PasteboardType) -> String? {
        stringsByType[dataType]
    }

    func propertyList(forType dataType: NSPasteboard.PasteboardType) -> Any? {
        nil
    }
}

private final class MockClipboardWritingPasteboard: ClipboardWritingPasteboard {
    private(set) var changeCount = 0
    private(set) var writtenItems: [NSPasteboardItem] = []
    private(set) var declaredTypes: [NSPasteboard.PasteboardType] = []

    @discardableResult
    func clearContents() -> Int {
        writtenItems = []
        declaredTypes = []
        changeCount += 1
        return changeCount
    }

    @discardableResult
    func declareTypes(_ newTypes: [NSPasteboard.PasteboardType], owner newOwner: Any?) -> Int {
        declaredTypes = newTypes
        changeCount += 1
        return changeCount
    }

    @discardableResult
    func setString(_ string: String, forType dataType: NSPasteboard.PasteboardType) -> Bool {
        let item = NSPasteboardItem()
        let success = item.setString(string, forType: dataType)
        if success {
            writtenItems = [item]
            changeCount += 1
        }
        return success
    }

    @discardableResult
    func setData(_ data: Data?, forType dataType: NSPasteboard.PasteboardType) -> Bool {
        guard let data else {
            return false
        }

        let item = NSPasteboardItem()
        let success = item.setData(data, forType: dataType)
        if success {
            writtenItems = [item]
            changeCount += 1
        }
        return success
    }

    func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool {
        let items = objects.compactMap { $0 as? NSPasteboardItem }
        guard items.count == objects.count else {
            return false
        }
        writtenItems = items
        changeCount += 1
        return true
    }

    func stringValue(forType type: NSPasteboard.PasteboardType, at index: Int) -> String? {
        guard writtenItems.indices.contains(index) else {
            return nil
        }
        return writtenItems[index].string(forType: type)
    }

    func dataValue(forType type: NSPasteboard.PasteboardType, at index: Int) -> Data? {
        guard writtenItems.indices.contains(index) else {
            return nil
        }
        return writtenItems[index].data(forType: type)
    }
}
