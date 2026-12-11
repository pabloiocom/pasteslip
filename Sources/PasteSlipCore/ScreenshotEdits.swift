import CoreGraphics
import Foundation

/// Edit geometry is always in the original bitmap's pixels, measured from its top-left corner.
public struct ScreenshotEdits: Sendable {
    private enum Change: Sendable {
        case crop(previous: CGRect)
        case redaction
    }

    private let originalSize: CGSize
    public private(set) var cropRect: CGRect
    public private(set) var redactions: [CGRect] = []
    private var changes: [Change] = []

    public init(width: Int, height: Int) {
        originalSize = CGSize(width: width, height: height)
        cropRect = CGRect(origin: .zero, size: originalSize)
    }

    public var canUndo: Bool { !changes.isEmpty }

    /// Rounding outwards covers every pixel touched, including fractionally selected edge pixels.
    public func pixelRect(for proposed: CGRect) -> CGRect? {
        guard !proposed.isInfinite, proposed.origin.x.isFinite, proposed.origin.y.isFinite,
              proposed.width.isFinite, proposed.height.isFinite else { return nil }
        let clipped = proposed.standardized.intersection(cropRect)
        guard !clipped.isNull, !clipped.isEmpty else { return nil }
        return clipped.integral.intersection(cropRect)
    }

    public mutating func crop(to proposed: CGRect) {
        guard let rect = pixelRect(for: proposed), rect != cropRect else { return }
        changes.append(.crop(previous: cropRect))
        cropRect = rect
    }

    public mutating func redact(_ proposed: CGRect) {
        guard let rect = pixelRect(for: proposed) else { return }
        changes.append(.redaction)
        redactions.append(rect)
    }

    public mutating func undo() {
        switch changes.popLast() {
        case .crop(let previous): cropRect = previous
        case .redaction: redactions.removeLast()
        case nil: break
        }
    }

    /// Only freshly rendered pixels reach the encoder. Source metadata, extra PNG frames and the
    /// original data provider never reach the destination, even when the crop covers the full image.
    public func flattenedPNG(from source: CGImage) -> Data? {
        guard originalSize == CGSize(width: source.width, height: source.height),
              let cropped = source.cropping(to: cropRect),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        context.setShouldAntialias(false)
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(cropped, in: CGRect(origin: .zero, size: cropRect.size))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for mask in redactions {
            let rect = mask.intersection(cropRect)
            guard !rect.isNull, !rect.isEmpty else { continue }
            // Quartz bitmap drawing uses a bottom-left origin.
            context.fill(CGRect(x: rect.minX - cropRect.minX, y: cropRect.maxY - rect.maxY,
                                width: rect.width, height: rect.height))
        }
        guard let rendered = context.makeImage() else { return nil }
        return ClipboardImage.encodePNG(rendered)
    }
}
