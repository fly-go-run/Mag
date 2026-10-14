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
    var pinned: Bool
    /// User-given name; only editable while pinned, kept after unpinning.
    var title: String?
    /// Position in the pinned list (ascending); nil when unpinned.
    var pinOrder: Double?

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
        title: String? = nil,
        pinOrder: Double? = nil,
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
        self.title = title
        self.pinOrder = pinOrder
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
            title: title,
            pinOrder: pinOrder,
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

    func withPinned(_ pinned: Bool, order: Double? = nil) -> ClipItem {
        var copy = self
        copy.pinned = pinned
        copy.pinOrder = pinned ? order : nil
        return copy
    }

    func withTitle(_ title: String?) -> ClipItem {
        var copy = self
        copy.title = title
        return copy
    }

    var displayTitle: String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return nil
        }
        return title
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
