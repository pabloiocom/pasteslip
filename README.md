# PasteSlip

**Copy it once. Paste it again.**

PasteSlip keeps a searchable clipboard history in your Mac’s menu bar. Find an earlier link, search for words in a screenshot, or save several clips as one. The app works offline and stores history on your Mac.

## Install on your Mac

PasteSlip 1.3.1 build 6 is a universal disk image that runs on Apple silicon and Intel Macs with macOS 13 Ventura or later. Open the disk image, drag **PasteSlip** into **Applications**, then open the app. Click the clipboard in your menu bar or press `⇧⌘C` to see your history. [Download for Mac](https://pasteslip.com/downloads/PasteSlip.dmg?v=1.3.1-6)

This preview uses an ad-hoc signature. Apple has yet to notarize it, so macOS can block its first launch. [First-open information](https://pasteslip.com/#first-open)

## Find and reuse a clip

- **Search screenshot text.** Type a word or code visible in a copied image. After PasteSlip reads the image on your Mac, the matching line appears below its name. Select the image and press `⌥⌘C` to copy its recognized text. A copied Finder file is stored as a path. Copy the image itself to search its pixels.
- **Crop or redact.** Select an image and press `⌘E`. Drag around the area to keep, or choose **Redact** and drag over a detail to cover it in solid black. **Undo** reverses an edit before you apply it. **Apply** adds a flattened PNG called **Edited screenshot**. The original stays in history until deleted or evicted.
- **Clip together.** Click the checklist beside search. Pick a meeting time, a platform and an edited ticket in the order you want them to appear. You can also use `⌘↩` on each highlighted clip. The numbers follow your choices across searches. Click a numbered clip to remove it. Select it again to put it last.
- **Save and reuse.** With at least two clips selected, click **Clip together** or press `↩`. PasteSlip saves one item in history, copies it to the clipboard and keeps the popup open. Press `⌘P` to pin it, choose it with Return, or paste it later with `⌘V` in your app. You can still use the originals separately.
- **Paste into chat.** Click the message field, open PasteSlip and choose **Paste into chat** (`⌥↩`) on a saved group that contains images. In the ChatGPT Mac app, choosing the group with Return also uses this action. PasteSlip pastes the selected text as one editable message, then adds each image in selection order. Wait for attachments to appear before switching fields. You decide when to send. A single `⌘V` in a browser may paste only text.
- **Copy in parts.** If direct paste is off or Accessibility is unavailable, choose **Copy in parts…** on the saved group. Choose **Copy text** or **Copy image 1**, then press `⌘V` in the destination. Repeat for the other parts. You can also right-click the group to copy a part.
- **Choose the format that fits.** A rich-text destination can receive text and images together. A plain-text field receives the selected text and links on separate lines. The receiving app chooses the format it supports. Combine Finder files in their own selection. Combined clips have a 40 MB limit, counting paths for Finder files.
- **Keep a clip handy.** Press `⌘P` to pin it below the scrolling history. Right-click a pin to choose its shortcut letter. The default history holds 500 clips. Preferences also offers 100, 1,000 and 5,000. Pins count toward the limit and stay when older clips are evicted.

Hover over a copied image or a supported image file to see its preview and dimensions. Use **Preferences** to turn hover previews on or off.

## Default shortcuts

| Action | Shortcut |
|---|---|
| Open history from any app | `⇧⌘C` |
| Capture the display under the pointer to the clipboard | `⌥⇧⌘3` |
| Find and select a clip in the popup | Type to search, then `↑` or `↓` |
| Paste into chat or copy in parts on a saved clip with images | `⌥↩` |
| Clip together in selection mode (2+ clips) or choose a single clip in normal mode | `↩` |
| Add or remove the highlighted clip from the selection | `⌘↩` |
| Crop or redact the selected image | `⌘E` |
| Copy recognized text from the selected image | `⌥⌘C` |
| Paste a recent clip by its displayed number | `⇧⌘1–9` or `⌘1–9` |
| Paste a pinned clip by its assigned letter | `⇧⌘letter` |
| Pin or unpin the highlighted clip | `⌘P` |
| Delete the highlighted clip | `⌘⌫` |
| Clear history, including pins, with confirmation | `⌥⇧⌘⌫` |
| Open Preferences | `⌘,` |
| Quit | `⌘Q` |

Open history and capture display are global shortcuts. The others work in the popup. **Esc** clears a search, then cancels an active selection, then closes the popup. The gear beside search opens **Preferences**, where you can record shortcuts, adjust row spacing and tint, choose an appearance, or enable launch at login. The ellipsis beside the gear opens **About**, **Clear All History…** and **Quit**.

## Storage and permissions

PasteSlip saves text, file paths and clip metadata in `~/Library/Application Support/PasteSlip/history.json` and copied images in the adjacent `images/` directory. It skips recognized concealed and transient pasteboard types. An app that copies a password as ordinary text can still put it in history. Read about filtering, local image recognition, and removing stored copies in the [security and privacy policy](SECURITY.md).

macOS may ask for pasteboard access so PasteSlip can record copies. **Paste directly** uses Accessibility permission to send `⌘V` to the destination app. With that setting off, choose the saved clip and press `⌘V` yourself in the destination. The optional display capture uses macOS Screen Recording permission.

## Build and test

PasteSlip uses Swift 5.9 or later and AppKit. Install the Xcode Command Line Tools on macOS to build the app. Use full Xcode for `swift test`, or run the same core tests with the pinned open-source XCTest library using Command Line Tools.

```sh
git clone https://github.com/pabloiocom/pasteslip.git
cd pasteslip
./build.sh --universal --bundle-only
```

This stages `.build/PasteSlip.app` for both architectures. To build for your Mac, install in Applications and launch, run `./build.sh --run`.

| Check | Command |
|---|---|
| Core XCTest suite in Xcode | `swift test` |
| Core suite with Command Line Tools and a verified download of Swift corelibs XCTest | `python3 Scripts/test-core.py` |
| Site playback, layout and disk image download in Chrome and WebKit | `node Scripts/test-site.cjs` |
| Native pasteboard behavior with synthetic clips and an isolated receiver | `./Scripts/test-clipboard.sh` |
| Build a universal preview disk image in `dist/` | `./Scripts/package-dmg.sh --preview` |
| Mount and verify the website installer | `./Scripts/verify-website-installer.sh` |
| Run the ICM release checks and write the report under `.build/evals/` | `python3 icm/evals/run.py` |

For browser checks install Playwright, Chrome and WebKit. Set `PLAYWRIGHT_PATH` to an external module or `WEBKIT_EXECUTABLE` to a matching installed browser if needed. Run `python3 icm/evals/run.py --corelibs` for the whole suite with Command Line Tools.

The [ICM evaluation guide](icm/evals/CONTEXT.md) lists prerequisites, focused checks for the site and film, and how to attach CI evidence from the same commit.

For a notarized distribution, configure a Developer ID Application signing identity in `CODESIGN_IDENTITY` and a notarytool keychain profile in `NOTARY_PROFILE`. Running `./Scripts/package-dmg.sh` signs the app and disk image, submits the image for notarization and verifies the stapled ticket before replacing the website download.

## Uninstall

Quit PasteSlip from **More actions** and move `/Applications/PasteSlip.app` to the Trash. To remove saved history and images too, remove `~/Library/Application Support/PasteSlip/`.

## License and support

PasteSlip is free and licensed under [GPL-3.0-only](LICENSE). If it saves you time, you can choose a one-time amount to [support development](https://pasteslip.com/#support).

The original quick-paste shortcuts and non-activating menu workflow were inspired by [Maccy](https://github.com/p0deje/Maccy).

© 2026 pabloio. For commercial licensing or signed distribution inquiries, visit [pasteslip.com](https://pasteslip.com).
