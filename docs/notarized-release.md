# Derivative 1.0.0 (4)

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## Fixes

- **Enter searches what you type.** "Search for …" is now the first suggestion in ⌘T and the address bar, so it no longer disappears when many tabs and pages match. A typed address, a site that starts with your text ("yout" → YouTube) or a matching command still comes first.
- **Site icons stay after a restart.** Icons for sites that block simple icon requests are now remembered, so favorites no longer fall back to a letter. Private Spaces are not remembered, and Clear cache removes them.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
