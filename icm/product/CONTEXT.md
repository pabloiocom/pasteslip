# Product

A Mac user wants to recover a prior copy, reuse a pinned item or share the relevant part of a screenshot. Describe the starting material, the action the user takes and what appears in the destination app. Use a short example with invented content.

| Claim | Evidence |
|---|---|
| Clip ordering, storage, search, pins and shot variants | [HistoryStore](../../Sources/PasteSlipCore/HistoryStore.swift), [history tests](../../Tests/PasteSlipCoreTests/HistoryStoreTests.swift) |
| Local OCR of captured image data | [recognition worker](../../Sources/PasteSlipCore/ImageTextIndex.swift), [real image tests](../../Tests/PasteSlipCoreTests/ImageTextTests.swift) |
| Crop, opaque redaction and clipboard output | [pixel operations](../../Sources/PasteSlipCore/ScreenshotEdits.swift), [native checks](../../Scripts/test-clipboard.sh) |
| Save one ordered clip and reuse it after deleting the originals | [selection bar](../../Sources/PasteSlip/SelectionBar.swift), [history tests](../../Tests/PasteSlipCoreTests/CombinedClipTests.swift), [pasteboard checks](../../Scripts/ClipboardCheck.swift) |
| Paste/search gestures and multi-selection | [popup controller](../../Sources/PasteSlip/PopupController.swift), [selection model](../../Sources/PasteSlipCore/ClipSelection.swift) |
| Screenshot target and required permissions | [capture implementation](../../Sources/PasteSlip/ScreenCapturer.swift), [security information](../../SECURITY.md) |

**Clip together** saves one history item and copies it. The popup stays open. Direct paste applies when the user chooses the saved item separately. The originals and the new clip can be pinned or deleted independently.

Use versioned upstream documentation for comparison claims. Distinguish Apple Spotlight's search of saved screenshots from its Clipboard history. Describe the observed behavior when a dated source does not establish a feature's absence. Preserve users' prior copies when explaining redaction. An edited export contains the flattened pixels. The original source clip stays in local history until removed, subject to the normal capacity limit.

Verify each published claim using [the regression cases](../evals/cases.json) and the sources in the comparison itself. Express unknown distribution or adoption metrics as unknown.
