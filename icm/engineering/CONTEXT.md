# Engineering

The [Swift package](../../Package.swift) separates persistent data and pixel operations in `Sources/PasteSlipCore/` from AppKit windows, events and pasteboard access in `Sources/PasteSlip/`. Resolve behavior from ordinary application entry points, including older saved histories.

- [AppDelegate](../../Sources/PasteSlip/AppDelegate.swift) wires the store, clipboard watcher, popup, OCR and global hotkeys. The menu-bar app opens a non-activating panel to preserve the destination app for pasting.
- [ClipboardWatcher](../../Sources/PasteSlip/ClipboardWatcher.swift) checks excluded pasteboard types before capture. Use an isolated named pasteboard or a synthetic fixture when checking clipboard behavior.
- [Chat paste](../../Sources/PasteSlip/ChatPaste.swift) delivers editable text and individual image attachments to a chat composer. Run [the single-format receiver check](../../Scripts/ChatPasteCheck.swift) with the native suite. For a live check, use a fresh, empty draft with synthetic content only. Confirm text and attachment count, then clear the draft without submitting. A pasteboard read cannot establish that an upload succeeded.
- [HistoryStore](../../Sources/PasteSlipCore/HistoryStore.swift) owns ordering, persisted JSON and images. OCR results belong to the in-memory image index. Deletion, trimming and clear must discard pending work and completed text for the affected IDs.
- The editor saves a new flattened PNG. Test a redacted pixel, the original pixel, output dimensions, undo, and every representation sent to the pasteboard. Confirm export failure leaves the source usable.
- Shortcut changes must reach global registration, search-field handling, row hints and menus. Check the original shortcuts for existing settings.

Run `swift test` with full Xcode on macOS, or point `--scratch-path` to an isolated build directory. The [native smoke suite](../../Scripts/test-clipboard.sh) exercises end-to-end paths with the Command Line Tools. On a Command Line Tools Mac, run the real core test sources against upstream Swift corelibs XCTest using `python3 icm/evals/run.py --only xctest --corelibs`. The output records the local implementation and the number of tests. The release reviewer can also attach a successful full-Xcode macOS CI run for the same commit.

See [evaluation commands and rubrics](../evals/CONTEXT.md) before calling a change verified.
