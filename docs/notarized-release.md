# Derivative 0.1.0-preview.10

A signed and Apple-notarized preview for Apple Silicon Macs running macOS 14 or later.

## New in this preview

- Split view works like Arc: drag a tab from the sidebar onto the left or right half of the page.
- The Pinned section no longer leaves empty space when nothing is pinned. A slim "Drop here to pin" target appears while you drag a tab.

## Install or update

On preview.6 or later, choose **Derivative → Check for Updates…**. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Existing browsing data is kept. Users on preview.5 or earlier need this one manual installation to enable in-app updates.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Limits

H.264/AAC, MP4 streaming, and DRM remain unavailable, so some videos will not play. Extensions, sync, and private browsing are not implemented. This remains an early development preview.
