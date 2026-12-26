# Derivative 1.0.9

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## What's new

- **Protected video plays.** Crunchyroll, Netflix, Disney+ and other sites with copy-protected video now open those tabs in Apple's WebKit, which has FairPlay built in. Everything else stays on Chromium. In those tabs, sign in once more; Chrome extensions and password saving aren't available there.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
