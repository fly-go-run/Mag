import Foundation
import SQLite3
import XCTest
@testable import Mag

final class SQLiteManagerIntegrationTests: XCTestCase {
    private var tempDirectory: URL!
    private var sqlite: SQLiteManager!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MagSQLiteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        sqlite = try SQLiteManager(path: databasePath.path)
        try sqlite.initializeSchema()
    }

    override func tearDownWithError() throws {
        sqlite = nil
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        tempDirectory = nil
    }

    func test_cleanup_WithCutoffDate_DeletesOlderRecords() throws {
        let oldDate = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)
        let newDate = Date()

        let oldItem = makeTextItem(text: "old", createdAt: oldDate)
        let newItem = makeTextItem(text: "new", createdAt: newDate)

        try sqlite.insertClip(oldItem)
        try sqlite.insertClip(newItem)

        let cutoffDate = Date(timeIntervalSinceNow: -30 * 24 * 60 * 60)
        let deleted = try sqlite.cleanup(maxItemCount: 100, cutoffDate: cutoffDate)

        XCTAssertEqual(deleted.count, 1)
        XCTAssertEqual(Set(deleted.map(\.id)), [oldItem.id.uuidString])

        let remaining = try sqlite.fetchRecent(limit: 10)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].id, newItem.id)
    }

    func test_cleanup_WithMaxItemCount_DeletesOverflowRecords() throws {
        for idx in 0..<4 {
            let createdAt = Date(timeIntervalSinceNow: TimeInterval(-idx))
            try sqlite.insertClip(makeTextItem(text: "item-\(idx)", createdAt: createdAt))
        }

        let deleted = try sqlite.cleanup(maxItemCount: 2, cutoffDate: .distantPast)
        XCTAssertEqual(deleted.count, 2)

        let remaining = try sqlite.fetchRecent(limit: 10)
        XCTAssertEqual(remaining.count, 2)
    }

    func test_deleteImageClip_KeepsSearchIndexConsistent() throws {
        let image = makeImageItem(createdAt: Date())
        let text = makeTextItem(text: "searchable text", createdAt: Date())
        try sqlite.insertClip(image)
        try sqlite.insertClip(text)

        _ = try sqlite.deleteClip(id: image.id.uuidString)

        try withRawDatabase(at: databasePath) { db in
            XCTAssertNoThrow(try execRaw(db, Self.searchIntegrityCheckSQL))
        }
        XCTAssertEqual(try sqlite.searchClips(keyword: "searchable", limit: 10).map(\.id), [text.id])
    }

    func test_initializeSchema_WithLegacySearchIndex_RepairsIndexSoCleanupSucceeds() throws {
        let legacyPath = tempDirectory.appendingPathComponent("legacy.sqlite", isDirectory: false)
        try withRawDatabase(at: legacyPath) { db in
            try execRaw(db, Self.legacySchemaSQL)
            try execRaw(db, """
            INSERT INTO clip_history(id, type, content, text_preview, created_at, hash_value)
            VALUES ('image', 1, NULL, 'Image 10x10', 1, 'h1'),
                   ('text', 0, 'legacy text', 'legacy text', 2, 'h2');
            INSERT INTO clip_search(clip_search) VALUES('rebuild');
            """)

            // The stale state seen in the field: deleting an image row corrupts the index.
            try execRaw(db, "BEGIN;")
            XCTAssertThrowsError(try execRaw(db, "DELETE FROM clip_history;"))
            try execRaw(db, "ROLLBACK;")
        }

        let migrated = try SQLiteManager(path: legacyPath.path)
        try migrated.initializeSchema()
        XCTAssertEqual(try migrated.searchClips(keyword: "legacy", limit: 10).count, 1)

        let deleted = try migrated.cleanup(maxItemCount: 0, cutoffDate: .distantPast)

        XCTAssertEqual(Set(deleted.map(\.id)), ["image", "text"])
        try withRawDatabase(at: legacyPath) { db in
            XCTAssertNoThrow(try execRaw(db, Self.searchIntegrityCheckSQL))
        }
    }

    private static let searchIntegrityCheckSQL =
        "INSERT INTO clip_search(clip_search, rank) VALUES('integrity-check', 1);"

    private static let legacySchemaSQL = """
    CREATE TABLE clip_history (
        id TEXT PRIMARY KEY,
        type INTEGER NOT NULL,
        content TEXT,
        text_preview TEXT,
        created_at REAL NOT NULL,
        hash_value TEXT NOT NULL,
        pinned INTEGER NOT NULL DEFAULT 0
    );
    CREATE VIRTUAL TABLE clip_search USING fts5(
        content, content='clip_history', content_rowid='rowid', tokenize='trigram'
    );
    CREATE TRIGGER clip_history_search_insert AFTER INSERT ON clip_history BEGIN
        INSERT INTO clip_search(rowid, content)
        VALUES (new.rowid, COALESCE(new.content, new.text_preview));
    END;
    CREATE TRIGGER clip_history_search_delete AFTER DELETE ON clip_history BEGIN
        INSERT INTO clip_search(clip_search, rowid, content)
        VALUES ('delete', old.rowid, COALESCE(old.content, old.text_preview));
    END;
    """

    private func withRawDatabase(at url: URL, _ body: (OpaquePointer?) throws -> Void) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else {
            sqlite3_close(db)
            throw SQLiteError.openDatabase(url.path)
        }
        defer { sqlite3_close(db) }
        try body(db)
    }

    private func execRaw(_ db: OpaquePointer?, _ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<Int8>?
        if sqlite3_exec(db, sql, nil, nil, &errorMessage) != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(errorMessage)
            throw SQLiteError.execute(message)
        }
    }

    private func makeImageItem(createdAt: Date) -> ClipItem {
        ClipItem(
            type: .image,
            createdAt: createdAt,
            hashValue: Hashing.sha256(UUID().uuidString),
            textContent: nil,
            textPreview: "Image 10x10",
            imagePath: "Images/originals/test.png"
        )
    }

    private func makeTextItem(text: String, createdAt: Date) -> ClipItem {
        ClipItem(
            type: .text,
            createdAt: createdAt,
            hashValue: Hashing.sha256(text),
            textContent: text,
            textPreview: text
        )
    }

    private var databasePath: URL {
        tempDirectory.appendingPathComponent("clips.sqlite", isDirectory: false)
    }
}
