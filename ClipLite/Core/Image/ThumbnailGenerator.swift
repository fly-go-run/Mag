import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Uses ImageIO/CoreGraphics only so thumbnails can be generated safely off the main thread.
final class ThumbnailGenerator {
    func generateThumbnailData(from imageData: Data, maxPixel: CGFloat = 280) -> Data? {
        if isPDF(imageData) {
            return pdfThumbnailData(from: imageData, maxPixel: maxPixel)
        }

        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel),
        ]

        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        return jpegData(from: thumbnail)
    }

    private func pdfThumbnailData(from data: Data, maxPixel: CGFloat) -> Data? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else {
            return nil
        }

        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else {
            return nil
        }

        let ratio = min(maxPixel / box.width, maxPixel / box.height, 1.0)
        let width = max(1, Int(floor(box.width * ratio)))
        let height = max(1, Int(floor(box.height * ratio)))

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        context.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        context.translateBy(x: -box.origin.x, y: -box.origin.y)
        context.drawPDFPage(page)

        guard let image = context.makeImage() else {
            return nil
        }

        return jpegData(from: image)
    }

    private func jpegData(from image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            return nil
        }

        return output as Data
    }

    private func isPDF(_ data: Data) -> Bool {
        data.starts(with: [0x25, 0x50, 0x44, 0x46]) // "%PDF"
    }
}
