import CoreGraphics
import XCTest
@testable import PasteSlipCore

final class CombinedClipTests: XCTestCase {
    private var directory: URL!
    private var store: HistoryStore!
    private var history: URL { directory.appendingPathComponent("history.json") }

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = HistoryStore(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func image(_ width: Int = 3) throws -> ClipItem {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bytes = try XCTUnwrap(ClipboardImage.encodePNG(try XCTUnwrap(context.makeImage())))
        return store.add(.image(data: bytes, label: "Private caption"), sourceApp: "Private app")
    }

    private func reload() {
        store = HistoryStore(directory: directory, maxItems: store.maxItems)
        store.load()
    }

    func testCombinesInSelectionOrderWithoutChangingSourcesAndSearchesAcrossParts() throws {
        var first = store.add(.text("Check in"), sourceApp: "Private app")
        let second = store.add(.text("at 8"))
        store.togglePin(first.id)
        let before = store.items
        first.text = "A stale caller's edit"
        let combined = try store.clipTogether([first, second])
        XCTAssertEqual(store.items, [combined] + before)
        XCTAssertEqual(combined.kind, .combined)
        XCTAssertEqual(combined.flattened.map(\.id), [first.id, second.id])
        XCTAssertEqual(combined.text, "Check in\nat 8")
        XCTAssertEqual(combined.byteSize, combined.text.utf8.count)
        XCTAssertTrue(combined.preview.contains("Check in"))
        XCTAssertEqual(combined.label, "2 clips")
        XCTAssertTrue(combined.flattened.allSatisfy {
            $0.parts == nil && $0.sourceApp == nil && !$0.pinned && $0.pinnedAt == nil && $0.shortcutLetter == nil
        })
        XCTAssertEqual(store.search("in AT 8").map(\.id), [combined.id])
        XCTAssertEqual(store.search("Private app").map(\.id), [first.id])
        XCTAssertEqual(second.flattened, [second])
        reload()
        XCTAssertEqual(store.items.first?.id, combined.id)
        XCTAssertEqual(store.items.first?.flattened.map(\.text), ["Check in", "at 8"])
    }

    func testReusingCombinedClipsFlattensWithoutReorderingOrErasingRepeatedContent() throws {
        let a = store.add(.text("A"))
        let b = store.add(.text("B"))
        let c = store.add(.text("C"))
        let ab = try store.clipTogether([a, b])
        let bc = try store.clipTogether([b, c])
        let joined = try store.clipTogether([ab, bc])
        XCTAssertEqual(joined.flattened.map(\.text), ["A", "B", "B", "C"])
        XCTAssertTrue(joined.flattened.allSatisfy { $0.parts == nil })
        let abc = try store.clipTogether([ab, c])
        XCTAssertEqual(try store.clipTogether([a, bc]).id, abc.id)
        XCTAssertNotEqual(try store.clipTogether([c, ab]).id, abc.id)
        let alsoBC = store.add(.text("B\nC"))
        let other = try store.clipTogether([a, alsoBC])
        XCTAssertEqual(other.text, abc.text)
        XCTAssertNotEqual(other.id, abc.id)
        XCTAssertEqual(try store.clipTogether([a, b, c]).id, abc.id)
        XCTAssertEqual(store.items.first?.id, abc.id)
        store.togglePin(abc.id)
        let shortcut = store.items.last?.shortcutLetter
        let reused = try store.clipTogether([a, b, c])
        XCTAssertTrue(reused.pinned)
        XCTAssertEqual(reused.shortcutLetter, shortcut)
        XCTAssertEqual(store.items.filter { $0.id == abc.id }.count, 1)
    }

    func testFilesPreserveEveryPathAndCannotMixWithTextOrImages() throws {
        let files = store.add(.file(paths: ["/tmp/a", "/tmp/b"]))
        let other = store.add(.file(paths: ["/tmp/c"]))
        let combined = try store.clipTogether([other, files])
        XCTAssertEqual(combined.kind, .combined)
        XCTAssertEqual(combined.flattened.map(\.kind), [.file, .file])
        XCTAssertEqual(combined.text, "/tmp/c\n/tmp/a\n/tmp/b")
        XCTAssertEqual(combined.byteSize, combined.text.utf8.count)
        let text = store.add(.text("/tmp/c"))
        let picture = try image()
        let before = store.items
        XCTAssertThrowsError(try store.clipTogether([files, text]))
        XCTAssertThrowsError(try store.clipTogether([text, combined]))
        XCTAssertThrowsError(try store.clipTogether([combined, picture]))
        XCTAssertEqual(store.items, before)
        reload()
        XCTAssertEqual(store.items.first { $0.id == combined.id }?.flattened.map(\.id), [other.id, files.id])
    }

    func testRejectsEmptyDuplicateDeletedInvalidAndMissingSources() throws {
        let a = store.add(.text("a"))
        let deleted = store.add(.text("gone"))
        store.delete(deleted.id)
        let invalid = store.add(.image(data: Data([1, 2, 3]), label: "Broken"))
        let picture = try image()
        try FileManager.default.removeItem(at: try XCTUnwrap(store.imageURL(for: picture)))
        let before = store.items
        for selection in [[], [a], [a, a], [a, deleted], [a, invalid], [picture, a]] {
            XCTAssertThrowsError(try store.clipTogether(selection))
        }
        XCTAssertEqual(store.items, before)
    }

    func testLimitIncludesUTF8TextPathBytesAndTheNewline() throws {
        let value = String(repeating: "é", count: (ClipItem.maxCombinedBytes - 2) / 2)
        let short = store.add(.text("ok"))
        let long = store.add(.text(value))
        XCTAssertEqual(short.byteSize + long.byteSize, ClipItem.maxCombinedBytes)
        XCTAssertThrowsError(try store.clipTogether([short, long]))
        store.clearAll()
        let path = store.add(.file(paths: ["/a"]))
        let largePath = store.add(.file(paths: ["/" + value]))
        XCTAssertThrowsError(try store.clipTogether([path, largePath]))
        XCTAssertEqual(store.items.count, 2)
    }

    func testIncompleteGroupIsRemovedAsAUnitAndOnlyOrphanedStoreImagesAreCleanedUp() throws {
        let photo = try image()
        let keep = try image(4)
        let note = store.add(.text("Keep this"))
        let group = try store.clipTogether([photo, keep, note])
        try FileManager.default.removeItem(at: try XCTUnwrap(store.imageURL(for: photo)))
        let orphan = store.imagesDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let extra = store.imagesDirectory.appendingPathComponent("unrelated.png")
        let symlink = store.imagesDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try Data([1]).write(to: orphan)
        try Data([2]).write(to: extra)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: extra)
        reload()
        XCTAssertEqual(store.items.map(\.id), [note.id, keep.id])
        XCTAssertFalse(store.items.contains { $0.id == group.id })
        XCTAssertNotNil(store.imageData(for: keep))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertEqual(try Data(contentsOf: symlink), Data([2]))
        var injected = photo
        injected.imageFilename = symlink.lastPathComponent
        XCTAssertNil(store.imageData(for: injected))
        injected.imageFilename = "../unrelated.png"
        XCTAssertNil(store.imageURL(for: injected))
    }

    func testUnrecognizedSnapshotCannotTriggerImageCleanup() throws {
        let picture = try image()
        let data = try XCTUnwrap(store.imageData(for: picture))
        for invalid in ["{", #"{"version":42,"items":[]}"#] {
            try invalid.write(to: history, atomically: true, encoding: .utf8)
            reload()
            XCTAssertEqual(store.imageData(for: picture), data)
        }
    }

    func testMalformedNestedAndMixedGroupsDoNotRemoveOtherRows() throws {
        struct Snapshot: Encodable {
            let version = 1
            let items: [ClipItem]
        }
        let a = store.add(.text("aa"))
        let b = store.add(.text("bb"))
        let file = store.add(.file(paths: ["/b"]))
        let combined = try store.clipTogether([a, b])
        let empty = ClipItem(kind: .combined, text: "", contentHash: "empty", parts: [])
        let nested = ClipItem(kind: .combined, text: "aa\nbb\naa", contentHash: "nested",
                              byteSize: 8, parts: [combined, a])
        let mixed = ClipItem(kind: .combined, text: "aa\n/b", contentHash: "mixed",
                             byteSize: 5, parts: [a, file])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(Snapshot(items: [empty, nested, mixed, combined, a])).write(to: history)
        reload()
        XCTAssertEqual(store.items.map(\.id), [combined.id, a.id])
    }

    func testSharedImageLivesUntilTheLastOwnerIsDeletedAcrossReloadAndClear() throws {
        let picture = try image()
        let png = try XCTUnwrap(store.imageData(for: picture))
        let url = try XCTUnwrap(store.imageURL(for: picture))
        let note = store.add(.text("Meeting point"))
        let first = try store.clipTogether([note, picture])
        let second = try store.clipTogether([picture, note])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path),
                       [url.lastPathComponent])
        store.togglePin(first.id)
        store.togglePin(second.id)
        store.clearUnpinned()
        reload()
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.map(\.kind), [.combined, .combined])
        XCTAssertTrue(store.items.allSatisfy(\.pinned))
        let json = try String(contentsOf: history, encoding: .utf8)
        XCTAssertFalse(json.contains("Private app"))
        XCTAssertFalse(json.contains("Private caption"))
        store.delete(first.id)
        let savedImage = try XCTUnwrap(store.items.first?.flattened.first)
        XCTAssertEqual(store.imageData(for: savedImage), png)
        store.clearAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testDeletingGroupLeavesOriginalAndEvictingOriginalLeavesGroup() throws {
        let picture = try image()
        let note = store.add(.text("Note"))
        let png = try XCTUnwrap(store.imageData(for: picture))
        let first = try store.clipTogether([picture, note])
        store.delete(first.id)
        XCTAssertEqual(store.imageData(for: picture), png)
        let replacement = try store.clipTogether([picture, note])
        store.maxItems = 1
        reload()
        XCTAssertEqual(store.items.map(\.id), [replacement.id])
        XCTAssertEqual(store.imageData(for: try XCTUnwrap(store.items.first?.flattened.first)), png)
        store.add(.text("Newest"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path).isEmpty)
    }

    func testDoesNotEvictSelectedOriginalsWhenAtCapacity() throws {
        store.maxItems = 2
        let a = store.add(.text("a"))
        let b = store.add(.text("b"))
        let before = store.items
        XCTAssertThrowsError(try store.clipTogether([a, b]))
        XCTAssertEqual(store.items, before)
        store.maxItems = 3
        let unrelated = store.add(.text("newer unrelated clip"))
        let result = try store.clipTogether([a, b])
        XCTAssertEqual(store.items, [result] + before)
        XCTAssertFalse(store.items.contains { $0.id == unrelated.id })
    }

    func testReselectAcrossSearchesMovesClipLast() throws {
        let note = store.add(.text("Meet at the gates"))
        let platform = store.add(.text("Platform 14"))
        let seat = store.add(.text("Seat 12A"))
        var selection = ClipSelection()
        for query in ["platform", "gates", "12A", "platform", "platform"] {
            let item = try XCTUnwrap(store.search(query).first)
            selection.toggle(item.id)
            selection.retainExisting(in: store.items)
        }
        let result = try store.clipTogether(selection.items(in: store.items))
        XCTAssertEqual(result.flattened.map(\.id), [note.id, seat.id, platform.id])
    }

    func testFailedDeletionPreservesGroupAndSharedImage() throws {
        let picture = try image()
        let note = store.add(.text("Note"))
        let combined = try store.clipTogether([picture, note])
        let before = store.items
        let png = try XCTUnwrap(store.imageData(for: picture))
        try FileManager.default.removeItem(at: history)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: false)
        XCTAssertFalse(store.delete(combined.id))
        XCTAssertFalse(store.clearUnpinned())
        XCTAssertFalse(store.clearAll())
        XCTAssertEqual(store.items, before)
        XCTAssertEqual(store.imageData(for: picture), png)
    }

    func testFailedSnapshotRollsBackCreationEvictionAndDeduplication() throws {
        let picture = try image()
        let png = try XCTUnwrap(store.imageData(for: picture))
        let a = store.add(.text("a"))
        let b = store.add(.text("b"))
        let group = try store.clipTogether([a, b])
        let c = store.add(.text("c"))
        store.maxItems = 5
        let before = store.items
        // A directory cannot be atomically replaced by a file, even as root.
        try FileManager.default.removeItem(at: history)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.clipTogether([a, c]))
        XCTAssertThrowsError(try store.clipTogether([a, b]))
        XCTAssertEqual(store.items, before)
        XCTAssertEqual(store.items[1].id, group.id)
        XCTAssertEqual(store.imageData(for: picture), png)
    }

    func testOldDecoderCanReadEveryRowWithOnlyExplicitTextOrPathsAsFallback() throws {
        struct LegacyHistory: Decodable {
            struct Row: Decodable {
                enum Kind: String, Decodable { case image, text, file }
                let id: UUID
                let kind: Kind
                let text: String
                let contentHash: String
                let createdAt: Date
                let lastUsedAt: Date
                let pinned: Bool
                let byteSize: Int
            }
            let version: Int
            let items: [Row]
        }
        let photo = try image()
        let other = try image(4)
        let text = store.add(.text("Visible"))
        let one = store.add(.file(paths: ["/tmp/one"]))
        let two = store.add(.file(paths: ["/tmp/two"]))
        let mixed = try store.clipTogether([text, photo])
        let images = try store.clipTogether([photo, other])
        let files = try store.clipTogether([one, two])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(LegacyHistory.self, from: Data(contentsOf: history))
        XCTAssertEqual(old.version, 1)
        XCTAssertEqual(old.items.map(\.id), store.items.map(\.id))
        XCTAssertEqual(old.items.first { $0.id == mixed.id }?.text, "Visible")
        XCTAssertEqual(old.items.first { $0.id == images.id }?.text, "")
        XCTAssertEqual(old.items.first { $0.id == files.id }?.kind, .file)
        XCTAssertEqual(old.items.first { $0.id == files.id }?.text, "/tmp/one\n/tmp/two")
        reload()
        XCTAssertEqual(store.items.prefix(3).map(\.kind), [.combined, .combined, .combined])
    }
}
