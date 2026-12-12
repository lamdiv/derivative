# Derivative 0.1.0-preview.11

A signed and Apple-notarized preview for Apple Silicon Macs running macOS 14 or later.

## New in this preview

- **Welcome:** a new full-window welcome on first launch. A curve is plotted, its tangent slides along, and it turns into the d′. Then pick a colour, import from your browser, and make Derivative your default. Replay it from ⌘T → "Show welcome tour".
- **Settings** opens in its own window with icon tabs across the top, in plain grey.
- **Private browsing:** File → New Private Tab (⇧⌘N) opens a Private Space that keeps nothing once you close it.
- **Peek:** ⇧-click a link to glance at it in a card. Holding ⇧ over a link preloads it, so the card appears without a flash. ⌘-click opens a background tab.
- **Link hints:** hovering a link shows its address in a small pill at the bottom of the page, like Arc.
- **Site controls:** the panel behind the address shows share, copy, find and developer tools, zoom and sound for the tab, and this site's permissions.
- **Site permissions** (camera, microphone, location, notifications, pop-ups) are remembered for each Space and can be reset in Settings → Privacy.
- **Split view:** a close button on the split group and View → Separate Split View.
- **Import:** only browsers that are installed are listed, with app icons. Chrome and Brave work after you allow access once.
- Sharper favicons on favorite tiles, and the Dusk icon on the new-tab page and in About.

## Install or update

On preview.6 or later, choose **Derivative → Check for Updates…**. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Existing browsing data is kept. Users on preview.5 or earlier need this one manual installation to enable in-app updates.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Limits

H.264/AAC, MP4 streaming, and DRM remain unavailable, so some videos will not play. Extensions and sync are not implemented. This remains an early development preview.
