# Derivative 0.1.0-preview.6

A signed and Apple-notarized preview for Apple Silicon Macs running macOS 14 or later.

## New in this preview

- In-app updates through Sparkle 2: **Derivative → Check for Updates…** and Settings → General update preferences. Update archives and the HTTPS update feed are signed with Ed25519; the app and installer remain Developer ID signed and Apple-notarized. System profiling is disabled.
- Preview.5 and earlier require one manual installation of this version. Future updater-enabled releases can be installed through the app.

- Import bookmarks and browsing history through Settings → Import, with profile selection, a preview, and a destination Space. Chrome, Brave, Edge, Chromium, Arc's Chromium profiles, Firefox, and exported bookmarks HTML are supported. Imported bookmarks become pinned tabs in folders; existing favorites stay intact.
- Import password CSVs through Derivative's native settings, with progress, results, and per-entry choices to keep or replace existing passwords. Chromium handles parsing and encrypted storage. Passwords stay separate for each Space, and selected saved credentials autofill in embedded tabs.
- Explain locked history databases, including Arc's exclusive lock while running. Preview keeps any readable bookmarks and offers a retry. Quit the source browser completely with ⌘Q to include its history.

## Install or update

Quit Derivative, open the DMG, and drag Derivative to Applications. Replace the existing app when prompted. Your current browsing data is kept. The installer retains the pastel drag-to-Applications layout.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Import notes

Arc's native Spaces and pinned tabs are not read from its proprietary sidebar format; use a bookmarks HTML export for those saved links where available. Cookies, website sign-ins, payment details, extensions, and passkeys are not transferred by these import flows. Exported password CSV files contain readable passwords: remove the export after checking the import.

## Verification and limits

Replacing an existing password may request Touch ID or your Mac password. This security check is retained. Unattended release verification covers new-password import and keeping existing conflicts; protected replacement requires a separate interactive authentication check.

The hardened signed app passes browser navigation/input checks, real-Keychain encrypted-cookie persistence, and password import/edit/autofill tests across restart. Password checks cover native duplicate choices, per-Space isolation, encrypted database values, and privileged-page boundaries. Synthetic fixtures also cover bookmark/history formats, exclusive history locks, retries, and atomic import failures.

H.264/AAC, MP4 streaming, and DRM remain unavailable. Extensions, sync, and private browsing are not implemented. Automatic password save/update prompts across websites still need broader testing. This remains an early development preview.
