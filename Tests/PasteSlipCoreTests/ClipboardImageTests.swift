import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PasteSlipCore

final class ClipboardImageTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasteslip-img-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    private func makeImageData(width: Int, height: Int, type: UTType, fill: UInt8 = 0x42) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var bytes = [UInt8](repeating: fill, count: width * height * 4)
        let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let cg = ctx.makeImage()!
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func testPrefersPNGOverOversizedTIFF() {
        // Mirrors macOS ⌘⇧3 Retina screenshots: compact PNG alongside a huge
        // uncompressed TIFF that exceeds maxStoredBytes.
        let png = makeImageData(width: 120, height: 80, type: .png)
        let tiff = makeImageData(width: 120, height: 80, type: .tiff)
        XCTAssertGreaterThan(tiff.count, png.count)

        let normalized = ClipboardImage.normalize(
            pngData: png,
            tiffData: tiff,
            maxStoredBytes: png.count + 100,
            maxRawBytes: tiff.count * 2
        )
        XCTAssertEqual(normalized?.data, png, "Should preserve PNG bytes directly without re-encoding")
        XCTAssertEqual(normalized?.width, 120)
        XCTAssertEqual(normalized?.height, 80)
        XCTAssertEqual(normalized?.label, "Image 120×80")
    }

    func testTIFFOnlyFallbackSucceedsWhenRawExceedsStoredCap() {
        // TIFF-only pasteboard payloads can exceed the stored PNG cap while
        // compressing well below it once encoded to PNG.
        let tiff = makeImageData(width: 200, height: 150, type: .tiff)
        let expectedPNG = makeImageData(width: 200, height: 150, type: .png)
        XCTAssertGreaterThan(tiff.count, expectedPNG.count)

        let normalized = ClipboardImage.normalize(
            pngData: nil,
            tiffData: tiff,
            maxStoredBytes: expectedPNG.count + 512,
            maxRawBytes: tiff.count + 512
        )
        XCTAssertNotNil(normalized)
        XCTAssertEqual(normalized?.width, 200)
        XCTAssertEqual(normalized?.height, 150)
        XCTAssertLessThanOrEqual(normalized?.data.count ?? Int.max, expectedPNG.count + 512)
    }

    func testRejectsPNGExceedingMaxStoredBytes() {
        let png = makeImageData(width: 64, height: 64, type: .png)
        let normalized = ClipboardImage.normalize(
            pngData: png,
            tiffData: nil,
            maxStoredBytes: png.count - 1
        )
        XCTAssertNil(normalized)
    }

    func testStoresMultipleDistinctFullPageScreenshots() {
        let store = HistoryStore(directory: tempDir, maxItems: 50)
        let shot1 = makeImageData(width: 300, height: 900, type: .png, fill: 0x10)
        let shot2 = makeImageData(width: 300, height: 1200, type: .png, fill: 0x20)
        let shot3 = makeImageData(width: 300, height: 1500, type: .png, fill: 0x30)

        for (idx, data) in [shot1, shot2, shot3].enumerated() {
            let norm = ClipboardImage.normalize(pngData: data, tiffData: nil)!
            store.add(.image(data: norm.data, label: norm.label), at: Date(timeIntervalSince1970: TimeInterval(idx + 1)))
        }

        XCTAssertEqual(store.items.count, 3)
        XCTAssertEqual(store.items.map(\.label), ["Image 300×1500", "Image 300×1200", "Image 300×900"])
        XCTAssertEqual(store.imageData(for: store.items[0]), shot3)
        XCTAssertEqual(store.imageData(for: store.items[1]), shot2)
        XCTAssertEqual(store.imageData(for: store.items[2]), shot1)
    }

    func testMakeThumbnailDownsamplesLargeImage() throws {
        let png = makeImageData(width: 1000, height: 2000, type: .png)
        let url = tempDir.appendingPathComponent("tall.png")
        try png.write(to: url)

        let thumb = ClipboardImage.makeThumbnail(from: url, maxPixelSize: 280)
        XCTAssertNotNil(thumb)
        XCTAssertLessThanOrEqual(max(thumb!.width, thumb!.height), 280)
        XCTAssertEqual(ClipboardImage.pixelSize(at: url)?.width, 1000)
        XCTAssertEqual(ClipboardImage.pixelSize(at: url)?.height, 2000)
        XCTAssertFalse(ClipboardImage.isAnimated(at: url))
    }
}
