import AppKit
import Foundation

enum SaveClipResult {
    case inserted(ClipItem)
    case updated(ClipItem)
    case ignored(String)
    case failed(String)
}

final class HistoryStore: @unchecked Sendable {
    // Oversized payloads are skipped entirely to keep disk and memory usage bounded.
    static let maxBinaryPayloadBytes = 50 * 1024 * 1024
    static let maxTextPayloadBytes = 5 * 1024 * 1024

    private let sqlite: SQLiteManager
    // Separate read-only connection (WAL) so panel queries never wait behind large writes.
    private let readSqlite: SQLiteManager?
    private let fileStorage: FileStorage
    private let thumbnailGenerator: ThumbnailGenerator
    private let queue = DispatchQueue(label: "com.cliplite.history.store")
    private let readQueue = DispatchQueue(label: "com.cliplite.history.store.read", qos: .userInitiated)

    init(
        databasePath: String? = nil,
        fileStorage: FileStorage = FileStorage(),
        thumbnailGenerator: ThumbnailGenerator = ThumbnailGenerator()
    ) throws {
        let resolvedDatabasePath: String
        if let databasePath {
            let dbURL = URL(fileURLWithPath: databasePath)
            let parentDirectory = dbURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)
            resolvedDatabasePath = dbURL.path
        } else {
            let dbURL = try AppPaths.databaseFileURL()
            resolvedDatabasePath = dbURL.path
        }

        sqlite = try SQLiteManager(path: resolvedDatabasePath)
        try sqlite.initializeSchema()
        readSqlite = try? SQLiteManager(path: resolvedDatabasePath, readOnly: true)
        self.fileStorage = fileStorage
        self.thumbnailGenerator = thumbnailGenerator
    }

    func saveTextClip(
        _ rawText: String,
        settings: AppSettings,
        sourceApp: ClipSourceApp? = nil
    ) -> SaveClipResult {
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(rawText, forType: .string)

        guard let archivedItem = ArchivedPasteboardItem(pasteboardItem: pasteboardItem) else {
            return .failed("Failed to build text pasteboard archive")
        }

        return saveTextClip(
            rawText,
            archive: PasteboardArchive(items: [archivedItem]),
            settings: settings,
            sourceApp: sourceApp
        )
    }

    func saveTextClip(
        _ rawText: String,
        archive: PasteboardArchive,
        settings: AppSettings,
        sourceApp: ClipSourceApp? = nil
    ) -> SaveClipResult {
        queue.sync {
            let normalized = ClipboardParser.normalizeText(rawText)
            if settings.ignoreWhitespaceText &&
                normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .ignored("Empty or whitespace-only text")
            }

            guard normalized.utf8.count <= Self.maxTextPayloadBytes else {
                return .ignored("Text payload exceeds size limit")
            }

            do {
                let hash = Hashing.sha256(normalized)

                if settings.ignoreConsecutiveDuplicates,
                    let bumped = try bumpDuplicate(hash: hash, sourceApp: sourceApp) {
                    return .updated(bumped)
                }

                let clipID = UUID()
                let archiveData = try archive.encodedData()
                let pasteboardRelativePath = try fileStorage.savePasteboardArchive(data: archiveData, id: clipID)

                let item = ClipItem(
                    id: clipID,
                    type: .text,
                    hashValue: hash,
                    sourceApp: sourceApp,
                    textContent: normalized,
                    textPreview: ClipboardParser.makePreview(normalized),
                    pasteboardPath: pasteboardRelativePath
                )

                do {
                    try sqlite.insertClip(item)
                    return .inserted(item)
                } catch {
                    fileStorage.delete(relativePath: pasteboardRelativePath)
                    return .failed("SQLite write failed: \(error)")
                }
            } catch {
                return .failed("Text storage failed: \(error)")
            }
        }
    }

    func saveImageClip(
        data: Data,
        width: Int,
        height: Int,
        format: ClipboardImageFormat,
        settings: AppSettings,
        sourceApp: ClipSourceApp? = nil
    ) -> SaveClipResult {
        queue.sync {
            guard data.count <= Self.maxBinaryPayloadBytes else {
                return .ignored("Image payload exceeds size limit")
            }

            do {
                let hash = Hashing.sha256(data)

                if settings.ignoreConsecutiveDuplicates,
                    let bumped = try bumpDuplicate(hash: hash, sourceApp: sourceApp) {
                    return .updated(bumped)
                }

                let clipID = UUID()
                let originalRelativePath = try fileStorage.saveOriginalImage(
                    data: data,
                    id: clipID,
                    format: format
                )

                var thumbnailRelativePath: String?
                if let thumbnailData = thumbnailGenerator.generateThumbnailData(from: data) {
                    do {
                        thumbnailRelativePath = try fileStorage.saveThumbnailImage(data: thumbnailData, id: clipID)
                    } catch {
                        Logger.warning("Thumbnail write failed for clip \(clipID): \(error)")
                    }
                }

                let preview = "Image \(width)x\(height)"
                let item = ClipItem(
                    id: clipID,
                    type: .image,
                    hashValue: hash,
                    sourceApp: sourceApp,
                    textContent: nil,
                    textPreview: preview,
                    imagePath: originalRelativePath,
                    thumbnailPath: thumbnailRelativePath,
                    fileSize: Int64(data.count),
                    imageWidth: width,
                    imageHeight: height
                )

                do {
                    try sqlite.insertClip(item)
                    return .inserted(item)
                } catch {
                    fileStorage.delete(relativePath: originalRelativePath)
                    if let thumbnailRelativePath {
                        fileStorage.delete(relativePath: thumbnailRelativePath)
                    }
                    return .failed("SQLite write failed: \(error)")
                }
            } catch {
                return .failed("Image storage failed: \(error)")
            }
        }
    }

    func savePDFClip(
        data: Data,
        width: Int,
        height: Int,
        settings: AppSettings,
        sourceURL: URL? = nil,
        sourceApp: ClipSourceApp? = nil
    ) -> SaveClipResult {
        queue.sync {
            guard data.count <= Self.maxBinaryPayloadBytes else {
                return .ignored("PDF payload exceeds size limit")
            }

            do {
                let hash = Hashing.sha256(data)

                if settings.ignoreConsecutiveDuplicates,
                    let bumped = try bumpDuplicate(hash: hash, sourceApp: sourceApp) {
                    return .updated(bumped)
                }

                let clipID = UUID()
                let binaryRelativePath = try fileStorage.saveBinaryPayload(
                    data: data,
                    id: clipID,
                    fileExtension: "pdf"
                )

                var thumbnailRelativePath: String?
                if let thumbnailData = thumbnailGenerator.generateThumbnailData(from: data) {
                    do {
                        thumbnailRelativePath = try fileStorage.saveThumbnailImage(data: thumbnailData, id: clipID)
                    } catch {
                        Logger.warning("Thumbnail write failed for PDF clip \(clipID): \(error)")
                    }
                }

                let item = ClipItem(
                    id: clipID,
                    type: .pdf,
                    hashValue: hash,
                    sourceApp: sourceApp,
                    textContent: nil,
                    textPreview: pdfPreview(width: width, height: height, sourceURL: sourceURL),
                    binaryPath: binaryRelativePath,
                    thumbnailPath: thumbnailRelativePath,
                    fileSize: Int64(data.count),
                    imageWidth: width,
                    imageHeight: height
                )

                do {
                    try sqlite.insertClip(item)
                    return .inserted(item)
                } catch {
                    fileStorage.delete(relativePath: binaryRelativePath)
                    if let thumbnailRelativePath {
                        fileStorage.delete(relativePath: thumbnailRelativePath)
                    }
                    return .failed("SQLite write failed: \(error)")
                }
            } catch {
                return .failed("PDF storage failed: \(error)")
            }
        }
    }

    private func pdfPreview(width: Int, height: Int, sourceURL: URL?) -> String {
        if let fileName = sourceURL?.lastPathComponent, !fileName.isEmpty {
            return fileName
        }

        return "PDF \(width)x\(height)"
    }

    func saveFileClip(
        fileURLs: [URL],
        archive: PasteboardArchive,
        settings: AppSettings,
        sourceApp: ClipSourceApp? = nil
    ) -> SaveClipResult {
        queue.sync {
            let normalizedURLs = fileURLs.map(\.standardizedFileURL)
            guard !normalizedURLs.isEmpty else {
                return .ignored("No file URLs")
            }

            guard let encodedURLs = ClipItem.encodeFileURLs(normalizedURLs) else {
                return .failed("Failed to encode file URLs")
            }

            do {
                let hash = Hashing.sha256(encodedURLs)

                if settings.ignoreConsecutiveDuplicates,
                    let bumped = try bumpDuplicate(hash: hash, sourceApp: sourceApp) {
                    return .updated(bumped)
                }

                let clipID = UUID()
                let archiveData = try archive.encodedData()
                let pasteboardRelativePath = try fileStorage.savePasteboardArchive(data: archiveData, id: clipID)
                let item = ClipItem(
                    id: clipID,
                    type: .file,
                    hashValue: hash,
                    sourceApp: sourceApp,
                    textContent: encodedURLs,
                    textPreview: filePreview(for: normalizedURLs),
                    pasteboardPath: pasteboardRelativePath
                )

                do {
                    try sqlite.insertClip(item)
                    return .inserted(item)
                } catch {
                    fileStorage.delete(relativePath: pasteboardRelativePath)
                    return .failed("SQLite write failed: \(error)")
                }
            } catch {
                return .failed("File storage failed: \(error)")
            }
        }
    }

    private func bumpDuplicate(hash: String, sourceApp: ClipSourceApp?) throws -> ClipItem? {
        guard let existing = try sqlite.fetchClip(hashValue: hash) else {
            return nil
        }

        let bumped = existing.bumped(at: Date(), sourceApp: sourceApp ?? existing.sourceApp)
        try sqlite.touchClip(id: bumped.id.uuidString, createdAt: bumped.createdAt, sourceApp: sourceApp)
        return bumped
    }

    func fetchRecent(limit: Int = 200) -> [ClipItem] {
        queue.sync {
            do {
                return try sqlite.fetchRecent(limit: limit)
            } catch {
                Logger.error("Fetch recent clips failed: \(error)")
                return []
            }
        }
    }

    func fetchRecentAsync(limit: Int = 200, completion: @escaping @Sendable ([ClipItem]) -> Void) {
        let targetQueue = readSqlite != nil ? readQueue : queue
        targetQueue.async { [self] in
            let manager = readSqlite ?? sqlite
            do {
                completion(try manager.fetchRecent(limit: limit))
            } catch {
                Logger.error("Async fetch recent clips failed: \(error)")
                completion([])
            }
        }
    }

    func search(keyword: String, limit: Int = 200) -> [ClipItem] {
        queue.sync {
            do {
                return try sqlite.searchClips(keyword: keyword, limit: limit)
            } catch {
                Logger.error("Search failed: \(error)")
                return []
            }
        }
    }

    func searchAsync(keyword: String, limit: Int = 200, completion: @escaping @Sendable ([ClipItem]) -> Void) {
        let targetQueue = readSqlite != nil ? readQueue : queue
        targetQueue.async { [self] in
            let manager = readSqlite ?? sqlite
            do {
                completion(try manager.searchClips(keyword: keyword, limit: limit))
            } catch {
                Logger.error("Search failed: \(error)")
                completion([])
            }
        }
    }

    func cleanup(maxItemCount: Int, maxRetentionDays: Int) -> Int {
        queue.sync {
            let safeCount = max(1, maxItemCount)
            let safeDays = max(1, maxRetentionDays)
            let cutoffDate = Calendar.current.date(byAdding: .day, value: -safeDays, to: Date()) ?? Date()

            do {
                let records = try sqlite.cleanup(maxItemCount: safeCount, cutoffDate: cutoffDate)
                for record in records {
                    deleteFiles(for: record)
                }
                return records.count
            } catch {
                Logger.error("Cleanup failed: \(error)")
                return 0
            }
        }
    }

    func setPinned(id: UUID, pinned: Bool) -> Bool {
        queue.sync {
            do {
                try sqlite.setPinned(id: id.uuidString, pinned: pinned)
                return true
            } catch {
                Logger.error("Set pinned failed: \(error)")
                return false
            }
        }
    }

    func deleteClip(id: UUID) -> Bool {
        queue.sync {
            do {
                guard let record = try sqlite.deleteClip(id: id.uuidString) else {
                    return false
                }

                deleteFiles(for: record)
                return true
            } catch {
                Logger.error("Delete clip failed: \(error)")
                return false
            }
        }
    }

    func deleteAllClips() -> Int {
        queue.sync {
            do {
                let records = try sqlite.deleteAllClips()
                for record in records {
                    deleteFiles(for: record)
                }
                return records.count
            } catch {
                Logger.error("Delete all clips failed: \(error)")
                return 0
            }
        }
    }

    /// Deletes payload files no clip references anymore (from crashes between
    /// file write and DB insert). Files younger than `minimumAge` are kept so an
    /// in-flight save is never swept.
    func collectOrphanFiles(minimumAge: TimeInterval = 24 * 60 * 60) -> Int {
        queue.sync {
            let referenced: Set<String>
            do {
                referenced = try sqlite.fetchAllFileReferences()
            } catch {
                Logger.error("Orphan scan failed to read references: \(error)")
                return 0
            }

            let directories: [URL]
            do {
                directories = [
                    try AppPaths.originalImagesDirectory(),
                    try AppPaths.thumbnailImagesDirectory(),
                    try AppPaths.originalPayloadsDirectory(),
                    try AppPaths.pasteboardArchivesDirectory(),
                ]
            } catch {
                Logger.error("Orphan scan failed to resolve directories: \(error)")
                return 0
            }

            let fileManager = FileManager.default
            let cutoff = Date().addingTimeInterval(-minimumAge)
            var deleted = 0

            for directory in directories {
                guard let files = try? fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ) else {
                    continue
                }

                for fileURL in files {
                    guard let relativePath = try? AppPaths.makeRelativePath(from: fileURL),
                          !referenced.contains(relativePath) else {
                        continue
                    }

                    let modified = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate ?? .distantPast
                    guard modified < cutoff else {
                        continue
                    }

                    do {
                        try fileManager.removeItem(at: fileURL)
                        deleted += 1
                    } catch {
                        Logger.warning("Failed to delete orphan file \(fileURL.path): \(error)")
                    }
                }
            }

            return deleted
        }
    }

    private func filePreview(for fileURLs: [URL]) -> String {
        let names = fileURLs.map(\.lastPathComponent).filter { !$0.isEmpty }

        guard let firstName = names.first else {
            return "Files"
        }

        if names.count == 1 {
            return firstName
        }

        return "\(firstName) +\(names.count - 1) files"
    }

    private func deleteFiles(for record: CleanupRecord) {
        if let imagePath = record.imagePath {
            fileStorage.delete(relativePath: imagePath)
        }
        if let binaryPath = record.binaryPath {
            fileStorage.delete(relativePath: binaryPath)
        }
        if let thumbnailPath = record.thumbnailPath {
            fileStorage.delete(relativePath: thumbnailPath)
        }
        if let pasteboardPath = record.pasteboardPath {
            fileStorage.delete(relativePath: pasteboardPath)
        }
    }
}
