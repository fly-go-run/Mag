import AppKit
import Foundation
import XCTest
@testable import ClipLite

final class ClipboardImagePipelineTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipLiteImageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        AppPaths.rootDirectoryOverride = tempDirectory
    }

    override func tearDownWithError() throws {
        AppPaths.rootDirectoryOverride = nil
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        tempDirectory = nil
    }

    func test_parseImage_WhenPNGOnPasteboard_PreservesPNGDataAndFormat() throws {
        let pasteboard = makePasteboard()
        let pngData = try makeImageData(format: .png)

        pasteboard.clearContents()
        pasteboard.declareTypes([.png], owner: nil)
        XCTAssertTrue(pasteboard.setData(pngData, forType: .png))

        let parser = ClipboardParser()
        guard case .image(let payload) = parser.parse(from: pasteboard) else {
            XCTFail("Expected image payload")
            return
        }

        XCTAssertEqual(payload.data, pngData)
        XCTAssertEqual(payload.format, .png)
    }

    func test_parseImage_WhenTIFFOnPasteboard_PreservesTIFFDataAndFormat() throws {
        let pasteboard = makePasteboard()
        let tiffData = try makeImageData(format: .tiff)

        pasteboard.clearContents()
        pasteboard.declareTypes([.tiff], owner: nil)
        XCTAssertTrue(pasteboard.setData(tiffData, forType: .tiff))

        let parser = ClipboardParser()
        guard case .image(let payload) = parser.parse(from: pasteboard) else {
            XCTFail("Expected image payload")
            return
        }

        XCTAssertEqual(payload.data, tiffData)
        XCTAssertEqual(payload.format, .tiff)
    }

    func test_writeToPasteboard_WhenStoredPNGImage_WritesPNGData() throws {
        let pasteboard = makePasteboard()
        let imageData = try makeImageData(format: .png)
        let imageURL = try AppPaths.originalImagesDirectory()
            .appendingPathComponent("ClipboardImagePipelineTests-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: imageURL) }

        try imageData.write(to: imageURL, options: .atomic)

        let item = ClipItem(
            type: .image,
            hashValue: Hashing.sha256(imageData),
            textContent: nil,
            textPreview: "Image 2x2",
            imagePath: try AppPaths.makeRelativePath(from: imageURL)
        )

        let executor = PasteExecutor(
            permissionService: AccessibilityPermissionService(),
            pasteboard: pasteboard
        )

        XCTAssertTrue(executor.writeToPasteboard(item: item))
        XCTAssertEqual(pasteboard.data(forType: .png), imageData)
        XCTAssertEqual(pasteboard.availableType(from: [.png, .tiff]), .png)
        XCTAssertTrue(pasteboard.types?.contains(.png) ?? false)
    }

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("ClipLiteTests-\(UUID().uuidString)"))
    }

    private func makeImageData(format: ClipboardImageFormat) throws -> Data {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw TestError.failedToCreateBitmap
        }

        bitmap.setColor(NSColor(calibratedRed: 0.1, green: 0.4, blue: 0.9, alpha: 1.0), atX: 0, y: 0)
        bitmap.setColor(NSColor(calibratedRed: 0.9, green: 0.2, blue: 0.2, alpha: 1.0), atX: 1, y: 0)
        bitmap.setColor(NSColor(calibratedRed: 0.2, green: 0.7, blue: 0.3, alpha: 1.0), atX: 0, y: 1)
        bitmap.setColor(NSColor(calibratedRed: 0.9, green: 0.8, blue: 0.2, alpha: 1.0), atX: 1, y: 1)

        switch format {
        case .png:
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw TestError.failedToEncodeImage
            }
            return data
        case .tiff:
            guard let data = bitmap.tiffRepresentation else {
                throw TestError.failedToEncodeImage
            }
            return data
        }
    }
}

private enum TestError: Error {
    case failedToCreateBitmap
    case failedToEncodeImage
}
