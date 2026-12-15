# Derivative 1.0.1

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## What's new

- **Saves your passwords.** After you sign in, Derivative offers to save the password (or update it if it changed, or never ask for that site). Next time, click the username box and it fills in. Works with two-step sign-ins like Google's.
- **Extensions work properly.** Clicking an extension opens its panel the way Chrome does, and it can see the site you're on, so blockers like uBlock Origin Lite work.
- **Paste without formatting.** ⇧⌘V pastes plain text; ⇧⌘Z redoes.
- **Split view close buttons.** Each side of a split has its own ×, and the × in the sidebar now closes the tab you're pointing at.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
