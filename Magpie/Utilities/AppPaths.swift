import Foundation

enum AppPathError: Error {
    case outsideRoot
    case invalidRelativePath
}

enum AppPaths {
    /// Test hook: redirects all storage under this root so test runs never
    /// write payload files into the real Application Support directory.
    nonisolated(unsafe) static var rootDirectoryOverride: URL?

    static let directoryName = "Magpie"

    static func applicationSupportDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    static func rootDirectory() throws -> URL {
        if let rootDirectoryOverride {
            try FileManager.default.createDirectory(at: rootDirectoryOverride, withIntermediateDirectories: true)
            return rootDirectoryOverride
        }

        let root = try applicationSupportDirectory()
            .appendingPathComponent(directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func databaseDirectory() throws -> URL {
        let root = try rootDirectory()
        let dbDir = root.appendingPathComponent("Database", isDirectory: true)
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        return dbDir
    }

    static func databaseFileURL() throws -> URL {
        let dbDir = try databaseDirectory()
        return dbDir.appendingPathComponent("clips.sqlite", isDirectory: false)
    }

    static func imagesRootDirectory() throws -> URL {
        let root = try rootDirectory()
        let images = root.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        return images
    }

    static func originalImagesDirectory() throws -> URL {
        let images = try imagesRootDirectory()
        let originals = images.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        return originals
    }

    static func thumbnailImagesDirectory() throws -> URL {
        let images = try imagesRootDirectory()
        let thumbs = images.appendingPathComponent("thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        return thumbs
    }

    static func payloadsRootDirectory() throws -> URL {
        let root = try rootDirectory()
        let payloads = root.appendingPathComponent("Payloads", isDirectory: true)
        try FileManager.default.createDirectory(at: payloads, withIntermediateDirectories: true)
        return payloads
    }

    static func originalPayloadsDirectory() throws -> URL {
        let payloads = try payloadsRootDirectory()
        let originals = payloads.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        return originals
    }

    static func pasteboardArchivesDirectory() throws -> URL {
        let payloads = try payloadsRootDirectory()
        let archives = payloads.appendingPathComponent("pasteboard-archives", isDirectory: true)
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: true)
        return archives
    }

    static func makeRelativePath(from absoluteURL: URL) throws -> String {
        let root = try normalizedRootDirectory()
        let absolute = try validatedPathUnderRoot(absoluteURL, root: root)
        let rootPath = root.path
        return String(absolute.path.dropFirst(rootPath.count + 1))
    }

    static func resolveRelativePath(_ relativePath: String) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppPathError.invalidRelativePath
        }

        let root = try normalizedRootDirectory()
        let candidate = root.appendingPathComponent(trimmed, isDirectory: false)
        return try validatedPathUnderRoot(candidate, root: root)
    }

    private static func normalizedRootDirectory() throws -> URL {
        try rootDirectory().standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func validatedPathUnderRoot(_ url: URL, root: URL) throws -> URL {
        let normalized = url.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.path
        let path = normalized.path

        guard path.hasPrefix(rootPath + "/") else {
            throw AppPathError.outsideRoot
        }

        return normalized
    }
}
