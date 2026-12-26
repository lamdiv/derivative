// Portions copyright (c) 2013 The Chromium Embedded Framework Authors.
// Portions copyright (c) 2010 The Chromium Authors. All rights reserved.
// macOS event-loop setup adapts cefsimple under ../ThirdParty/CEF-LICENSE.txt.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <map>
#include <algorithm>
#include <cmath>
#include <vector>
#include <set>
#include <deque>
#include <limits.h>
#include <stdlib.h>
#include "Bridge.h"
#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_client.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_command_line.h"
#include "include/cef_parser.h"
#include "include/cef_download_item.h"
#include "include/cef_dialog_handler.h"
#include "include/cef_find_handler.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_cookie.h"
#include "include/cef_task.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_window.h"
#include "include/wrapper/cef_helpers.h"
#include "BrowserKeychain.h"
#include "include/wrapper/cef_library_loader.h"

namespace {
struct Page {
  CefRefPtr<CefBrowser> browser;
  __strong NSView* view = nil;
  std::string space, title, url;
  bool loading = false, back = false, forward = false, preserve = false, closing = false;
  double hiddenSince = 0;   // When the page was last detached from the window; 0 while visible.
  bool sleeping = false;    // Closed by tab sleep; reloads from its saved address when selected.
  int sleepProbe = 0;       // Pending DevTools probe that checks the page is safe to sleep.
  int audioProbe = 0;       // Pending DevTools probe that checks for playing media.
  bool audible = false, muted = false;
  bool peekShown = false, peekRevealed = false;   // The peek card's fade-in has started / finished.
};
std::map<std::string, Page> pages;
std::map<std::string, CefRefPtr<CefRequestContext>> contexts;
__strong NSView* host;
std::string selected, splitFirst, splitSecond;
std::map<std::string, CefRefPtr<CefBrowser>> passwordManagers;
std::set<std::string> pendingPasswordManagers;
bool closingPasswordManagers = false;
std::map<std::string, CefRefPtr<CefBrowser>> internalPages;
bool closingInternalPages = false;
class PasswordManagerClient;
std::map<std::string, PasswordManagerClient*> passwordManagerClients;
struct PasswordImportJob { std::string token, path; std::vector<int> replace; bool continuation = false; };
std::map<std::string, PasswordImportJob> passwordImportJobs;
// Saving passwords from sign-ins. Embedded (Alloy) tabs have no Chrome "Save
// password?" bubble, so the helper reports sign-ins (Helper.cc), Derivative
// asks, and the Space's hidden password manager page stores them with
// chrome.passwordsPrivate. Native UI only ever gets the site and username.
struct LoginCandidate { std::string origin, username, password; bool autofilled = false; double time = 0; };
std::map<std::string, LoginCandidate> loginCandidates;                     // By tab, waiting for the page to move on.
std::map<std::string, std::pair<std::string, double>> loginUsernames;      // By tab: username from a two-step sign-in's first page.
struct CredentialJob { std::string token, kind, origin, username, password; int id = -1; };
std::map<std::string, std::deque<CredentialJob>> credentialJobs;           // By Space.
struct PasswordOffer { std::string space, origin, username, password; int id = -1; };
std::map<std::string, PasswordOffer> passwordOffers;                       // By token, while the prompt is open.
int passwordTokens = 0;
double splitRatio = 0.5;
std::map<std::string, CefRefPtr<CefDownloadItemCallback>> downloads;
std::set<std::string> readyDownloads, cancelDownloads;
class CancelDownloadTask final : public CefTask {
 public:
  explicit CancelDownloadTask(CefRefPtr<CefDownloadItemCallback> callback) : callback_(callback) {}
  void Execute() override { callback_->Cancel(); }
 private:
  CefRefPtr<CefDownloadItemCallback> callback_;
  IMPLEMENT_REFCOUNTING(CancelDownloadTask);
};
std::string peekPage;
NSRect peekFrame = NSZeroRect;
bool Visible(const std::string& id) { return id == selected || id == splitFirst || id == splitSecond || (!peekPage.empty() && id == peekPage); }
void RevealPeek(const std::string& id, double delay);
bool quitting = false, exiting = false;
class Completion final : public CefCompletionCallback {
 public:
  void OnComplete() override {}
 private:
  IMPLEMENT_REFCOUNTING(Completion);
};
class QuitTask final : public CefTask {
 public:
  void Execute() override { CefQuitMessageLoop(); }
 private:
  IMPLEMENT_REFCOUNTING(QuitTask);
};
CefRefPtr<CefBrowser> Active() {
  auto found = pages.find(selected);
  return found == pages.end() ? nullptr : found->second.browser;
}
bool IsWebsite(const CefString& value) {
  CefURLParts parts;
  if (!CefParseURL(value, parts)) return false;
  const std::string scheme = CefString(&parts.scheme);
  return scheme == "http" || scheme == "https";
}
CefRefPtr<CefRequestContext> Context(const std::string& profile) {
  if (profile.empty() || profile.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-") != std::string::npos) return nullptr;
  if (contexts.count(profile)) return contexts.at(profile);
  CefRequestContextSettings settings;
  // Private browsing: an empty cache path keeps cookies, storage, and cache in memory only.
  if (profile == "private") return contexts[profile] = CefRequestContext::CreateContext(settings, nullptr);
  NSString* root = NSProcessInfo.processInfo.environment[@"DERIVATIVE_NATIVE_USER_DATA"];
  if (!root) root = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Derivative Native Prototype"];
  char canonical[PATH_MAX]; if (realpath(root.fileSystemRepresentation, canonical)) root = [NSString stringWithUTF8String:canonical];
  NSString* path = [root stringByAppendingPathComponent:[@"Space-" stringByAppendingString:[NSString stringWithUTF8String:profile.c_str()]]];
  CefString(&settings.cache_path) = path.UTF8String; settings.persist_session_cookies = true;
  return contexts[profile] = CefRequestContext::CreateContext(settings, nullptr);
}
void External(const CefString& value) {
  NSString* text = [NSString stringWithUTF8String:value.ToString().c_str()]; NSURL* url = [NSURL URLWithString:text];
  if (![@[@"mailto", @"tel"] containsObject:url.scheme.lowercaseString] || host.window.attachedSheet) return;
  NSAlert* alert = [[NSAlert alloc] init]; alert.messageText = [url.scheme isEqualToString:@"mailto"] ? @"Open Mail?" : @"Open your calling app?";
  alert.informativeText = [text substringToIndex:MIN(text.length, 300)]; [alert addButtonWithTitle:@"Cancel"]; [alert addButtonWithTitle:@"Open"];
  [alert beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) { if (response == NSAlertSecondButtonReturn) [[NSWorkspace sharedWorkspace] openURL:url]; }];
}
// Developer Tools dock inside the window beside their tab's page (or pane):
// right, left or bottom, or in a separate window, like Chrome's "Dock side".
// CEF only makes DevTools as a Chrome-style window, so when docked that window
// loses its frame and rides on the main window as a child window placed over
// the page's side. The seam can be dragged to resize them.
__weak NSWindow* devToolsWindow;    // The DevTools window while it's docked.
std::string devToolsTab;            // The page it inspects.
enum DevToolsDock { DockRight = 0, DockLeft = 1, DockBottom = 2, DockWindow = 3 };
// Test runs keep these in memory so they never change the person's own setting.
NSUserDefaults* DevToolsDefaults() {
  static NSUserDefaults* defaults = [] {
    if (!getenv("DERIVATIVE_NATIVE_TEST_DIRECTORY")) return NSUserDefaults.standardUserDefaults;
    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:@"derivative-test-devtools"];  // each test run starts from the defaults
    return [[NSUserDefaults alloc] initWithSuiteName:@"derivative-test-devtools"];
  }();
  return defaults;
}
int DevToolsSide() { const NSInteger side = [DevToolsDefaults() integerForKey:@"DevToolsDock"]; return side >= 0 && side <= 3 ? (int)side : DockRight; }
CGFloat DevToolsSize() {
  const CGFloat saved = [DevToolsDefaults() doubleForKey:DevToolsSide() == DockBottom ? @"DevToolsHeight" : @"DevToolsWidth"];
  return saved > 0 ? saved : DevToolsSide() == DockBottom ? 300 : 440;
}
}  // namespace (Objective-C classes can't live in one)
@interface DevToolsSeam : NSView @end
@implementation DevToolsSeam
- (BOOL)isFlipped { return YES; }
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:DevToolsSide() == DockBottom ? NSCursor.resizeUpDownCursor : NSCursor.resizeLeftRightCursor]; }
- (void)mouseDragged:(NSEvent*)event {
  const int side = DevToolsSide(); NSWindow* tools = devToolsWindow; if (!tools) return;
  const NSPoint point = [NSEvent mouseLocation]; const NSRect frame = tools.frame;
  CGFloat size = side == DockRight ? NSMaxX(frame)-point.x : side == DockLeft ? point.x-NSMinX(frame) : point.y-NSMinY(frame);
  size = std::max<CGFloat>(160, size);
  [DevToolsDefaults() setDouble:size forKey:side == DockBottom ? @"DevToolsHeight" : @"DevToolsWidth"];
  DerivativeLayoutPages();
}
@end
namespace {
__strong DevToolsSeam* devToolsSeam;
std::string devToolsReopen;   // Reopen DevTools for this tab once the old ones close (moving sides).
void ShowDockedDevTools(CefRefPtr<CefBrowser> browser, const std::string& tab, const CefPoint& inspect);
NSArray<NSWindow*>* windowsBeforeDevTools = @[];
// CEF builds DevTools as a Chrome-style window with no handle we can ask for,
// so find the window that appeared when they opened and dock it.
void DockDevToolsWindow(int tries) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    if (devToolsTab.empty() || !host.window) return;
    NSWindow* found = nil;
    for (NSWindow* window in NSApp.windows)
      if (![windowsBeforeDevTools containsObject:window] && window != host.window && ![window isKindOfClass:NSPanel.class] && window.contentView && window.parentWindow == nil && window.sheetParent == nil) found = window;
    if (!found) { if (tries > 0) DockDevToolsWindow(tries-1); return; }
    if (DevToolsSide() == DockWindow) return;  // A window of its own, as Chrome's "Undock".
    found.styleMask = NSWindowStyleMaskBorderless; found.hasShadow = NO;
    found.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace;
    found.releasedWhenClosed = NO;
    // Rounded like the page card it sits beside.
    found.opaque = NO; found.backgroundColor = NSColor.clearColor;
    found.contentView.wantsLayer = YES; found.contentView.layer.cornerRadius = 10; found.contentView.layer.cornerCurve = kCACornerCurveContinuous; found.contentView.layer.masksToBounds = YES;
    devToolsWindow = found;
    if (!getenv("DERIVATIVE_NATIVE_AUTOMATED")) [host.window addChildWindow:found ordered:NSWindowAbove];
    DerivativeLayoutPages();
  });
}
extern "C" void DerivativeMoveDevTools(int side);
const char* kDockNames[] = {"right", "left", "bottom", "undocked"};
// DevTools' own ⋮ → "Dock side" buttons. CEF's DevTools page hides them (no
// can_dock) and ignores what they send, so the page is reloaded with them on,
// and a small script reports the side picked there back through the console.
class DevToolsClient final : public CefClient, public CefLifeSpanHandler, public CefLoadHandler, public CefDisplayHandler {
 public:
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  // With its dock buttons on, the DevTools page tries to open its device-mode
  // frame as a window of its own; Derivative has no use for that window.
  bool OnBeforePopup(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, int, const CefString&, const CefString&, WindowOpenDisposition, bool,
      const CefPopupFeatures&, CefWindowInfo&, CefRefPtr<CefClient>&, CefBrowserSettings&, CefRefPtr<CefDictionaryValue>&, bool*) override { return true; }
  void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int) override {
    if (!frame->IsMain()) return;
    const std::string url = frame->GetURL().ToString();
    if (url.rfind("devtools://", 0) != 0) return;
    // The page always believes it's in a window of its own: docked, it would
    // save room for the page beside itself, and Derivative already places
    // the page. Only the menu choice is taken from it.
    frame->ExecuteJavaScript("try{InspectorFrontendHost.setPreference('currentDockState',JSON.stringify('undocked'))}catch(e){}", url, 0);
    if (url.find("can_dock=true") == std::string::npos) { frame->LoadURL(url+(url.find('?') == std::string::npos ? "?" : "&")+"can_dock=true"); return; }
    frame->ExecuteJavaScript(R"JS((() => {
      const host = window.InspectorFrontendHost; if (!host || host.__derivativeDock) return; host.__derivativeDock = true;
      const set = host.setPreference.bind(host);
      host.setPreference = (key, value) => { set(key, value); if (key === 'currentDockState') { try { console.log('derivative-dock:' + JSON.parse(value)); } catch {} } };
      host.setIsDocked = (docked, callback) => { if (callback) setTimeout(callback, 0); };
    })())JS", url, 0);
  }
  bool OnConsoleMessage(CefRefPtr<CefBrowser>, cef_log_severity_t, const CefString& message, const CefString&, int) override {
    const std::string text = message.ToString(), prefix = "derivative-dock:";
    if (text.rfind(prefix, 0) != 0) return false;
    const std::string name = text.substr(prefix.size());
    // "undocked" is what Derivative itself tells the page, so it's never a choice to act on (and acting on it would loop).
    for (int side = 0; side < 3; side++) if (name == kDockNames[side])
      dispatch_async(dispatch_get_main_queue(), ^{ DerivativeMoveDevTools(side); });
    return true;
  }
  void OnAfterCreated(CefRefPtr<CefBrowser>) override { DockDevToolsWindow(40); }
  void OnBeforeClose(CefRefPtr<CefBrowser>) override {
    if (NSWindow* window = devToolsWindow) [window.parentWindow removeChildWindow:window];
    devToolsWindow = nil; devToolsTab.clear(); [devToolsSeam removeFromSuperview]; DerivativeLayoutPages();
    if (!devToolsReopen.empty()) {
      const std::string tab = devToolsReopen; devToolsReopen.clear();
      dispatch_async(dispatch_get_main_queue(), ^{ if (auto found = pages.find(tab); found != pages.end() && found->second.browser) ShowDockedDevTools(found->second.browser, tab, CefPoint()); });
    }
  }
  IMPLEMENT_REFCOUNTING(DevToolsClient);
};
void ShowDockedDevTools(CefRefPtr<CefBrowser> browser, const std::string& tab, const CefPoint& inspect) {
  if (!browser || !host) return;
  if (browser->GetHost()->HasDevTools() && devToolsTab == tab) { browser->GetHost()->ShowDevTools(CefWindowInfo(), nullptr, CefBrowserSettings(), inspect); return; }
  // One docked DevTools at a time.
  if (!devToolsTab.empty()) if (auto other = pages.find(devToolsTab); other != pages.end() && other->second.browser) other->second.browser->GetHost()->CloseDevTools();
  devToolsTab = tab; windowsBeforeDevTools = [NSApp.windows copy];
  CefWindowInfo info; CefBrowserSettings settings;
  info.hidden = getenv("DERIVATIVE_NATIVE_AUTOMATED") != nullptr;
  browser->GetHost()->ShowDevTools(info, new DevToolsClient(), settings, inspect);
  DerivativeLayoutPages();
}
std::string TabFor(CefRefPtr<CefBrowser> browser) {
  for (auto& [key, page] : pages) if (page.browser && page.browser->IsSame(browser)) return key;
  return "";
}
#include "WebContextMenu.h"
void Publish(const std::string& id) {
  CEF_REQUIRE_UI_THREAD();
  auto found = pages.find(id); if (found == pages.end()) return;
  auto& page = found->second;
  DerivativeUpdateTab(id.c_str(), page.title.c_str(), page.url.c_str(), page.loading, page.back, page.forward);
}
void FinishIfClosed() {
  if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Close status: %zu pages, quitting=%d\n", pages.size(), quitting);
  if (quitting && pages.empty() && (!passwordManagers.empty() || !pendingPasswordManagers.empty() || !internalPages.empty())) {
    if (!closingPasswordManagers) {
      closingPasswordManagers = true;
      std::vector<CefRefPtr<CefBrowser>> closing;
      for (const auto& [profile, browser] : passwordManagers) closing.push_back(browser);
      for (auto browser : closing) browser->GetHost()->CloseBrowser(true);
    }
    if (!closingInternalPages) {
      closingInternalPages = true;
      std::vector<CefRefPtr<CefBrowser>> closing;
      for (const auto& [key, browser] : internalPages) closing.push_back(browser);
      for (auto browser : closing) browser->GetHost()->CloseBrowser(true);
    }
    return;
  }
  if (quitting && pages.empty() && !exiting) {
    exiting = true;
    DerivativeFinishQuit();
    downloads.clear(); contexts.clear();
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Native window closed; requesting loop exit\n");
    CefPostTask(TID_UI, new QuitTask());
  }
}
// Tries the page's declared icons in order until one decodes: some pages list
// an icon Chromium can't download as an image first, and showed none at all.
class PageFaviconCallback final : public CefDownloadImageCallback {
 public:
  PageFaviconCallback(std::string page, bool remember, CefRefPtr<CefBrowserHost> host = nullptr, std::vector<std::string> rest = {})
      : page_(std::move(page)), remember_(remember), host_(host), rest_(std::move(rest)) {}
  void OnDownloadImageFinished(const CefString&, int status, CefRefPtr<CefImage> image) override {
    if (status < 200 || status >= 300 || !image || image->IsEmpty()) {
      if (host_ && !rest_.empty()) {
        const std::string next = rest_.front(); std::vector<std::string> later(rest_.begin()+1, rest_.end());
        host_->DownloadImage(next, true, 64, false, new PageFaviconCallback(page_, remember_, host_, later));
      }
      return;
    }
    int width = 0, height = 0;
    auto png = image->GetAsPNG(2.0f, true, width, height);
    if (!png || !png->GetSize()) return;
    std::vector<unsigned char> bytes(png->GetSize());
    png->GetData(bytes.data(), bytes.size(), 0);
    DerivativePageFavicon(page_.c_str(), bytes.data(), static_cast<int>(bytes.size()), remember_);
  }
 private:
  const std::string page_;
  const bool remember_;
  CefRefPtr<CefBrowserHost> host_;
  std::vector<std::string> rest_;
  IMPLEMENT_REFCOUNTING(PageFaviconCallback);
};

void OfferPassword(const std::string& page, const std::string& space, LoginCandidate login);
void CredentialChecked(const std::string& space, const CredentialJob& job, const std::string& status, int id);
// macOS keeps its own switch for each app's camera, microphone and screen access.
// A site can only get them when that switch is on, so check it at the moment a
// site asks (a call is starting) and say how to turn it on when it's off.
void ShowSystemAccessNote(NSString* what, NSString* pane) {
  if (!host.window || host.window.attachedSheet) return;
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Turn on %@ for Derivative", what];
  alert.informativeText = [NSString stringWithFormat:@"This site wants to use your %@, but macOS has it turned off for Derivative. Turn on Derivative in System Settings → Privacy & Security → %@, then try again.", what, [what capitalizedString]];
  [alert addButtonWithTitle:@"Open System Settings"]; [alert addButtonWithTitle:@"Not Now"];
  [alert beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) {
    if (response == NSAlertFirstButtonReturn)
      [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:pane]]];
  }];
}
// Calls done(true) once macOS allows every device asked for, starting at
// types[index]. A first-time request shows macOS's own prompt; one turned off
// earlier shows the note above.
void EnsureSystemMediaAccess(NSArray<AVMediaType>* types, NSUInteger index, void (^done)(bool)) {
  if (index >= types.count) { done(true); return; }
  AVMediaType type = types[index];
  NSString* what = [type isEqualToString:AVMediaTypeVideo] ? @"camera" : @"microphone";
  NSString* pane = [type isEqualToString:AVMediaTypeVideo] ? @"Privacy_Camera" : @"Privacy_Microphone";
  switch ([AVCaptureDevice authorizationStatusForMediaType:type]) {
    case AVAuthorizationStatusAuthorized: EnsureSystemMediaAccess(types, index + 1, done); return;
    case AVAuthorizationStatusNotDetermined: {
      [AVCaptureDevice requestAccessForMediaType:type completionHandler:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (granted) EnsureSystemMediaAccess(types, index + 1, done);
          else { ShowSystemAccessNote(what, pane); done(false); }
        });
      }];
      return;
    }
    default: ShowSystemAccessNote(what, pane); done(false);
  }
}
class BrowserClient final : public CefClient, public WebContextMenus, public CefLifeSpanHandler,
    public CefDisplayHandler, public CefLoadHandler, public CefKeyboardHandler,
    public CefRequestHandler, public CefDownloadHandler, public CefJSDialogHandler, public CefFocusHandler, public CefPermissionHandler,
    public CefFindHandler, public CefDevToolsMessageObserver, public CefDialogHandler {
 public:
  CefRefPtr<CefFindHandler> GetFindHandler() override { return this; }
  CefRefPtr<CefDialogHandler> GetDialogHandler() override { return this; }
  // Chromium's own Mac picker lists each accepted type in a "Format" menu and
  // allows only the first (for X's image button: just .pjp). Offer every type
  // the site accepts at once, as Chrome and Safari do.
  bool OnFileDialog(CefRefPtr<CefBrowser>, FileDialogMode mode, const CefString& title, const CefString& defaultPath,
      const std::vector<CefString>& filters, const std::vector<CefString>& extensions, const std::vector<CefString>&,
      CefRefPtr<CefFileDialogCallback> callback) override {
    if (host.window.attachedSheet) { callback->Cancel(); return true; }
    NSMutableArray<UTType*>* types = [NSMutableArray array];
    bool anything = filters.empty();
    auto add = [&](std::string item) {
      if (item.empty()) return;
      std::transform(item.begin(), item.end(), item.begin(), ::tolower);
      UTType* type = nil;
      if (item[0] == '.') type = [UTType typeWithFilenameExtension:@(item.substr(1).c_str())];
      else if (item == "image/*") type = UTTypeImage;
      else if (item == "video/*") type = UTTypeMovie;
      else if (item == "audio/*") type = UTTypeAudio;
      else if (item == "text/*") type = UTTypeText;
      else if (item.find('/') != std::string::npos) type = [UTType typeWithMIMEType:@(item.c_str())];
      if (type) [types addObject:type]; else anything = true;  // Unknown to macOS: don't hide the file.
    };
    for (const auto& filter : filters) add(filter.ToString());
    for (const auto& list : extensions) {
      std::string all = list.ToString(); size_t start = 0;
      while (start <= all.size()) { size_t end = all.find(';', start); if (end == std::string::npos) end = all.size(); add(all.substr(start, end - start)); start = end + 1; }
    }
    const std::string start = defaultPath.ToString();
    if (mode == FILE_DIALOG_SAVE) {
      NSSavePanel* panel = [NSSavePanel savePanel];
      if (!start.empty()) panel.nameFieldStringValue = [@(start.c_str()) lastPathComponent];
      if (!title.empty()) panel.title = @(title.ToString().c_str());
      [panel beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK && panel.URL) callback->Continue({panel.URL.path.UTF8String}); else callback->Cancel();
      }];
      return true;
    }
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    const bool folder = mode == FILE_DIALOG_OPEN_FOLDER;
    panel.canChooseDirectories = folder; panel.canChooseFiles = !folder;
    panel.allowsMultipleSelection = mode == FILE_DIALOG_OPEN_MULTIPLE;
    if (!folder && !anything && types.count) panel.allowedContentTypes = types;
    if (!title.empty()) panel.message = @(title.ToString().c_str());
    [panel beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) {
      if (response != NSModalResponseOK) { callback->Cancel(); return; }
      std::vector<CefString> paths;
      for (NSURL* url in panel.URLs) paths.push_back(url.path.UTF8String);
      callback->Continue(paths);
    }];
    return true;
  }
  void OnFindResult(CefRefPtr<CefBrowser> browser, int, int count, const CefRect&, int active, bool final) override {
    auto page = Active();
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Find result %d/%d final=%d same=%d\n", active, count, final, page && page->IsSame(browser));
    if (page && page->IsSame(browser)) DerivativeFindResult(count, active, final);
  }
  // Tab sleep asks the page, through DevTools, whether it is playing media or
  // holds unsaved typing. Only a definite "idle" answer lets the tab sleep.
  void ProbeSleep(CefRefPtr<CefBrowser> browser) {
    auto found = pages.find(id_);
    if (found == pages.end() || found->second.sleepProbe) return;
    if (!observer_) observer_ = browser->GetHost()->AddDevToolsMessageObserver(this);
    auto params = CefDictionaryValue::Create();
    params->SetString("expression", "(()=>{try{const playing=[...document.querySelectorAll('video,audio')].some(m=>!m.paused&&!m.ended&&!m.muted&&m.volume>0);"
      "const edited=[...document.querySelectorAll('input,textarea')].some(f=>f.type!=='hidden'&&f.type!=='password'&&f.value!==f.defaultValue)||!!document.querySelector('[contenteditable=\"true\"]:focus');"
      "const capturing=!!(document.pictureInPictureElement||document.fullscreenElement);return !(playing||edited||capturing);}catch{return false}})()");
    params->SetBool("returnByValue", true);
    found->second.sleepProbe = browser->GetHost()->ExecuteDevToolsMethod(0, "Runtime.evaluate", params);
  }
  // CEF reports no "tab is playing audio" event, so the sidebar's speaker
  // icon comes from a small periodic check of the page's media elements.
  void ProbeAudio(CefRefPtr<CefBrowser> browser) {
    auto found = pages.find(id_);
    if (found == pages.end() || found->second.audioProbe) return;
    if (!observer_) observer_ = browser->GetHost()->AddDevToolsMessageObserver(this);
    auto params = CefDictionaryValue::Create();
    params->SetString("expression", "(()=>{try{const docs=[document];for(const f of document.querySelectorAll('iframe')){try{if(f.contentDocument)docs.push(f.contentDocument)}catch{}}"
      "return docs.some(d=>[...d.querySelectorAll('video,audio')].some(m=>!m.paused&&!m.ended&&m.readyState>2&&!m.muted&&m.volume>0))}catch{return false}})()");
    params->SetBool("returnByValue", true);
    found->second.audioProbe = browser->GetHost()->ExecuteDevToolsMethod(0, "Runtime.evaluate", params);
  }
  static bool BoolResult(bool success, const void* bytes, size_t size) {
    auto parsed = success ? CefParseJSON(CefString(static_cast<const char*>(bytes), size), JSON_PARSER_RFC) : nullptr;
    auto object = parsed && parsed->GetType() == VTYPE_DICTIONARY ? parsed->GetDictionary() : nullptr;
    auto result = object ? object->GetDictionary("result") : nullptr;
    return result && result->GetType("value") == VTYPE_BOOL && result->GetBool("value");
  }
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser, int message_id, bool success, const void* bytes, size_t size) override {
    auto found = pages.find(id_);
    if (found == pages.end() || !message_id) return;
    if (found->second.audioProbe == message_id) {
      auto& page = found->second; page.audioProbe = 0;
      const bool audible = BoolResult(success, bytes, size), muted = browser->GetHost()->IsAudioMuted();
      if (audible != page.audible || muted != page.muted) { page.audible = audible; page.muted = muted; DerivativeTabAudio(id_.c_str(), audible, muted); }
      return;
    }
    if (found->second.sleepProbe != message_id) return;
    found->second.sleepProbe = 0;
    const bool idle = BoolResult(success, bytes, size);
    auto& page = found->second;
    if (!idle || Visible(id_) || page.closing || page.loading || quitting || !page.hiddenSince) return;
    page.sleeping = true; page.preserve = true; page.closing = true;
    browser->GetHost()->CloseBrowser(true);
  }
  explicit BrowserClient(std::string id) : WebContextMenus(id), id_(std::move(id)) {}
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }
  CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return this; }
  // Saved per-site choices (see SitePermissions.swift) answer without asking;
  // otherwise one sheet asks, and the answer is remembered for this site.
  struct Ask { std::vector<std::string> kinds; bool blocked = false, allAllowed = true; };
  Ask Check(const CefString& origin, const std::vector<std::string>& kinds) {
    Ask ask; const std::string site = origin.ToString();
    for (const auto& kind : kinds) {
      const int saved = DerivativeSitePermission(id_.c_str(), site.c_str(), kind.c_str());
      if (saved == 2) ask.blocked = true;
      if (saved != 1) ask.allAllowed = false;
      if (saved == 0) ask.kinds.push_back(kind);
    }
    return ask;
  }
  void Remember(const CefString& origin, const std::vector<std::string>& kinds, bool allow) {
    const std::string site = origin.ToString();
    for (const auto& kind : kinds) DerivativeRememberSitePermission(id_.c_str(), site.c_str(), kind.c_str(), allow);
  }
  bool OnRequestMediaAccessPermission(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& origin, uint32_t permissions, CefRefPtr<CefMediaAccessCallback> callback) override {
    const uint32_t devices = CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE | CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE;
    const uint32_t screen = CEF_MEDIA_PERMISSION_DESKTOP_AUDIO_CAPTURE | CEF_MEDIA_PERMISSION_DESKTOP_VIDEO_CAPTURE;
    if (!IsWebsite(origin) || (permissions & ~(devices | screen))) { callback->Cancel(); return true; }
    if (permissions & screen) { ShareScreen(origin, permissions, callback); return true; }
    AskForDevices(origin, permissions, callback);
    return true;
  }
  // Once the site may use them, macOS must allow Derivative to as well (a call is starting).
  static void GrantDevices(uint32_t permissions, CefRefPtr<CefMediaAccessCallback> callback) {
    NSMutableArray<AVMediaType>* types = [NSMutableArray array];
    if (permissions & CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE) [types addObject:AVMediaTypeVideo];
    if (permissions & CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE) [types addObject:AVMediaTypeAudio];
    EnsureSystemMediaAccess(types, 0, ^(bool ok) { callback->Continue(ok ? permissions : 0); });
  }
  // Screen sharing is asked every time, as in Chrome; macOS's Screen Recording
  // switch has to be on for Derivative too.
  void ShareScreen(const CefString& origin, uint32_t permissions, CefRefPtr<CefMediaAccessCallback> callback) {
    if (!CGPreflightScreenCaptureAccess()) {
      CGRequestScreenCaptureAccess();
      ShowSystemAccessNote(@"screen recording", @"Privacy_ScreenCapture");
      callback->Continue(0); return;
    }
    if (host.window.attachedSheet || !Visible(id_)) { callback->Cancel(); return; }
    NSAlert* alert = [[NSAlert alloc] init]; alert.messageText = @"Share your screen?";
    alert.informativeText = [NSString stringWithFormat:@"%s wants to see your screen. It can see everything on it until you stop sharing.", origin.ToString().c_str()];
    [alert addButtonWithTitle:@"Don't Allow"]; [alert addButtonWithTitle:@"Share Screen"];
    [alert beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) {
      callback->Continue(response == NSAlertSecondButtonReturn ? permissions : 0);
    }];
  }
  void AskForDevices(const CefString& origin, uint32_t permissions, CefRefPtr<CefMediaAccessCallback> callback) {
    std::vector<std::string> kinds;
    if (permissions & CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE) kinds.push_back("camera");
    if (permissions & CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE) kinds.push_back("microphone");
    const Ask ask = Check(origin, kinds);
    if (ask.blocked) { callback->Continue(0); return; }
    if (ask.allAllowed) { GrantDevices(permissions, callback); return; }
    // Hidden tabs can't ask: the prompt would appear over a different site.
    if (host.window.attachedSheet || !Visible(id_)) { callback->Cancel(); return; }
    NSAlert* alert = [[NSAlert alloc] init]; alert.messageText = @"Website permission";
    alert.informativeText = [NSString stringWithFormat:@"%s wants to use your %@. Derivative will remember your choice for this site; change it any time from the site controls button.", origin.ToString().c_str(), (permissions & CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE) ? ((permissions & CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE) ? @"camera and microphone" : @"camera") : @"microphone"];
    [alert addButtonWithTitle:@"Don't Allow"]; [alert addButtonWithTitle:@"Allow"];
    CefRefPtr<BrowserClient> self(this); const auto asked = ask.kinds; const CefString site = origin;
    [alert beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) {
      const bool allow = response == NSAlertSecondButtonReturn;
      self->Remember(site, asked, allow);
      if (allow) GrantDevices(permissions, callback); else callback->Continue(0);
    }];
  }
  bool OnShowPermissionPrompt(CefRefPtr<CefBrowser>, uint64_t, const CefString& origin, uint32_t permissions, CefRefPtr<CefPermissionPromptCallback> callback) override {
    const uint32_t supported = CEF_PERMISSION_TYPE_GEOLOCATION | CEF_PERMISSION_TYPE_NOTIFICATIONS | CEF_PERMISSION_TYPE_CLIPBOARD;
    if (!IsWebsite(origin) || (permissions & ~supported)) { callback->Continue(CEF_PERMISSION_RESULT_DENY); return true; }
    std::vector<std::string> kinds;
    if (permissions & CEF_PERMISSION_TYPE_GEOLOCATION) kinds.push_back("location");
    if (permissions & CEF_PERMISSION_TYPE_NOTIFICATIONS) kinds.push_back("notifications");
    if (permissions & CEF_PERMISSION_TYPE_CLIPBOARD) kinds.push_back("clipboard");
    const Ask ask = Check(origin, kinds);
    if (ask.blocked) { callback->Continue(CEF_PERMISSION_RESULT_DENY); return true; }
    if (ask.allAllowed) { callback->Continue(CEF_PERMISSION_RESULT_ACCEPT); return true; }
    // Hidden tabs can't ask (the prompt would appear over another site), and
    // only one sheet shows at a time. Dismiss so the site can ask again later.
    if (host.window.attachedSheet || !Visible(id_)) { callback->Continue(CEF_PERMISSION_RESULT_DISMISS); return true; }
    NSMutableArray<NSString*>* capabilities = [NSMutableArray array];
    if (permissions & CEF_PERMISSION_TYPE_GEOLOCATION) [capabilities addObject:@"your location"];
    if (permissions & CEF_PERMISSION_TYPE_NOTIFICATIONS) [capabilities addObject:@"notifications"];
    if (permissions & CEF_PERMISSION_TYPE_CLIPBOARD) [capabilities addObject:@"the clipboard"];
    NSAlert* alert = [[NSAlert alloc] init]; alert.messageText = @"Website permission";
    alert.informativeText = [NSString stringWithFormat:@"%s wants access to %@. Derivative will remember your choice for this site; change it any time from the site controls button.", origin.ToString().c_str(), [capabilities componentsJoinedByString:@", "]];
    [alert addButtonWithTitle:@"Don't Allow"]; [alert addButtonWithTitle:@"Allow"];
    CefRefPtr<BrowserClient> self(this); const auto asked = ask.kinds; const CefString site = origin;
    [alert beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) {
      const bool allow = response == NSAlertSecondButtonReturn;
      self->Remember(site, asked, allow);
      callback->Continue(allow ? CEF_PERMISSION_RESULT_ACCEPT : CEF_PERMISSION_RESULT_DENY);
    }];
    return true;
  }
  void OnGotFocus(CefRefPtr<CefBrowser>) override { if (selected != id_ && Visible(id_)) DerivativePageFocused(id_.c_str()); }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    auto found = pages.find(id_); if (found == pages.end()) { browser->GetHost()->CloseBrowser(false); return; }
    auto& page = found->second; page.browser = browser;
    page.view = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(browser->GetHost()->GetWindowHandle());
    page.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    if (quitting || page.closing) { browser->GetHost()->CloseBrowser(false); return; }
    DerivativeLayoutPages();
    if (selected == id_ || peekPage == id_) browser->GetHost()->SetFocus(true);
    Publish(id_);
  }
  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Closing native tab %s\n", id_.c_str());
    // Each tab is an embedded view. Closing one must not close the parent window.
    const auto id = id_;
    const int closingBrowser = browser->GetIdentifier();
    dispatch_async(dispatch_get_main_queue(), ^{
      @autoreleasepool {
        auto found = pages.find(id);
        if (found != pages.end() && found->second.browser && found->second.browser->GetIdentifier() == closingBrowser) {
          NSView* view = found->second.view;
          [view.window makeFirstResponder:nil];
          [view removeFromSuperview];
          found->second.view = nil;
        }
      }
    });
    return true;
  }
  void OnBeforeClose(CefRefPtr<CefBrowser>) override {
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Destroyed native tab %s\n", id_.c_str());
    observer_ = nullptr; loginCandidates.erase(id_); loginUsernames.erase(id_);
    auto found = pages.find(id_);
    const bool preserve = found != pages.end() && found->second.preserve;
    const bool slept = found != pages.end() && found->second.sleeping;
    if (found != pages.end() && (found->second.audible || found->second.muted)) DerivativeTabAudio(id_.c_str(), false, false);
    pages.erase(id_);
    if (slept) { DerivativeTabSlept(id_.c_str()); FinishIfClosed(); return; }
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Native tab removed; preserve=%d\n", preserve);
    if (!preserve) DerivativeTabClosed(id_.c_str());
    FinishIfClosed();
  }
  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser>, const CefString&, bool is_reload,
      CefRefPtr<CefJSDialogCallback> callback) override {
    NSAlert* alert = [[NSAlert alloc] init];
    alert.messageText = is_reload ? @"Reload this page?" : @"Leave this page?";
    alert.informativeText = @"Changes you made may not be saved.";
    [alert addButtonWithTitle:is_reload ? @"Reload" : @"Leave"];
    [alert addButtonWithTitle:@"Stay"];
    const auto id = id_;
    [alert beginSheetModalForWindow:host.window completionHandler:^(NSModalResponse response) {
      const bool allow = response == NSAlertFirstButtonReturn;
      if (!allow) {
        auto found = pages.find(id);
        if (found != pages.end()) { found->second.closing = false; found->second.preserve = false; }
        DerivativeCancelTabClose(id.c_str());
        if (quitting) { quitting = false; DerivativeCancelQuit(); }
      }
      callback->Continue(allow, CefString());
    }];
    return true;
  }
  // Modifier-clicks on ordinary links (⌘, ⇧, ⌘⇧, middle-click) arrive here, not in OnBeforePopup.
  // Guards against pages that open a tab on every click (pop-under ads):
  // one new tab per click, the same address never twice in a row, and frames
  // from another site (usually ads) can't open tabs unless pop-ups are allowed.
  double lastOpenTime = 0; std::string lastOpenURL; int openBurst = 0;
  // `burst`: pages opening tabs themselves (window.open, target=_blank), not ⌘/⇧-clicks,
  // which people do in quick runs on purpose.
  bool AllowOpen(const std::string& address, int disposition, bool burst) {
    const double now = CFAbsoluteTimeGetCurrent();
    const std::string url = address + "#" + std::to_string(disposition);
    if (url == lastOpenURL && now - lastOpenTime < 0.5) return false;        // the same click reported twice
    openBurst = now - lastOpenTime < 0.5 ? openBurst + 1 : 1;
    lastOpenTime = now; lastOpenURL = url;
    return !burst || openBurst <= 1;                                           // more than one tab from one click
  }
  static std::string SiteOf(const std::string& url) {
    CefURLParts parts; if (!CefParseURL(url, parts)) return "";
    std::string host = CefString(&parts.host).ToString();
    // The last two labels are close enough to "same site" here (news.example.com ~ example.com).
    const size_t dot = host.rfind('.'); if (dot == std::string::npos || dot == 0) return host;
    const size_t second = host.rfind('.', dot-1);
    return second == std::string::npos ? host : host.substr(second+1);
  }
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, const CefString& url,
      WindowOpenDisposition disposition, bool user_gesture) override {
    if (!user_gesture || !IsWebsite(url)) return false;
    const int mode = disposition == CEF_WOD_NEW_BACKGROUND_TAB ? 1 : disposition == CEF_WOD_NEW_FOREGROUND_TAB ? 0 :
        (disposition == CEF_WOD_NEW_WINDOW || disposition == CEF_WOD_NEW_POPUP) ? 2 : -1;
    if (mode < 0) return false;
    if (!AllowOpen(url.ToString(), disposition, false)) return true;
    DerivativeOpenPopup(id_.c_str(), url.ToString().c_str(), mode);
    return true;
  }
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int,
      const CefString& url, const CefString&, WindowOpenDisposition disposition, bool user_gesture,
      const CefPopupFeatures&, CefWindowInfo& window_info, CefRefPtr<CefClient>& client,
      CefBrowserSettings&, CefRefPtr<CefDictionaryValue>&, bool*) override {
    // Alloy has no Chrome popup blocker: without this check any script could
    // open unlimited tabs or launch external apps without a click. A site the
    // person allowed pop-ups for may open web pages as tabs.
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Popup %s gesture=%d disposition=%d\n", url.ToString().c_str(), user_gesture, disposition);
    if (!user_gesture) {
      const std::string opener = frame ? frame->GetURL().ToString() : "";
      if (IsWebsite(url) && !opener.empty() && DerivativeSitePermission(id_.c_str(), opener.c_str(), "popups") == 1)
        DerivativeOpenPopup(id_.c_str(), url.ToString().c_str(), 0);
      else DerivativePopupBlocked(id_.c_str());
      return true;
    }
    // Call windows often start blank and are filled in by the page that opened them.
    const bool blank = url.empty() || url.ToString() == "about:blank";
    if (IsWebsite(url) || (blank && disposition == CEF_WOD_NEW_POPUP)) {
      const std::string target = blank ? "about:blank" : url.ToString(), page = browser ? browser->GetMainFrame()->GetURL().ToString() : "";
      const bool allowed = !page.empty() && DerivativeSitePermission(id_.c_str(), page.c_str(), "popups") == 1;
      // A click inside an embedded page from another site (course tools, sign-in
      // and payment frames) may open a tab, as in Chrome; the burst limit below
      // still stops a click from opening a flood of them.
      if (!allowed && !AllowOpen(target, disposition, true)) { DerivativePopupBlocked(id_.c_str()); return true; }
      // A window opened with window.open(url, name, "width=…") — call windows, "Sign in with…" —
      // must stay linked to the page that opened it (window.opener, postMessage), or the call
      // or sign-in never finishes. Let Chromium create it for real, shown as a tab.
      if (disposition == CEF_WOD_NEW_POPUP && id_.rfind("peek-", 0) != 0) {
        auto opener = pages.find(id_);
        if (opener != pages.end()) {
          const std::string popup = [NSUUID UUID].UUIDString.UTF8String;
          auto& page = pages[popup]; page.space = opener->second.space; page.url = target; page.title = target; page.loading = true;
          const NSRect bounds = host.bounds;
          window_info.SetAsChild(CAST_NSVIEW_TO_CEF_WINDOW_HANDLE(host), CefRect(0, 0, bounds.size.width, bounds.size.height));
          window_info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
          client = new BrowserClient(popup);
          DerivativeAdoptPopup(id_.c_str(), popup.c_str(), target.c_str());
          return false;
        }
      }
      if (!blank) DerivativeOpenPopup(id_.c_str(), target.c_str(), disposition == CEF_WOD_NEW_BACKGROUND_TAB ? 1 : disposition == CEF_WOD_NEW_WINDOW ? 2 : 0);
    }
    else External(url);
    return true;
  }
  void OnFullscreenModeChange(CefRefPtr<CefBrowser>, bool fullscreen) override { DerivativeWebsiteFullscreen(fullscreen); }
  // Chromium reports the hovered link's URL as the status message.
  void OnStatusMessage(CefRefPtr<CefBrowser>, const CefString& value) override {
    const std::string text = value.ToString();
    DerivativeLinkHover(id_.c_str(), text.size() > 2048 ? text.substr(0, 2048).c_str() : text.c_str());
  }
  void OnFaviconURLChange(CefRefPtr<CefBrowser> browser, const std::vector<CefString>& icons) override {
    std::vector<std::string> usable;
    for (const auto& icon : icons) if (IsWebsite(icon) && usable.size() < 4) usable.push_back(icon.ToString());
    if (usable.empty()) return;
    const std::string page = browser->GetMainFrame()->GetURL().ToString();
    if (!IsWebsite(page)) return;
    // Icons from private Spaces stay in memory only.
    auto found = pages.find(id_);
    const bool remember = found == pages.end() || found->second.space != "private";
    const std::string first = usable.front(); usable.erase(usable.begin());
    browser->GetHost()->DownloadImage(first, true, 64, false, new PageFaviconCallback(page, remember, browser->GetHost(), usable));
  }
  void OnTitleChange(CefRefPtr<CefBrowser>, const CefString& title) override {
    auto found = pages.find(id_); if (found == pages.end()) return;
    found->second.title = title.ToString(); Publish(id_);
  }
  void OnAddressChange(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, const CefString& url) override {
    if (!frame->IsMain()) return;
    auto found = pages.find(id_); if (found == pages.end()) return;
    const std::string before = found->second.url;
    found->second.url = url.ToString(); Publish(id_);
    // A sign-in that moves on to another page counts as successful: offer to save it.
    auto login = loginCandidates.find(id_);
    if (login == loginCandidates.end()) return;
    auto path = [](const std::string& address) { CefURLParts parts; return CefParseURL(address, parts) ? CefString(&parts.origin).ToString() + CefString(&parts.path).ToString() : address; };
    if (path(before) == path(found->second.url)) return;
    auto candidate = login->second; loginCandidates.erase(login);
    if (CFAbsoluteTimeGetCurrent() - candidate.time < 60) OfferPassword(id_, found->second.space, candidate);
  }
  // Sign-in reports from Helper.cc (kLoginCapture). The origin is checked
  // against the frame that sent it, so a frame can only report its own site.
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, CefProcessId, CefRefPtr<CefProcessMessage> message) override {
    if (message->GetName() != "derivative-login" || !frame) return false;
    Login(frame, message->GetArgumentList()->GetString(0));
    return true;
  }
  void Login(CefRefPtr<CefFrame> frame, const CefString& json) {
    auto payload = CefParseJSON(json, JSON_PARSER_RFC);
    auto login = payload && payload->GetType() == VTYPE_DICTIONARY ? payload->GetDictionary() : nullptr;
    auto found = pages.find(id_);
    if (!login || found == pages.end() || found->second.space == "private") return;
    const std::string origin = login->GetString("origin").ToString(), username = login->GetString("username").ToString();
    CefURLParts parts, sender;
    if (!CefParseURL(origin, parts) || (CefString(&parts.scheme) != "https" && CefString(&parts.scheme) != "http") || username.size() > 256) return;
    auto trimmed = [](std::string text) { while (!text.empty() && text.back() == '/') text.pop_back(); return text; };
    if (!CefParseURL(frame->GetURL(), sender) || trimmed(CefString(&sender.origin).ToString()) != trimmed(origin)) return;
    const double now = CFAbsoluteTimeGetCurrent();
    if (login->GetString("kind") == "username") { if (!username.empty()) loginUsernames[id_] = {origin + "\n" + username, now}; return; }
    LoginCandidate candidate{origin, username, login->GetString("password").ToString(), login->GetBool("autofilled"), now};
    if (candidate.password.empty() || candidate.password.size() > 512) return;
    if (candidate.username.empty()) {
      // Two-step sign-in: the username was on the previous page of the same site.
      auto remembered = loginUsernames.find(id_);
      if (remembered != loginUsernames.end() && now - remembered->second.second < 600 && remembered->second.first.rfind(origin + "\n", 0) == 0)
        candidate.username = remembered->second.first.substr(origin.size() + 1);
    }
    loginCandidates[id_] = candidate;
  }
  // Chromium here has no DRM (Widevine). When a page asks for it, the tab moves to
  // WebKit, which has Apple's FairPlay (WebKitPages.swift). Every frame is watched:
  // video players often live in an embedded frame.
  void OnLoadStart(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, TransitionType) override {
    if (id_.rfind("peek-", 0) == 0) return;
    frame->ExecuteJavaScript(R"JS((() => {
      const media = navigator.requestMediaKeySystemAccess; if (!media || media.__derivative) return;
      const wrapped = function(system, ...rest) {
        if (/widevine|playready|fairplay/i.test(String(system))) console.log('derivative-drm:' + system);
        return media.call(this, system, ...rest);
      };
      wrapped.__derivative = true; navigator.requestMediaKeySystemAccess = wrapped;
    })())JS", frame->GetURL(), 0);
  }
  bool OnConsoleMessage(CefRefPtr<CefBrowser>, cef_log_severity_t, const CefString& message, const CefString&, int) override {
    if (message.ToString().rfind("derivative-drm:", 0) != 0) return false;
    const std::string id = id_;
    dispatch_async(dispatch_get_main_queue(), ^{ DerivativeNeedsDRM(id.c_str()); });
    return true;
  }
  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool loading, bool back, bool forward) override {
    auto found = pages.find(id_); if (found == pages.end()) return;
    auto& page = found->second; page.loading = loading; page.back = back; page.forward = forward;
    if (!loading && id_ == peekPage && page.peekShown) RevealPeek(id_, 0.03);
    if (auto entry = browser->GetHost()->GetVisibleNavigationEntry()) {
      page.url = entry->GetURL().ToString();
      if (!entry->GetTitle().empty()) page.title = entry->GetTitle().ToString();
    }
    Publish(id_);
  }
  void OnLoadError(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, ErrorCode code,
      const CefString& text, const CefString&) override {
    if (frame->IsMain() && code != ERR_ABORTED) DerivativeTabError(id_.c_str(), text.ToString().c_str());
  }
  bool OnBeforeBrowse(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame,
      CefRefPtr<CefRequest> request, bool, bool) override {
    const bool blocked = frame->IsMain() && request->GetURL() != "about:blank" && !IsWebsite(request->GetURL());
    if (blocked) External(request->GetURL());
    return blocked;
  }
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser>, TerminationStatus, int, const CefString&) override {
    DerivativeTabError(id_.c_str(), "This page stopped responding. Reload to give it a fresh start.");
  }
  bool CanDownload(CefRefPtr<CefBrowser>, const CefString&, const CefString&) override {
    return true;
  }
  bool OnBeforeDownload(CefRefPtr<CefBrowser>, CefRefPtr<CefDownloadItem>, const CefString& name, CefRefPtr<CefBeforeDownloadCallback> callback) override {
    NSString* directory = NSProcessInfo.processInfo.environment[@"DERIVATIVE_NATIVE_TEST_DIRECTORY"];
    if (directory) {
      directory = [directory stringByAppendingPathComponent:@"downloads"];
      [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
      NSString* filename = [[NSString stringWithUTF8String:name.ToString().c_str()] lastPathComponent];
      callback->Continue([directory stringByAppendingPathComponent:filename].UTF8String, false);
    } else callback->Continue(CefString(), true);
    return true;
  }
  void OnDownloadUpdated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDownloadItem> item, CefRefPtr<CefDownloadItemCallback> callback) override {
    const std::string id = std::to_string(browser->GetIdentifier())+"-"+std::to_string(item->GetId());
    const bool hasPath = !item->GetFullPath().empty();
    if (item->IsInProgress()) {
      downloads[id] = callback;
      if (hasPath) readyDownloads.insert(id);
      if (hasPath && cancelDownloads.erase(id)) CefPostTask(TID_UI, new CancelDownloadTask(callback));
    } else { downloads.erase(id); readyDownloads.erase(id); cancelDownloads.erase(id); }
    const char* status = item->IsComplete() ? "completed" : item->IsCanceled() ? "cancelled" : item->IsInProgress() ? (hasPath ? "progressing" : "choosing") : "interrupted";
    DerivativeDownloadUpdate(id.c_str(), item->GetSuggestedFileName().ToString().c_str(), item->GetFullPath().ToString().c_str(), status, item->GetReceivedBytes(), item->GetTotalBytes());
  }
  bool OnPreKeyEvent(CefRefPtr<CefBrowser>, const CefKeyEvent& event, CefEventHandle, bool*) override {
    const auto flags = event.modifiers;
    const int code = event.windows_key_code;
    if (event.type == KEYEVENT_RAWKEYDOWN && (flags & EVENTFLAG_COMMAND_DOWN) && (flags & EVENTFLAG_CONTROL_DOWN) && !(flags & (EVENTFLAG_ALT_DOWN | EVENTFLAG_SHIFT_DOWN)) && code == 'F') { DerivativeShortcut(1111); return true; }
    if (event.type == KEYEVENT_KEYUP && code == 17) { DerivativeShortcut(1110); return false; }
    if (event.type == KEYEVENT_RAWKEYDOWN && code == 27 && !peekPage.empty() && id_ == peekPage && !(flags & (EVENTFLAG_COMMAND_DOWN | EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN | EVENTFLAG_SHIFT_DOWN))) { DerivativeShortcut(1300); return true; }
    if (event.type == KEYEVENT_RAWKEYDOWN && (flags & EVENTFLAG_CONTROL_DOWN) && !(flags & (EVENTFLAG_COMMAND_DOWN | EVENTFLAG_ALT_DOWN)) && code == 9) { DerivativeShortcut(flags & EVENTFLAG_SHIFT_DOWN ? 1101 : 1100); return true; }
    if (event.type == KEYEVENT_RAWKEYDOWN && (flags & EVENTFLAG_COMMAND_DOWN) && !(flags & EVENTFLAG_CONTROL_DOWN)) {
      if (!(flags & EVENTFLAG_ALT_DOWN)) {
        const int zoom = (code == 187 || code == 107) ? 1112 : (code == 189 || code == 109) ? 1113 : ((code == '0' || code == 96) && !(flags & EVENTFLAG_SHIFT_DOWN)) ? 1114 : 0;
        if (zoom) { DerivativeShortcut(zoom); return true; }
      }
      if ((flags & EVENTFLAG_ALT_DOWN) && !(flags & EVENTFLAG_SHIFT_DOWN) && code >= 37 && code <= 40) { DerivativeShortcut(1200+code-37); return true; }
      if ((flags & EVENTFLAG_SHIFT_DOWN) && !(flags & EVENTFLAG_ALT_DOWN)) {
        int action = code == 'N' ? 1108 : code == 'T' ? 1102 : code == 'C' ? 1103 : code == 'R' ? 1104 : code == 219 ? 1105 : code == 221 ? 1106 : code == 'G' ? 1107 : 0;
        if (action) { DerivativeShortcut(action); return true; }
      }
    }
    if (event.type == KEYEVENT_RAWKEYDOWN && (event.modifiers & EVENTFLAG_CONTROL_DOWN) && !(event.modifiers & (EVENTFLAG_COMMAND_DOWN | EVENTFLAG_ALT_DOWN | EVENTFLAG_SHIFT_DOWN)) && event.windows_key_code >= '1' && event.windows_key_code <= '9') {
      DerivativeShortcut(1001+event.windows_key_code-'1'); return true;
    }
    if (event.type != KEYEVENT_RAWKEYDOWN || !(event.modifiers & EVENTFLAG_COMMAND_DOWN) ||
        (event.modifiers & (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN | EVENTFLAG_SHIFT_DOWN))) return false;
    const int key = event.windows_key_code;
    if (key == 'T' || key == 'L' || key == 'S' || key == 'R' || key == 'W' || key == 'Q' || key == 'D' || key == 'F' || key == 'G' || key == 188 || key == 219 || key == 221 || (key >= '1' && key <= '9')) {
      DerivativeShortcut(key); return true;
    }
    return false;
  }
 private:
  const std::string id_;
  CefRefPtr<CefRegistration> observer_;
  IMPLEMENT_REFCOUNTING(BrowserClient);
};

// The password page that saves and checks logins in the background must stay
// out of sight, but CEF shows Chrome-style windows even when asked not to.
// Find the window that appeared for it and keep it ordered out until the
// person opens Passwords themselves.
std::map<std::string, NSArray<NSWindow*>*> windowsBeforePasswords;
std::map<std::string, __weak NSWindow*> hiddenPasswordWindows;
// By value: the block below runs later, after the caller's string is gone.
void HidePasswordWindow(std::string profile, int tries) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    NSWindow* found = hiddenPasswordWindows[profile];
    if (!found) {
      // Chrome-style browser windows are BrowserNativeWidgetWindow; the password page is the one that wasn't there before.
      NSArray<NSWindow*>* before = windowsBeforePasswords[profile] ?: @[];
      for (NSWindow* window in NSApp.windows)
        if ([NSStringFromClass(window.class) isEqualToString:@"BrowserNativeWidgetWindow"] && ![before containsObject:window] && window != devToolsWindow && window.parentWindow == nil) found = window;
    }
    if (!found) { if (tries > 0) HidePasswordWindow(profile, tries-1); return; }
    hiddenPasswordWindows[profile] = found;
    found.alphaValue = 0; found.ignoresMouseEvents = YES; found.excludedFromWindowsMenu = YES;
    [found orderOut:nil];
    // Hand the keyboard back to the browser window if the hidden page took it.
    if (NSApp.keyWindow == found || NSApp.keyWindow == nil) [host.window makeKeyWindow];
    // Chromium may show it again as the page loads: check a few more times.
    if (tries > 0) HidePasswordWindow(profile, std::min(tries-1, 10));
  });
}
void RevealPasswordWindow(const std::string& profile) {
  NSWindow* window = hiddenPasswordWindows[profile]; if (!window) return;
  hiddenPasswordWindows.erase(profile);
  window.alphaValue = 1; window.ignoresMouseEvents = NO; window.excludedFromWindowsMenu = NO;
  [window makeKeyAndOrderFront:nil];
}
// Chromium's password WebUI requires Chrome style. Keep it separate from the
// Alloy child views and share only the explicitly selected Space's context.
class PasswordManagerClient final : public CefClient, public CefLifeSpanHandler,
    public CefRequestHandler, public CefDialogHandler, public CefDisplayHandler, public CefLoadHandler, public CefFocusHandler, public CefDevToolsMessageObserver {
 public:
  PasswordManagerClient(std::string profile, std::string name, bool hidden) : profile_(std::move(profile)), name_(std::move(name)), hidden_(hidden) {}
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefDialogHandler> GetDialogHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }
  bool OnSetFocus(CefRefPtr<CefBrowser>, FocusSource) override { return hidden_; }
  void AllowFocus() { hidden_ = false; }
  bool OnBeforeBrowse(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request, bool, bool) override {
    if (!frame->IsMain()) return false;
    CefURLParts parts;
    return !CefParseURL(request->GetURL(), parts) || CefString(&parts.scheme) != "chrome" || CefString(&parts.host) != "password-manager";
  }
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, const CefString&, WindowOpenDisposition, bool) override { return true; }
  bool OnBeforePopup(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, int, const CefString&, const CefString&, WindowOpenDisposition, bool,
      const CefPopupFeatures&, CefWindowInfo&, CefRefPtr<CefClient>&, CefBrowserSettings&, CefRefPtr<CefDictionaryValue>&, bool*) override { return true; }
  bool OnFileDialog(CefRefPtr<CefBrowser>, FileDialogMode mode, const CefString&, const CefString&,
      const std::vector<CefString>&, const std::vector<CefString>&, const std::vector<CefString>&,
      CefRefPtr<CefFileDialogCallback> callback) override {
    auto found = passwordImportJobs.find(profile_);
    if (mode == FILE_DIALOG_OPEN && found != passwordImportJobs.end() && !found->second.path.empty()) {
      const auto path = found->second.path; found->second.path.clear();
      callback->Continue({path}); return true;
    }
    // Normal management-window actions use Chromium's system file picker.
    return false;
  }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    pendingPasswordManagers.erase(profile_);
    if (passwordManagers.count(profile_)) { browser->GetHost()->CloseBrowser(true); return; }
    passwordManagers[profile_] = browser; passwordManagerClients[profile_] = this;
    browser_ = browser; observer_ = browser->GetHost()->AddDevToolsMessageObserver(this);
    if (quitting) browser->GetHost()->CloseBrowser(true);
  }
  void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString&) override {
    NSView* view = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(browser->GetHost()->GetWindowHandle());
    view.window.title = [NSString stringWithFormat:@"Passwords — %s — Derivative", name_.c_str()];
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    auto found = passwordManagers.find(profile_);
    if (found != passwordManagers.end() && found->second->GetIdentifier() == browser->GetIdentifier()) {
      FinishImport(nullptr); passwordManagers.erase(found); passwordManagerClients.erase(profile_);
      observer_ = nullptr; browser_ = nullptr;
    }
    FinishIfClosed();
  }
  void OnLoadEnd(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, int) override {
    if (frame->IsMain()) { ready_ = true; StartImport(); StartCredential(); }
  }
  // One saved-password lookup or save at a time, in this trusted page (see OfferPassword).
  void StartCredential() {
    auto queue = credentialJobs.find(profile_);
    if (!ready_ || running_ || credentialMessage_ || !browser_ || queue == credentialJobs.end() || queue->second.empty()) return;
    const auto& job = queue->second.front();
    auto json = [](const std::string& text) { auto value = CefValue::Create(); value->SetString(text); return CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString(); };
    std::string expression;
    if (job.kind == "check") {
      expression = "(async()=>{try{const origin=" + json(job.origin) + ",user=" + json(job.username) + ";"
        "const at=u=>{try{return new URL(u).origin===origin}catch{return false}};"
        "const same=e=>[...(e.affiliatedDomains||[]).flatMap(d=>[d.url,d.signonRealm]),e.urls&&e.urls.link,e.urls&&e.urls.signonRealm].some(u=>u&&at(u));"
        "const never=(await chrome.passwordsPrivate.getPasswordExceptionList()).some(same);"
        "const found=(await chrome.passwordsPrivate.getSavedPasswordList()).filter(same).find(e=>e.username===user);"
        "return {status:never?'never':found?'exists':'new',id:found?found.id:-1}}catch(e){return {status:'error',id:-1}}})()";
    } else {
      expression = "(async()=>{try{const id=" + std::to_string(job.id) + ";"
        "const p=chrome.passwordsPrivate;"
        "if(id>=0&&p.changeCredential){const c=(await p.getSavedPasswordList()).find(e=>e.id===id);if(!c)throw new Error('missing');c.password=" + json(job.password) + ";await p.changeCredential(c);}"
        "else{if(id>=0)p.removeCredential(id,'DEVICE');await p.addPassword({url:" + json(job.origin) + ",username:" + json(job.username) + ",password:" + json(job.password) + ",note:'',useAccountStore:false});}"
        "return {status:'saved',id}}catch(e){return {status:'error',id:-1}}})()";
    }
    auto params = CefDictionaryValue::Create(); params->SetString("expression", expression);
    params->SetBool("awaitPromise", true); params->SetBool("returnByValue", true);
    credentialMessage_ = browser_->GetHost()->ExecuteDevToolsMethod(0, "Runtime.evaluate", params);
    if (!credentialMessage_) FinishCredential("error", -1);
  }
  void FinishCredential(const std::string& status, int id) {
    credentialMessage_ = 0;
    auto queue = credentialJobs.find(profile_); if (queue == credentialJobs.end() || queue->second.empty()) return;
    auto job = queue->second.front(); queue->second.pop_front();
    CredentialChecked(profile_, job, status, id);
    StartCredential();
  }
  void OnLoadError(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, ErrorCode code, const CefString&, const CefString&) override {
    if (frame->IsMain() && code != ERR_ABORTED) FinishImport(nullptr);
  }
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser, TerminationStatus, int, const CefString&) override {
    ready_ = false; FinishImport(nullptr); browser->GetHost()->CloseBrowser(true);
  }
  void OnDevToolsAgentDetached(CefRefPtr<CefBrowser>) override { if (running_) FinishImport(nullptr); }
  void StartImport() {
    if (!ready_ || running_ || !browser_ || !passwordImportJobs.count(profile_)) return;
    const auto& job = passwordImportJobs.at(profile_);
    auto frame = browser_->GetMainFrame(); CefURLParts parts;
    if (!frame || !CefParseURL(frame->GetURL(), parts) || CefString(&parts.scheme) != "chrome" || CefString(&parts.host) != "password-manager") { FinishImport(nullptr); return; }
    std::string call = "chrome.passwordsPrivate.importPasswords('DEVICE')";
    if (job.continuation) {
      auto ids = CefListValue::Create(); ids->SetSize(job.replace.size());
      for (size_t i = 0; i < job.replace.size(); ++i) {
        if (!conflicts_.count(job.replace[i])) { FinishImport(nullptr); return; }
        ids->SetInt(i, job.replace[i]);
      }
      auto value = CefValue::Create(); value->SetList(ids);
      call = "chrome.passwordsPrivate.continueImport(" + CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString() + ")";
    }
    // Only a fixed operation runs in the isolated, trusted password WebUI.
    // Strip passwords in that renderer before returning any result to native UI.
    const std::string expression = "(async()=>{try{const r=await " + call + ";const safe={status:r.status,numberImported:r.numberImported,displayedEntries:r.displayedEntries.map(e=>({id:e.id,url:(()=>{try{return new URL(e.url).origin}catch{return ''}})(),username:e.username,status:e.status}))};if(r.status!=='CONFLICTS'&&chrome.passwordsPrivate.resetImporter){try{await chrome.passwordsPrivate.resetImporter(false)}catch{}}return safe;}catch{return {status:'UNKNOWN_ERROR',numberImported:0,displayedEntries:[]};}})()";
    auto params = CefDictionaryValue::Create(); params->SetString("expression", expression);
    params->SetBool("awaitPromise", true); params->SetBool("returnByValue", true); params->SetBool("userGesture", true);
    running_ = true; message_ = browser_->GetHost()->ExecuteDevToolsMethod(0, "Runtime.evaluate", params);
    if (!message_) FinishImport(nullptr);
  }
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser>, int message_id, bool success, const void* bytes, size_t size) override {
    if (credentialMessage_ && message_id == credentialMessage_) {
      auto parsed = success ? CefParseJSON(CefString(static_cast<const char*>(bytes), size), JSON_PARSER_RFC) : nullptr;
      auto object = parsed && parsed->GetType() == VTYPE_DICTIONARY ? parsed->GetDictionary() : nullptr;
      auto result = object ? object->GetDictionary("result") : nullptr;
      auto value = result ? result->GetDictionary("value") : nullptr;
      const int id = value && value->GetType("id") == VTYPE_INT ? value->GetInt("id") : value && value->GetType("id") == VTYPE_DOUBLE ? (int)value->GetDouble("id") : -1;
      FinishCredential(value ? value->GetString("status").ToString() : "error", id);
      return;
    }
    if (!running_ || message_id != message_) return;
    auto parsed = success ? CefParseJSON(CefString(static_cast<const char*>(bytes), size), JSON_PARSER_RFC) : nullptr;
    auto object = parsed && parsed->GetType() == VTYPE_DICTIONARY ? parsed->GetDictionary() : nullptr;
    auto result = object ? object->GetDictionary("result") : nullptr;
    auto value = result ? result->GetDictionary("value") : nullptr;
    FinishImport(value);
  }
 private:
  void FinishImport(CefRefPtr<CefDictionaryValue> result) {
    running_ = false; message_ = 0;
    auto job = passwordImportJobs.find(profile_); if (job == passwordImportJobs.end()) return;
    auto safe = CefDictionaryValue::Create();
    safe->SetString("status", result ? result->GetString("status") : "UNKNOWN_ERROR");
    auto integer = [](CefRefPtr<CefDictionaryValue> value, const char* key) -> int {
      if (!value) return -1;
      if (value->GetType(key) == VTYPE_INT) return value->GetInt(key);
      if (value->GetType(key) != VTYPE_DOUBLE) return -1;
      const double number = value->GetDouble(key);
      return std::isfinite(number) && std::floor(number) == number && number >= 0 && number <= 2147483647.0 ? static_cast<int>(number) : -1;
    };
    safe->SetInt("numberImported", std::max(0, integer(result, "numberImported")));
    auto entries = CefListValue::Create(); auto input = result ? result->GetList("displayedEntries") : nullptr;
    conflicts_.clear();
    for (size_t i = 0; input && i < input->GetSize() && i < 5000; ++i) {
      auto item = input->GetDictionary(i); if (!item) continue;
      auto entry = CefDictionaryValue::Create(); const int id = integer(item, "id"); if (id < 0) continue;
      const auto status = item->GetString("status").ToString();
      entry->SetInt("id", id); entry->SetString("url", item->GetString("url"));
      entry->SetString("username", item->GetString("username")); entry->SetString("status", status);
      entries->SetDictionary(entries->GetSize(), entry);
      // Current Chromium marks parse-valid conflict rows VALID; the overall
      // CONFLICTS status identifies the replacement-decision phase.
      if (result->GetString("status") == "CONFLICTS" && (status == "VALID" || status == "CONFLICT_PROFILE" || status == "CONFLICT_ACCOUNT")) conflicts_.insert(id);
    }
    safe->SetList("displayedEntries", entries); auto value = CefValue::Create(); value->SetDictionary(safe);
    const auto token = job->second.token; passwordImportJobs.erase(job);
    const auto json = CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString();
    DerivativePasswordImportResult(token.c_str(), json.c_str());
    StartCredential();
  }
  const std::string profile_, name_;
  bool ready_ = false, running_ = false, hidden_ = true;
  int message_ = 0, credentialMessage_ = 0;
  std::set<int> conflicts_;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefRegistration> observer_;
  IMPLEMENT_REFCOUNTING(PasswordManagerClient);
};

// The Chrome Web Store installs extensions only in a Chrome-style window, which
// macOS can't embed in our page area, so it opens in its own window like Settings.
bool IsExtensionStore(const CefURLParts& parts) {
  return CefString(&parts.scheme) == "https" && CefString(&parts.host) == "chromewebstore.google.com";
}

class InternalPageClient final : public CefClient, public CefLifeSpanHandler,
    public CefRequestHandler, public CefDisplayHandler {
 public:
  InternalPageClient(std::string key, std::string name) : key_(std::move(key)), name_(std::move(name)) {}
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request, bool, bool) override {
    if (!frame->IsMain()) return false;
    CefURLParts parts;
    if (!CefParseURL(request->GetURL(), parts)) return true;
    const std::string scheme = CefString(&parts.scheme);
    if (scheme == "derivative") {
      std::string url = request->GetURL().ToString();
      url.replace(0, 10, "chrome");
      browser->GetMainFrame()->LoadURL(url);
      return true;
    }
    return scheme != "chrome" && scheme != "devtools" && !IsExtensionStore(parts);
  }
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, const CefString&, WindowOpenDisposition, bool) override { return true; }
  bool OnBeforePopup(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, int, const CefString&, const CefString&, WindowOpenDisposition, bool,
      const CefPopupFeatures&, CefWindowInfo&, CefRefPtr<CefClient>&, CefBrowserSettings&, CefRefPtr<CefDictionaryValue>&, bool*) override { return true; }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    if (internalPages.count(key_)) { browser->GetHost()->CloseBrowser(true); return; }
    internalPages[key_] = browser;
    if (quitting) browser->GetHost()->CloseBrowser(true);
  }
  void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString& title) override {
    NSView* view = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(browser->GetHost()->GetWindowHandle());
    std::string label = title.ToString();
    if (label.empty()) label = "Settings";
    view.window.title = [NSString stringWithFormat:@"%s — %s — Derivative", label.c_str(), name_.c_str()];
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    auto found = internalPages.find(key_);
    if (found != internalPages.end() && found->second->GetIdentifier() == browser->GetIdentifier()) internalPages.erase(found);
    FinishIfClosed();
  }
 private:
  const std::string key_, name_;
  IMPLEMENT_REFCOUNTING(InternalPageClient);
};

std::string extensionPopupTitle;  // Read by the test driver.
CefRefPtr<CefWindow> extensionPopupWindow;
CefPoint extensionPopupOrigin;      // Top-left corner, in screen points from the top of the main display.
CefSize extensionPopupSize(320, 200);
void PlaceExtensionPopup() {
  if (!extensionPopupWindow) return;
  // Keep the popup on the screen it opened on.
  NSScreen* screen = NSScreen.screens.firstObject; const CGFloat top = screen.frame.size.height;
  NSPoint anchor = NSMakePoint(extensionPopupOrigin.x, top - extensionPopupOrigin.y);
  for (NSScreen* candidate in NSScreen.screens) if (NSPointInRect(anchor, candidate.frame)) screen = candidate;
  NSRect visible = screen.visibleFrame;
  CGFloat x = std::min(std::max((CGFloat)extensionPopupOrigin.x, NSMinX(visible) + 8), NSMaxX(visible) - extensionPopupSize.width - 8);
  CGFloat y = std::min(std::max((CGFloat)extensionPopupOrigin.y, top - NSMaxY(visible) + 8), top - NSMinY(visible) - extensionPopupSize.height - 8);
  extensionPopupWindow->SetBounds(CefRect((int)x, (int)y, extensionPopupSize.width, extensionPopupSize.height));
}

// Renders an extension's action popup (chrome-extension:// page) the way Chrome
// does: a Chrome-style browser, so the page has the extension APIs, in a small
// borderless window that closes when it loses focus. Web links it opens become
// Derivative tabs instead of new windows.
class ExtensionPopupClient final : public CefClient, public CefLifeSpanHandler,
    public CefRequestHandler, public CefDisplayHandler, public CefKeyboardHandler {
 public:
  explicit ExtensionPopupClient(std::string tab = "") : tab_(std::move(tab)) {}
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
  // Messages from Helper.cc: the page's size, and chrome.tabs.reload() for the current tab.
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefProcessId, CefRefPtr<CefProcessMessage> message) override {
    if (message->GetName() == "derivative-reload-tab") {
      if (auto found = pages.find(tab_); found != pages.end() && found->second.browser) found->second.browser->Reload();
      return true;
    }
    if (message->GetName() == "derivative-popup-size") {
      auto values = message->GetArgumentList();
      extensionPopupSize = CefSize(std::min(std::max(values->GetInt(0), 40), 800), std::min(std::max(values->GetInt(1), 30), 600));
      PlaceExtensionPopup();
      if (extensionPopupWindow && !extensionPopupWindow->IsVisible()) extensionPopupWindow->Show();
      return true;
    }
    return false;
  }
  bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser, const CefKeyEvent& event, CefEventHandle, bool*) override {
    if (event.type == KEYEVENT_RAWKEYDOWN && event.windows_key_code == 0x1B) { browser->GetHost()->CloseBrowser(false); return true; }
    return false;
  }
  bool OnBeforeBrowse(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request, bool, bool) override {
    if (!frame->IsMain()) return false;
    CefURLParts parts;
    if (!CefParseURL(request->GetURL(), parts)) return true;
    if (CefString(&parts.scheme) == "chrome-extension") return false;
    if (IsWebsite(request->GetURL())) DerivativeExtensionOpenLink(request->GetURL().ToString().c_str());
    return true;
  }
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, const CefString& url, WindowOpenDisposition, bool) override {
    if (IsWebsite(url)) DerivativeExtensionOpenLink(url.ToString().c_str());
    return true;
  }
  bool OnBeforePopup(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, int, const CefString& url, const CefString&, WindowOpenDisposition, bool,
      const CefPopupFeatures&, CefWindowInfo&, CefRefPtr<CefClient>&, CefBrowserSettings&, CefRefPtr<CefDictionaryValue>&, bool*) override {
    if (IsWebsite(url)) DerivativeExtensionOpenLink(url.ToString().c_str());
    return true;
  }
  void OnTitleChange(CefRefPtr<CefBrowser>, const CefString& title) override { extensionPopupTitle = title.ToString(); }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    if (internalPages.count("extension-popup")) internalPages.at("extension-popup")->GetHost()->CloseBrowser(true);
    internalPages["extension-popup"] = browser;
    if (quitting) browser->GetHost()->CloseBrowser(true);
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    auto found = internalPages.find("extension-popup");
    if (found != internalPages.end() && found->second->GetIdentifier() == browser->GetIdentifier()) {
      internalPages.erase(found);
      if (extensionPopupWindow) { auto window = extensionPopupWindow; extensionPopupWindow = nullptr; window->Close(); }
      DerivativeExtensionPopupClosed();
    }
    FinishIfClosed();
  }
 private:
  std::string tab_;
  IMPLEMENT_REFCOUNTING(ExtensionPopupClient);
};

class ExtensionPopupView final : public CefBrowserViewDelegate {
 public:
  cef_runtime_style_t GetBrowserRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }
  ChromeToolbarType GetChromeToolbarType(CefRefPtr<CefBrowserView>) override { return CEF_CTT_NONE; }
 private:
  IMPLEMENT_REFCOUNTING(ExtensionPopupView);
};

class ExtensionPopupFrame final : public CefWindowDelegate {
 public:
  explicit ExtensionPopupFrame(CefRefPtr<CefBrowserView> view) : view_(view) {}
  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window->AddChildView(view_);
    // A floating panel like Chrome's: rounded, with a shadow, above the browser window.
    if (NSView* content = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(window->GetWindowHandle()); content.window) {
      NSWindow* panel = content.window;
      panel.hasShadow = YES; panel.opaque = NO; panel.backgroundColor = NSColor.clearColor;
      panel.level = NSPopUpMenuWindowLevel;
      content.wantsLayer = YES; content.layer.cornerRadius = 10; content.layer.masksToBounds = YES;
    }
    PlaceExtensionPopup();
    // Shown once the page reports its size (see Helper.cc); a page that never does still appears.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (extensionPopupWindow && !extensionPopupWindow->IsVisible()) extensionPopupWindow->Show(); });
  }
  void OnWindowActivationChanged(CefRefPtr<CefWindow> window, bool active) override {
    if (active) { shown_ = true; view_->RequestFocus(); return; }
    // Like Chrome: clicking anywhere else closes the popup.
    if (shown_) if (auto browser = view_->GetBrowser()) browser->GetHost()->CloseBrowser(false);
  }
  void OnWindowDestroyed(CefRefPtr<CefWindow>) override { view_ = nullptr; }
  bool IsFrameless(CefRefPtr<CefWindow>) override { return true; }
  bool CanResize(CefRefPtr<CefWindow>) override { return false; }
  bool CanMinimize(CefRefPtr<CefWindow>) override { return false; }
  bool CanMaximize(CefRefPtr<CefWindow>) override { return false; }
  cef_runtime_style_t GetWindowRuntimeStyle() override { return CEF_RUNTIME_STYLE_CHROME; }
  bool CanClose(CefRefPtr<CefWindow>) override {
    auto browser = view_ ? view_->GetBrowser() : nullptr;
    return !browser || browser->GetHost()->TryCloseBrowser();
  }
 private:
  CefRefPtr<CefBrowserView> view_;
  bool shown_ = false;
  IMPLEMENT_REFCOUNTING(ExtensionPopupFrame);
};

class BrowserApp final : public CefApp, public CefBrowserProcessHandler {
 public:
  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }
  void OnContextInitialized() override {
    CEF_REQUIRE_UI_THREAD(); host = (__bridge NSView*)DerivativeCreateWindow();
    const auto command = CefCommandLine::GetGlobalCommandLine();
    const std::string url = command->HasSwitch("url") && IsWebsite(command->GetSwitchValue("url")) ? command->GetSwitchValue("url").ToString() : "";
    DerivativeReady(url.c_str());
  }
  // With an explicit helper path Chromium launches every process from the base
  // helper; send renderers and the GPU process to their own variants, which carry
  // the JIT entitlement (and show as "Calculus (Renderer)" / "(GPU)").
  void OnBeforeChildProcessLaunch(CefRefPtr<CefCommandLine> command) override {
    const std::string type = command->GetSwitchValue("type");
    const std::string suffix = type == "renderer" ? " (Renderer)" : type == "gpu-process" ? " (GPU)" : "";
    if (suffix.empty()) return;
    NSString* name = [@"Calculus" stringByAppendingString:@(suffix.c_str())];
    NSString* path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%@.app/Contents/MacOS/%@", name, name]];
    if ([NSFileManager.defaultManager isExecutableFileAtPath:path]) command->SetProgram(path.UTF8String);
  }
 private:
  IMPLEMENT_REFCOUNTING(BrowserApp);
};
void RevealPeek(const std::string& reference, double delay) {
  // Blocks capture C++ references as references: copy the id, because the
  // caller's string (a map key) is freed if the peek closes before this runs.
  const std::string id = reference;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    auto found = pages.find(id);
    if (found == pages.end() || id != peekPage || !found->second.view || found->second.peekRevealed) return;
    found->second.peekRevealed = true;
    NSView* card = found->second.view;
    const bool still = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (!still) {
      CABasicAnimation* rise = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
      rise.fromValue = @(-10); rise.toValue = @0; rise.duration = 0.22;
      rise.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2 :0.9 :0.3 :1];
      [card.layer addAnimation:rise forKey:@"peekRise"];
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
      context.duration = still ? 0 : 0.18; card.animator.alphaValue = 1;
    }];
  });
}
} // namespace

extern "C" void DerivativeCreatePage(const char* id, const char* space, const char* url) {
  CEF_REQUIRE_UI_THREAD();
  if (pages.count(id) || !IsWebsite(url) || quitting) return;
  const std::string profile(space);
  if (profile.empty() || profile.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-") != std::string::npos) return;
  if (!Context(profile)) return;
  auto& page = pages[id]; page.space = space; page.url = url; page.title = url; page.loading = true;
  CefWindowInfo info;
  const bool peek = std::string(id).rfind("peek-", 0) == 0;
  const NSRect start = peek && !NSIsEmptyRect(peekFrame) ? peekFrame : host.bounds;
  info.SetAsChild(CAST_NSVIEW_TO_CEF_WINDOW_HANDLE(host), CefRect(start.origin.x, start.origin.y, start.size.width, start.size.height));
  if (peek) info.hidden = true;  // Peek cards (and hover preloads) appear only once they have drawn.
  info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
  CefBrowserSettings settings;
  if (!CefBrowserHost::CreateBrowser(info, new BrowserClient(id), url, settings, nullptr, contexts.at(profile))) {
    pages.erase(id); DerivativeTabError(id, "Unable to open this page. Please try again.");
  }
}
constexpr CGFloat kSplitHeader = 36;
extern "C" void DerivativeLayoutPages() {
  CEF_REQUIRE_UI_THREAD();
  if (NSWindow* tools = devToolsWindow; tools && (!Visible(devToolsTab) || devToolsTab == peekPage) && tools.visible) [tools orderOut:nil];
  if (devToolsSeam.superview && (!devToolsWindow || !Visible(devToolsTab) || devToolsTab == peekPage || DevToolsSide() == DockWindow)) [devToolsSeam removeFromSuperview];
  for (auto& [key, page] : pages) {
    if (!page.view) continue;
    if (!Visible(key)) {
      if (!page.hiddenSince) page.hiddenSince = CFAbsoluteTimeGetCurrent();
      if (!page.view.hidden) page.view.hidden = YES;
      if (page.view.superview != nil) [page.view removeFromSuperview];
      continue;
    }
    page.hiddenSince = 0;
    if (!peekPage.empty() && key == peekPage) {
      // The peek card floats above everything else in the page area.
      if (host.subviews.lastObject != page.view) [host addSubview:page.view positioned:NSWindowAbove relativeTo:nil];
      // The card's own header (PeekHeader in Peek.swift) is its rounded top; the page rounds only the bottom.
      page.view.wantsLayer = YES; page.view.layer.cornerRadius = 12; page.view.layer.masksToBounds = YES;
      // geometryFlipped is relative to the superlayer (the flipped page area flips
      // its children too), so work out which way y points on screen.
      bool down = false; for (CALayer* layer = page.view.layer; layer; layer = layer.superlayer) down ^= layer.geometryFlipped;
      page.view.layer.maskedCorners = down ? (kCALayerMinXMaxYCorner|kCALayerMaxXMaxYCorner) : (kCALayerMinXMinYCorner|kCALayerMaxXMinYCorner);
      if (!NSEqualRects(page.view.frame, peekFrame)) page.view.frame = peekFrame;
      page.view.autoresizingMask = NSViewNotSizable;
      if (!page.peekShown) {
        // Keep the card invisible until the page has drawn, so it never flashes
        // a blank rectangle; a preloaded page reveals at once.
        page.peekShown = true; page.view.alphaValue = 0;
        if (!page.loading) RevealPeek(key, 0.02);
        else RevealPeek(key, 0.9);
      }
      if (page.view.hidden) page.view.hidden = NO;
      continue;
    }
    if (page.view.superview != host) {
      // While a peek is open, keep regular pages underneath its scrim and card.
      // Split controls (divider, headers, outline) are marked "derivative-overlay" and stay above pages.
      NSView* overlay = nil;
      for (NSView* view in host.subviews) if ([view.identifier isEqualToString:@"derivative-overlay"]) { overlay = view; break; }
      if (!peekPage.empty() && host.subviews.lastObject) [host addSubview:page.view positioned:NSWindowBelow relativeTo:host.subviews.lastObject];
      else if (overlay) [host addSubview:page.view positioned:NSWindowBelow relativeTo:overlay];
      else [host addSubview:page.view];
    }
    NSRect frame = host.bounds;
    if (!splitFirst.empty() && !splitSecond.empty()) {
      const CGFloat left = (frame.size.width-6)*splitRatio;
      if (key == splitFirst) frame.size.width = left;
      else { frame.origin.x = left+6; frame.size.width -= left+6; }
      // Each pane has its own header (back, forward, address, close) above the page; see SplitHeaders.swift.
      frame.origin.y += kSplitHeader; frame.size.height = std::max<CGFloat>(1, frame.size.height-kSplitHeader);
    }
    if (key == devToolsTab && !devToolsTab.empty() && key != peekPage && devToolsWindow && DevToolsSide() != DockWindow) {
      // Docked DevTools take one side of this page's area; the page keeps the rest.
      const int side = DevToolsSide(); NSRect tools = frame, seam;
      if (side == DockBottom) {
        const CGFloat height = std::min(DevToolsSize(), std::floor(frame.size.height*0.75));
        tools.origin.y = NSMaxY(frame)-height; tools.size.height = height;   // host is flipped: bottom is max y
        frame.size.height -= height+1; seam = NSMakeRect(frame.origin.x, NSMaxY(frame)-5, frame.size.width, 6);
      } else {
        const CGFloat width = std::min(DevToolsSize(), std::floor(frame.size.width*0.75));
        tools.size.width = width;
        if (side == DockRight) { tools.origin.x = NSMaxX(frame)-width; frame.size.width -= width+1; seam = NSMakeRect(NSMaxX(frame)-5, frame.origin.y, 6, frame.size.height); }
        else { frame.origin.x += width+1; frame.size.width -= width+1; seam = NSMakeRect(frame.origin.x-1, frame.origin.y, 6, frame.size.height); }
      }
      if (!devToolsSeam) devToolsSeam = [[DevToolsSeam alloc] initWithFrame:seam];
      if (devToolsSeam.superview != host || host.subviews.lastObject != devToolsSeam) [host addSubview:devToolsSeam positioned:NSWindowAbove relativeTo:nil];
      if (!NSEqualRects(devToolsSeam.frame, seam)) { devToolsSeam.frame = seam; [host.window invalidateCursorRectsForView:devToolsSeam]; }
      if (NSWindow* window = devToolsWindow) {
        const NSRect screen = [host.window convertRectToScreen:[host convertRect:tools toView:nil]];
        if (!NSEqualRects(window.frame, screen)) [window setFrame:screen display:YES];
        if (!getenv("DERIVATIVE_NATIVE_AUTOMATED")) {
          if (window.parentWindow != host.window) [host.window addChildWindow:window ordered:NSWindowAbove];
          if (!window.visible) [window orderFront:nil];
        }
      }
    }
    if (!NSEqualRects(page.view.frame, frame)) page.view.frame = frame;
    const NSAutoresizingMaskOptions mask = splitFirst.empty() ? NSViewWidthSizable|NSViewHeightSizable : NSViewNotSizable;
    if (page.view.autoresizingMask != mask) page.view.autoresizingMask = mask;
    if (page.view.hidden) page.view.hidden = NO;
  }
}
// Forget the in-memory private profile once its last tab has closed.
extern "C" void DerivativeDiscardPrivateContext() {
  for (auto& [key, page] : pages) if (page.browser && page.browser->GetHost()->GetRequestContext() == contexts["private"]) return;
  contexts.erase("private");
}
extern "C" void DerivativeSetPeek(const char* id) {
  peekPage = id; DerivativeLayoutPages();
  auto found = pages.find(peekPage);
  if (found != pages.end() && found->second.browser) found->second.browser->GetHost()->SetFocus(true);
}
// Chromium remembers granted permissions itself, so a changed choice must be
// written to the Space's content settings too, or an old Allow would stick.
extern "C" void DerivativeApplySitePermission(const char* space, const char* origin, const char* kind, const char* value) {
  auto context = Context(space); if (!context || !IsWebsite(origin)) return;
  const std::string k(kind), v(value);
  std::vector<cef_content_setting_types_t> types;
  if (k == "camera") types = {CEF_CONTENT_SETTING_TYPE_MEDIASTREAM_CAMERA};
  else if (k == "microphone") types = {CEF_CONTENT_SETTING_TYPE_MEDIASTREAM_MIC};
  else if (k == "location") types = {CEF_CONTENT_SETTING_TYPE_GEOLOCATION};
  else if (k == "notifications") types = {CEF_CONTENT_SETTING_TYPE_NOTIFICATIONS};
  else if (k == "clipboard") types = {CEF_CONTENT_SETTING_TYPE_CLIPBOARD_READ_WRITE};
  else if (k == "popups") types = {CEF_CONTENT_SETTING_TYPE_POPUPS};
  else return;
  const auto setting = v == "allow" ? CEF_CONTENT_SETTING_VALUE_ALLOW : v == "block" ? CEF_CONTENT_SETTING_VALUE_BLOCK : CEF_CONTENT_SETTING_VALUE_DEFAULT;
  for (auto type : types) context->SetContentSetting(origin, origin, type, setting);
}
extern "C" void* DerivativePeekView() {
  auto found = pages.find(peekPage);
  return found != pages.end() && found->second.view ? (__bridge void*)found->second.view : nullptr;
}
extern "C" void DerivativeSetPeekFrame(double x, double y, double width, double height) {
  peekFrame = NSMakeRect(x, y, width, height);
  auto found = pages.find(peekPage);
  if (found != pages.end() && found->second.view && !NSEqualRects(found->second.view.frame, peekFrame)) found->second.view.frame = peekFrame;
}
extern "C" void DerivativeSetSplit(const char* first, const char* second, double ratio) {
  splitFirst = first; splitSecond = second; splitRatio = std::max(0.2, std::min(0.8, ratio));
  DerivativeLayoutPages();
}
extern "C" void DerivativeSelectPage(const char* id) {
  CEF_REQUIRE_UI_THREAD(); selected = id; DerivativeLayoutPages();
  for (auto& [key, page] : pages) if (page.browser) page.browser->GetHost()->SetFocus(key == selected);
}
extern "C" void DerivativeClosePage(const char* id) {
  auto found = pages.find(id);
  if (found == pages.end()) { DerivativeTabClosed(id); return; }
  if (!found->second.closing) { found->second.closing = true; if (found->second.browser) found->second.browser->GetHost()->CloseBrowser(false); }
}
extern "C" int DerivativePageCount() { return static_cast<int>(pages.size()); }
extern "C" void DerivativeRequestQuit() {
  if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Native quit requested: %zu pages\n", pages.size());
  if (quitting) return;
  quitting = true;
  std::vector<CefRefPtr<CefBrowser>> closing;
  for (auto& [id, page] : pages) {
    if (!page.closing) { page.preserve = true; page.closing = true; if (page.browser) closing.push_back(page.browser); }
  }
  for (auto browser : closing) browser->GetHost()->CloseBrowser(false);
  FinishIfClosed();
}
extern "C" void DerivativeNavigate(const char* url) { if (auto page = Active(); page && IsWebsite(url)) page->GetMainFrame()->LoadURL(url); }
// Back (0), forward (1) or reload (2) for any page, such as a split pane or the peek card.
extern "C" void DerivativePageCommand(const char* id, int command) {
  auto found = pages.find(id ? id : ""); if (found == pages.end() || !found->second.browser) return;
  auto page = found->second.browser;
  if (command == 0 && page->CanGoBack()) page->GoBack();
  else if (command == 1 && page->CanGoForward()) page->GoForward();
  else if (command == 2) page->Reload();
}
extern "C" void DerivativeBack() { if (auto page = Active(); page && page->CanGoBack()) page->GoBack(); }
extern "C" void DerivativeForward() { if (auto page = Active(); page && page->CanGoForward()) page->GoForward(); }
extern "C" void DerivativeReload() { if (auto page = Active()) page->Reload(); }
extern "C" void DerivativeStop() { if (auto page = Active()) page->StopLoad(); }
extern "C" void DerivativeHardReload() { if (auto page = Active()) page->ReloadIgnoreCache(); }
extern "C" void DerivativeCancelDownload(const char* id) {
  auto found = downloads.find(id);
  if (found == downloads.end()) return;
  if (readyDownloads.count(id)) CefPostTask(TID_UI, new CancelDownloadTask(found->second));
  else cancelDownloads.insert(id);
}
extern "C" void DerivativeClearData(const char* target) {
  NSString* root = NSProcessInfo.processInfo.environment[@"DERIVATIVE_NATIVE_USER_DATA"];
  if (!root) root = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Derivative Native Prototype"];
  for (NSString* name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil]) if ([name hasPrefix:@"Space-"]) Context([[name substringFromIndex:6] UTF8String]);
  for (auto& [id, context] : contexts) {
    if (std::string(target) == "cache") context->ClearHttpCache(new Completion());
    else if (std::string(target) == "cookies") context->GetCookieManager(nullptr)->DeleteCookies(CefString(), CefString(), nullptr);
  }
}
extern "C" void DerivativeFind(const char* text, bool forward, bool findNext) {
  if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Find '%s' active=%d\n", text ? text : "", Active() != nullptr);
  if (auto page = Active(); page && text) {
    if (!*text) { page->GetHost()->StopFinding(true); DerivativeFindResult(0, 0, true); return; }
    page->GetHost()->Find(text, forward, false, findNext);
  }
}
extern "C" void DerivativeStopFind() { for (auto& [key, page] : pages) if (page.browser) page.browser->GetHost()->StopFinding(true); }
// Put background tabs to sleep after |seconds| hidden. Split panes, the
// selected tab, loading pages, and pages playing media or holding edits stay.
extern "C" int DerivativeSleepIdlePages(double seconds) {
  CEF_REQUIRE_UI_THREAD();
  if (quitting || seconds <= 0) return 0;
  const double now = CFAbsoluteTimeGetCurrent(); int probed = 0;
  for (auto& [key, page] : pages) {
    if (!page.browser || Visible(key) || page.closing || page.loading || !page.hiddenSince || now-page.hiddenSince < seconds) continue;
    if (auto client = page.browser->GetHost()->GetClient()) {
      static_cast<BrowserClient*>(client.get())->ProbeSleep(page.browser); ++probed;
    }
  }
  return probed;
}
// The tab lives on in WebKit: close its Chromium page without closing the tab.
extern "C" void DerivativeDropPage(const char* id) {
  auto found = pages.find(id); if (found == pages.end()) return;
  auto& page = found->second; page.preserve = true; page.closing = true;
  if (page.view) page.view.hidden = YES;
  if (page.browser) page.browser->GetHost()->CloseBrowser(true); else pages.erase(found);
}
extern "C" void DerivativeFocusPage() { if (auto page = Active()) page->GetHost()->SetFocus(true); }

@interface DerivativeApplication : NSApplication <CefAppProtocol>
@property(nonatomic) BOOL handlingSendEvent;
@end
@implementation DerivativeApplication
- (BOOL)isHandlingSendEvent { return self.handlingSendEvent; }
- (void)sendEvent:(NSEvent*)event { CefScopedSendingEvent scope; [super sendEvent:event]; }
- (void)terminate:(id)sender {
  if (host.window) [host.window performClose:sender];
  else DerivativeRequestQuit();
}
@end

int main(int argc, char* argv[]) {
  CefScopedLibraryLoader library;
  if (!library.LoadInMain()) return 1;
  @autoreleasepool {
    [DerivativeApplication sharedApplication];
    [NSApp setActivationPolicy:(getenv("DERIVATIVE_NATIVE_AUTOMATED") && std::string(getenv("DERIVATIVE_NATIVE_AUTOMATED")) == "1") ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular];
    CefSettings settings;
    // Helper processes are named "Calculus", "Calculus (Renderer)"… in Activity Monitor (build.py makes the bundles).
    NSString* helper = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"Calculus.app/Contents/MacOS/Calculus"];
    CefString(&settings.browser_subprocess_path) = helper.UTF8String;
    NSString* profile = NSProcessInfo.processInfo.environment[@"DERIVATIVE_NATIVE_USER_DATA"];
    const bool development = DerivativeKeychain::DevelopmentBuild();
    if (!profile) profile = [NSHomeDirectory() stringByAppendingPathComponent:development ? @"Library/Application Support/Derivative Development" : @"Library/Application Support/Derivative Native Prototype"];
    [[NSFileManager defaultManager] createDirectoryAtPath:profile withIntermediateDirectories:YES attributes:nil error:nil];
    char canonical[PATH_MAX];
    if (realpath(profile.fileSystemRepresentation, canonical)) profile = [NSString stringWithUTF8String:canonical];
    setenv("DERIVATIVE_NATIVE_USER_DATA", profile.UTF8String, 1);
    bool mock_keychain = false;
    for (int i = 1; i < argc; ++i) if (std::string(argv[i]) == "--use-mock-keychain") mock_keychain = true;
    DerivativeKeychain::SystemBackend keychain;
    DerivativeKeychain::Identity identity;
    NSString* failure = nil;
    if (!DerivativeKeychain::Prepare(profile, development, mock_keychain, keychain, identity, &failure)) {
      NSAlert* alert = [[NSAlert alloc] init];
      alert.messageText = @"Couldn't unlock saved browser data";
      alert.informativeText = failure;
      [alert addButtonWithTitle:@"Quit"];
      [alert runModal];
      return 1;
    }
    CefString(&settings.keychain_service_name) = identity.service.UTF8String;
    CefString(&settings.keychain_account_name) = identity.account.UTF8String;
    CefString(&settings.root_cache_path) = profile.UTF8String;
    CefString(&settings.cache_path) = [profile stringByAppendingPathComponent:@"Default"].UTF8String;
    CefString(&settings.log_file) = [profile stringByAppendingPathComponent:@"chromium.log"].UTF8String;
    // Keep Chromium's default product/version and client hints consistent.
    // Replacing the product token breaks sites that recognize Chromium here.
    settings.log_severity = LOGSEVERITY_WARNING;
    if (!CefInitialize(CefMainArgs(argc, argv), settings, new BrowserApp(), nullptr)) return CefGetExitCode();
    CefRunMessageLoop();
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Native event loop returned\n");
    downloads.clear(); contexts.clear(); host = nil;
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Native contexts released\n");
    CefShutdown();
    if (getenv("DERIVATIVE_NATIVE_TRACE")) fprintf(stderr, "Native shutdown completed\n");
  }
  return 0;
}

extern "C" const char* DerivativeContextMenuSnapshot() {
  static std::string json;
  auto result = CefDictionaryValue::Create(); auto items = CefListValue::Create();
  result->SetString("opener", lastMenuTarget.opener); result->SetInt("generation", menuGeneration);
  if (getenv("DERIVATIVE_NATIVE_AUTOMATED") && getenv("DERIVATIVE_NATIVE_TEST_DIRECTORY")) result->SetBool("imageCopied", [ImageClipboard() dataForType:NSPasteboardTypePNG].length > 0);
  for (size_t i = 0; i < lastMenuItems.size(); ++i) {
    auto item = CefDictionaryValue::Create(); item->SetInt("id", lastMenuItems[i].first); item->SetString("label", lastMenuItems[i].second); items->SetDictionary(i, item);
  }
  result->SetList("items", items); auto value = CefValue::Create(); value->SetDictionary(result);
  json = CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString(); return json.c_str();
}
extern "C" bool DerivativeTestExtensionPopupEval(const char* script) {
  auto found = internalPages.find("extension-popup");
  if (found == internalPages.end() || !script) return false;
  if (!*script) return true;
  found->second->GetMainFrame()->ExecuteJavaScript(script, found->second->GetMainFrame()->GetURL(), 0);
  return true;
}
extern "C" const char* DerivativeTestExtensionPopupTitle() { return extensionPopupTitle.c_str(); }
extern "C" bool DerivativeTestContextCommand(int command) {
  if (!getenv("DERIVATIVE_NATIVE_TEST_DIRECTORY")) return false;
  const auto found = pages.find(lastMenuTarget.opener);
  if (found == pages.end() || !found->second.browser) return false;
  bool offered = false; for (const auto& item : lastMenuItems) if (item.first == command) offered = true;
  return offered && ExecuteWebMenu(found->second.browser, lastMenuTarget, command);
}

bool OpenPasswords(const char* space, const char* name, bool hidden) {
  CEF_REQUIRE_UI_THREAD();
  if (quitting) return false;
  const std::string profile(space);
  auto context = Context(profile); if (!context) return false;
  if (auto found = passwordManagers.find(profile); found != passwordManagers.end()) {
    NSView* view = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(found->second->GetHost()->GetWindowHandle());
    if (!hidden && !getenv("DERIVATIVE_NATIVE_AUTOMATED")) {
      if (passwordManagerClients.count(profile)) passwordManagerClients.at(profile)->AllowFocus();
      if (hiddenPasswordWindows[profile]) RevealPasswordWindow(profile);
      else [view.window makeKeyAndOrderFront:nil];
    }
    return true;
  }
  if (!pendingPasswordManagers.insert(profile).second) return true;
  CefWindowInfo info; info.runtime_style = CEF_RUNTIME_STYLE_CHROME;
  info.hidden = hidden || getenv("DERIVATIVE_NATIVE_AUTOMATED") != nullptr;
  CefBrowserSettings settings;
  windowsBeforePasswords[profile] = [NSApp.windows copy];
  if (!CefBrowserHost::CreateBrowser(info, new PasswordManagerClient(profile, name, info.hidden), "chrome://password-manager/passwords", settings, nullptr, context)) {
    pendingPasswordManagers.erase(profile); return false;
  }
  if (hidden) HidePasswordWindow(profile, 60);  // background work only (tests also hide windows the person asked for)
  return true;
}
extern "C" bool DerivativeOpenPasswords(const char* space, const char* name) { return OpenPasswords(space, name, false); }

namespace {
void QueueCredential(const std::string& space, CredentialJob job) {
  credentialJobs[space].push_back(std::move(job));
  if (auto client = passwordManagerClients.find(space); client != passwordManagerClients.end()) client->second->StartCredential();
  else OpenPasswords(space.c_str(), "", true);
}
// After a sign-in: look the site and username up first, so a known login isn't offered again.
void OfferPassword(const std::string&, const std::string& space, LoginCandidate login) {
  if (login.username.empty() && login.password.empty()) return;
  if (DerivativePasswordNeverSave(space.c_str(), login.origin.c_str())) return;
  const std::string token = "pw" + std::to_string(++passwordTokens);
  passwordOffers[token] = {space, login.origin, login.username, login.password, -1};
  // An unchanged, browser-filled password is already saved.
  if (login.autofilled) { passwordOffers.erase(token); return; }
  QueueCredential(space, {token, "check", login.origin, login.username, "", -1});
}
void CredentialChecked(const std::string& space, const CredentialJob& job, const std::string& status, int id) {
  auto offer = passwordOffers.find(job.token);
  if (offer == passwordOffers.end()) return;
  if (job.kind == "check") {
    if (status != "new" && status != "exists") { passwordOffers.erase(offer); return; }
    offer->second.id = id;
    DerivativePasswordOffer(job.token.c_str(), space.c_str(), offer->second.origin.c_str(), offer->second.username.c_str(), status == "exists");
  } else {
    DerivativePasswordSaved(job.token.c_str(), status == "saved");
    passwordOffers.erase(offer);
  }
}
}  // namespace
// The prompt's answer: 1 saves (or updates), anything else forgets the password.
extern "C" void DerivativePasswordAnswer(const char* token, int choice) {
  auto offer = passwordOffers.find(token ? token : "");
  if (offer == passwordOffers.end()) return;
  if (choice != 1) { passwordOffers.erase(offer); return; }
  const auto& o = offer->second;
  QueueCredential(o.space, {offer->first, "save", o.origin, o.username, o.password, o.id});
}
extern "C" bool DerivativeOpenInternalPage(const char* space, const char* name, const char* url) {
  CEF_REQUIRE_UI_THREAD();
  if (quitting || !space || !url) return false;
  const std::string profile(space);
  auto context = Context(profile); if (!context) return false;
  CefURLParts parts;
  if (!CefParseURL(url, parts) || CefString(&parts.host).empty()) return false;
  if (CefString(&parts.scheme) != "chrome" && !IsExtensionStore(parts)) return false;
  const std::string key = profile + "|" + std::string(url);
  if (auto found = internalPages.find(key); found != internalPages.end()) {
    NSView* view = CAST_CEF_WINDOW_HANDLE_TO_NSVIEW(found->second->GetHost()->GetWindowHandle());
    if (!getenv("DERIVATIVE_NATIVE_AUTOMATED")) [view.window makeKeyAndOrderFront:nil];
    return true;
  }
  CefWindowInfo info; info.runtime_style = CEF_RUNTIME_STYLE_CHROME;
  info.hidden = getenv("DERIVATIVE_NATIVE_AUTOMATED") != nullptr;
  CefBrowserSettings settings;
  return CefBrowserHost::CreateBrowser(info, new InternalPageClient(key, name ? name : ""), url, settings, nullptr, context);
}
extern "C" bool DerivativeShowExtensionPopup(const char* space, const char* url, double x, double y) {
  CEF_REQUIRE_UI_THREAD();
  if (quitting || !space || !url) return false;
  auto context = Context(space); if (!context) return false;
  CefURLParts parts;
  if (!CefParseURL(url, parts) || CefString(&parts.scheme) != "chrome-extension") return false;
  DerivativeCloseExtensionPopup();
  // Tell the popup which tab it is for: Chromium's tab list doesn't include Derivative's tabs.
  auto extra = CefDictionaryValue::Create();
  extra->SetBool("derivativePopup", true);
  if (auto found = pages.find(selected); found != pages.end() && found->second.browser && found->second.space == space && IsWebsite(found->second.url)) {
    auto tab = CefDictionaryValue::Create();
    tab->SetInt("id", found->second.browser->GetIdentifier());
    tab->SetString("url", found->second.url); tab->SetString("title", found->second.title);
    extra->SetDictionary("derivativeTab", tab);
  }
  extensionPopupOrigin = CefPoint((int)x, (int)(NSScreen.screens.firstObject.frame.size.height - y));
  extensionPopupSize = CefSize(320, 200);
  CefBrowserSettings settings;
  auto view = CefBrowserView::CreateBrowserView(new ExtensionPopupClient(selected), url, settings, extra, context, new ExtensionPopupView());
  if (!view) return false;
  extensionPopupWindow = CefWindow::CreateTopLevelWindow(new ExtensionPopupFrame(view));
  return extensionPopupWindow != nullptr;
}
extern "C" void DerivativeCloseExtensionPopup() {
  if (auto found = internalPages.find("extension-popup"); found != internalPages.end()) found->second->GetHost()->CloseBrowser(true);
  else if (extensionPopupWindow) { auto window = extensionPopupWindow; extensionPopupWindow = nullptr; window->Close(); }
}
extern "C" bool DerivativeImportPasswords(const char* space, const char* name, const char* path, const char* token) {
  const std::string profile(space);
  if (passwordImportJobs.count(profile) || quitting || !path || !*path) return false;
  passwordImportJobs[profile] = {token, path, {}, false};
  if (!OpenPasswords(space, name, true)) { passwordImportJobs.erase(profile); return false; }
  if (passwordManagerClients.count(profile)) passwordManagerClients.at(profile)->StartImport();
  return true;
}
extern "C" bool DerivativeContinuePasswordImport(const char* space, const char* selected, const char* token) {
  const std::string profile(space);
  if (passwordImportJobs.count(profile) || !passwordManagerClients.count(profile) || quitting) return false;
  auto value = CefParseJSON(selected, JSON_PARSER_RFC);
  if (!value || value->GetType() != VTYPE_LIST) return false;
  std::vector<int> ids; const auto list = value->GetList();
  for (size_t i = 0; i < list->GetSize() && i < 5000; ++i) {
    if (list->GetType(i) != VTYPE_INT) return false;
    ids.push_back(list->GetInt(i));
  }
  passwordImportJobs[profile] = {token, "", ids, true};
  passwordManagerClients.at(profile)->StartImport(); return true;
}
extern "C" int DerivativePasswordWindowCount() { return static_cast<int>(passwordManagers.size() + pendingPasswordManagers.size()); }

extern "C" bool DerivativeHasDevTools() { auto browser = Active(); return browser && browser->GetHost()->HasDevTools(); }
extern "C" void DerivativeCloseDevTools() { if (auto browser = Active()) browser->GetHost()->CloseDevTools(); }
extern "C" void DerivativeShowDevTools() { if (auto browser = Active()) ShowDockedDevTools(browser, selected, CefPoint()); }
// For tests: DevTools are docked in the main window, beside the inspected page.
extern "C" bool DerivativeDevToolsDocked() {
  auto found = pages.find(devToolsTab); NSWindow* tools = devToolsWindow;
  const bool parented = tools.parentWindow == host.window || getenv("DERIVATIVE_NATIVE_AUTOMATED");
  if (!tools || !parented || found == pages.end() || !found->second.view) return false;
  const NSRect page = [host.window convertRectToScreen:[found->second.view convertRect:found->second.view.bounds toView:nil]];
  const int side = DevToolsSide();
  const bool beside = side == DockRight ? NSMaxX(page) <= NSMinX(tools.frame)+0.5 : side == DockLeft ? NSMaxX(tools.frame) <= NSMinX(page)+0.5 : NSMaxY(tools.frame) <= NSMinY(page)+0.5;
  return (tools.styleMask & NSWindowStyleMaskTitled) == 0 && beside && NSContainsRect(host.window.frame, tools.frame);
}
extern "C" int DerivativeDevToolsDock() { return DevToolsSide(); }
// Moves open DevTools to the chosen side (or out to a window) by reopening them there.
extern "C" void DerivativeSetDevToolsDock(int side) { if (side != DevToolsSide()) DerivativeMoveDevTools(side); }
extern "C" void DerivativeMoveDevTools(int side) {
  if (side < 0 || side > 3) return;
  [DevToolsDefaults() setInteger:side forKey:@"DevToolsDock"];
  auto found = pages.find(devToolsTab);
  if (found == pages.end() || !found->second.browser) { DerivativeLayoutPages(); return; }
  devToolsReopen = devToolsTab;
  found->second.browser->GetHost()->CloseDevTools();
}

// Test launches exercise the same browser-side callback used by native CEF keys.
extern "C" bool DerivativeTestZoomKey(int key, bool shift, bool command, bool option) {
  if (!getenv("DERIVATIVE_NATIVE_TEST_DIRECTORY")) return false;
  auto browser = Active(); if (!browser) return false;
  auto handler = browser->GetHost()->GetClient()->GetKeyboardHandler(); if (!handler) return false;
  CefKeyEvent event; event.type = KEYEVENT_RAWKEYDOWN; event.windows_key_code = key;
  event.modifiers = (shift ? EVENTFLAG_SHIFT_DOWN : 0) | (command ? EVENTFLAG_COMMAND_DOWN : 0) | (option ? EVENTFLAG_ALT_DOWN : 0);
  bool shortcut = false; return handler->OnPreKeyEvent(browser, event, nullptr, &shortcut);
}

extern "C" int DerivativePageZoom() { auto browser = Active(); return browser ? std::lround(100*std::pow(1.2, browser->GetHost()->GetZoomLevel())) : 100; }
extern "C" void DerivativeSetPageZoom(int percent) { if (auto browser = Active()) browser->GetHost()->SetZoomLevel(std::log(std::clamp(percent, 25, 300)/100.0)/std::log(1.2)); }
extern "C" bool DerivativePageMuted() { auto browser = Active(); return browser && browser->GetHost()->IsAudioMuted(); }
extern "C" void DerivativeSetPageMuted(bool muted) { if (auto browser = Active()) browser->GetHost()->SetAudioMuted(muted); }
extern "C" void DerivativeSetTabMuted(const char* id, bool muted) {
  auto found = pages.find(id); if (found == pages.end() || !found->second.browser) return;
  found->second.browser->GetHost()->SetAudioMuted(muted);
  if (found->second.muted != muted) { found->second.muted = muted; DerivativeTabAudio(id, found->second.audible, muted); }
}
extern "C" void DerivativeProbeAudio() {
  CEF_REQUIRE_UI_THREAD();
  if (quitting) return;
  for (auto& [key, page] : pages) {
    if (!page.browser || page.closing) continue;
    if (auto client = page.browser->GetHost()->GetClient()) static_cast<BrowserClient*>(client.get())->ProbeAudio(page.browser);
  }
}
