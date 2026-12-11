# Distribution

The public site is the static [site directory](../../site/). Its main assets are HTML, CSS, JavaScript, the current demo and poster, and a universal app inside `site/downloads/PasteSlip.dmg`. [Info.plist](../../Resources/Info.plist) owns the release version, build and bundle identifier.

1. Build on a Mac. [build.sh](../../build.sh) supports staging the bundle without installing it. [package-dmg.sh](../../Scripts/package-dmg.sh) packages the universal disk image. Check the signing mode and first-open instructions against the artifact being released.
2. Run [verify-website-installer.sh](../../Scripts/verify-website-installer.sh) against the actual website download. It mounts the DMG read-only and compares its embedded app metadata with the source plist, checks both architectures and verifies the signature.
3. Film the current app using invented clips and an isolated pasteboard. Inspect the first frame, the visible interaction and the destination result. Check desktop and narrow viewports, keyboard controls, captions, autoplay and reduced-motion behavior with [test-site.cjs](../../Scripts/test-site.cjs).
4. Run the [release evaluations](../evals/CONTEXT.md). Reviewers cite film timestamps, native test output, screenshots and versioned product sources. Keep credentials and operational account details outside this repository.
5. The operator authorizes a specific Git revision for production. Upload the reviewed `site/` tree from that SHA. After release, compare the public bytes with the same revision and follow the legacy media redirects. Capture the canonical production revision and deployment URL with the completed report.

Public verification begins at [pasteslip.com](https://pasteslip.com/). The [www hostname](https://www.pasteslip.com/) and [stable Pages address](https://pasteslip.pages.dev/) serve the same release. A file URL returning status 200 can still be the HTML fallback. The media type and content hash identify the actual asset.
