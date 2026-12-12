import AppKit
import XCTest
@testable import PasteSlipCore

final class ImageTextTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// The fixtures deliberately have no text in their labels or metadata.
    /// Vision must recognize the rendered pixels for a search to succeed.
    private func png(_ lines: [(String, Int)], height: Int = 200) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 920, pixelsHigh: height,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 920, height: height)).fill()
        for (text, top) in lines {
            (text as NSString).draw(at: NSPoint(x: 28, y: height - top - 48),
                                    withAttributes: [.font: NSFont.systemFont(ofSize: 38), .foregroundColor: NSColor.black])
        }
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testMissingHyphenMatchesOnlyACompleteOCRCodeAndReturnsOriginalLine() {
        let code = ImageTextQuery("E-409")
        let raw = "Release report\nError: E409.\nTry again."
        XCTAssertTrue(code.matches(normalizedText: ImageTextIndex.searchKey(raw)))
        XCTAssertEqual(code.matchingLine(in: raw), "Error: E409.")
        for other in ["de409", "e4092", "e409a", "log_e409", "e 409", "e_409"] {
            XCTAssertFalse(code.matches(normalizedText: other), other)
        }
        XCTAssertFalse(ImageTextQuery("check-in").matches(normalizedText: "checkin"))
        XCTAssertFalse(ImageTextQuery("2026-12").matches(normalizedText: "202612"))
        XCTAssertFalse(ImageTextQuery("release-409").matches(normalizedText: "release409"))
        XCTAssertTrue(ImageTextQuery("build failed").matches(normalizedText: "the build failed today"))
    }

    func testRealVisionBackfillsHistoryFindsTextAcrossLinesAndKeepsOCRInMemory() throws {
        let before = HistoryStore(directory: directory)
        let fixture = try png([("Mercer Studio", 24), ("Invoice 817", 1750), ("Friday handoff", 3020)], height: 3280)
        let item = before.add(.image(data: fixture, label: "Screenshot"))
        let store = HistoryStore(directory: directory)
        store.load()
        XCTAssertTrue(store.search("handoff").isEmpty)
        let indexed = expectation(description: "Index stored screenshot using Vision")
        store.startImageTextRecognition { id in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(id, item.id)
            indexed.fulfill()
        }
        wait(for: [indexed], timeout: 45)
        XCTAssertEqual(store.imageTextStatus(for: item.id), .ready)
        let text = try XCTUnwrap(store.recognizedText(for: item.id))
        XCTAssertEqual(text.components(separatedBy: "Invoice").count, 2, "A line at a band boundary appears once")
        XCTAssertTrue(text.contains("Mercer Studio"))
        XCTAssertTrue(text.contains("Friday handoff"))
        XCTAssertEqual(store.search("817 FRIDAY").map(\.id), [item.id])
        store.save()
        let snapshot = try String(contentsOf: directory.appendingPathComponent("history.json"), encoding: .utf8)
        XCTAssertFalse(snapshot.contains("Mercer"))
        XCTAssertFalse(snapshot.contains("Invoice"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["history.json", "images"])
        let relaunched = HistoryStore(directory: directory)
        relaunched.load()
        XCTAssertNil(relaunched.recognizedText(for: item.id))
    }

    func testRetainingAnImageInACombinedClipDoesNotRetainTheOriginalOCR() throws {
        let store = HistoryStore(directory: directory)
        let bytes = try png([("Private booking", 32)])
        let original = store.add(.image(data: bytes, label: "Ticket"))
        let caption = store.add(.text("Meeting point"))
        let ready = expectation(description: "Only the original image gets an OCR entry")
        store.startImageTextRecognition { id in
            XCTAssertEqual(id, original.id)
            ready.fulfill()
        }
        wait(for: [ready], timeout: 45)
        XCTAssertEqual(store.search("Private booking").map(\.id), [original.id])
        let combined = try store.clipTogether([caption, original])
        store.togglePin(combined.id)
        store.clearUnpinned()
        XCTAssertEqual(store.imageTextStatus(for: original.id), .unavailable)
        XCTAssertEqual(store.imageTextStatus(for: combined.id), .unavailable)
        XCTAssertTrue(store.search("Private booking").isEmpty)
        XCTAssertEqual(store.imageData(for: try XCTUnwrap(combined.parts?.last)), bytes)
        let json = try String(contentsOf: directory.appendingPathComponent("history.json"), encoding: .utf8)
        XCTAssertFalse(json.contains("Private booking"))
        XCTAssertEqual(combined.text, caption.text)
    }

    func testClearedOrEvictedRequestsCannotRepopulateTheIndex() throws {
        let store = HistoryStore(directory: directory, maxItems: 1)
        let done = expectation(description: "Only the retained image publishes its result")
        var updates: [UUID] = []
        store.startImageTextRecognition { id in updates.append(id); done.fulfill() }
        let first = store.add(.image(data: try png([("Private draft", 25)]), label: "First"))
        let second = store.add(.image(data: try png([("Discarded", 25)]), label: "Second"))
        XCTAssertEqual(store.imageTextStatus(for: first.id), .unavailable)
        store.clearAll()
        let survivor = store.add(.image(data: try png([("Meeting notes", 25)]), label: "Last"))
        wait(for: [done], timeout: 45)
        XCTAssertEqual(updates, [survivor.id])
        XCTAssertNil(store.recognizedText(for: first.id))
        XCTAssertNil(store.recognizedText(for: second.id))
        XCTAssertEqual(store.search("meeting").map(\.id), [survivor.id])
        store.delete(survivor.id)
        XCTAssertEqual(store.imageTextStatus(for: survivor.id), .unavailable)
        XCTAssertTrue(store.search("meeting").isEmpty)
    }

    func testEditedScreenshotPreservesOldestOriginalAndIndexesOnlyExportedPixels() throws {
        let store = HistoryStore(directory: directory, maxItems: 2)
        let original = store.add(.image(data: try png([("Hidden account", 30)]), label: "Original"))
        let evicted = store.add(.text("Newer unpinned item"))
        let done = expectation(description: "Index both versions separately")
        done.expectedFulfillmentCount = 2
        store.startImageTextRecognition { _ in done.fulfill() }
        let edited = try store.addEditedImage(png([]), original: original.id)
        wait(for: [done], timeout: 45)
        XCTAssertEqual(edited.label, "Edited screenshot")
        XCTAssertNotEqual(edited.id, original.id)
        XCTAssertFalse(store.items.contains { $0.id == evicted.id })
        XCTAssertEqual(store.search("hidden account").map(\.id), [original.id])
        XCTAssertEqual(store.imageTextStatus(for: edited.id), .noText)
        XCTAssertNil(store.recognizedText(for: edited.id))
        let reloaded = HistoryStore(directory: directory, maxItems: 2)
        reloaded.load()
        XCTAssertEqual(reloaded.items.map(\.id), [edited.id, original.id])
    }

    func testEditFailureRollsBackNewPNGAndPreservesOriginal() throws {
        let store = HistoryStore(directory: directory, maxItems: 2)
        let fixture = try png([("Original", 25)])
        let original = store.add(.image(data: fixture, label: "Original"))
        let originalFiles = try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path)
        let snapshot = directory.appendingPathComponent("history.json")
        // A directory at the destination makes atomic snapshot replacement fail
        // after the edited PNG has been written, even when running as root.
        try FileManager.default.removeItem(at: snapshot)
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.addEditedImage(png([]), original: original.id))
        XCTAssertEqual(store.items.map(\.id), [original.id])
        XCTAssertEqual(store.imageData(for: original), fixture)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path), originalFiles)
    }

    func testRejectsMissingSourceOrInvalidExportAndReportsUnreadableImage() throws {
        let store = HistoryStore(directory: directory)
        let done = expectation(description: "Invalid stored image marked unavailable for recognition")
        store.startImageTextRecognition { _ in done.fulfill() }
        let invalid = store.add(.image(data: Data([1, 2, 3]), label: "Unreadable"))
        wait(for: [done], timeout: 15)
        XCTAssertEqual(store.imageTextStatus(for: invalid.id), .failed)
        let valid = try png([])
        XCTAssertThrowsError(try store.addEditedImage(valid, original: UUID()))
        XCTAssertThrowsError(try store.addEditedImage(Data([5, 6]), original: invalid.id))
        XCTAssertEqual(store.items.count, 1)
    }
}
