import AppKit
import Foundation

enum SaveClipResult {
    case inserted(ClipItem)
    case ignored(String)
    case failed(String)
}

final class HistoryStore: @unchecked Sendable {
    private let sqlite: SQLiteManager
    private let fileStorage: FileStorage
    private let thumbnailGenerator: ThumbnailGenerator
    private let queue = DispatchQueue(label: "com.cliplite.history.store")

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

            do {
                let clipID = UUID()
                let archiveData = try archive.encodedData()
                let hash = Hashing.sha256(normalized)

                if settings.ignoreConsecutiveDuplicates,
                    let latestHash = try sqlite.fetchLatestHash(),
                    latestHash == hash {
                    return .ignored("Consecutive duplicate")
                }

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
        archive: PasteboardArchive,
        settings: AppSettings,
        sourceApp: ClipSourceApp? = nil
    ) -> SaveClipResult {
        queue.sync {
            do {
                let clipID = UUID()
                let archiveData = try archive.encodedData()
                let hash = Hashing.sha256(data)

                if settings.ignoreConsecutiveDuplicates,
                    let latestHash = try sqlite.fetchLatestHash(),
                    latestHash == hash {
                    return .ignored("Consecutive duplicate")
                }

                let pasteboardRelativePath = try fileStorage.savePasteboardArchive(data: archiveData, id: clipID)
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
                    pasteboardPath: pasteboardRelativePath,
                    fileSize: Int64(data.count),
                    imageWidth: width,
                    imageHeight: height
                )

                do {
                    try sqlite.insertClip(item)
                    return .inserted(item)
                } catch {
                    fileStorage.delete(relativePath: pasteboardRelativePath)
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
        archive: PasteboardArchive,
        settings: AppSettings,
        sourceURL: URL? = nil,
        sourceApp: ClipSourceApp? = nil
    ) -> SaveClipResult {
        queue.sync {
            do {
                let clipID = UUID()
                let archiveData = try archive.encodedData()
                let hash = Hashing.sha256(data)

                if settings.ignoreConsecutiveDuplicates,
                    let latestHash = try sqlite.fetchLatestHash(),
                    latestHash == hash {
                    return .ignored("Consecutive duplicate")
                }

                let pasteboardRelativePath = try fileStorage.savePasteboardArchive(data: archiveData, id: clipID)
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
                    pasteboardPath: pasteboardRelativePath,
                    fileSize: Int64(data.count),
                    imageWidth: width,
                    imageHeight: height
                )

                do {
                    try sqlite.insertClip(item)
                    return .inserted(item)
                } catch {
                    fileStorage.delete(relativePath: pasteboardRelativePath)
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
                let clipID = UUID()
                let archiveData = try archive.encodedData()
                let hash = Hashing.sha256(encodedURLs)

                if settings.ignoreConsecutiveDuplicates,
                    let latestHash = try sqlite.fetchLatestHash(),
                    latestHash == hash {
                    return .ignored("Consecutive duplicate")
                }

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
