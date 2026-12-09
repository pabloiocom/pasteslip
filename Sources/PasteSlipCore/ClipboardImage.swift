import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pure-ImageIO image inspection, normalization, and downsampling helpers.
/// Lives in PasteSlipCore (no AppKit) so it is fully unit-testable.
public enum ClipboardImage {
    /// Maximum compressed PNG size stored on disk (100 MB — accommodates tall
    /// full-page Retina screenshots).
    public static let maxStoredBytes = 100_000_000

    /// Maximum uncompressed input (e.g. TIFF) size accepted before PNG
    /// encoding (400 MB — a 5K/6K or tall full-page RGBA TIFF easily exceeds
    /// 30–100 MB uncompressed while compressing to a few MB as PNG).
    public static let maxRawBytes = 400_000_000

    public struct Normalized: Equatable {
        public let data: Data
        public let width: Int
        public let height: Int

        public var label: String { "Image \(width)×\(height)" }
    }

    /// Reads pixel dimensions from image headers without decoding pixels.
    public static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return pixelSize(of: src)
    }

    /// Reads pixel dimensions from an image file without decoding pixels.
    public static func pixelSize(at url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return pixelSize(of: src)
    }

    private static func pixelSize(of src: CGImageSource) -> (width: Int, height: Int)? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        // EXIF orientations 5..8 rotate 90°/270° and swap visual width & height.
        if let orientation = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
            return (height, width)
        }
        return (width, height)
    }

    /// Normalizes pasteboard image payloads into a PNG + pixel dimensions.
    ///
    /// Prefers `pngData` directly (zero re-encoding, skips huge uncompressed
    /// TIFFs that macOS `Cmd+Shift+3` puts alongside PNG). Falls back to
    /// encoding `tiffData` or `jpegData` to PNG when no valid PNG is present.
    public static func normalize(
        pngData: Data?,
        tiffData: Data?,
        jpegData: Data? = nil,
        maxStoredBytes: Int = maxStoredBytes,
        maxRawBytes: Int = maxRawBytes
    ) -> Normalized? {
        if let png = pngData,
           !png.isEmpty,
           png.count <= maxStoredBytes,
           let size = pixelSize(of: png) {
            return Normalized(data: png, width: size.width, height: size.height)
        }

        for candidate in [tiffData, jpegData] {
            guard let raw = candidate, !raw.isEmpty, raw.count <= maxRawBytes else { continue }
            guard let src = CGImageSourceCreateWithData(raw as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  let png = encodePNG(cgImage),
                  png.count <= maxStoredBytes
            else { continue }
            return Normalized(data: png, width: cgImage.width, height: cgImage.height)
        }

        return nil
    }

    /// Encodes a `CGImage` to PNG data via ImageIO.
    public static func encodePNG(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// Returns true if the image at `url` has multiple frames (e.g. animated GIF).
    public static func isAnimated(at url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(src) > 1
    }

    /// Decodes a downsampled thumbnail without loading the full uncompressed
    /// bitmap into memory.
    public static func makeThumbnail(from url: URL, maxPixelSize: Int) -> CGImage? {
        guard maxPixelSize > 0,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }
}
