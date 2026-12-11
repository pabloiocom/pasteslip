import XCTest
@testable import PasteSlipCore

/// The pinned strip owns the last third of the popup. These pin down what
/// "a third" means at every content size.
final class PopupLayoutTests: XCTestCase {
    private let header: CGFloat = 46
    private let divider: CGFloat = 18
    private let chrome: CGFloat = 8
    private let row: CGFloat = 28

    private func panes(history: CGFloat, pins: CGFloat, max: CGFloat = 800) -> PopupLayout.Panes {
        PopupLayout.panes(
            historyContent: history,
            pinContent: pins,
            headerHeight: header,
            dividerHeight: divider,
            chrome: chrome,
            minRow: row,
            maxPanelHeight: max
        )
    }

    func testFilteringFromHistoryAndPinsToOneImageShrinksToItsRow() {
        let expanded = panes(history: PopupLayout.insetTableHeight(rowHeights: [28, 28, 56, 28]),
                             pins: PopupLayout.insetTableHeight(rowHeights: [28]))
        let filtered = panes(history: PopupLayout.insetTableHeight(rowHeights: [56]),
                             pins: PopupLayout.insetTableHeight(rowHeights: []))
        XCTAssertLessThan(filtered.panelHeight, expanded.panelHeight)
        XCTAssertEqual(filtered.panelHeight, header + 56 + 20 + chrome)
        XCTAssertEqual(filtered.pinHeight, 0)
    }

    func testNoPinsMeansNoStrip() {
        let panes = panes(history: 300, pins: 0)
        XCTAssertEqual(panes.pinHeight, 0)
        XCTAssertEqual(panes.historyHeight, 300)
        XCTAssertEqual(panes.panelHeight, header + 300 + chrome)
    }

    func testPinsOnlyStartDirectlyUnderHeader() {
        for pinContent: CGFloat in [28, 2000] {
            let panes = panes(history: 0, pins: pinContent)
            XCTAssertEqual(panes.historyHeight, 0)
            XCTAssertEqual(panes.pinHeight, panes.listHeight)
            XCTAssertEqual(panes.panelHeight, min(800, header + divider + pinContent + chrome))
        }
    }

    func testEverythingFitsSoNeitherPaneScrolls() {
        let panes = panes(history: 200, pins: 100)
        XCTAssertEqual(panes.panelHeight, header + 200 + 100 + divider + chrome)
        XCTAssertEqual(panes.pinHeight, 100 + divider, "pins take only what they need")
        XCTAssertEqual(panes.historyHeight, 200)
        XCTAssertEqual(panes.historyHeight + panes.pinHeight, panes.listHeight)
    }

    func testBothOverflowSoPinsGetExactlyTheLastThird() {
        let panes = panes(history: 1000, pins: 500, max: 600)
        XCTAssertEqual(panes.panelHeight, 600)
        XCTAssertEqual(panes.listHeight, 600 - header - chrome)
        XCTAssertEqual(panes.pinHeight, panes.listHeight / 3, accuracy: 0.001)
        XCTAssertEqual(panes.historyHeight, panes.listHeight * 2 / 3, accuracy: 0.001)
    }

    func testPinsGrowIntoSpaceTheHistoryIsNotUsing() {
        // Two history rows, a wall of pins: the third is a floor, not a ceiling.
        let panes = panes(history: 2 * 28, pins: 900, max: 600)
        XCTAssertEqual(panes.historyHeight, 56)
        XCTAssertEqual(panes.pinHeight, panes.listHeight - 56)
        XCTAssertGreaterThan(panes.pinHeight, panes.listHeight / 3)
    }

    func testHistoryKeepsAtLeastOneVisibleRow() {
        let panes = panes(history: 28, pins: 5000, max: 400)
        XCTAssertEqual(panes.historyHeight, row)
        XCTAssertEqual(panes.historyHeight + panes.pinHeight, panes.listHeight)
    }

    func testStripNeverTooShortForItsFirstPin() {
        // A cramped panel: the third would be ~20pt, less than a row + divider.
        let panes = panes(history: 400, pins: 28, max: 130)
        XCTAssertGreaterThan(panes.pinHeight, panes.listHeight / 3)
        XCTAssertLessThanOrEqual(panes.pinHeight, divider + row)
        XCTAssertGreaterThanOrEqual(panes.historyHeight, row, "history still shows a row")
    }

    func testPanelNeverExceedsTheCap() {
        for cap in [stride(from: 60.0, through: 900.0, by: 30.0)].flatMap({ $0 }) {
            let panes = panes(history: 4000, pins: 2000, max: CGFloat(cap))
            XCTAssertLessThanOrEqual(panes.panelHeight, max(CGFloat(cap), header + chrome))
            XCTAssertEqual(panes.historyHeight + panes.pinHeight, panes.listHeight, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(panes.pinHeight, 0)
            XCTAssertGreaterThanOrEqual(panes.historyHeight, 0)
        }
    }

    func testSinglePinnedItemWithLongHistoryStillGetsItsStrip() {
        let panes = panes(history: 5000, pins: 28, max: 700)
        XCTAssertEqual(panes.pinHeight, 28 + divider, "one pin needs one pin's worth")
        XCTAssertEqual(panes.historyHeight, panes.listHeight - 28 - divider)
    }

    func testEmptyPanelDegradesGracefully() {
        let panes = panes(history: 0, pins: 0, max: 10)
        XCTAssertEqual(panes.panelHeight, header + chrome)
        XCTAssertEqual(panes.listHeight, 0)
        XCTAssertEqual(panes.pinHeight, 0)
    }
}
