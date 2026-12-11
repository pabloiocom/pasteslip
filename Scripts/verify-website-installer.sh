#!/usr/bin/env bash
# Check the disk image that the website actually serves.
set -euo pipefail
cd "$(dirname "$0")/.."

mount_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/pasteslip-dmg.XXXXXX")"
trap 'rmdir "$mount_dir"' EXIT
hdiutil attach -quiet -verify -readonly -nobrowse -mountpoint "$mount_dir" site/downloads/PasteSlip.dmg
trap 'hdiutil detach -quiet "$mount_dir" && rmdir "$mount_dir" || exit 1' EXIT

app="$mount_dir/PasteSlip.app"
for key in CFBundleShortVersionString CFBundleVersion CFBundleIdentifier; do
    expected="$(plutil -extract "$key" raw -o - Resources/Info.plist)"
    actual="$(plutil -extract "$key" raw -o - "$app/Contents/Info.plist")"
    if [[ "$actual" != "$expected" ]]; then
        echo "Website installer $key is '$actual', expected '$expected'." >&2
        exit 1
    fi
done
codesign --verify --deep --strict --all-architectures "$app"
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/PasteSlip" -verify_arch "$arch"
done
echo "Verified website installer."
