<p align="center">
  <img src="assets/icon.svg" width="88" height="88" alt="Derivative logo" />
</p>

<h1 align="center">Derivative</h1>
<p align="center"><strong>A new home for Arc fans.</strong></p>
<p align="center">The sidebar, Spaces, favorites and little touches you loved about Arc,<br />in a native Mac browser powered by Chromium. Free, and still growing.</p>
<p align="center">
  <strong><a href="https://github.com/lamdiv/derivative/releases/download/v1.0.8/Derivative-1.0.8-macos-arm64.dmg"><img src="assets/apple.svg" width="16" height="16" alt="" /> Download for Mac</a></strong><br />
  Version 1.0.8 · Apple Silicon · macOS 14+ · Signed &amp; notarized
</p>
<p align="center">
  <a href="#coming-from-arc">Coming from Arc</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="https://derivativebrowser.com">Website</a> ·
  <a href="docs/shortcuts.md">Shortcuts</a> ·
  <a href="native/README.md">Build guide</a> ·
  <a href="docs/architecture.md">Architecture</a>
</p>

---

Missing Arc? Derivative is a small, independent browser for the Mac built around the same ideas: Spaces for the parts of your day, favorites one click away, and a sidebar that gets out of the way. The interface is native SwiftUI and AppKit; websites run in Chromium, so the web works the way you expect.

[![Derivative 1.0 film: a calm, private browser for Mac](assets/demo/derivative-1.0-promo.jpg)](assets/demo/derivative-1.0-promo.mp4)

**[▶ Watch the Derivative film](assets/demo/derivative-1.0-promo.mp4)** (25 seconds) · **[Feature tour](assets/demo/derivative.webm)** ([MP4](assets/demo/derivative.mp4)) · Music credits in [CREDITS.md](assets/demo/CREDITS.md).

## Coming from Arc

Most of what you reach for in Arc is already here, in the same place.

| In Arc | In Derivative |
| :--- | :--- |
| Sidebar with Spaces | Sidebar with Spaces, on the left or right; swipe or **⌃1–9** to switch |
| Favorites | Up to 12 favorite tiles per Space |
| Pinned and Today tabs | Pinned, Today and folders |
| Clear Today | **Clear** keeps the tab you're on; press again to clear it too |
| Auto-archive | Unused Today tabs archive themselves; type "archive" in **⌘T** |
| Command bar (**⌘T**) | **⌘T** for sites, search, open tabs, commands and past pages |
| Peek | **⇧-click** a link for a floating card |
| Split View | Drag a tab onto another, or **⌃⇧=** |
| Profiles per Space | Each Space keeps its own sign-ins, passwords and extensions |
| Space colors | Ten two-tone themes with gradient sidebars |
| Chrome extensions | Chrome Web Store extensions, pinnable next to the address bar |

**Bringing your stuff over:** **Settings → Import → Arc** copies your Arc bookmarks and history. Export your passwords from Arc as a CSV and import them in **Passwords**. Arc's Spaces and pinned tabs aren't in its export files, so set those up again here.

Not here yet: Boosts, Easels, Notes, Little Arc windows and sync between Macs.

## Get started

1. **[Download Derivative 1.0.8 (.dmg)](https://github.com/lamdiv/derivative/releases/download/v1.0.8/Derivative-1.0.8-macos-arm64.dmg)** for Apple Silicon Macs on macOS 14 or later.
2. Open the DMG and drag **Derivative** to **Applications**.
3. Bring your bookmarks and history over from **Settings → Import**: straight from Arc, Chrome, Brave or Edge, or from a bookmarks file exported by Safari or Firefox.

The app is Developer ID signed and notarized by Apple. Updates arrive inside the app: an **Update** button appears in the sidebar, or choose **Derivative → Check for Updates…**. The ZIP, checksums and release notes are on the **[release page](https://github.com/lamdiv/derivative/releases/tag/v1.0.8)**.

## What's inside

### Spaces and tabs
- **Spaces** keep separate sign-ins, cookies, favorites, extensions and colors. Swipe or press **⌃1–9** to switch.
- **Favorites**: up to 12 tiles per Space, always one click away.
- **Pinned, Today and folders** keep tabs in order. Unused Today tabs can archive themselves; type "archive" in **⌘T** to find them.
- **Clear** closes everything in Today except the tab you're on. Press it again to close that one too. Pinned tabs and favorites stay.
- **Right-click a tab** to move it to another Space, split it, duplicate, pin, mute and more.
- **Private Spaces** (**⇧⌘N**) keep no history, cookies or logins once closed.

### Browsing
- **⌘T search** opens sites, searches the web, jumps to open tabs ("Switch to Tab →"), runs commands and finds past pages. Remove a suggestion with its × or **⇧⌫**.
- **Split view**: drag one tab onto another, or press **⌃⇧=** to pick a page for an empty side. Each side has its own header, and the divider is resizable.
- **Peek**: **⇧-click** a link to open it in a floating card. Keep it as a tab, open it in a split, or press Esc to close.
- **Pop-up protection**: one click opens at most one tab, and pages can't open tabs on their own. Allow pop-ups per site from **Site controls**.
- **Site controls** hold each site's permissions (camera, microphone, location, notifications, clipboard, pop-ups), zoom and extensions.
- **Media**: WebM/VP9/Opus and H.264/AAC, including MP4 streaming.

### Passwords
- Derivative offers to **save or update a password** after you sign in, and fills it next time. Each Space keeps its own.
- Import password CSVs and choose how duplicates are handled. Manage everything in **Passwords**.

### Extensions
- Install extensions from the **Chrome Web Store** through the **Extensions** menu. A card shows where a new one lives, with a one-click **Pin to Address Bar**.

### Developers
- **Developer Tools** dock inside the window on the right, left or bottom, or open in their own window (**View → Developer Tools Position**). Drag the seam to resize.

### Make it yours
- Sidebar on the **left or right**, **fixed, floating or hidden** (**⌘S**), with a draggable width.
- Ten two-tone Space themes (Lavender, Ocean, Mint, Aurora, Midnight, Rose, Sunset, Coral, Amber, Graphite), a Vivid option, and light, dark or system appearance.
- Liquid Glass on macOS 26 and later, with a frosted look on earlier systems.

## Handy shortcuts

| Shortcut | Does |
| :--- | :--- |
| **⌘T** | Search or open a new tab |
| **⌘L** | Edit the current address |
| **⌘S** | Show or hide the sidebar |
| **⇧⌘N** | New Private Space |
| **⌃1–9** | Switch Spaces |
| **⌃Tab** | Cycle recent tabs |
| **⌃⇧=** | Split with a page you pick |
| **⇧-click** | Peek at a link |
| **⌘F** | Find on the page |
| **⌘+ / ⌘− / ⌘0** | Zoom in, out, reset |
| **⌘,** | Settings |

Every shortcut is in **[the shortcut reference](docs/shortcuts.md)**.

## Your browsing stays on your Mac

There is no account and no sync service. Each Space has its own cookies, website storage and saved passwords; history is shared across Spaces in the app and kept on your Mac.

- **Clear history** removes browsing history and recently closed tabs. Favorites and open tabs stay.
- **Clear cookies** removes cookies in every Space. Other website storage stays, so you may remain signed in to some sites.
- **Private Spaces** use in-memory storage that is gone when they close.

Website permission prompts name the site that asks, and your answer can be remembered per site in Site controls. Storage details are in the [architecture guide](docs/architecture.md).

## Not there yet

- **Sync** between Macs.
- **DRM video** (Netflix, Disney+, Spotify web).
- **Intel Macs**: Derivative is built for Apple Silicon only.
- Split arrangements and download history last for the current session.

## Build from source

You need **Python 3.12+** and Apple's command-line tools (`xcode-select --install`). The build uses the pinned CEF engine; it does not compile Chromium.

```sh
git clone https://github.com/lamdiv/derivative.git
cd derivative
python3 native/scripts/build.py
open "native/build/Derivative.app"
```

The first build downloads the engine and tools; later builds reuse them. Source builds are ad-hoc signed. Custom engine builds with H.264/AAC, profile storage and the signing workflow are covered in the [build guide](native/README.md) and [release guide](docs/releases.md).

## For contributors

The app lives in [`native/Sources`](native/Sources): SwiftUI and AppKit for the interface, and `Browser.mm` for the Chromium (CEF) side. The [architecture guide](docs/architecture.md) explains how they fit together.

```sh
npm ci                     # Node.js 22.12+, test tools only
npm test                   # State, search, import, engine, Keychain and favicon checks
npm run build              # Build the app
npm run test:integration   # Drives the real app with temporary profiles
```

Integration tests launch the app with throwaway profiles and local pages; run them one at a time. See the [testing guide](native/README.md#verify) and [verification notes](docs/verification.md).
