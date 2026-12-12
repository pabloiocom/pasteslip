import AppKit
import PasteSlipCore

/// Polls NSPasteboard.general (there is no change notification API on macOS)
/// and reports new content. Skips concealed/transient content (password
/// managers) and anything PasteSlip itself just wrote.
final class ClipboardWatcher {
    static let maxTextBytes = 500_000
    static let maxImageBytes = ClipboardImage.maxStoredBytes
    private static let jpegType = NSPasteboard.PasteboardType("public.jpeg")

    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        lastChangeCount = pasteboard.changeCount
    }

    private var timer: Timer?
    private let imageQueue = DispatchQueue(label: "com.pabloio.pasteslip.image-capture", qos: .userInitiated)

    /// Ignore only the exact clipboard revision written by PasteSlip. A user
    /// copy immediately after a paste must still be recorded on the next poll.
    func didWrite(_ pasteboard: NSPasteboard) {
        if pasteboard.name == self.pasteboard.name { lastChangeCount = pasteboard.changeCount }
    }

    var onCapture: ((ClipContent, String?) -> Void)?

    func start() {
        let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.check()
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Triggers an immediate pasteboard check (e.g. right after an in-app
    /// screenshot capture finishes).
    func checkNow() {
        check()
    }

    private func check() {
        let pb = pasteboard
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount

        let types = pb.types?.map(\.rawValue) ?? []
        guard !HistoryStore.shouldIgnore(types: types) else { return }

        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName

        // Order matters: Finder file copies also expose the filename as a
        // string, and spreadsheet apps expose cell snapshots as TIFF alongside
        // the text. Files > text > image.
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            onCapture?(.file(paths: urls.map(\.path)), sourceApp)
            return
        }

        if let str = pb.string(forType: .string),
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard str.utf8.count <= Self.maxTextBytes else { return }
            onCapture?(.text(str), sourceApp)
            return
        }

        // Prefer PNG over TIFF: macOS screenshots (⌘⇧3 / ⌘⇧4) put both a
        // compact public.png (~1–5 MB) and a huge uncompressed public.tiff
        // (35–80+ MB on Retina displays) on the pasteboard. Reading PNG first
        // avoids pulling the uncompressed TIFF from the pasteboard daemon and
        // avoids re-encoding.
        let pngData = pb.data(forType: .png)
        if let png = pngData,
           let normalized = ClipboardImage.normalize(pngData: png, tiffData: nil) {
            onCapture?(.image(data: normalized.data, label: normalized.label), sourceApp)
            return
        }

        // Fallback for apps that only place TIFF or JPEG on the pasteboard:
        // convert to PNG on a serial background queue so large screenshots
        // never stall the UI and rapid captures preserve order.
        let tiffData = pb.data(forType: .tiff)
        let jpegData = tiffData == nil ? pb.data(forType: Self.jpegType) : nil
        if tiffData != nil || jpegData != nil {
            imageQueue.async { [weak self] in
                guard let normalized = ClipboardImage.normalize(
                    pngData: nil,
                    tiffData: tiffData,
                    jpegData: jpegData
                ) else { return }
                DispatchQueue.main.async {
                    self?.onCapture?(.image(data: normalized.data, label: normalized.label), sourceApp)
                }
            }
        }
    }
}
