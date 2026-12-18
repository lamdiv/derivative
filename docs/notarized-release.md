# Derivative 1.0.3

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## What's new

- **History without repeats.** A page is one history entry, even when it changes its address as it loads. One Google search with an AI Overview is now one entry, and old duplicates are cleaned up.
- **No more tab floods.** A click opens at most one tab, and ads inside a page can't open tabs on their own. Blocked ones show the pop-up notice, where you can allow the site.
- **The right icons.** Google Docs, Sheets and Slides each show their own icon, and pages whose first icon fails now try the next one.
- **Find new extensions.** After you add one from the Chrome Web Store, a card points to Site controls, where extensions live, with a one-click Pin to Address Bar.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
