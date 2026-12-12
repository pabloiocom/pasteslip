import Foundation

/// Only modifiers that participate in a shortcut. Lock, Fn and numeric-pad
/// flags are incidental and must never disable a binding.
public struct ShortcutModifiers: OptionSet, Codable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let control = Self(rawValue: 1)
    public static let option = Self(rawValue: 2)
    public static let shift = Self(rawValue: 4)
    public static let command = Self(rawValue: 8)

    public var symbols: String {
        [(Self.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .compactMap { contains($0.0) ? $0.1 : nil }.joined()
    }
}

public enum ShortcutAction: String, CaseIterable {
    case openHistory, captureDisplay
    case togglePin, deleteItem, clearAll, preferences, quit
    case markItem, pasteIntoChat, editImage, copyImageText
    case quickPaste, quickPasteAlternate, pinnedPaste

    public var title: String {
        switch self {
        case .openHistory: return "Open clipboard history"
        case .captureDisplay: return "Capture active display"
        case .markItem: return "Add or remove from selection"
        case .pasteIntoChat: return "Paste into chat or copy in parts"
        case .editImage: return "Crop or redact image"
        case .copyImageText: return "Copy text from image"
        case .togglePin: return "Pin or unpin item"
        case .deleteItem: return "Delete selected item"
        case .clearAll: return "Clear all history"
        case .preferences: return "Open Preferences"
        case .quit: return "Quit PasteSlip"
        case .quickPaste: return "Paste history item 1–9"
        case .quickPasteAlternate: return "Paste 1–9 (alternate)"
        case .pinnedPaste: return "Paste pinned item"
        }
    }

    public var isFamily: Bool { self == .quickPaste || self == .quickPasteAlternate || self == .pinnedPaste }
    public var group: String {
        switch self {
        case .openHistory, .captureDisplay: return "Global"
        case .quickPaste, .quickPasteAlternate, .pinnedPaste: return "Quick paste"
        default: return "In the popup"
        }
    }

    /// The macOS virtual key codes of the original shortcuts.
    public var original: ShortcutBinding {
        switch self {
        case .openHistory: return .init(8, [.command, .shift])
        case .captureDisplay: return .init(20, [.command, .shift, .option])
        case .markItem: return .init(36, .command)
        case .pasteIntoChat: return .init(36, .option)
        case .editImage: return .init(14, .command)
        case .copyImageText: return .init(8, [.option, .command])
        case .togglePin: return .init(35, .command)
        case .deleteItem: return .init(51, .command)
        case .clearAll: return .init(51, [.command, .shift, .option])
        case .preferences: return .init(43, .command)
        case .quit: return .init(12, .command)
        case .quickPaste, .pinnedPaste: return .init(nil, [.shift, .command])
        case .quickPasteAlternate: return .init(nil, .command)
        }
    }
}

public struct ShortcutBinding: Hashable, Codable {
    /// A nil key code denotes a family of number or letter bindings.
    public let keyCode: UInt16?
    public let modifiers: ShortcutModifiers
    public init(_ keyCode: UInt16?, _ modifiers: ShortcutModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public struct ShortcutBindings: Codable, Equatable {
    private var overrides: [String: ShortcutBinding] = [:]
    // The original popup commands used characters rather than physical keys.
    // These layout-derived defaults are refreshed by AppKit and never persisted.
    private var layoutDefaults: [ShortcutAction: ShortcutBinding] = [:]
    private enum CodingKeys: String, CodingKey { case overrides }
    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        overrides = try container.decode([String: ShortcutBinding].self, forKey: .overrides)
        // An older installation may already use Option-Return. Keep that
        // command and assign the new popup action a free Return combination.
        let chat = ShortcutAction.pasteIntoChat
        guard overrides[chat.rawValue] == nil, overrides.values.contains(chat.original) else { return }
        for mask in UInt8(1)...15 {
            let modifiers = ShortcutModifiers(rawValue: mask)
            guard modifiers != .shift else { continue }
            let candidate = ShortcutBinding(chat.original.keyCode, modifiers)
            if !ShortcutAction.allCases.contains(where: { self[$0] == candidate }) {
                self[chat] = candidate
                break
            }
        }
    }

    public mutating func setDefaultKeyCode(_ code: UInt16, for action: ShortcutAction) {
        layoutDefaults[action] = ShortcutBinding(code, action.original.modifiers)
    }

    private func defaultBinding(for action: ShortcutAction) -> ShortcutBinding {
        layoutDefaults[action] ?? action.original
    }

    public subscript(_ action: ShortcutAction) -> ShortcutBinding {
        get { overrides[action.rawValue] ?? defaultBinding(for: action) }
        set { overrides[action.rawValue] = newValue == defaultBinding(for: action) ? nil : newValue }
    }

    public mutating func reset() { overrides.removeAll() }

    /// Both the number row and the keypad address the same nine positions.
    public static func digit(for keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18, 83: return 1
        case 19, 84: return 2
        case 20, 85: return 3
        case 21, 86: return 4
        case 23, 87: return 5
        case 22, 88: return 6
        case 26, 89: return 7
        case 28, 91: return 8
        case 25, 92: return 9
        default: return nil
        }
    }

    public func conflict(for action: ShortcutAction, binding: ShortcutBinding,
                         character: (UInt16) -> String) -> ShortcutAction? {
        ShortcutAction.allCases.first { other in
            guard other != action, self[other].modifiers == binding.modifiers else { return false }
            let otherCode = self[other].keyCode
            switch (binding.keyCode, otherCode) {
            case let (a?, b?): return a == b
            case (nil, nil): return (action == .pinnedPaste) == (other == .pinnedPaste)
            default:
                guard let code = binding.keyCode ?? otherCode else { return false }
                let family = binding.keyCode == nil ? action : other
                if family == .pinnedPaste {
                    let letter = character(code).lowercased()
                    return letter.count == 1 && HistoryStore.shortcutLetterPool.contains(letter)
                }
                return Self.digit(for: code) != nil
            }
        }
    }
}
