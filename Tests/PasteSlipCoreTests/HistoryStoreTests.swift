import XCTest
@testable import PasteSlipCore

final class HistoryStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasteslip-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    private func makeStore(maxItems: Int = 500) -> HistoryStore {
        HistoryStore(directory: tempDir, maxItems: maxItems)
    }

    // MARK: - Add / dedup / ordering

    func testAddPutsNewestFirst() {
        let store = makeStore()
        store.add(.text("first"), at: Date(timeIntervalSince1970: 1))
        store.add(.text("second"), at: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(store.items.map(\.text), ["second", "first"])
    }

    func testAddDeduplicatesAndMovesToTop() {
        let store = makeStore()
        store.add(.text("a"), at: Date(timeIntervalSince1970: 1))
        store.add(.text("b"), at: Date(timeIntervalSince1970: 2))
        store.add(.text("a"), at: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.first?.text, "a")
    }

    func testDedupPreservesPinState() {
        let store = makeStore()
        let item = store.add(.text("keep me"), at: Date(timeIntervalSince1970: 1))
        store.togglePin(item.id)
        store.add(.text("keep me"), at: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(store.items.count, 1)
        XCTAssertTrue(store.items[0].pinned)
    }

    func testTouchMovesItemToTop() {
        let store = makeStore()
        let first = store.add(.text("one"), at: Date(timeIntervalSince1970: 1))
        store.add(.text("two"), at: Date(timeIntervalSince1970: 2))
        store.touch(first.id, at: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(store.items.first?.text, "one")
    }

    func testPinnedItemsSortBelowUnpinned() {
        let store = makeStore()
        store.add(.text("old"), at: Date(timeIntervalSince1970: 1))
        store.add(.text("new"), at: Date(timeIntervalSince1970: 2))
        let old = store.items.first { $0.text == "old" }!
        store.togglePin(old.id)
        // Two-pane layout: history on top, pins below the divider.
        XCTAssertEqual(store.items.map(\.text), ["new", "old"])
    }

    func testPinnedSectionKeepsPinOrder() {
        let store = makeStore()
        store.add(.text("a"), at: Date(timeIntervalSince1970: 1))
        store.add(.text("b"), at: Date(timeIntervalSince1970: 2))
        let a = store.items.first { $0.text == "a" }!
        let b = store.items.first { $0.text == "b" }!
        store.togglePin(b.id, at: Date(timeIntervalSince1970: 10))
        store.togglePin(a.id, at: Date(timeIntervalSince1970: 11))
        // Oldest pin first within the pinned section.
        XCTAssertEqual(store.items.map(\.text), ["b", "a"])
    }

    // MARK: - Pin shortcut letters

    func testPinAssignsShortcutLetterAndUnpinClearsIt() {
        let store = makeStore()
        let item = store.add(.text("pin me"))
        store.togglePin(item.id)
        let letter = store.items[0].shortcutLetter
        XCTAssertNotNil(letter)
        XCTAssertTrue(HistoryStore.shortcutLetterPool.contains(letter!))
        XCTAssertEqual(store.item(withShortcutLetter: letter!)?.id, item.id)
        store.togglePin(item.id)
        XCTAssertNil(store.items[0].shortcutLetter)
    }

    func testCustomPinLetterPersistsAndRejectsConflicts() {
        let store = makeStore()
        let first = store.add(.text("first"))
        let second = store.add(.text("second"))
        store.togglePin(first.id)
        XCTAssertTrue(store.setShortcutLetter("M", for: first.id))
        XCTAssertFalse(store.setShortcutLetter("B", for: second.id))
        store.togglePin(second.id)
        XCTAssertFalse(store.setShortcutLetter("M", for: second.id))
        XCTAssertFalse(store.setShortcutLetter("q", for: first.id))
        XCTAssertFalse(store.setShortcutLetter("ab", for: first.id))
        let reloaded = makeStore()
        reloaded.load()
        XCTAssertEqual(reloaded.item(withShortcutLetter: "m")?.id, first.id)
        XCTAssertEqual(reloaded.items.compactMap(\.shortcutLetter).count, 2)
    }

    func testShortcutLettersAreUniqueAndNeverReserved() {
        let store = makeStore()
        for i in 0..<24 {
            let item = store.add(.text("item\(i)"), at: Date(timeIntervalSince1970: TimeInterval(i)))
            store.togglePin(item.id)
        }
        let letters = store.items.compactMap(\.shortcutLetter)
        XCTAssertEqual(letters.count, Set(letters).count, "letters must be unique")
        XCTAssertFalse(letters.contains("c"), "⇧⌘C is the popup hotkey")
        XCTAssertFalse(letters.contains("q"), "⇧⌘Q is the system logout shortcut")
    }

    // MARK: - Trim

    func testTrimDropsOldestUnpinned() {
        let store = makeStore(maxItems: 3)
        for i in 1...5 {
            store.add(.text("item\(i)"), at: Date(timeIntervalSince1970: TimeInterval(i)))
        }
        XCTAssertEqual(store.items.map(\.text), ["item5", "item4", "item3"])
    }

    func testTrimNeverDropsPinned() {
        let store = makeStore(maxItems: 2)
        let first = store.add(.text("pin me"), at: Date(timeIntervalSince1970: 1))
        store.togglePin(first.id)
        for i in 2...6 {
            store.add(.text("item\(i)"), at: Date(timeIntervalSince1970: TimeInterval(i)))
        }
        // 500-style TOTAL cap: 2 total = 1 pinned + the newest unpinned.
        XCTAssertTrue(store.items.contains { $0.text == "pin me" })
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.filter { !$0.pinned }.map(\.text), ["item6"])
    }

    func testCaptureKeepsWorkingWhenPinsFillTheCap() {
        let store = makeStore(maxItems: 2)
        for i in 1...2 {
            let item = store.add(.text("pin\(i)"), at: Date(timeIntervalSince1970: TimeInterval(i)))
            store.togglePin(item.id)
        }
        // Pins alone reach the cap; a fresh copy must still be recorded.
        store.add(.text("fresh"), at: Date(timeIntervalSince1970: 10))
        XCTAssertTrue(store.items.contains { $0.text == "fresh" })
        store.add(.text("fresher"), at: Date(timeIntervalSince1970: 11))
        XCTAssertTrue(store.items.contains { $0.text == "fresher" })
        XCTAssertFalse(store.items.contains { $0.text == "fresh" }, "only the newest unpinned survives")
    }

    func testTrimCapsTotalIncludingPinned() {
        let store = makeStore(maxItems: 3)
        let a = store.add(.text("pin a"), at: Date(timeIntervalSince1970: 1))
        let b = store.add(.text("pin b"), at: Date(timeIntervalSince1970: 2))
        store.togglePin(a.id)
        store.togglePin(b.id)
        for i in 3...7 {
            store.add(.text("item\(i)"), at: Date(timeIntervalSince1970: TimeInterval(i)))
        }
        XCTAssertEqual(store.items.count, 3)
        XCTAssertEqual(store.items.filter(\.pinned).count, 2)
        XCTAssertEqual(store.items.filter { !$0.pinned }.map(\.text), ["item7"])
    }

    func testLoweringMaxItemsTrimsImmediately() {
        let store = makeStore(maxItems: 10)
        for i in 1...10 {
            store.add(.text("item\(i)"), at: Date(timeIntervalSince1970: TimeInterval(i)))
        }
        store.maxItems = 3
        XCTAssertEqual(store.items.count, 3)
    }

    // MARK: - Delete / clear

    func testDeleteRemovesItemAndImageFile() {
        let store = makeStore()
        let data = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let item = store.add(.image(data: data, label: "Image 1×1"))
        let url = store.imageURL(for: item)!
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        store.delete(item.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(store.items.isEmpty)
    }

    func testClearUnpinnedKeepsPinned() {
        let store = makeStore()
        let keep = store.add(.text("keep"))
        store.add(.text("drop"))
        store.togglePin(keep.id)
        store.clearUnpinned()
        XCTAssertEqual(store.items.map(\.text), ["keep"])
    }

    func testClearAllRemovesEverythingIncludingImages() {
        let store = makeStore()
        let item = store.add(.image(data: Data([1, 2, 3]), label: "Image"))
        let url = store.imageURL(for: item)!
        store.add(.text("text"))
        store.clearAll()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - Search

    func testEmptyQueryReturnsAll() {
        let store = makeStore()
        store.add(.text("alpha"))
        store.add(.text("beta"))
        XCTAssertEqual(store.search("").count, 2)
        XCTAssertEqual(store.search("   ").count, 2)
    }

    func testSearchIsCaseInsensitive() {
        let store = makeStore()
        store.add(.text("Hello World"))
        XCTAssertEqual(store.search("hello w").count, 1)
    }

    func testSubstringRanksAboveFuzzy() {
        let store = makeStore()
        store.add(.text("frobnicate"), at: Date(timeIntervalSince1970: 2))
        store.add(.text("f r o b"), at: Date(timeIntervalSince1970: 1))
        // "frob" is a substring of the first, only a subsequence of the second.
        let results = store.search("frob")
        XCTAssertEqual(results.map(\.text), ["frobnicate", "f r o b"])
    }

    func testFuzzySubsequenceMatches() {
        let store = makeStore()
        store.add(.text("foo bar baz"))
        XCTAssertEqual(store.search("fbz").count, 1)
        XCTAssertEqual(store.search("xyz").count, 0)
    }

    func testSearchMatchesSourceApp() {
        let store = makeStore()
        store.add(.text("some snippet"), sourceApp: "Safari")
        XCTAssertEqual(store.search("safari").count, 1)
    }

    // MARK: - Persistence

    func testPersistenceRoundtrip() {
        let store = makeStore()
        store.add(.text("persist me"), sourceApp: "TestApp", at: Date(timeIntervalSince1970: 1))
        let image = store.add(.image(data: Data([9, 9, 9]), label: "Image 2×2"), at: Date(timeIntervalSince1970: 2))
        store.togglePin(image.id)
        let letter = store.items.last?.shortcutLetter

        let reloaded = makeStore()
        reloaded.load()
        XCTAssertEqual(reloaded.items.count, 2)
        XCTAssertEqual(reloaded.items.map(\.contentHash), store.items.map(\.contentHash))
        // Pinned image sits below the unpinned text item.
        XCTAssertEqual(reloaded.items[0].text, "persist me")
        XCTAssertTrue(reloaded.items[1].pinned)
        XCTAssertEqual(reloaded.items[1].shortcutLetter, letter)
        XCTAssertEqual(reloaded.imageData(for: reloaded.items[1]), Data([9, 9, 9]))
    }

    func testLoadBackfillsShortcutLetterForLegacyPinnedItems() throws {
        // A v1.0 history.json: pinned item saved before shortcut letters existed.
        let legacy = """
        {"version":1,"items":[{"byteSize":10,"contentHash":"legacyhash","createdAt":"2026-01-01T00:00:00Z","id":"11111111-2222-3333-4444-555555555555","kind":"text","lastUsedAt":"2026-01-01T00:00:00Z","pinned":true,"pinnedAt":"2026-01-01T00:00:00Z","text":"legacy pin"}]}
        """
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try legacy.write(to: tempDir.appendingPathComponent("history.json"), atomically: true, encoding: .utf8)

        let store = makeStore()
        store.load()
        XCTAssertEqual(store.items.count, 1)
        XCTAssertNotNil(store.items[0].shortcutLetter)
    }

    func testLoadDropsImagesWithMissingFiles() {
        let store = makeStore()
        let item = store.add(.image(data: Data([1]), label: "Image"))
        try? FileManager.default.removeItem(at: store.imageURL(for: item)!)

        let reloaded = makeStore()
        reloaded.load()
        XCTAssertTrue(reloaded.items.isEmpty)
    }

    // MARK: - Ignore rules

    func testShouldIgnoreConcealedAndTransient() {
        XCTAssertTrue(HistoryStore.shouldIgnore(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        XCTAssertTrue(HistoryStore.shouldIgnore(types: ["org.nspasteboard.TransientType"]))
        XCTAssertFalse(HistoryStore.shouldIgnore(types: ["public.utf8-plain-text", "public.rtf"]))
    }

    // MARK: - ClipItem helpers

    func testPreviewCollapsesWhitespace() {
        let item = ClipItem(kind: .text, text: "  line one\n\n   line two\t\ttabs  ",
                            contentHash: "x")
        XCTAssertEqual(item.preview, "line one line two tabs")
    }

    func testPreviewTruncatesLongText() {
        let item = ClipItem(kind: .text, text: String(repeating: "a", count: 500), contentHash: "x")
        XCTAssertEqual(item.preview.count, 201) // 200 chars + ellipsis
        XCTAssertTrue(item.preview.hasSuffix("…"))
    }

    func testFilePreviewSingleAndMultiple() {
        let single = ClipItem(kind: .file, text: NSHomeDirectory() + "/Desktop/test.png", contentHash: "x")
        XCTAssertTrue(single.preview.contains("Desktop/test.png"))

        let multi = ClipItem(kind: .file, text: "/a/one.txt\n/b/two.txt", contentHash: "y")
        XCTAssertEqual(multi.preview, "2 files: one.txt, two.txt")
    }

    func testContentHashesDifferByKind() {
        // A file whose path equals some copied text must not dedupe together.
        XCTAssertNotEqual(ClipContent.text("/a/b").contentHash,
                          ClipContent.file(paths: ["/a/b"]).contentHash)
    }

    func testSubsequenceHelper() {
        XCTAssertTrue(HistoryStore.isSubsequence("abc", of: "a1b2c3"))
        XCTAssertFalse(HistoryStore.isSubsequence("abc", of: "acb"))
        XCTAssertTrue(HistoryStore.isSubsequence("", of: "anything"))
    }
}
