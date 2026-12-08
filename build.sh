#!/usr/bin/env bash
# Build, test, bundle, and install PasteSlip.
#
#   ./build.sh                        build release + install to /Applications
#   ./build.sh --run                  same, then launch
#   ./build.sh --universal            build universal (arm64 + x86_64) + install
#   ./build.sh --bundle-only          assemble .app bundle without installing
#   ./build.sh --universal --bundle-only
#   ./build.sh test                   run the unit test suite (requires Xcode)
#
# Optional environment variables:
#   PASTESLIP_SCRATCH     SwiftPM scratch path (default: .build)
#   PASTESLIP_DEST        Install directory (default: /Applications)
#   CODESIGN_IDENTITY     Developer ID Application identity (default: "-" ad-hoc)
set -euo pipefail
cd "$(dirname "$0")"

SCRATCH="${PASTESLIP_SCRATCH:-.build}"
DEST="${PASTESLIP_DEST:-/Applications}"
SIGN_ID="${CODESIGN_IDENTITY:--}"
BUNDLE_ID="com.pabloio.pasteslip"

RUN_AFTER=false
UNIVERSAL=false
BUNDLE_ONLY=false

for arg in "$@"; do
    case "$arg" in
        test)
            exec swift test --scratch-path "$SCRATCH"
            ;;
        --run)
            RUN_AFTER=true
            ;;
        --universal)
            UNIVERSAL=true
            ;;
        --bundle-only)
            BUNDLE_ONLY=true
            ;;
        -h|--help)
            sed -n '2,15p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 1
            ;;
    esac
done

if [[ "$UNIVERSAL" == true ]]; then
    echo "▸ Building PasteSlip (universal release: arm64 + x86_64)…"
    swift build -c release --arch arm64 --arch x86_64 --scratch-path "$SCRATCH"
    BIN="$(swift build -c release --arch arm64 --arch x86_64 --scratch-path "$SCRATCH" --show-bin-path)/PasteSlip"
else
    echo "▸ Building PasteSlip (release)…"
    swift build -c release --scratch-path "$SCRATCH"
    BIN="$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)/PasteSlip"
fi

if [[ ! -f "$BIN" ]]; then
    echo "Expected binary not found at $BIN" >&2
    exit 1
fi

APPDIR="$SCRATCH/PasteSlip.app"

echo "▸ Assembling PasteSlip.app…"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/Contents/MacOS" "$APPDIR/Contents/Resources"
cp Resources/Info.plist "$APPDIR/Contents/Info.plist"
cp "$BIN" "$APPDIR/Contents/MacOS/PasteSlip"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APPDIR/Contents/Resources/AppIcon.icns"
fi

if [[ "$SIGN_ID" == "-" ]]; then
    # Identifier-only designated requirement so TCC Accessibility grants
    # survive local rebuilds instead of re-prompting on every ad-hoc hash.
    codesign --force --sign - \
        -r="designated => identifier \"$BUNDLE_ID\"" "$APPDIR"
else
    codesign --force --sign "$SIGN_ID" \
        --options runtime --timestamp "$APPDIR"
fi

if [[ "$BUNDLE_ONLY" == true ]]; then
    echo "✓ Assembled $APPDIR"
    exit 0
fi

# Quit a running instance before replacing it.
osascript -e 'tell application "PasteSlip" to quit' >/dev/null 2>&1 || true
pkill -x PasteSlip >/dev/null 2>&1 || true
sleep 0.5

rm -rf "$DEST/PasteSlip.app"
ditto "$APPDIR" "$DEST/PasteSlip.app"
echo "✓ Installed $DEST/PasteSlip.app"

if [[ "$RUN_AFTER" == true ]]; then
    open "$DEST/PasteSlip.app"
    echo "✓ Launched"
fi
