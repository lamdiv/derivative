# Derivative 1.0.2

Signed and notarized by Apple, for Apple Silicon Macs running macOS 14 or later.

## What's new

- **Split view like Arc.** Press ⌃⇧= (or right-click a tab → Open in Split View) for an empty pane, then pick any open tab or type an address to fill it. Each pane has its own header with back, forward, reload, the address and a close button.
- **A cleaner peek.** Peek opens as a card with its own header, and buttons beside it to close, keep as a tab, or open in split view.
- **Developer Tools in the window.** Inspect and ⌥⌘I open DevTools docked beside the page. Dock them right, left or bottom from DevTools' own menu, or pick a separate window under View → Developer Tools Position. Drag the edge to resize.
- **Fuller tab menu.** Right-click a tab to split it, reload, mute, pin, add to Favorites, move it to another Space or folder, or close other tabs.
- **Search says "Switch to Tab →"** for tabs you already have open.
- **Softer look.** The current tab and Favorites drop their outlines for a brighter, raised fill. The Private Space header is simpler.

## Install or update

Choose **Derivative → Check for Updates…**, or click the Update button in the sidebar. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Your Spaces, tabs and sign-ins are kept.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Known limits

- Extension panels can't tell which site you're on, so per-site buttons inside them (like "disable on this site") don't work yet. The extension itself still works on every page.
- The Chrome Web Store opens in its own window and suggests switching to Chrome. You can ignore that.
- DRM video (Netflix, Disney+, Spotify) and sync are not supported yet.
