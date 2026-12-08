import CoreGraphics

/// Where the hover preview goes and how big it gets. Pure geometry — no
/// AppKit — so every edge (tiny image, no room on the right, row near the
/// bottom of the screen) is unit-tested instead of eyeballed.
public enum PreviewLayout {
    /// Fits `image` into `maxSize` without distorting it. Large images shrink;
    /// images that already fit keep their natural size; images smaller than
    /// `minEdge` grow just enough to be readable, never past the box.
    public static func fittedSize(for image: CGSize, maxSize: CGSize, minEdge: CGFloat) -> CGSize {
        guard image.width > 0, image.height > 0, maxSize.width > 0, maxSize.height > 0 else { return .zero }
        var scale = min(maxSize.width / image.width, maxSize.height / image.height)
        if scale > 1 {
            let enlargeToMin = minEdge / max(image.width, image.height)
            scale = min(scale, max(1, enlargeToMin))
        }
        return CGSize(width: (image.width * scale).rounded(), height: (image.height * scale).rounded())
    }

    /// Widest preview that still fits beside the popup instead of over it —
    /// the roomier of the two flanks. A preview built to this never overlaps.
    public static func availableWidth(popup: CGRect, screen: CGRect, gap: CGFloat, margin: CGFloat = 8) -> CGFloat {
        let right = screen.maxX - popup.maxX - gap - margin
        let left = popup.minX - screen.minX - gap - margin
        return max(0, max(right, left))
    }

    /// Bottom-left origin (AppKit coordinates) for a preview of `size`.
    ///
    /// Sits beside the popup, never over it: right of it when there is room,
    /// left otherwise, and always fully on screen. Its top edge lines up with
    /// the top of the hovered row so the eye connects the two.
    public static func origin(
        size: CGSize,
        anchor: CGRect,
        popup: CGRect,
        screen: CGRect,
        gap: CGFloat,
        margin: CGFloat = 8
    ) -> CGPoint {
        var x = popup.maxX + gap
        if x + size.width > screen.maxX - margin {
            let left = popup.minX - gap - size.width
            if left >= screen.minX + margin {
                x = left
            } else {
                // Neither side fits: take the roomier one and clamp.
                let roomRight = screen.maxX - popup.maxX
                let roomLeft = popup.minX - screen.minX
                x = roomRight >= roomLeft ? screen.maxX - size.width - margin : screen.minX + margin
            }
        }
        x = min(max(x, screen.minX + margin), max(screen.minX + margin, screen.maxX - size.width - margin))

        var y = anchor.maxY - size.height
        y = min(max(y, screen.minY + margin), max(screen.minY + margin, screen.maxY - size.height - margin))

        return CGPoint(x: x, y: y)
    }
}
