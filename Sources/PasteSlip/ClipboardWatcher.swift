import AppKit
import PasteSlipCore

/// Polls NSPasteboard.general (there is no change notification API on macOS)
/// and reports new content. Skips concealed/transient content (password
/// managers) and anything PasteSlip itself just wrote.
final class ClipboardWatcher {
    static let maxTextBytes = 500_000
    static let maxImageBytes = 20_000_000

    private var lastChangeCount = NSPasteboard.general.changeCount
    private var timer: Timer?

    /// Set right before PasteSlip writes to the pasteboard itself.
    var ignoreNextChange = false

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

    private func check() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount

        if ignoreNextChange {
            ignoreNextChange = false
            return
        }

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

        if let raw = pb.data(forType: .tiff) ?? pb.data(forType: .png) {
            guard raw.count <= Self.maxImageBytes,
                  let rep = NSBitmapImageRep(data: raw),
                  let png = rep.representation(using: .png, properties: [:]),
                  png.count <= Self.maxImageBytes
            else { return }
            let label = "Image \(rep.pixelsWide)×\(rep.pixelsHigh)"
            onCapture?(.image(data: png, label: label), sourceApp)
        }
    }
}
