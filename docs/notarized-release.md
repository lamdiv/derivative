# Derivative 1.0.7

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## What's new

- **Buttons inside embedded tools work again.** Clicking a button that opens a new tab from inside an embedded page, like MyMathLab's Improve score, opens it again. Each click still opens at most one tab.
- **Cleaner peek.** The page in a peek no longer shows rounded corners under its top bar.
- **Steadier quitting.** Fixed a crash when quitting after Derivative saved or checked a password.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
