import Foundation
import CryptoKit

public enum ClipKind: String, Codable {
    case text
    case image
    case file
    case combined
}

public struct ClipItem: Codable, Identifiable, Equatable {
    public let id: UUID
    // Older builds decode the entire history at once. Keep their known kind
    // and a plain fallback on disk so a new clip cannot hide the other rows.
    private let storedKind: ClipKind
    public var kind: ClipKind { parts == nil ? storedKind : .combined }
    /// Ordered, independent snapshots. Only a combined row has parts.
    public let parts: [ClipItem]?
    public var flattened: [ClipItem] { parts ?? [self] }
    public static let maxCombinedBytes = 40_000_000

    /// Text or newline-joined paths. Images never contribute text to a combined row.
    public var text: String
    /// Filename inside the store's images/ directory (image items only).
    public var imageFilename: String?
    /// Human label for items whose text is not the content (e.g. "Image 640×480").
    public var label: String?
    public let contentHash: String
    public let createdAt: Date
    public var lastUsedAt: Date
    public var pinned: Bool
    public var pinnedAt: Date?
    /// ⇧⌘<letter> quick-paste key, assigned while pinned.
    public var shortcutLetter: String?
    public var sourceApp: String?
    public var byteSize: Int

    private enum CodingKeys: String, CodingKey {
        case storedKind = "kind"
        case id, parts, text, imageFilename, label, contentHash, createdAt, lastUsedAt
        case pinned, pinnedAt, shortcutLetter, sourceApp, byteSize
    }

    public init(
        id: UUID = UUID(),
        kind: ClipKind,
        text: String,
        imageFilename: String? = nil,
        label: String? = nil,
        contentHash: String,
        createdAt: Date = Date(),
        lastUsedAt: Date = Date(),
        pinned: Bool = false,
        pinnedAt: Date? = nil,
        shortcutLetter: String? = nil,
        sourceApp: String? = nil,
        byteSize: Int = 0,
        parts: [ClipItem]? = nil
    ) {
        self.id = id
        self.parts = parts
        self.storedKind = kind == .combined ? (parts?.first?.kind == .file ? .file : .text) : kind
        self.text = text
        self.imageFilename = imageFilename
        self.label = label
        self.contentHash = contentHash
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.pinned = pinned
        self.pinnedAt = pinnedAt
        self.shortcutLetter = shortcutLetter
        self.sourceApp = sourceApp
        self.byteSize = byteSize
    }

    /// One-line, whitespace-collapsed preview suitable for a list row.
    public var preview: String {
        switch kind {
        case .image:
            return label ?? "Image"
        case .file:
            let paths = text.split(separator: "\n").map(String.init)
            if paths.count == 1, let only = paths.first {
                return (only as NSString).abbreviatingWithTildeInPath
            }
            let names = paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            return "\(paths.count) files: \(names)"
        case .text:
            return ClipItem.collapse(text)
        case .combined:
            let descriptions = flattened.prefix(3).map(\.preview)
            let summary = descriptions.joined(separator: " + ")
            return Self.collapse(summary + (flattened.count > descriptions.count ? " + …" : ""))
        }
    }

    /// File extensions the hover preview can render. Finder copies arrive as
    /// `.file` items, so a copied screenshot is a path, not an image item.
    public static let previewableImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "bmp", "webp", "ico", "icns",
    ]

    /// The first copied path we can show a picture of, if any.
    public var previewableFilePath: String? {
        guard kind == .file else { return nil }
        return text
            .split(separator: "\n")
            .map(String.init)
            .first { Self.previewableImageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    /// True when hovering this row should open the image preview.
    public var hasVisualPreview: Bool {
        kind == .image || previewableFilePath != nil
    }

    /// Deterministic size string for the preview caption. Not
    /// ByteCountFormatter: that one changes with locale and macOS version.
    public static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024
        if kb < 1024 { return "\(Int(kb.rounded())) KB" }
        return String(format: "%.1f MB", kb / 1024)
    }

    /// The one line under the hover preview: what it is · how big · where from.
    public static func previewCaption(title: String, bytes: Int?, sourceApp: String?) -> String {
        var parts = [title].filter { !$0.isEmpty }
        if let bytes, bytes > 0 { parts.append(formatBytes(bytes)) }
        if let sourceApp, !sourceApp.isEmpty { parts.append(sourceApp) }
        return parts.joined(separator: "  ·  ")
    }

    /// Text used for search matching.
    public var searchableText: String {
        var fields = [kind == .combined ? text.replacingOccurrences(of: "\n", with: " ") : text]
        if let label { fields.append(label) }
        if let sourceApp { fields.append(sourceApp) }
        return fields.joined(separator: " ")
    }

    public static func collapse(_ s: String, limit: Int = 200) -> String {
        let collapsed = s
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if collapsed.count > limit {
            return String(collapsed.prefix(limit)) + "…"
        }
        return collapsed
    }

    public static func hash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func hash(of string: String) -> String {
        hash(of: Data(string.utf8))
    }
}

/// What the clipboard watcher captured, before it becomes a stored item.
public enum ClipContent {
    case text(String)
    case image(data: Data, label: String)
    case file(paths: [String])

    public var contentHash: String {
        switch self {
        case .text(let s): return ClipItem.hash(of: "text:" + s)
        case .image(let data, _): return ClipItem.hash(of: data)
        case .file(let paths): return ClipItem.hash(of: "file:" + paths.joined(separator: "\n"))
        }
    }

    public var byteSize: Int {
        switch self {
        case .text(let s): return s.utf8.count
        case .image(let data, _): return data.count
        case .file(let paths): return paths.joined(separator: "\n").utf8.count
        }
    }
}
