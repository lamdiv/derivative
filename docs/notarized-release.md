# Derivative 0.1.0-preview.7

A signed and Apple-notarized preview for Apple Silicon Macs running macOS 14 or later.

## New in this preview

- Cleaner browser chrome with soft neutral surfaces, subtle pastel Space accents, quieter borders, and simpler favorite highlights in light and dark themes.
- More responsive ⌘T and new-tab search: native text editing updates immediately, suggestion matching runs in the background, and favicon decoding stays off the UI thread.
- Result lists scroll for keyboard navigation without moving underneath a hovering pointer. Enter uses the current text even when a suggestion update is pending.
- Safer reuse of the pinned updater framework during concurrent builds.

## Install or update

On preview.6 or later, choose **Derivative → Check for Updates…**. For a manual installation, quit Derivative, open the DMG, and drag Derivative to Applications, replacing the existing app. Existing browsing data is kept. Users on preview.5 or earlier need this one manual installation to enable in-app updates.

The application and DMG are Developer ID signed and notarized by Apple, with tickets attached. macOS may still show its normal downloaded-app confirmation.

The ZIP is an alternative to the DMG. `SHA256SUMS` verifies the DMG, ZIP, and `build-info.json`; the manifest identifies the source commit, engine, signing team, and notarization submissions.

## Import notes

Arc's native Spaces and pinned tabs are not read from its proprietary sidebar format; use a bookmarks HTML export for those saved links where available. Cookies, website sign-ins, payment details, extensions, and passkeys are not transferred by these import flows. Exported password CSV files contain readable passwords: remove the export after checking the import.

## Verification and limits

Replacing an existing password may request Touch ID or your Mac password. This security check is retained. Unattended release verification covers new-password import and keeping existing conflicts; protected replacement requires a separate interactive authentication check.

The hardened signed app passes browser navigation/input checks, real-Keychain encrypted-cookie persistence, and password import/edit/autofill tests across restart. Password checks cover native duplicate choices, per-Space isolation, encrypted database values, and privileged-page boundaries. Synthetic fixtures also cover bookmark/history formats, exclusive history locks, retries, and atomic import failures.

H.264/AAC, MP4 streaming, and DRM remain unavailable. Extensions, sync, and private browsing are not implemented. Automatic password save/update prompts across websites still need broader testing. This remains an early development preview.
