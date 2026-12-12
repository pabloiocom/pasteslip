#!/usr/bin/env bash
# Exercise real pasteboard consumers with synthetic data and a private board.
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d "${TMPDIR:-/tmp}/pasteslip-clipboard.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
swiftc -swift-version 5 -emit-library -emit-module -module-name PasteSlipCore \
    Sources/PasteSlipCore/*.swift -emit-module-path "$stage/PasteSlipCore.swiftmodule" \
    -o "$stage/libPasteSlipCore.dylib"
swiftc -swift-version 5 -I "$stage" -L "$stage" -lPasteSlipCore \
    Sources/PasteSlip/{Settings,ClipboardWatcher,CombinedPaste,ChatPaste,Paster,PopupAppearance,ShortcutSettings,MenuRowCell,SelectionBar}.swift \
    Scripts/ClipboardCheck.swift Scripts/ChatPasteCheck.swift -o "$stage/check"
"$stage/check"
