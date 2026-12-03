import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Image decoding / encoding with ImageIO (what UIImage's thumbnail and JPEG helpers do on iOS).
enum ImageTools {
    /// Decoded image whose shorter side is at most `maxPixel` (nil = full size).
    nonisolated static func thumbnail(url: URL, maxPixel: Int?) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(src, maxPixel: maxPixel)
    }

    nonisolated static func thumbnail(data: Data, maxPixel: Int?) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(src, maxPixel: maxPixel)
    }

    nonisolated private static func thumbnail(_ src: CGImageSource, maxPixel: Int?) -> CGImage? {
        guard let maxPixel else {
            return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        // ImageIO limits the *longer* side: scale the limit so the shorter side reaches maxPixel (fill).
        var limit = maxPixel
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
           min(w, h) > 0 {
            if min(w, h) <= maxPixel { return thumbnail(src, maxPixel: nil) }
            limit = Int((Double(maxPixel) * Double(max(w, h)) / Double(min(w, h))).rounded())
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    nonisolated static func jpeg(_ image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Center-crops to a square and resizes.
    nonisolated static func squareCropped(_ image: CGImage, side: Int) -> CGImage? {
        let s = min(image.width, image.height)
        guard s > 0, let crop = image.cropping(to: CGRect(x: (image.width - s) / 2, y: (image.height - s) / 2, width: s, height: s)),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()
    }
}

extension NSImage {
    convenience init(cg: CGImage) {
        self.init(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    var cg: CGImage? {
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
