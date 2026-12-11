import CoreGraphics

/// Geometry for the popup's two stacked panes: scrolling history on top, a
/// fixed pinned strip at the bottom that never scrolls out of reach.
///
/// The rule: the last third of the list belongs to the pins. They take less
/// when they need less (no dead space), and they grow past the third only into
/// room the history is not using. Pure math — no AppKit — so it is tested.
public enum PopupLayout {
    /// The pinned strip gets at most 1/list-in-N of the list area.
    public static let pinShareDenominator: CGFloat = 3

    /// The inset table pads the first and last row by ten points each.
    /// Its frame can still fill the previous viewport after filtering.
    public static func insetTableHeight(rowHeights: [CGFloat]) -> CGFloat {
        rowHeights.isEmpty ? 0 : rowHeights.reduce(20, +)
    }

    public struct Panes: Equatable {
        /// Total panel height, header and bottom padding included.
        public var panelHeight: CGFloat
        /// Height available to both panes together.
        public var listHeight: CGFloat
        /// Height of the scrolling history pane.
        public var historyHeight: CGFloat
        /// Height of the pinned strip, its divider row included. 0 when nothing is pinned.
        public var pinHeight: CGFloat

        public init(panelHeight: CGFloat, listHeight: CGFloat, historyHeight: CGFloat, pinHeight: CGFloat) {
            self.panelHeight = panelHeight
            self.listHeight = listHeight
            self.historyHeight = historyHeight
            self.pinHeight = pinHeight
        }
    }

    /// - Parameters:
    ///   - historyContent: total height of the history rows, zero when only pins match.
    ///   - pinContent: total height of the pinned rows, 0 when nothing is pinned.
    ///   - headerHeight: the search-field strip.
    ///   - dividerHeight: the "PINNED" divider row above the pinned rows.
    ///   - chrome: padding below the list.
    ///   - minRow: height of one ordinary row — the floor each pane is entitled to.
    ///   - maxPanelHeight: hard cap, normally a share of the screen.
    public static func panes(
        historyContent: CGFloat,
        pinContent: CGFloat,
        headerHeight: CGFloat,
        dividerHeight: CGFloat,
        chrome: CGFloat,
        minRow: CGFloat,
        maxPanelHeight: CGFloat
    ) -> Panes {
        let pinNeeded = pinContent > 0 ? pinContent + dividerHeight : 0
        let desired = headerHeight + historyContent + pinNeeded + chrome
        let panelHeight = max(headerHeight + chrome, min(desired, maxPanelHeight))
        let listHeight = max(0, panelHeight - headerHeight - chrome)

        var pinHeight: CGFloat = 0
        if pinNeeded > 0, listHeight > 0 {
            let third = listHeight / pinShareDenominator
            // Room the history does not need. When nothing is capped this is
            // exactly `pinNeeded`, so a short pin list stays short.
            let leftover = listHeight - historyContent
            pinHeight = min(pinNeeded, max(third, leftover))
            // Never a strip too short to show its first pin…
            pinHeight = max(pinHeight, min(pinNeeded, dividerHeight + minRow))
            // …and never one that squeezes the history below a single row.
            pinHeight = min(pinHeight, max(0, listHeight - min(historyContent, minRow)))
        }

        return Panes(
            panelHeight: panelHeight,
            listHeight: listHeight,
            historyHeight: max(0, listHeight - pinHeight),
            pinHeight: pinHeight
        )
    }
}
