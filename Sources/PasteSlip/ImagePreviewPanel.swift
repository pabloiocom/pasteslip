import AppKit
import PasteSlipCore

/// The floating image preview that appears beside the popup while an image row
/// is highlighted. It never takes focus and never takes clicks — it is a look,
/// not a surface. Taking key status would dismiss the popup underneath it.
final class ImagePreviewPanel {
    private final class PassivePanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    static let maxImageSize = CGSize(width: 525, height: 575)
    /// Small images (favicons, emoji grabs) grow to this before they stop.
    static let minEdge: CGFloat = 175

    private let padding: CGFloat = 10
    private let captionGap: CGFloat = 7
    private let captionHeight: CGFloat = 14
    private let gapFromPopup: CGFloat = 8
    /// Only the first preview waits — once the panel is up, sweeping the list
    /// should feel instant.
    private let openDelay: TimeInterval = 0.16

    private let panel = PassivePanel(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: true
    )
    private let effect = PopupMaterialView(frame: .zero)
    private let imageView = NSImageView()
    private let captionLabel = NSTextField(labelWithString: "")
    private var imageWidth: NSLayoutConstraint!
    private var imageHeight: NSLayoutConstraint!

    private var pending: DispatchWorkItem?
    private(set) var shownKey: UUID?

    var isVisible: Bool { panel.isVisible }

    init() {
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none

        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        panel.contentView = effect

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.animates = true // animated GIFs play in the preview
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false

        captionLabel.font = .systemFont(ofSize: 11)
        captionLabel.textColor = .secondaryLabelColor
        captionLabel.alignment = .center
        captionLabel.lineBreakMode = .byTruncatingMiddle
        captionLabel.maximumNumberOfLines = 1
        captionLabel.translatesAutoresizingMaskIntoConstraints = false

        effect.addSubview(imageView)
        effect.addSubview(captionLabel)

        imageWidth = imageView.widthAnchor.constraint(equalToConstant: 100)
        imageHeight = imageView.heightAnchor.constraint(equalToConstant: 100)
        NSLayoutConstraint.activate([
            imageWidth,
            imageHeight,
            imageView.topAnchor.constraint(equalTo: effect.topAnchor, constant: padding),
            imageView.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            captionLabel.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: captionGap),
            captionLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: padding),
            captionLabel.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -padding),
            captionLabel.heightAnchor.constraint(equalToConstant: captionHeight),
        ])
    }

    /// Show `image` for the row at `anchor` (screen coordinates). Calling with
    /// the key already on screen just re-places it.
    func show(image: NSImage, caption: String, key: UUID, anchor: NSRect, popup: NSRect, screen: NSScreen?) {
        pending?.cancel()
        pending = nil

        let render: () -> Void = { [weak self] in
            guard let self else { return }
            self.render(image: image, caption: caption, key: key, anchor: anchor, popup: popup, screen: screen)
        }

        if panel.isVisible {
            render()
        } else {
            let work = DispatchWorkItem(block: render)
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + openDelay, execute: work)
        }
    }

    /// Follow a row that moved (scrolling, panel resize) without reloading it.
    func reposition(anchor: NSRect, popup: NSRect, screen: NSScreen?) {
        guard panel.isVisible else { return }
        place(size: panel.frame.size, anchor: anchor, popup: popup, screen: screen)
    }

    func hide() {
        pending?.cancel()
        pending = nil
        shownKey = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        imageView.image = nil
    }

    // MARK: - Internals

    private func render(image: NSImage, caption: String, key: UUID, anchor: NSRect, popup: NSRect, screen: NSScreen?) {
        pending = nil
        shownKey = key

        // Shrink to the room beside the popup rather than sitting on top of it.
        let bounds = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? popup
        let room = PreviewLayout.availableWidth(popup: popup, screen: bounds, gap: gapFromPopup)
        let box = CGSize(
            width: min(Self.maxImageSize.width, max(160, room - padding * 2)),
            height: min(Self.maxImageSize.height, max(160, bounds.height - 140))
        )
        let fitted = PreviewLayout.fittedSize(for: image.size, maxSize: box, minEdge: Self.minEdge)
        guard fitted.width > 0, fitted.height > 0 else { hide(); return }

        imageView.image = image
        imageWidth.constant = fitted.width
        imageHeight.constant = fitted.height
        captionLabel.stringValue = caption
        captionLabel.toolTip = caption

        let captionWidth = (caption as NSString)
            .size(withAttributes: [.font: captionLabel.font ?? NSFont.systemFont(ofSize: 11)])
            .width
        let contentWidth = max(fitted.width, min(captionWidth.rounded(.up), box.width))
        let size = NSSize(
            width: contentWidth + padding * 2,
            height: fitted.height + captionGap + captionHeight + padding * 2
        )

        place(size: size, anchor: anchor, popup: popup, screen: screen)
        panel.orderFront(nil)
    }

    private func place(size: NSSize, anchor: NSRect, popup: NSRect, screen: NSScreen?) {
        let bounds = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? popup
        let origin = PreviewLayout.origin(
            size: size,
            anchor: anchor,
            popup: popup,
            screen: bounds,
            gap: gapFromPopup
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}
