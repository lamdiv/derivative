# Derivative 1.0.8

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## What's new

- **Calls work.** Call and sign-in windows that a site opens now stay connected to the page, so video calls (like Facebook and Messenger) and "Sign in with…" windows can finish.
- **Screen sharing.** Sites can ask to share your screen; Derivative asks you every time.
- **Clear camera and microphone help.** If macOS has the camera, microphone or screen recording turned off for Derivative, a note explains it, with a button that opens the right switch in System Settings.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
