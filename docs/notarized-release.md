# Derivative 1.0.0

Derivative 1.0. Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## New in 1.0

- **Extensions.** Install extensions from the Chrome Web Store: ad blockers like uBlock Origin Lite, Dark Reader, translators and more. Find them in the new **Extensions** menu, pin your favorites next to the address bar, and manage them from Site Controls. Each Space keeps its own extensions.
- **Sharper site icons.** Sites that block simple icon requests, like Crunchyroll, now show their real icon once you open them.
- **Videos just play.** MP4/H.264 video and AAC audio, from the previous release, are part of 1.0.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
