#pragma once
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
void DerivativeCreatePage(const char* id, const char* space, const char* url);
void DerivativeSelectPage(const char* id);
void DerivativeClosePage(const char* id);
void DerivativeRequestQuit(void);
int DerivativePageCount(void);
void DerivativeNavigate(const char* url);
void DerivativeBack(void);
void DerivativePageCommand(const char* id, int command);
void DerivativeForward(void);
void DerivativeReload(void);
int DerivativePageZoom(void);
bool DerivativeTestZoomKey(int key, bool shift, bool command, bool option);
void DerivativeSetPageZoom(int percent);
bool DerivativePageMuted(void);
void DerivativeSetPageMuted(bool muted);
void DerivativeFocusPage(void);
void DerivativeStop(void);
void DerivativeHardReload(void);
void DerivativeSetSplit(const char* first, const char* second, double ratio);
void DerivativeLayoutPages(void);
void DerivativeClearData(const char* target);
void DerivativeCancelDownload(const char* id);
void DerivativeDownloadUpdate(const char* id, const char* name, const char* path, const char* status, double received, double total);
void DerivativeCancelTabClose(const char* id);
void DerivativePageFocused(const char* id);
void DerivativeWebsiteFullscreen(bool fullscreen);
void* DerivativeCreateWindow(void);
void DerivativeReady(const char* startup_url);
void DerivativeUpdateTab(const char* id, const char* title, const char* url, bool loading, bool back, bool forward);
void DerivativeTabClosed(const char* id);
void DerivativeFinishQuit(void);
void DerivativeCancelQuit(void);
void DerivativeContextAction(const char* opener, const char* value, const char* kind);
const char* DerivativeContextMenuSnapshot(void);
bool DerivativeTestContextCommand(int command);
bool DerivativeTestExtensionPopupEval(const char* script);
const char* DerivativeTestExtensionPopupTitle(void);
bool DerivativeHasDevTools(void);
bool DerivativeOpenPasswords(const char* space, const char* name);
bool DerivativeOpenInternalPage(const char* space, const char* name, const char* url);
int DerivativePasswordWindowCount(void);
bool DerivativeImportPasswords(const char* space, const char* name, const char* path, const char* token);
bool DerivativeContinuePasswordImport(const char* space, const char* selected, const char* token);
void DerivativePasswordImportResult(const char* token, const char* json);
bool DerivativePasswordNeverSave(const char* space, const char* origin);
void DerivativePasswordOffer(const char* token, const char* space, const char* origin, const char* username, bool update);
void DerivativePasswordSaved(const char* token, bool saved);
void DerivativePasswordAnswer(const char* token, int choice);
void DerivativeCloseDevTools(void);
void DerivativeShowDevTools(void);
bool DerivativeDevToolsDocked(void);
int DerivativeDevToolsDock(void);
void DerivativeSetDevToolsDock(int side);
// mode: 0 foreground tab, 1 background tab (⌘-click), 2 peek (⇧-click).
void DerivativeOpenPopup(const char* opener, const char* url, int mode);
void DerivativeAdoptPopup(const char* opener, const char* id, const char* url);
void DerivativeNeedsDRM(const char* id);
void DerivativeDropPage(const char* id);
void DerivativeSetPeek(const char* id);
void DerivativeDiscardPrivateContext(void);
void DerivativeLinkHover(const char* id, const char* url);
void* DerivativePeekView(void);
int DerivativeSitePermission(const char* id, const char* origin, const char* kind);
void DerivativeRememberSitePermission(const char* id, const char* origin, const char* kind, bool allow);
void DerivativePopupBlocked(const char* id);
void DerivativeApplySitePermission(const char* space, const char* origin, const char* kind, const char* value);
void DerivativeSetPeekFrame(double x, double y, double width, double height);
void DerivativeShowError(const char* message);
void DerivativeTabError(const char* id, const char* message);
void DerivativeShortcut(int key);
void DerivativeFind(const char* text, bool forward, bool findNext);
void DerivativeStopFind(void);
void DerivativeFindResult(int count, int active, bool final);
int DerivativeSleepIdlePages(double seconds);
void DerivativeTabSlept(const char* id);
void DerivativeProbeAudio(void);
void DerivativeSetTabMuted(const char* id, bool muted);
void DerivativeTabAudio(const char* id, bool audible, bool muted);
// Extension popups render in a native popover; links they open become tabs in the Space.
bool DerivativeShowExtensionPopup(const char* space, const char* url, double x, double y);
void DerivativeCloseExtensionPopup(void);
void DerivativeExtensionPopupClosed(void);
void DerivativeExtensionOpenLink(const char* url);
// The icon a loaded page declares, fetched by Chromium itself (it gets past bot checks
// that block our plain favicon requests). PNG bytes, keyed by the page's URL.
void DerivativePageFavicon(const char* url, const unsigned char* png, int length, bool remember);
#ifdef __cplusplus
}
#endif
