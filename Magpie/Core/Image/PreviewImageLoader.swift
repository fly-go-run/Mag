import AppKit
import CoreGraphics
import Foundation
import ImageIO

// `NSImage(contentsOf:)` defers bitmap decoding to the first draw, which lands on
// the main thread right when the preview bubble appears. This loader forces the
// decode (and a downsample to what the panel can actually display) on the calling
// background queue, so the main thread only ever draws a ready bitmap.
enum PreviewImageLoader {
    static func decodedImage(contentsOf url: URL, maxPixelSize: CGFloat) -> NSImage? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return NSImage(
                    cgImage: cgImage,
                    size: NSSize(width: cgImage.width, height: cgImage.height)
                )
            }
        }

        return pdfImage(contentsOf: url, maxPixelSize: maxPixelSize)
    }

    private static func pdfImage(contentsOf url: URL, maxPixelSize: CGFloat) -> NSImage? {
        guard let document = CGPDFDocument(url as CFURL),
              let page = document.page(at: 1) else {
            return nil
        }

        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else {
            return nil
        }

        // Rasterize at 2x the fitted size so the page stays crisp on Retina displays.
        let ratio = min(maxPixelSize / box.width, maxPixelSize / box.height, 2.0)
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

        guard let cgImage = context.makeImage() else {
            return nil
        }

        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }
}
