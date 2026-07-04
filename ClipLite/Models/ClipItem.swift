import Foundation

struct ClipSourceApp: Equatable, Sendable {
    let bundleIdentifier: String?
    let localizedName: String?

    var displayName: String? {
        if let localizedName, !localizedName.isEmpty {
            return localizedName
        }
        return bundleIdentifier
    }
}

struct ClipItem: Identifiable, Equatable {
    let id: UUID
    let type: ClipType
    let createdAt: Date
    let hashValue: String
    let sourceApp: ClipSourceApp?
    let pinned: Bool

    let textContent: String?
    let textPreview: String

    let imagePath: String?
    let binaryPath: String?
    let thumbnailPath: String?
    let pasteboardPath: String?
    let fileSize: Int64?
    let imageWidth: Int?
    let imageHeight: Int?

    init(
        id: UUID = UUID(),
        type: ClipType,
        createdAt: Date = Date(),
        hashValue: String,
        sourceApp: ClipSourceApp? = nil,
        pinned: Bool = false,
        textContent: String?,
        textPreview: String,
        imagePath: String? = nil,
        binaryPath: String? = nil,
        thumbnailPath: String? = nil,
        pasteboardPath: String? = nil,
        fileSize: Int64? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil
    ) {
        self.id = id
        self.type = type
        self.createdAt = createdAt
        self.hashValue = hashValue
        self.sourceApp = sourceApp
        self.pinned = pinned
        self.textContent = textContent
        self.textPreview = textPreview
        self.imagePath = imagePath
        self.binaryPath = binaryPath
        self.thumbnailPath = thumbnailPath
        self.pasteboardPath = pasteboardPath
        self.fileSize = fileSize
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
    }
}

extension ClipItem {
    func bumped(at date: Date, sourceApp: ClipSourceApp?) -> ClipItem {
        ClipItem(
            id: id,
            type: type,
            createdAt: date,
            hashValue: hashValue,
            sourceApp: sourceApp,
            pinned: pinned,
            textContent: textContent,
            textPreview: textPreview,
            imagePath: imagePath,
            binaryPath: binaryPath,
            thumbnailPath: thumbnailPath,
            pasteboardPath: pasteboardPath,
            fileSize: fileSize,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )
    }

    func withPinned(_ pinned: Bool) -> ClipItem {
        ClipItem(
            id: id,
            type: type,
            createdAt: createdAt,
            hashValue: hashValue,
            sourceApp: sourceApp,
            pinned: pinned,
            textContent: textContent,
            textPreview: textPreview,
            imagePath: imagePath,
            binaryPath: binaryPath,
            thumbnailPath: thumbnailPath,
            pasteboardPath: pasteboardPath,
            fileSize: fileSize,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )
    }

    var previewSourcePath: String? {
        switch type {
        case .image:
            return imagePath
        case .pdf:
            return binaryPath
        case .text, .file:
            return nil
        }
    }

    var fileURLs: [URL] {
        guard type == .file,
              let textContent,
              let data = textContent.data(using: .utf8),
              let encodedURLs = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }

        return encodedURLs.compactMap(URL.init(string:)).filter(\.isFileURL)
    }

    static func encodeFileURLs(_ urls: [URL]) -> String? {
        let encodedURLs = urls.map(\.absoluteString)
        guard let data = try? JSONEncoder().encode(encodedURLs) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
