# Derivative 1.0.0 (5)

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## What's new

- **Uploads accept every file type a site allows.** The file picker used to offer only the first type (on X, just ".pjp"). Picking several files, folders and "Save as" work too.
- **Favorites fit 4 per row** at the normal sidebar width, and follow the width live as you resize, like Arc.
- **Cleaner history.** Login, two-step verification and password-reset pages are no longer saved or suggested.
- **Clearer address bar.** Long site names keep their beginning ("edgeframe.li…").

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
