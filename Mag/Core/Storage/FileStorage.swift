import Foundation

final class FileStorage {
    func saveOriginalImage(data: Data, id: UUID, format: ClipboardImageFormat) throws -> String {
        let fileURL = try AppPaths.originalImagesDirectory()
            .appendingPathComponent("\(id.uuidString).\(format.fileExtension)")
        try data.write(to: fileURL, options: .atomic)
        return try AppPaths.makeRelativePath(from: fileURL)
    }

    func saveBinaryPayload(data: Data, id: UUID, fileExtension: String) throws -> String {
        let fileURL = try AppPaths.originalPayloadsDirectory()
            .appendingPathComponent("\(id.uuidString).\(fileExtension)")
        try data.write(to: fileURL, options: .atomic)
        return try AppPaths.makeRelativePath(from: fileURL)
    }

    func saveThumbnailImage(data: Data, id: UUID) throws -> String {
        let fileURL = try AppPaths.thumbnailImagesDirectory().appendingPathComponent("\(id.uuidString).jpg")
        try data.write(to: fileURL, options: .atomic)
        return try AppPaths.makeRelativePath(from: fileURL)
    }

    func savePasteboardArchive(data: Data, id: UUID) throws -> String {
        let fileURL = try AppPaths.pasteboardArchivesDirectory()
            .appendingPathComponent("\(id.uuidString).plist")
        try data.write(to: fileURL, options: .atomic)
        return try AppPaths.makeRelativePath(from: fileURL)
    }

    func delete(relativePath: String) {
        guard let url = try? AppPaths.resolveRelativePath(relativePath) else {
            Logger.warning("Rejected file deletion for invalid path: \(relativePath)")
            return
        }

        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Logger.warning("Failed to delete file at \(url.path): \(error)")
        }
    }
}
