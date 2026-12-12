import AppKit
import PasteSlipCore
import UniformTypeIdentifiers

/// Multiple representations of one paste. A native rich text view can read
/// the attachments from RTFD, web editors can use HTML, and a plain text
/// field gets just the explicitly selected text. OCR is never exported here.
struct CombinedPaste {
    enum Failure: LocalizedError {
        case missingImage, mixedFiles, tooLarge, writeFailed

        var errorDescription: String? {
            switch self {
            case .missingImage: return "An image is unavailable. Select it again."
            case .mixedFiles: return "Select files together, or combine text and images."
            case .tooLarge: return "Select fewer clips to keep the paste under 40 MB."
            case .writeFailed: return "Couldn’t prepare this paste. Try again."
            }
        }
    }

    let objects: [NSPasteboardWriting]
    let images: [Data]
    let plainText: String

    init(items selection: [ClipItem], store: HistoryStore) throws {
        let items = selection.flatMap(\.flattened)
        guard !items.isEmpty else { throw Failure.writeFailed }
        let limit = ClipItem.maxCombinedBytes
        let size = items.reduce(Double(items.count - 1)) { $0 + Double($1.byteSize) }
        guard size <= Double(limit) else { throw Failure.tooLarge }
        plainText = items.filter { $0.kind == .text }.map(\.text).joined(separator: "\n")
        if items.contains(where: { $0.kind == .file }) {
            guard items.allSatisfy({ $0.kind == .file }) else { throw Failure.mixedFiles }
            let urls = items.flatMap { $0.text.split(separator: "\n") }.map { NSURL(fileURLWithPath: String($0)) }
            guard !urls.isEmpty else { throw Failure.writeFailed }
            objects = urls
            images = []
            return
        }

        guard items.contains(where: { $0.kind == .image }) else {
            objects = [plainText as NSString]
            images = []
            return
        }

        let rich = NSMutableAttributedString()
        var html: [String] = []
        var pngs: [Data] = []
        var bytes = plainText.utf8.count
        for (index, item) in items.enumerated() {
            if index > 0 { rich.append(NSAttributedString(string: "\n")) }
            if item.kind == .text {
                rich.append(NSAttributedString(string: item.text))
                let safeText = item.text.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                    .replacingOccurrences(of: "\n", with: "<br>")
                html.append(safeText)
                continue
            }
            guard let png = store.imageData(for: item),
                  let source = CGImageSourceCreateWithData(png as CFData, nil),
                  CGImageSourceGetType(source) as String? == UTType.png.identifier,
                  ClipboardImage.pixelSize(of: png) != nil,
                  ClipItem.hash(of: png) == item.contentHash
            else { throw Failure.missingImage }
            bytes += png.count
            guard bytes <= limit else { throw Failure.tooLarge }
            pngs.append(png)
            let file = FileWrapper(regularFileWithContents: png)
            file.preferredFilename = "Clip-\(index + 1).png"
            rich.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: file)))
            html.append("<img alt=\"Clipboard image\" src=\"data:image/png;base64,\(png.base64EncodedString())\">")
        }
        let object = NSPasteboardItem()
        let range = NSRange(location: 0, length: rich.length)
        guard let rtfd = rich.rtfd(from: range, documentAttributes: [:]),
              object.setData(rtfd, forType: .rtfd),
              object.setString(html.joined(separator: "<br>"), forType: .html)
        else { throw Failure.writeFailed }
        if !plainText.isEmpty, !object.setString(plainText, forType: .string) { throw Failure.writeFailed }
        // Image-only receivers can import the one selected picture.
        if pngs.count == 1, !object.setData(pngs[0], forType: .png) { throw Failure.writeFailed }
        images = pngs
        objects = [object]
    }
}
