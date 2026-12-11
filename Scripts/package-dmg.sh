#!/usr/bin/env bash
# Build the website download. Use --preview for an ad-hoc local test image.
set -euo pipefail
cd "$(dirname "$0")/.."

case "$#:${1:-}" in
    0:)
        : "${CODESIGN_IDENTITY:?Set the Developer ID Application signing identity}"
        : "${NOTARY_PROFILE:?Set the notarytool keychain profile}"
        if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
            echo "The website release requires a Developer ID Application identity." >&2
            exit 1
        fi
        signed_release=true
        output_dir=site/downloads
        ;;
    1:--preview)
        if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
            ./Scripts/verify-website-installer.sh
        fi
        export CODESIGN_IDENTITY=-
        signed_release=false
        output_dir=dist
        ;;
    *)
        echo "Usage: $0 [--preview]" >&2
        exit 1
        ;;
esac

./build.sh --universal --bundle-only
app="${PASTESLIP_SCRATCH:-.build}/PasteSlip.app"
codesign --verify --deep --strict --all-architectures "$app"
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/PasteSlip" -verify_arch "$arch"
done

mkdir -p "$output_dir"
work_dir="$(mktemp -d "$output_dir/.package.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT

mkdir "$work_dir/volume"
ditto "$app" "$work_dir/volume/PasteSlip.app"
ln -s /Applications "$work_dir/volume/Applications"
cp LICENSE "$work_dir/volume/LICENSE.txt"
image="$work_dir/PasteSlip.dmg"
hdiutil create -quiet -volname PasteSlip -fs HFS+ -format UDZO \
    -srcfolder "$work_dir/volume" "$image"

if [[ "$signed_release" == true ]]; then
    codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$image"
    xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
    spctl --assess --type open --context context:primary-signature "$image"
fi

hdiutil verify -quiet "$image"
mv -f "$image" "$output_dir/PasteSlip.dmg"
echo "Created $output_dir/PasteSlip.dmg"
