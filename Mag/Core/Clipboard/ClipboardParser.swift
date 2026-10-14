import AppKit
import Foundation
import UniformTypeIdentifiers

struct ClipboardTextPayload: Sendable {
    let text: String
    let archive: PasteboardArchive
}

struct ClipboardImagePayload: Sendable {
    let data: Data
    let width: Int
    let height: Int
    let format: ClipboardImageFormat
    let archive: PasteboardArchive
}

struct ClipboardPDFPayload: Sendable {
    let data: Data
    let width: Int
    let height: Int
    let archive: PasteboardArchive
    let sourceURL: URL?
}

enum ClipboardPayload: Sendable {
    case text(ClipboardTextPayload)
    case image(ClipboardImagePayload)
    case pdf(ClipboardPDFPayload)
}

struct ClipboardParser {
    func parse(from pasteboard: some ClipboardReadingPasteboard) -> ClipboardPayload? {
        guard let archive = PasteboardArchive.capture(from: pasteboard) else {
            return nil
        }

        return parse(archive: archive)
    }

    // Classification decodes images and reads files; safe to run off the main thread
    // because it only touches the immutable captured archive.
    func parse(archive: PasteboardArchive) -> ClipboardPayload? {
        // File copies: only single PDF and Markdown documents are ingested
        // (as PDF and text respectively); other file copies are not recorded.
        let fileURLs = archive.fileURLs
        if !fileURLs.isEmpty {
            if let pdfPayload = parseSinglePDFFile(from: fileURLs, archive: archive) {
                return .pdf(pdfPayload)
            }

            if let textPayload = parseSingleMarkdownFile(from: fileURLs) {
                return .text(textPayload)
            }

            return nil
        }

        if let text = archive.plainText {
            return .text(ClipboardTextPayload(text: text, archive: archive))
        }

        if let pdfPayload = parsePDF(from: archive) {
            return .pdf(pdfPayload)
        }

        if let imagePayload = parseImage(from: archive) {
            return .image(imagePayload)
        }

        return nil
    }

    private static let markdownFileExtensions: Set<String> = ["md", "markdown"]

    private func parseSingleMarkdownFile(from fileURLs: [URL]) -> ClipboardTextPayload? {
        guard fileURLs.count == 1,
              let fileURL = fileURLs.first?.standardizedFileURL,
              Self.markdownFileExtensions.contains(fileURL.pathExtension.lowercased()),
              let text = try? String(contentsOf: fileURL, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        // Pasting should insert the document text, not the file reference,
        // so the archive is rebuilt from the content.
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(text, forType: .string)
        guard let archivedItem = ArchivedPasteboardItem(pasteboardItem: pasteboardItem) else {
            return nil
        }

        return ClipboardTextPayload(text: text, archive: PasteboardArchive(items: [archivedItem]))
    }

    private func parseSinglePDFFile(from fileURLs: [URL], archive: PasteboardArchive) -> ClipboardPDFPayload? {
        guard fileURLs.count == 1,
              let fileURL = fileURLs.first?.standardizedFileURL,
              isPDFFile(fileURL),
              let pdfData = try? Data(contentsOf: fileURL),
              let image = NSImage(data: pdfData) else {
            return nil
        }

        let size = pixelSize(for: image)
        return ClipboardPDFPayload(
            data: pdfData,
            width: size.width,
            height: size.height,
            archive: archive,
            sourceURL: fileURL
        )
    }

    private func parsePDF(from archive: PasteboardArchive) -> ClipboardPDFPayload? {
        guard let pdfData = archive.firstData(matching: PasteboardArchive.pdfTypes),
              let image = NSImage(data: pdfData) else {
            return nil
        }

        let size = pixelSize(for: image)
        return ClipboardPDFPayload(
            data: pdfData,
            width: size.width,
            height: size.height,
            archive: archive,
            sourceURL: nil
        )
    }

    private func parseImage(from archive: PasteboardArchive) -> ClipboardImagePayload? {
        if let pngData = archive.firstData(matching: [.png]),
           let image = NSImage(data: pngData) {
            return payload(from: image, data: pngData, format: .png, archive: archive)
        }

        if let tiffData = archive.firstData(matching: [.tiff]),
           let image = NSImage(data: tiffData) {
            return payload(from: image, data: tiffData, format: .tiff, archive: archive)
        }

        let excludedTypes = Set(PasteboardArchive.pdfTypes.map(\.rawValue))
            .union(PasteboardArchive.fileURLTypes.map(\.rawValue))
            .union(PasteboardArchive.plainTextTypes.map(\.rawValue))

        for representation in archive.imageRepresentations(excluding: excludedTypes) {
            guard let data = representation.dataValue,
                  let image = NSImage(data: data) else {
                continue
            }

            if let format = ClipboardImageFormat.detect(from: data) {
                return payload(from: image, data: data, format: format, archive: archive)
            }

            if let tiffData = image.tiffRepresentation {
                return payload(from: image, data: tiffData, format: .tiff, archive: archive)
            }
        }

        return nil
    }

    private func payload(
        from image: NSImage,
        data: Data,
        format: ClipboardImageFormat,
        archive: PasteboardArchive
    ) -> ClipboardImagePayload? {
        let size = pixelSize(for: image)

        return ClipboardImagePayload(
            data: data,
            width: size.width,
            height: size.height,
            format: format,
            archive: archive
        )
    }

    private func pixelSize(for image: NSImage) -> (width: Int, height: Int) {
        let size = image.size
        let width = Int(max(1, round(size.width)))
        let height = Int(max(1, round(size.height)))
        return (width, height)
    }

    private func isPDFFile(_ url: URL) -> Bool {
        if let contentType = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return contentType.conforms(to: .pdf)
        }

        return url.pathExtension.caseInsensitiveCompare("pdf") == .orderedSame
    }

    static func normalizeText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func makePreview(_ text: String, maxLength: Int = 120) -> String {
        let compact = text
            .replacingOccurrences(of: "\n", with: " ⏎ ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if compact.count <= maxLength {
            return compact
        }

        let endIndex = compact.index(compact.startIndex, offsetBy: maxLength)
        return String(compact[..<endIndex]) + "..."
    }
}
