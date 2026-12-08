import XCTest
@testable import PasteSlipCore

/// Hover-preview geometry and the item metadata that feeds its caption.
final class PreviewTests: XCTestCase {
    /// Mirrors ImagePreviewPanel.maxImageSize / .minEdge.
    private let maxSize = CGSize(width: 525, height: 575)
    private let minEdge: CGFloat = 175

    // MARK: - Fitted size

    func testLargeImageShrinksAndKeepsItsAspect() {
        let fitted = PreviewLayout.fittedSize(for: CGSize(width: 3840, height: 2160),
                                              maxSize: maxSize, minEdge: minEdge)
        XCTAssertEqual(fitted.width, 525)
        XCTAssertEqual(fitted.height, (2160 * (525.0 / 3840)).rounded())
        XCTAssertLessThanOrEqual(fitted.height, maxSize.height)
    }

    func testTallImageIsBoundedByHeight() {
        let fitted = PreviewLayout.fittedSize(for: CGSize(width: 600, height: 3000),
                                              maxSize: maxSize, minEdge: minEdge)
        XCTAssertEqual(fitted.height, 575)
        XCTAssertLessThanOrEqual(fitted.width, maxSize.width)
    }

    func testImageThatAlreadyFitsKeepsItsNaturalSize() {
        let fitted = PreviewLayout.fittedSize(for: CGSize(width: 300, height: 200),
                                              maxSize: maxSize, minEdge: minEdge)
        XCTAssertEqual(fitted, CGSize(width: 300, height: 200))
    }

    func testTinyImageGrowsToMinEdgeButNoFurther() {
        let fitted = PreviewLayout.fittedSize(for: CGSize(width: 16, height: 16),
                                              maxSize: maxSize, minEdge: minEdge)
        XCTAssertEqual(fitted, CGSize(width: 175, height: 175))
    }

    func testZeroSizedImageYieldsNothing() {
        XCTAssertEqual(PreviewLayout.fittedSize(for: .zero, maxSize: maxSize, minEdge: minEdge), .zero)
    }

    // MARK: - Placement

    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testPreviewSitsRightOfThePopupWhenThereIsRoom() {
        let popup = CGRect(x: 200, y: 300, width: 420, height: 500)
        let origin = PreviewLayout.origin(size: CGSize(width: 300, height: 300),
                                          anchor: CGRect(x: 200, y: 700, width: 420, height: 28),
                                          popup: popup, screen: screen, gap: 8)
        XCTAssertEqual(origin.x, popup.maxX + 8)
        XCTAssertEqual(origin.y, 728 - 300, "top edge lines up with the row")
    }

    func testPreviewFlipsLeftWhenTheRightEdgeIsBlocked() {
        let popup = CGRect(x: 980, y: 300, width: 420, height: 500)
        let origin = PreviewLayout.origin(size: CGSize(width: 300, height: 300),
                                          anchor: CGRect(x: 980, y: 700, width: 420, height: 28),
                                          popup: popup, screen: screen, gap: 8)
        XCTAssertEqual(origin.x, popup.minX - 8 - 300)
    }

    func testPreviewStaysOnScreenWhenNeitherSideFits() {
        let narrow = CGRect(x: 0, y: 0, width: 700, height: 900)
        let popup = CGRect(x: 140, y: 300, width: 420, height: 500)
        let origin = PreviewLayout.origin(size: CGSize(width: 400, height: 300),
                                          anchor: CGRect(x: 140, y: 700, width: 420, height: 28),
                                          popup: popup, screen: narrow, gap: 8)
        XCTAssertGreaterThanOrEqual(origin.x, narrow.minX)
        XCTAssertLessThanOrEqual(origin.x + 400, narrow.maxX)
    }

    func testPreviewIsClampedVerticallyNearTheBottomOfTheScreen() {
        let popup = CGRect(x: 200, y: 40, width: 420, height: 300)
        let origin = PreviewLayout.origin(size: CGSize(width: 300, height: 400),
                                          anchor: CGRect(x: 200, y: 60, width: 420, height: 28),
                                          popup: popup, screen: screen, gap: 8)
        XCTAssertGreaterThanOrEqual(origin.y, screen.minY)
        XCTAssertLessThanOrEqual(origin.y + 400, screen.maxY)
    }

    func testPreviewIsClampedVerticallyNearTheTopOfTheScreen() {
        let popup = CGRect(x: 200, y: 500, width: 420, height: 380)
        let origin = PreviewLayout.origin(size: CGSize(width: 300, height: 400),
                                          anchor: CGRect(x: 200, y: 860, width: 420, height: 28),
                                          popup: popup, screen: screen, gap: 8)
        XCTAssertLessThanOrEqual(origin.y + 400, screen.maxY)
    }

    func testAvailableWidthTakesTheRoomierFlank() {
        let popup = CGRect(x: 900, y: 100, width: 420, height: 500)
        // right: 1440 − 1320 − 8 − 8 = 104   ·   left: 900 − 0 − 8 − 8 = 884
        XCTAssertEqual(PreviewLayout.availableWidth(popup: popup, screen: screen, gap: 8), 884)
    }

    func testAvailableWidthIsNeverNegative() {
        let popup = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertEqual(PreviewLayout.availableWidth(popup: popup, screen: screen, gap: 8), 0)
    }

    func testAPreviewSizedToTheAvailableRoomNeverCoversThePopup() {
        let laptop = CGRect(x: 0, y: 0, width: 1280, height: 800)
        for x in stride(from: 0.0, through: 860.0, by: 20.0) {
            let popup = CGRect(x: x, y: 100, width: 420, height: 500)
            let width = min(420, PreviewLayout.availableWidth(popup: popup, screen: laptop, gap: 8))
            let origin = PreviewLayout.origin(size: CGSize(width: width, height: 300),
                                              anchor: CGRect(x: x, y: 560, width: 420, height: 28),
                                              popup: popup, screen: laptop, gap: 8)
            let preview = CGRect(origin: origin, size: CGSize(width: width, height: 300))
            XCTAssertFalse(preview.intersects(popup), "overlap with popup at x=\(x)")
            XCTAssertTrue(laptop.contains(preview) || width == 0, "off screen at x=\(x)")
        }
    }

    // MARK: - What is previewable

    func testImageItemsPreview() {
        let item = ClipItem(kind: .image, text: "", imageFilename: "a.png", label: "Image 800×600",
                            contentHash: "h")
        XCTAssertTrue(item.hasVisualPreview)
        XCTAssertNil(item.previewableFilePath)
    }

    func testCopiedImageFilesPreview() {
        let item = ClipItem(kind: .file, text: "/Users/p/Desktop/shot.PNG", contentHash: "h")
        XCTAssertEqual(item.previewableFilePath, "/Users/p/Desktop/shot.PNG", "extension match is case-insensitive")
        XCTAssertTrue(item.hasVisualPreview)
    }

    func testMultiFileCopyPreviewsTheFirstPicture() {
        let item = ClipItem(kind: .file, text: "/a/notes.txt\n/a/photo.heic\n/a/other.jpg", contentHash: "h")
        XCTAssertEqual(item.previewableFilePath, "/a/photo.heic")
    }

    func testNonImageFilesAndTextDoNotPreview() {
        XCTAssertFalse(ClipItem(kind: .file, text: "/a/report.pdf", contentHash: "h").hasVisualPreview)
        XCTAssertFalse(ClipItem(kind: .text, text: "photo.png", contentHash: "h").hasVisualPreview)
        XCTAssertNil(ClipItem(kind: .text, text: "photo.png", contentHash: "h").previewableFilePath)
    }

    // MARK: - Caption

    func testByteFormattingIsDeterministic() {
        XCTAssertEqual(ClipItem.formatBytes(0), "0 B")
        XCTAssertEqual(ClipItem.formatBytes(999), "999 B")
        XCTAssertEqual(ClipItem.formatBytes(1024), "1 KB")
        XCTAssertEqual(ClipItem.formatBytes(1024 * 240), "240 KB")
        XCTAssertEqual(ClipItem.formatBytes(1024 * 1024), "1.0 MB")
        XCTAssertEqual(ClipItem.formatBytes(1024 * 1024 * 3 + 512 * 1024), "3.5 MB")
    }

    func testCaptionJoinsWhatItKnowsAndSkipsWhatItDoesNot() {
        XCTAssertEqual(
            ClipItem.previewCaption(title: "Image 800×600", bytes: 1024 * 120, sourceApp: "Safari"),
            "Image 800×600  ·  120 KB  ·  Safari"
        )
        XCTAssertEqual(ClipItem.previewCaption(title: "Image", bytes: 0, sourceApp: nil), "Image")
        XCTAssertEqual(ClipItem.previewCaption(title: "Image", bytes: nil, sourceApp: ""), "Image")
    }
}
