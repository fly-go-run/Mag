import AppKit
import Foundation

enum ClipboardImageFormat: Sendable, Equatable {
    case png
    case tiff

    var fileExtension: String {
        switch self {
        case .png:
            return "png"
        case .tiff:
            return "tiff"
        }
    }

    var pasteboardType: NSPasteboard.PasteboardType {
        switch self {
        case .png:
            return .png
        case .tiff:
            return .tiff
        }
    }

    static func detect(from data: Data) -> ClipboardImageFormat? {
        if data.starts(with: pngSignature) {
            return .png
        }

        if data.starts(with: littleEndianTIFFSignature) || data.starts(with: bigEndianTIFFSignature) {
            return .tiff
        }

        return nil
    }

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let littleEndianTIFFSignature: [UInt8] = [0x49, 0x49, 0x2A, 0x00]
    private static let bigEndianTIFFSignature: [UInt8] = [0x4D, 0x4D, 0x00, 0x2A]
}
