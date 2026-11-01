import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct CleanupRecord {
    let id: String
    let imagePath: String?
    let binaryPath: String?
    let thumbnailPath: String?
    let pasteboardPath: String?
}

enum SQLiteError: Error {
    case openDatabase(String)
    case prepareStatement(String)
    case execute(String)
}

final class SQLiteManager {
    private var db: OpaquePointer?

    init(path: String, readOnly: Bool = false) throws {
        let flags = readOnly
            ? SQLITE_OPEN_READONLY
            : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        if sqlite3_open_v2(path, &db, flags, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            db = nil
            throw SQLiteError.openDatabase(message)
        }

        try configureDatabase(readOnly: readOnly)
    }

    deinit {
        sqlite3_close(db)
    }

    func initializeSchema() throws {
        let createSQL = """
        CREATE TABLE IF NOT EXISTS clip_history (
            id TEXT PRIMARY KEY,
            type INTEGER NOT NULL,
            content TEXT,
            text_preview TEXT,
            image_path TEXT,
            binary_path TEXT,
            thumbnail_path TEXT,
            pasteboard_path TEXT,
            file_size INTEGER,
            image_width INTEGER,
            image_height INTEGER,
            source_bundle_id TEXT,
            source_app_name TEXT,
            created_at REAL NOT NULL,
            hash_value TEXT NOT NULL,
            pinned INTEGER NOT NULL DEFAULT 0,
            pin_title TEXT,
            pin_order REAL
        );

        CREATE INDEX IF NOT EXISTS idx_clip_history_created_at
        ON clip_history(created_at DESC);

        CREATE INDEX IF NOT EXISTS idx_clip_history_hash
        ON clip_history(hash_value);
        """
        try execute(createSQL)

        try migrateMissingColumnsIfNeeded()
        try initializeSearchIndex()
    }

    private func initializeSearchIndex() throws {
        // The index used to read `clip_history.content` directly while the triggers
        // index COALESCE(content, text_preview). For image/PDF rows (content NULL) a
        // 'rebuild' indexed nothing, and the delete trigger later removed tokens that
        // were never there, corrupting the index and failing every cleanup. Recreate
        // it on a view that yields exactly what the triggers index.
        guard try !schemaObjectExists(type: "view", name: "clip_search_source") else {
            return
        }

        // One transaction, so a failed rebuild can't leave the view behind with an
        // empty index that would never be rebuilt.
        try execute("BEGIN IMMEDIATE;")
        do {
            try execute("""
            DROP TRIGGER IF EXISTS clip_history_search_insert;
            DROP TRIGGER IF EXISTS clip_history_search_delete;
            DROP TABLE IF EXISTS clip_search;

            CREATE VIEW clip_search_source AS
            SELECT rowid, COALESCE(content, text_preview) AS content FROM clip_history;
            """)
            try createSearchIndex()
            try execute("INSERT INTO clip_search(clip_search) VALUES('rebuild');")
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func createSearchIndex() throws {
        // Trigram tokenizer gives substring matching that also works for CJK text.
        try execute("""
        CREATE VIRTUAL TABLE clip_search USING fts5(
            content,
            content='clip_search_source',
            content_rowid='rowid',
            tokenize='trigram'
        );

        CREATE TRIGGER clip_history_search_insert
        AFTER INSERT ON clip_history BEGIN
            INSERT INTO clip_search(rowid, content)
            VALUES (new.rowid, COALESCE(new.content, new.text_preview));
        END;

        CREATE TRIGGER clip_history_search_delete
        AFTER DELETE ON clip_history BEGIN
            INSERT INTO clip_search(clip_search, rowid, content)
            VALUES ('delete', old.rowid, COALESCE(old.content, old.text_preview));
        END;
        """)
    }

    private func schemaObjectExists(type: String, name: String) throws -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        let sql = "SELECT 1 FROM sqlite_master WHERE type = ? AND name = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }
        bindText(statement, index: 1, value: type)
        bindText(statement, index: 2, value: name)

        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw SQLiteError.execute(lastErrorMessage())
        }
    }

    // Column order is load-bearing: `clipItem(from:)` reads by index.
    private static let clipColumns = """
        id, type, content, text_preview, image_path, binary_path,
        thumbnail_path, pasteboard_path, file_size, image_width, image_height,
        source_bundle_id, source_app_name, created_at, hash_value, pinned,
        pin_title, pin_order
        """

    func fetchClip(hashValue: String) throws -> ClipItem? {
        let sql = """
        SELECT \(Self.clipColumns)
        FROM clip_history
        WHERE hash_value = ? AND type != 3
        ORDER BY created_at DESC
        LIMIT 1;
        """

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        bindText(statement, index: 1, value: hashValue)

        guard sqlite3_step(statement) == SQLITE_ROW else {
            return nil
        }

        return clipItem(from: statement)
    }

    func touchClip(id: String, createdAt: Date, sourceApp: ClipSourceApp?) throws {
        let sql = """
        UPDATE clip_history
        SET created_at = ?,
            source_bundle_id = COALESCE(?, source_bundle_id),
            source_app_name = COALESCE(?, source_app_name)
        WHERE id = ?;
        """

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        sqlite3_bind_double(statement, 1, createdAt.timeIntervalSince1970)
        bindText(statement, index: 2, value: sourceApp?.bundleIdentifier)
        bindText(statement, index: 3, value: sourceApp?.localizedName)
        bindText(statement, index: 4, value: id)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteError.execute(lastErrorMessage())
        }
    }

    func insertClip(_ item: ClipItem) throws {
        let sql = """
        INSERT INTO clip_history (
            id,
            type,
            content,
            text_preview,
            image_path,
            binary_path,
            thumbnail_path,
            pasteboard_path,
            file_size,
            image_width,
            image_height,
            source_bundle_id,
            source_app_name,
            created_at,
            hash_value,
            pinned
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        bindText(statement, index: 1, value: item.id.uuidString)
        sqlite3_bind_int(statement, 2, Int32(item.type.rawValue))
        bindText(statement, index: 3, value: item.textContent)
        bindText(statement, index: 4, value: item.textPreview)
        bindText(statement, index: 5, value: item.imagePath)
        bindText(statement, index: 6, value: item.binaryPath)
        bindText(statement, index: 7, value: item.thumbnailPath)
        bindText(statement, index: 8, value: item.pasteboardPath)

        if let fileSize = item.fileSize {
            sqlite3_bind_int64(statement, 9, fileSize)
        } else {
            sqlite3_bind_null(statement, 9)
        }

        if let imageWidth = item.imageWidth {
            sqlite3_bind_int(statement, 10, Int32(imageWidth))
        } else {
            sqlite3_bind_null(statement, 10)
        }

        if let imageHeight = item.imageHeight {
            sqlite3_bind_int(statement, 11, Int32(imageHeight))
        } else {
            sqlite3_bind_null(statement, 11)
        }

        bindText(statement, index: 12, value: item.sourceApp?.bundleIdentifier)
        bindText(statement, index: 13, value: item.sourceApp?.localizedName)
        sqlite3_bind_double(statement, 14, item.createdAt.timeIntervalSince1970)
        bindText(statement, index: 15, value: item.hashValue)
        sqlite3_bind_int(statement, 16, item.pinned ? 1 : 0)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteError.execute(lastErrorMessage())
        }
    }

    /// Pinning puts the clip at the top of the pinned list; unpinning keeps its
    /// title so an accidental unpin loses nothing.
    func setPinned(id: String, pinned: Bool) throws {
        let sql = pinned
            ? """
            UPDATE clip_history
            SET pinned = 1,
                pin_order = (SELECT COALESCE(MIN(pin_order), 0) - 1 FROM clip_history WHERE pinned = 1)
            WHERE id = ?;
            """
            : "UPDATE clip_history SET pinned = 0, pin_order = NULL WHERE id = ?;"

        try run(sql) { statement in
            bindText(statement, index: 1, value: id)
        }
    }

    func setTitle(id: String, title: String?) throws {
        try run("UPDATE clip_history SET pin_title = ? WHERE id = ?;") { statement in
            bindText(statement, index: 1, value: title)
            bindText(statement, index: 2, value: id)
        }
    }

    /// Rewrites `pin_order` so pinned clips sort in the given id order.
    func setPinOrder(ids: [String]) throws {
        try execute("BEGIN IMMEDIATE;")
        do {
            for (index, id) in ids.enumerated() {
                try run("UPDATE clip_history SET pin_order = ? WHERE id = ? AND pinned = 1;") { statement in
                    sqlite3_bind_double(statement, 1, Double(index))
                    bindText(statement, index: 2, value: id)
                }
            }
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func run(_ sql: String, bind: (OpaquePointer?) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        bind(statement)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteError.execute(lastErrorMessage())
        }
    }

    /// The `limit` most recent unpinned clips plus every pinned clip, newest first.
    /// Pinned clips are exempt from the history limit, so they must always load.
    func fetchRecent(limit: Int) throws -> [ClipItem] {
        let sql = """
        SELECT \(Self.clipColumns)
        FROM clip_history
        WHERE type != 3
            AND (pinned = 1 OR rowid IN (
                SELECT rowid FROM clip_history
                WHERE type != 3 AND pinned = 0
                ORDER BY created_at DESC
                LIMIT ?
            ))
        ORDER BY created_at DESC;
        """

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        sqlite3_bind_int(statement, 1, Int32(limit))

        var items: [ClipItem] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let item = clipItem(from: statement) {
                items.append(item)
            }
        }

        return items
    }

    private func clipItem(from statement: OpaquePointer?) -> ClipItem? {
        guard
            let idString = stringValue(statement, index: 0),
            let type = ClipType(rawValue: Int(sqlite3_column_int(statement, 1))),
            let createdAt = dateValue(statement, index: 13),
            let hashValue = stringValue(statement, index: 14)
        else {
            return nil
        }

        let sourceApp = makeSourceApp(
            bundleIdentifier: stringValue(statement, index: 11),
            localizedName: stringValue(statement, index: 12)
        )

        return ClipItem(
            id: UUID(uuidString: idString) ?? UUID(),
            type: type,
            createdAt: createdAt,
            hashValue: hashValue,
            sourceApp: sourceApp,
            pinned: sqlite3_column_int(statement, 15) != 0,
            title: stringValue(statement, index: 16),
            pinOrder: doubleValue(statement, index: 17),
            textContent: stringValue(statement, index: 2),
            textPreview: stringValue(statement, index: 3) ?? "",
            imagePath: stringValue(statement, index: 4),
            binaryPath: stringValue(statement, index: 5),
            thumbnailPath: stringValue(statement, index: 6),
            pasteboardPath: stringValue(statement, index: 7),
            fileSize: int64Value(statement, index: 8),
            imageWidth: intValue(statement, index: 9),
            imageHeight: intValue(statement, index: 10)
        )
    }

    func searchClips(keyword: String, limit: Int) throws -> [ClipItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return try fetchRecent(limit: limit)
        }

        // The trigram tokenizer cannot match queries shorter than 3 characters.
        if trimmed.unicodeScalars.count >= 3 {
            do {
                return try searchClipsFTS(keyword: trimmed, limit: limit)
            } catch {
                Logger.warning("FTS search failed, falling back to LIKE: \(error)")
            }
        }

        return try searchClipsLike(keyword: trimmed, limit: limit)
    }

    private func searchClipsFTS(keyword: String, limit: Int) throws -> [ClipItem] {
        let sql = """
        SELECT \(Self.clipColumns)
        FROM clip_history
        WHERE (rowid IN (SELECT rowid FROM clip_search WHERE clip_search MATCH ?)
                OR pin_title LIKE ? ESCAPE '\\')
            AND type != 3
        ORDER BY created_at DESC
        LIMIT ?;
        """

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        let phrase = "\"" + keyword.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        bindText(statement, index: 1, value: phrase)
        bindText(statement, index: 2, value: Self.likePattern(for: keyword))
        sqlite3_bind_int(statement, 3, Int32(limit))

        var items: [ClipItem] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let item = clipItem(from: statement) {
                items.append(item)
            }
        }
        return items
    }

    private func searchClipsLike(keyword: String, limit: Int) throws -> [ClipItem] {
        let sql = """
        SELECT \(Self.clipColumns)
        FROM clip_history
        WHERE (content LIKE ? ESCAPE '\\' OR text_preview LIKE ? ESCAPE '\\'
                OR pin_title LIKE ? ESCAPE '\\')
            AND type != 3
        ORDER BY created_at DESC
        LIMIT ?;
        """

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        let pattern = Self.likePattern(for: keyword)
        bindText(statement, index: 1, value: pattern)
        bindText(statement, index: 2, value: pattern)
        bindText(statement, index: 3, value: pattern)
        sqlite3_bind_int(statement, 4, Int32(limit))

        var items: [ClipItem] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let item = clipItem(from: statement) {
                items.append(item)
            }
        }
        return items
    }

    private static func likePattern(for keyword: String) -> String {
        let escaped = keyword
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }

    func fetchAllFileReferences() throws -> Set<String> {
        let sql = """
        SELECT image_path, binary_path, thumbnail_path, pasteboard_path
        FROM clip_history;
        """

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        var references: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            for index: Int32 in 0...3 {
                if let value = stringValue(statement, index: index) {
                    references.insert(value)
                }
            }
        }

        return references
    }

    func cleanup(maxItemCount: Int, cutoffDate: Date) throws -> [CleanupRecord] {
        var recordsByID: [String: CleanupRecord] = [:]

        let older = try fetchCleanupRecords(sql: """
            SELECT id, image_path, binary_path, thumbnail_path, pasteboard_path
            FROM clip_history
            WHERE created_at < ? AND pinned = 0;
            """, bind: { statement in
            sqlite3_bind_double(statement, 1, cutoffDate.timeIntervalSince1970)
        })

        for record in older {
            recordsByID[record.id] = record
        }

        let overflow = try fetchCleanupRecords(sql: """
            SELECT id, image_path, binary_path, thumbnail_path, pasteboard_path
            FROM clip_history
            WHERE pinned = 0
            ORDER BY created_at DESC
            LIMIT -1 OFFSET ?;
            """, bind: { statement in
            sqlite3_bind_int(statement, 1, Int32(maxItemCount))
        })

        for record in overflow {
            recordsByID[record.id] = record
        }

        let targets = Array(recordsByID.values)
        guard !targets.isEmpty else {
            return []
        }

        let placeholders = Array(repeating: "?", count: targets.count).joined(separator: ",")
        let deleteSQL = "DELETE FROM clip_history WHERE id IN (\(placeholders));"

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, deleteSQL, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        for (idx, record) in targets.enumerated() {
            bindText(statement, index: Int32(idx + 1), value: record.id)
        }

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteError.execute(lastErrorMessage())
        }

        return targets
    }

    func deleteClip(id: String) throws -> CleanupRecord? {
        let records = try fetchCleanupRecords(sql: """
            SELECT id, image_path, binary_path, thumbnail_path, pasteboard_path
            FROM clip_history
            WHERE id = ?;
            """, bind: { statement in
            bindText(statement, index: 1, value: id)
        })

        guard let record = records.first else {
            return nil
        }

        try deleteRecords(ids: [id])
        return record
    }

    /// Clears history but keeps pinned clips; pinning is an explicit "keep this".
    func deleteUnpinnedClips() throws -> [CleanupRecord] {
        let records = try fetchCleanupRecords(sql: """
            SELECT id, image_path, binary_path, thumbnail_path, pasteboard_path
            FROM clip_history
            WHERE pinned = 0;
            """, bind: { _ in })

        guard !records.isEmpty else {
            return []
        }

        try execute("DELETE FROM clip_history WHERE pinned = 0;")
        return records
    }

    private func fetchCleanupRecords(sql: String, bind: (OpaquePointer?) -> Void) throws -> [CleanupRecord] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        bind(statement)

        var results: [CleanupRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = stringValue(statement, index: 0) else {
                continue
            }

            results.append(
                CleanupRecord(
                    id: id,
                    imagePath: stringValue(statement, index: 1),
                    binaryPath: stringValue(statement, index: 2),
                    thumbnailPath: stringValue(statement, index: 3),
                    pasteboardPath: stringValue(statement, index: 4)
                )
            )
        }

        return results
    }

    private func deleteRecords(ids: [String]) throws {
        guard !ids.isEmpty else {
            return
        }

        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let sql = "DELETE FROM clip_history WHERE id IN (\(placeholders));"

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        for (index, id) in ids.enumerated() {
            bindText(statement, index: Int32(index + 1), value: id)
        }

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteError.execute(lastErrorMessage())
        }
    }

    private func migrateMissingColumnsIfNeeded() throws {
        let existing = try currentColumns(table: "clip_history")

        if !existing.contains("image_path") {
            try execute("ALTER TABLE clip_history ADD COLUMN image_path TEXT;")
        }
        if !existing.contains("thumbnail_path") {
            try execute("ALTER TABLE clip_history ADD COLUMN thumbnail_path TEXT;")
        }
        if !existing.contains("binary_path") {
            try execute("ALTER TABLE clip_history ADD COLUMN binary_path TEXT;")
        }
        if !existing.contains("pasteboard_path") {
            try execute("ALTER TABLE clip_history ADD COLUMN pasteboard_path TEXT;")
        }
        if !existing.contains("file_size") {
            try execute("ALTER TABLE clip_history ADD COLUMN file_size INTEGER;")
        }
        if !existing.contains("image_width") {
            try execute("ALTER TABLE clip_history ADD COLUMN image_width INTEGER;")
        }
        if !existing.contains("image_height") {
            try execute("ALTER TABLE clip_history ADD COLUMN image_height INTEGER;")
        }
        if !existing.contains("source_bundle_id") {
            try execute("ALTER TABLE clip_history ADD COLUMN source_bundle_id TEXT;")
        }
        if !existing.contains("source_app_name") {
            try execute("ALTER TABLE clip_history ADD COLUMN source_app_name TEXT;")
        }
        if !existing.contains("pinned") {
            try execute("ALTER TABLE clip_history ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0;")
        }
        if !existing.contains("pin_title") {
            try execute("ALTER TABLE clip_history ADD COLUMN pin_title TEXT;")
        }
        if !existing.contains("pin_order") {
            try execute("ALTER TABLE clip_history ADD COLUMN pin_order REAL;")
        }
    }

    private func makeSourceApp(bundleIdentifier: String?, localizedName: String?) -> ClipSourceApp? {
        guard bundleIdentifier != nil || localizedName != nil else {
            return nil
        }

        return ClipSourceApp(
            bundleIdentifier: bundleIdentifier,
            localizedName: localizedName
        )
    }

    private func configureDatabase(readOnly: Bool) throws {
        try execute("PRAGMA busy_timeout=2000;")

        guard !readOnly else {
            return
        }

        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA synchronous=NORMAL;")
    }

    private func currentColumns(table: String) throws -> Set<String> {
        let sql = "PRAGMA table_info(\(table));"
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.prepareStatement(lastErrorMessage())
        }

        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let cString = sqlite3_column_text(statement, 1) {
                names.insert(String(cString: cString))
            }
        }

        return names
    }

    private func bindText(_ statement: OpaquePointer?, index: Int32, value: String?) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }

        _ = value.withCString { cString in
            sqlite3_bind_text(statement, index, cString, -1, sqliteTransient)
        }
    }

    private func stringValue(_ statement: OpaquePointer?, index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let cString = sqlite3_column_text(statement, index) else {
            return nil
        }
        return String(cString: cString)
    }

    private func intValue(_ statement: OpaquePointer?, index: Int32) -> Int? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return Int(sqlite3_column_int(statement, index))
    }

    private func int64Value(_ statement: OpaquePointer?, index: Int32) -> Int64? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return sqlite3_column_int64(statement, index)
    }

    private func doubleValue(_ statement: OpaquePointer?, index: Int32) -> Double? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return sqlite3_column_double(statement, index)
    }

    private func dateValue(_ statement: OpaquePointer?, index: Int32) -> Date? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }

    private func execute(_ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<Int8>?
        if sqlite3_exec(db, sql, nil, nil, &errorMessage) != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(errorMessage)
            throw SQLiteError.execute(message)
        }
    }

    private func lastErrorMessage() -> String {
        String(cString: sqlite3_errmsg(db))
    }
}
