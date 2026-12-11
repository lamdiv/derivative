# Derivative 0.1.0-preview.9

A signed and Apple-notarized preview for Apple Silicon Macs running macOS 14 or later.

## New in this preview

- A new app icon: a flat d′ with a soft white-to-lilac blend, on a deep violet tile with a rose glow.
- Find in page (⌘F), idle tab sleep, and a popup blocker.
- Tabs playing audio show a speaker you can click to mute.
- Permission prompts only appear for the tab you are looking at.
- Richer two-tone Space themes with gradient sidebars, a Vivid color intensity, and a calmer near-neutral dark mode.
- Solid Arc-style favorite tiles tinted with the Space color.
- Downloads open on hover, with a download card for the current download.
- Auto-archive for old tabs, a peek card, ⌘T commands, and session restore after restarting.
- `chrome://` internal pages open in a tab.

## Install or update

On preview.6 or later, choose **Derivative → Check for Updates…**. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Existing browsing data is kept. Users on preview.5 or earlier need this one manual installation to enable in-app updates.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Limits

H.264/AAC, MP4 streaming, and DRM remain unavailable, so some videos will not play. Extensions, sync, and private browsing are not implemented. This remains an early development preview.
