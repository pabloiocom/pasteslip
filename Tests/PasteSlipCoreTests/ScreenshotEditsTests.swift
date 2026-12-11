import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PasteSlipCore

final class ScreenshotEditsTests: XCTestCase {
    // Red encodes the column, green the row. The top and bottom must never be confused.
    private func image(alpha: UInt8 = 255) throws -> CGImage {
        var bytes = [UInt8]()
        for y in 0..<6 {
            for x in 0..<8 { bytes += [UInt8(10 + x * 20), UInt8(15 + y * 30), 80, alpha] }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        return try XCTUnwrap(CGImage(width: 8, height: 6, bitsPerComponent: 8, bitsPerPixel: 32,
                                     bytesPerRow: 32, space: space,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func decodedPNG(_ data: Data?) throws -> CGImage {
        let data = try XCTUnwrap(data)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 1)
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func rgba(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                               space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let ptr = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: ptr, count: 4))
    }

    func testRedactionBeforeAndAfterCropIsOpaqueAndPixelAligned() throws {
        let source = try image()
        var edits = ScreenshotEdits(width: 8, height: 6)
        edits.redact(CGRect(x: 0.3, y: 1.8, width: 2.0, height: 1.25))
        edits.crop(to: CGRect(x: 1, y: 2, width: 6, height: 3))
        edits.redact(CGRect(x: 6, y: 4, width: 10, height: 10))
        let output = try decodedPNG(edits.flattenedPNG(from: source))
        XCTAssertEqual(output.width, 6)
        XCTAssertEqual(output.height, 3)
        for y in 0..<3 {
            for x in 0..<6 {
                let covered = (x <= 1 && y <= 1) || (x == 5 && y == 2)
                let expected = covered ? [0, 0, 0, 255] : try rgba(source, x: x + 1, y: y + 2)
                XCTAssertEqual(try rgba(output, x: x, y: y), expected)
            }
        }
        XCTAssertEqual(try rgba(source, x: 1, y: 2), [30, 75, 80, 255])
    }

    func testRepeatedCropsUseOriginalCoordinatesAndUndoRestoresGeometry() {
        var edits = ScreenshotEdits(width: 4000, height: 2000)
        edits.crop(to: CGRect(x: 320, y: 150, width: 1400, height: 800))
        let crop = edits.cropRect
        edits.redact(CGRect(x: 340, y: 200, width: 40, height: 30))
        edits.crop(to: CGRect(x: 350, y: 210, width: 60, height: 30))
        XCTAssertEqual(edits.cropRect, CGRect(x: 350, y: 210, width: 60, height: 30))
        edits.undo()
        XCTAssertEqual(edits.cropRect, crop)
        XCTAssertEqual(edits.redactions.count, 1)
        edits.undo()
        XCTAssertTrue(edits.redactions.isEmpty)
        edits.undo()
        XCTAssertEqual(edits.cropRect, CGRect(x: 0, y: 0, width: 4000, height: 2000))
        XCTAssertFalse(edits.canUndo)
    }

    func testRejectsEmptyNonfiniteAndOutsideGeometry() {
        var edits = ScreenshotEdits(width: 12, height: 8)
        edits.crop(to: .infinite)
        edits.redact(.infinite)
        edits.redact(CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1))
        edits.crop(to: CGRect(x: 15, y: 0, width: 3, height: 3))
        edits.redact(.zero)
        edits.crop(to: edits.cropRect)
        XCTAssertFalse(edits.canUndo)
        edits.crop(to: CGRect(x: 6.7, y: 4.3, width: -8, height: -6))
        XCTAssertEqual(edits.cropRect, CGRect(x: 0, y: 0, width: 7, height: 5))
    }

    func testMaskOverTransparentPixelBecomesFullyOpaque() throws {
        let source = try image(alpha: 0)
        var edits = ScreenshotEdits(width: 8, height: 6)
        edits.redact(CGRect(x: 0, y: 0, width: 1, height: 1))
        let output = try decodedPNG(edits.flattenedPNG(from: source))
        XCTAssertEqual(try rgba(output, x: 0, y: 0), [0, 0, 0, 255])
        XCTAssertEqual(try rgba(output, x: 1, y: 0), [0, 0, 0, 0])
    }

    func testFlattenedPNGDiscardsSourceAnnotations() throws {
        let input = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(input, UTType.png.identifier as CFString, 1, nil))
        let marker = "sensitive-original-metadata"
        let props = [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: marker]]
        CGImageDestinationAddImage(dest, try image(), props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(input as CFData, nil))
        let annotated = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let originalMetadata = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil)) as NSDictionary
        XCTAssertTrue(originalMetadata.description.contains(marker))
        var edits = ScreenshotEdits(width: 8, height: 6)
        edits.redact(edits.cropRect)
        let data = try XCTUnwrap(edits.flattenedPNG(from: annotated))
        let exported = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let metadata = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(exported, 0, nil)) as NSDictionary
        XCTAssertFalse(metadata.description.contains(marker))
        XCTAssertEqual(try rgba(decodedPNG(data), x: 0, y: 0), [0, 0, 0, 255])
    }
}
