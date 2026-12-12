import XCTest
@testable import PasteSlipCore

final class ShortcutBindingsTests: XCTestCase {
    // Letters at the relevant positions on a US keyboard.
    private func character(for code: UInt16) -> String {
        [8: "c", 5: "g", 12: "q", 35: "p", 31: "o"][code] ?? ""
    }

    func testOriginalBindingsDoNotOverlap() {
        let bindings = ShortcutBindings()
        for action in ShortcutAction.allCases {
            XCTAssertNil(bindings.conflict(for: action, binding: bindings[action], character: character))
        }
        XCTAssertEqual(bindings[.quickPasteAlternate].modifiers, .command)
        XCTAssertEqual(bindings[.pinnedPaste].modifiers.symbols, "⇧⌘")
        XCTAssertEqual(bindings[.pasteIntoChat], .init(36, .option))
    }

    func testExistingOptionReturnShortcutTakesPriorityOverChatDefault() throws {
        let existing = ShortcutBinding(36, .option)
        // Encode the old preferences directly, before a chat action existed.
        let data = try JSONEncoder().encode(["overrides": ["markItem": existing]])
        var loaded = try JSONDecoder().decode(ShortcutBindings.self, from: data)
        XCTAssertEqual(loaded[.markItem], existing)
        let chat = loaded[.pasteIntoChat]
        XCTAssertEqual(chat.keyCode, 36)
        XCTAssertFalse(chat.modifiers.isEmpty)
        XCTAssertNotEqual(chat, existing)
        XCTAssertNil(loaded.conflict(for: .pasteIntoChat, binding: chat, character: character))
        loaded.reset()
        XCTAssertEqual(loaded[.markItem], .init(36, .command))
        XCTAssertEqual(loaded[.pasteIntoChat], .init(36, .option))
    }

    func testDetectsConflictsInBothDirectionsAndAllowsDisjointFamilies() {
        var bindings = ShortcutBindings()
        let pinModifiers: ShortcutModifiers = [.command, .shift]
        XCTAssertEqual(bindings.conflict(for: .openHistory, binding: .init(5, pinModifiers),
                                         character: character), .pinnedPaste)
        bindings[.openHistory] = .init(5, [.option, .control])
        XCTAssertEqual(bindings.conflict(for: .pinnedPaste, binding: .init(nil, [.option, .control]),
                                         character: character), .openHistory)
        XCTAssertEqual(bindings.conflict(for: .quickPaste, binding: .init(nil, .command),
                                         character: character), .quickPasteAlternate)
        XCTAssertEqual(bindings.conflict(for: .openHistory, binding: .init(85, .command),
                                         character: character), .quickPasteAlternate)
        XCTAssertEqual(bindings.conflict(for: .clearAll, binding: bindings[.quit],
                                         character: character), .quit)
        XCTAssertNil(bindings.conflict(for: .quickPaste, binding: .init(nil, pinModifiers),
                                       character: character))
    }

    func testTopRowAndKeypadResolveToSamePositions() {
        let topRow: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        let keypad: [UInt16] = [83, 84, 85, 86, 87, 88, 89, 91, 92]
        for (index, codes) in zip(topRow, keypad).enumerated() {
            XCTAssertEqual(ShortcutBindings.digit(for: codes.0), index + 1)
            XCTAssertEqual(ShortcutBindings.digit(for: codes.1), index + 1)
        }
        XCTAssertNil(ShortcutBindings.digit(for: 29)) // 0
    }

    func testLayoutDefaultsStayDeviceLocalWhenSavingAndResetting() throws {
        var bindings = ShortcutBindings()
        bindings.setDefaultKeyCode(0, for: .quit) // Q on AZERTY
        XCTAssertEqual(bindings[.quit], .init(0, .command))
        bindings[.quit] = .init(5, [.control, .command])
        let data = try JSONEncoder().encode(bindings)
        var restored = try JSONDecoder().decode(ShortcutBindings.self, from: data)
        XCTAssertEqual(restored[.quit], bindings[.quit])
        restored.reset()
        XCTAssertEqual(restored[.quit], ShortcutAction.quit.original)
        bindings.reset()
        XCTAssertEqual(bindings[.quit], .init(0, .command))
    }

    func testOverridesSurviveRelaunchAndCanBeReset() throws {
        var bindings = ShortcutBindings()
        bindings[.quit] = .init(31, [.control, .option])
        bindings[.quickPaste] = .init(nil, [.control, .command])
        bindings[.pasteIntoChat] = .init(36, [.control, .command])
        let data = try JSONEncoder().encode(bindings)
        var loaded = try JSONDecoder().decode(ShortcutBindings.self, from: data)
        XCTAssertEqual(bindings, loaded)
        XCTAssertEqual(loaded[.quit], .init(31, [.control, .option]))
        XCTAssertEqual(loaded[.quickPaste].modifiers, [.control, .command])
        XCTAssertEqual(loaded[.pasteIntoChat], .init(36, [.control, .command]))
        loaded[.quit] = ShortcutAction.quit.original
        loaded[.quickPaste] = ShortcutAction.quickPaste.original
        loaded[.pasteIntoChat] = ShortcutAction.pasteIntoChat.original
        XCTAssertEqual(loaded, ShortcutBindings())
    }
}
