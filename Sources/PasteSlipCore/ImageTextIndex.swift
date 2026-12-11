import Foundation
import Vision

public enum ImageTextStatus: Equatable {
    case unavailable, pending, ready, noText, failed
}

/// Owned by HistoryStore on its calling thread (the app's main thread).
/// Only Vision and image decoding run on the worker. Neither text nor a
/// derived search key is ever written to the history snapshot.
final class ImageTextIndex {
    private enum Entry {
        case pending(ImageTextOperation)
        case ready(text: String, searchText: String)
        case noText, failed
    }

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.pabloio.pasteslip.image-text"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private var entries: [UUID: Entry] = [:]
    var onUpdate: (UUID) -> Void

    init(onUpdate: @escaping (UUID) -> Void) { self.onUpdate = onUpdate }
    deinit { queue.cancelAllOperations() }

    func enqueue(_ id: UUID, url: URL, recentlyCopied: Bool) {
        if let entry = entries[id] {
            if recentlyCopied, case .pending(let job) = entry { job.queuePriority = .high }
            return
        }
        let job = ImageTextOperation(url: url) { [weak self] job, result in
            DispatchQueue.main.async { [weak self] in
                // A delete, eviction, clear or reload can supersede an operation
                // after Vision returns but before this callback reaches the UI.
                guard let self, case .pending(let current) = self.entries[id], current === job else { return }
                if let result {
                    self.entries[id] = result.isEmpty ? .noText : .ready(text: result, searchText: Self.searchKey(result))
                } else {
                    self.entries[id] = .failed
                }
                self.onUpdate(id)
            }
        }
        job.queuePriority = recentlyCopied ? .high : .low
        entries[id] = .pending(job)
        queue.addOperation(job)
    }

    func remove(_ id: UUID) {
        if case .pending(let job) = entries.removeValue(forKey: id) { job.cancel() }
    }

    func clear() {
        queue.cancelAllOperations()
        entries.removeAll()
    }

    func status(for id: UUID) -> ImageTextStatus {
        switch entries[id] {
        case .pending: return .pending
        case .ready: return .ready
        case .noText: return .noText
        case .failed: return .failed
        case nil: return .unavailable
        }
    }

    func text(for id: UUID) -> String? {
        guard case .ready(let text, _) = entries[id] else { return nil }
        return text
    }

    func matches(_ query: ImageTextQuery, id: UUID) -> Bool {
        guard case .ready(_, let text) = entries[id] else { return false }
        return query.matches(normalizedText: text)
    }

    static func searchKey(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
}

/// Vision may read a short code such as "E-409" as "E409". Only an entire
/// compact token can stand in for the requested letters-hyphen-digits code.
struct ImageTextQuery {
    private let literal: String
    private let compactCode: String?

    init(_ raw: String) {
        literal = ImageTextIndex.searchKey(raw)
        let parts = literal.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 2, (1...4).contains(parts[0].count), !parts[1].isEmpty,
           parts[0].utf8.allSatisfy({ (97...122).contains($0) }),
           parts[1].utf8.allSatisfy({ (48...57).contains($0) }) {
            compactCode = parts.joined()
        } else {
            compactCode = nil
        }
    }

    func matches(normalizedText text: String) -> Bool {
        guard !literal.isEmpty else { return false }
        if text.contains(literal) { return true }
        guard let compactCode, text.contains(compactCode) else { return false }
        return text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains(Substring(compactCode))
    }

    func matchingLine(in text: String) -> String? {
        guard !literal.isEmpty else { return nil }
        return text.split(whereSeparator: { $0.isNewline }).first {
            matches(normalizedText: ImageTextIndex.searchKey(String($0)))
        }.map(String.init)
    }
}

/// Each operation decodes one image and releases its pixels before moving on.
/// Tall screenshots are read in overlapping bands to preserve small text.
private final class ImageTextOperation: Operation, @unchecked Sendable {
    private let url: URL
    private let didRecognize: (ImageTextOperation, String?) -> Void
    private let lock = NSLock()
    private var currentRequest: VNRecognizeTextRequest?

    init(url: URL, didRecognize: @escaping (ImageTextOperation, String?) -> Void) {
        self.url = url
        self.didRecognize = didRecognize
    }

    override func cancel() {
        super.cancel()
        lock.lock()
        let request = currentRequest
        lock.unlock()
        request?.cancel()
    }

    private static let recognitionLevel: VNRequestTextRecognitionLevel = {
        // Use the responsive OCR path for languages supported by that model.
        // Fall back to the accurate multilingual model for other system languages.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        let preferred = Locale.Language(identifier: Locale.preferredLanguages.first ?? "en").languageCode
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        return supported.contains { Locale.Language(identifier: $0).languageCode == preferred } ? .fast : .accurate
    }()

    override func main() {
        let text = autoreleasepool { recognize() }
        if !isCancelled { didRecognize(self, text) }
    }

    private func recognize() -> String? {
        guard !isCancelled, let size = ClipboardImage.pixelSize(at: url) else { return nil }
        // A 12-megapixel decode bounds memory even for very large source PNGs.
        // Preserve more vertical pixels for scrolling screenshots.
        let width = Double(size.width), height = Double(size.height)
        let scale = min(1, 3200 / width, sqrt(12_000_000 / (width * height)))
        let edge = max(1, Int(ceil(min(32768, max(width, height) * scale))))
        guard let image = ClipboardImage.makeThumbnail(from: url, maxPixelSize: edge) else { return nil }
        let bandHeight = 1800
        let overlap = 96
        var lines: [String] = []
        for top in stride(from: 0, to: image.height, by: bandHeight) {
            guard !isCancelled else { return nil }
            let bottom = min(image.height, top + bandHeight)
            let start = max(0, top - overlap)
            let end = min(image.height, bottom + overlap)
            let rect = CGRect(x: 0, y: start, width: image.width, height: end - start)
            guard let band = image.cropping(to: rect) else { return nil }
            let result: [String]? = autoreleasepool {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = Self.recognitionLevel
                request.automaticallyDetectsLanguage = true
                request.preferBackgroundProcessing = true
                lock.lock()
                currentRequest = request
                lock.unlock()
                defer {
                    lock.lock()
                    currentRequest = nil
                    lock.unlock()
                }
                guard !isCancelled else { return nil }
                do { try VNImageRequestHandler(cgImage: band).perform([request]) }
                catch { return nil }
                return (request.results ?? []).compactMap { observation in
                    // Each line belongs to the band containing its center. The
                    // overlap lets Vision read complete lines at band edges.
                    let y = CGFloat(start) + (1 - observation.boundingBox.midY) * CGFloat(band.height)
                    guard y >= CGFloat(top), y < CGFloat(bottom) else { return nil }
                    return observation.topCandidates(1).first?.string
                }
            }
            guard let result else { return nil }
            lines.append(contentsOf: result)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
