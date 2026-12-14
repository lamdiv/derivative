<p align="center">
  <img src="assets/icon.svg" width="88" height="88" alt="Derivative logo" />
</p>

<h1 align="center">Derivative</h1>
<p align="center">A little space for a curious internet.</p>
<p align="center"><strong>A native macOS browser, powered by Chromium.</strong><br />Inspired by the little things that made Arc feel like home.</p>
<p align="center">
  <strong><a href="https://github.com/lamdiv/derivative/releases/download/v1.0.0-7/Derivative-1.0.0-7-macos-arm64.dmg"><img src="assets/apple.svg" width="16" height="16" alt="" /> Download for Mac</a></strong><br />
  Apple Silicon · macOS 14+ · v1.0.0 (7) · Signed &amp; notarized
</p>
<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="https://derivativebrowser.com">Website</a> ·
  <a href="native/README.md">Build guide</a> ·
  <a href="docs/shortcuts.md">Shortcuts</a> ·
  <a href="docs/architecture.md">Architecture</a>
</p>

---

Derivative (d) is a small, independent browser for macOS. Spaces for different parts of your day. Favorite places within reach. A floating sidebar that gets out of the way. Soft pastel themes and native glass that make it feel at home on your Mac.

**Version 1.0 · macOS 14+ · Apple Silicon**

[![Derivative 1.0 film: a calm, private browser for Mac](assets/demo/derivative-1.0-promo.jpg)](assets/demo/derivative-1.0-promo.mp4)

**[▶ Watch the Derivative 1.0 film](assets/demo/derivative-1.0-promo.mp4)** (25 seconds, with an original soundtrack).

### A longer tour

[![Derivative feature tour: light appearance, favorites, command search, split view, sidebar relocation, and Spaces](assets/demo/derivative.gif)](assets/demo/derivative.webm)

A native app tour starting in light mode, with on-screen shortcut labels. Favorites, search, split view, sidebar toggling and left/right placement, Spaces, themes, zoom, and downloads. Edited at 1.15× speed; the GIF is a shorter preview. **[Watch WebM](assets/demo/derivative.webm)** · **[Download MP4](assets/demo/derivative.mp4)**

Music: “Bossa Antigua” by Kevin MacLeod, licensed under CC BY 4.0. [Soundtrack credits](assets/demo/CREDITS.md).

## A little room for everything

| | |
| :--- | :--- |
| **Spaces** | Separate website sign-ins, colors, and favorites. Swipe to switch. |
| **Your favorite places** | Up to 12 favorites per Space. Open favorites have a border; right-click to close their tab while keeping the saved tile. |
| **A quieter sidebar** | Put it on the left or right. Keep it fixed, floating, or hidden, and drag its inner edge to resize. |
| **Extensions** | Install ad blockers, Dark Reader and more from the Chrome Web Store through the **Extensions** menu, and pin them next to the address bar. Each Space keeps its own. |
| **Private Spaces** | Press **⇧⌘N** for a Space that forgets everything when you close it. |
| **Search, one shortcut away** | Press **⌘T**, type, and confirm. A new tab opens when you're ready. Remove a past page from suggestions with its × or **⇧⌫**. |
| **Passwords, carried over** | Import password CSVs through native settings, choose how to handle duplicates, and keep credentials separate for each Space. |
| **Bring your bookmarks** | Settings → Import brings over bookmarks and history from browser profiles or exported bookmark HTML. |
| **Tabs that stay tidy** | Pin tabs, make folders, or clear Today while keeping pinned tabs and favorites. |
| **Two pages together** | Drag one tab onto another for a live, resizable split view. |
| **A little personality** | Ten two-tone Space themes (Lavender, Ocean, Mint, Aurora, Midnight, Rose, Sunset, Coral, Amber, Graphite) with gradient sidebars, a Vivid option, and light, dark, and system appearance. |

The interface is built with **SwiftUI and AppKit**. Websites run in **Chromium through CEF**. Liquid Glass is available on macOS 26+, with a frosted fallback on earlier systems.

## Get started

**[Download for macOS (.dmg)](https://github.com/lamdiv/derivative/releases/download/v1.0.0-7/Derivative-1.0.0-7-macos-arm64.dmg)** for Apple Silicon, macOS 14 or later. Open the DMG and drag **Derivative** to **Applications**. Find the ZIP alternative, SHA-256 checksums, and release notes on the **[release page](https://github.com/lamdiv/derivative/releases/tag/v1.0.0-7)**.

The current release is **Developer ID signed and notarized by Apple**, with notarization tickets attached to the app and DMG. macOS may still show its normal downloaded-app confirmation. Updates arrive in the app: an **Update** button appears in the sidebar, or choose **Derivative → Check for Updates…**.

### Build from source

You'll need **Python 3.12+** and **Apple's command-line tools** with Swift and C++ support. Install the tools with `xcode-select --install` if needed. This builds with the supplied CEF engine; it does not compile Chromium from source.

```sh
git clone https://github.com/lamdiv/derivative.git
cd derivative
python3 native/scripts/build.py
open "native/build/Derivative.app"
```

The first build downloads the pinned browser engine and build tools. Later builds reuse them. Node.js is needed only for development tests.

For setup details, profile storage, and custom engine builds, see the **[build guide](native/README.md)**.

## Make yourself at home

- **⌘T** — search or open a new tab.
- **⌘L** — edit the current address.
- **⌘S** — show or hide the sidebar.
- **⌘+ / ⌘− / ⌘0** — zoom in, zoom out, or reset. A brief badge shows the percentage.
- **⌘,** — choose your appearance, sidebar position, width, and Space colors.

Drag a favorite into **Pinned** or **Today** to put its open page in that section while keeping the saved favorite. Drag it onto a Space icon to move the saved favorite between Spaces. Drop onto the middle of another tab to split; use its top or bottom edge to reorder.

Right-click favorites and tabs for their menus. The download button at the bottom of the sidebar opens recent downloads. Find every shortcut in **[the shortcut reference](docs/shortcuts.md)**.

## Your browsing, on your Mac

Each Space has separate cookies and website storage. Favorites are separate too; browsing history is shared within the app. There is no built-in sync service.

- **Clear history** also clears recently closed tabs and old browsing sessions in migration backups. Saved favorites and current tabs remain.
- **Clear cookies** removes cookies across Spaces. Other website storage remains, so this may not sign you out of every site.
- **Delete a Space** currently removes its organization and favorites, while retaining its website-data directory.

Website permission prompts identify the requesting site. A granted permission may be remembered. These controls are still being developed; this is not a claim of a completed security audit. See [storage and architecture](docs/architecture.md) for implementation details.

## Still taking shape

Derivative is built around one main window. Chrome Web Store extensions are supported (extension panels can't yet see the current site). Sync is not implemented yet. In-app updates are available through **Derivative → Check for Updates…**, with automatic checking and installation preferences in Settings → General. Local password management and CSV import are available. Automatic save/update prompts across websites still need broader testing.

The engine plays **WebM/VP9/Opus and H.264/AAC**, including MP4 streaming. DRM services (Netflix, Disney+, Spotify) are not supported yet. Some sign-in and media services still need further testing. See [media compatibility](native/README.md#video-compatibility-and-engine-builds) for details.

Tabs and organization restore after restarting. Unsaved forms, split arrangements, and download history last for the current session. The current download is Developer ID signed and notarized; source builds remain ad-hoc signed unless you use the [distribution workflow](docs/releases.md).

## For contributors

The app lives in [`native/Sources`](native/Sources). The [architecture guide](docs/architecture.md) explains how the native interface and Chromium fit together.

```sh
npm ci                 # Node.js 22.12+; test tools only
npm test               # State, engine packaging, and favicon checks
npm run build          # Build the native app
npm run test:integration
```

Run GUI tests sequentially. They use temporary profiles and local webpages. See the [testing guide](native/README.md#verify) and [verification notes](docs/verification.md) for coverage and limits.
