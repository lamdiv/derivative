// Copyright (c) 2013 The Chromium Embedded Framework Authors.
// Sandbox/bootstrap sequence adapts the CEF macOS helper example under the
// BSD license in ../ThirdParty/CEF-LICENSE.txt.
#include <map>
#include <string>
#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"

namespace {

// Derivative's tabs are embedded browsers that Chromium's extension system does
// not list as tabs, so an extension popup asking "which tab am I on?"
// (chrome.tabs.query({active: true, ...})) gets nothing back, and uBlock Origin
// Lite says "not a website". The browser process hands the popup the active
// tab's details; this answers those questions with it.
const char kTabShim[] = R"JS((() => {
  const tab = globalThis.__derivativeTab, reload = globalThis.__derivativeReloadTab;
  delete globalThis.__derivativeTab; delete globalThis.__derivativeReloadTab;
  if (!tab) return;
  // Chromium adds chrome.tabs just after this runs; patch it before the popup's own scripts start.
  const install = () => {
  const api = globalThis.chrome && globalThis.chrome.tabs;
  if (!api || api.__derivative) return !!api;
  api.__derivative = true;
  const copy = () => Object.assign({}, tab, { mutedInfo: { muted: false } });
  const settle = (args, work) => {
    const callback = typeof args[args.length - 1] === 'function' ? args.pop() : null;
    let promise; try { promise = Promise.resolve(work(...args)); } catch (error) { promise = Promise.reject(error); }
    if (!callback) return promise;
    promise.then(callback, () => callback(undefined));
  };
  const query = api.query && api.query.bind(api), get = api.get && api.get.bind(api), original = api.reload && api.reload.bind(api);
  api.query = (...args) => settle(args, async (info = {}) => {
    // The popup's own window counts as a tab to Chromium; the page the person is on doesn't.
    const found = (query ? await query(info).catch(() => []) : []).filter(item => !(item.url || item.pendingUrl || '').startsWith(location.origin));
    if (found.length) return found;
    const current = info.active === true || info.currentWindow === true || info.lastFocusedWindow === true || info.highlighted === true;
    const other = info.active === false || info.pinned === true || info.audible === true || info.status === 'loading';
    return current && !other ? [copy()] : found;
  });
  api.get = (...args) => settle(args, async id => id === tab.id ? copy() : get(id));
  if (api.getCurrent) api.getCurrent = (...args) => settle(args, async () => undefined);
  api.reload = (...args) => settle(args, async (id, properties) => {
    if (id === undefined || id === null || typeof id === 'object' || id === tab.id) { reload(); return; }
    return original(id, properties);
  });
  return true;
  };
  if (!install()) { Promise.resolve().then(install); queueMicrotask(() => setTimeout(install, 0)); }
})();)JS";

// Reports the popup page's size so its window fits it, as Chrome's popups do.
const char kSizeShim[] = R"JS((() => {
  const report = globalThis.__derivativePopupSize; delete globalThis.__derivativePopupSize;
  let last = '';
  const measure = () => {
    const root = document.documentElement, body = document.body;
    if (!root || !body) return;
    const width = Math.ceil(Math.max(body.scrollWidth, root.scrollWidth, body.getBoundingClientRect().width));
    const height = Math.ceil(Math.max(body.scrollHeight, root.scrollHeight, body.getBoundingClientRect().height));
    if (!width || !height || last === width + 'x' + height) return;
    last = width + 'x' + height; report(width, height);
  };
  const watch = () => { measure(); new ResizeObserver(measure).observe(document.documentElement); if (document.body) new ResizeObserver(measure).observe(document.body); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', watch, { once: true }); else watch();
  addEventListener('load', measure);
})();)JS";

// Runs before the page's own scripts in every website frame of a tab, and
// reports sign-ins to Derivative (see OfferPassword in Browser.mm). It is a
// function given the native "send", so nothing is left on the page's globals,
// and it ignores events the page made up (isTrusted).
const char kLoginCapture[] = R"JS((send) => {
  let last = '';
  const visible = input => input.isConnected && !input.disabled && input.type !== 'hidden' && (input.offsetWidth || input.offsetHeight || input.getClientRects().length);
  const named = input => /user|email|login|account|phone|identifier/i.test([input.autocomplete, input.name, input.id, input.type].join(' '));
  const grab = target => {
    const root = (target && target.closest && target.closest('form')) || document;
    const passwords = [...root.querySelectorAll('input[type=password]')].filter(input => input.value);
    const fields = [...root.querySelectorAll('input')].filter(input => input.value && visible(input) && /^(text|email|tel|)$/.test(input.type));
    if (!passwords.length) {
      // First page of a two-step sign-in: remember who is signing in.
      const user = fields.find(input => /username|email/.test(input.autocomplete)) || fields.find(named);
      if (user) { const payload = JSON.stringify({ kind: 'username', origin: location.origin, username: user.value.trim() }); if (payload !== last) { last = payload; send(payload); } }
      return;
    }
    const password = passwords.find(input => input.autocomplete === 'current-password') || passwords[0];
    const before = fields.filter(input => input.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING);
    const user = fields.find(input => /username|email/.test(input.autocomplete)) || before.filter(named).pop() || before.pop() || fields.find(named);
    let autofilled = false; try { autofilled = password.matches(':autofill'); } catch { try { autofilled = password.matches(':-webkit-autofill'); } catch {} }
    const payload = JSON.stringify({ kind: 'login', origin: location.origin, username: user ? user.value.trim() : '', password: password.value, autofilled,
      signup: passwords.some(input => input.autocomplete === 'new-password') });
    if (payload === last) return; last = payload; send(payload);
  };
  const safe = run => event => { if (!event.isTrusted) return; try { run(event); } catch {} };
  addEventListener('submit', safe(event => grab(event.target)), true);
  addEventListener('keydown', safe(event => { if (event.key === 'Enter' && event.target instanceof HTMLInputElement) grab(event.target); }), true);
  addEventListener('pointerdown', safe(event => { const button = event.target.closest && event.target.closest('button,input[type=submit],input[type=button],[role=button],a'); if (button) grab(button); }), true);
})JS";
class LoginReport final : public CefV8Handler {
 public:
  explicit LoginReport(CefRefPtr<CefFrame> frame) : frame_(frame) {}
  bool Execute(const CefString&, CefRefPtr<CefV8Value>, const CefV8ValueList& arguments, CefRefPtr<CefV8Value>&, CefString&) override {
    if (arguments.size() != 1 || !arguments[0]->IsString() || arguments[0]->GetStringValue().length() > 4096 || !frame_->IsValid()) return true;
    auto message = CefProcessMessage::Create("derivative-login");
    message->GetArgumentList()->SetString(0, arguments[0]->GetStringValue());
    frame_->SendProcessMessage(PID_BROWSER, message);
    return true;
  }
 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(LoginReport);
};

class ReloadTab final : public CefV8Handler {
 public:
  explicit ReloadTab(CefRefPtr<CefBrowser> browser) : browser_(browser) {}
  bool Execute(const CefString& name, CefRefPtr<CefV8Value>, const CefV8ValueList& arguments, CefRefPtr<CefV8Value>&, CefString&) override {
    auto frame = browser_->GetMainFrame(); if (!frame) return true;
    if (name == "size") {
      if (arguments.size() < 2) return true;
      auto message = CefProcessMessage::Create("derivative-popup-size");
      message->GetArgumentList()->SetInt(0, arguments[0]->GetIntValue()); message->GetArgumentList()->SetInt(1, arguments[1]->GetIntValue());
      frame->SendProcessMessage(PID_BROWSER, message);
    } else frame->SendProcessMessage(PID_BROWSER, CefProcessMessage::Create("derivative-reload-tab"));
    return true;
  }
 private:
  CefRefPtr<CefBrowser> browser_;
  IMPLEMENT_REFCOUNTING(ReloadTab);
};

class HelperApp final : public CefApp, public CefRenderProcessHandler {
 public:
  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }
  void OnBrowserCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDictionaryValue> extra) override {
    if (extra && extra->HasKey("derivativePopup")) tabs_[browser->GetIdentifier()] = extra->Copy(false);
  }
  void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override { tabs_.erase(browser->GetIdentifier()); }
  void OnContextCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefV8Context> context) override {
    auto found = tabs_.find(browser->GetIdentifier());
    const std::string url = frame->GetURL().ToString();
    if (found == tabs_.end() && (url.rfind("https://", 0) == 0 || url.rfind("http://", 0) == 0)) {
      CefRefPtr<CefV8Value> capture; CefRefPtr<CefV8Exception> exception;
      if (context->Eval(kLoginCapture, CefString(), 0, capture, exception) && capture && capture->IsFunction())
        capture->ExecuteFunctionWithContext(context, nullptr, {CefV8Value::CreateFunction("send", new LoginReport(frame))});
      return;
    }
    if (found == tabs_.end() || !frame->IsMain() || url.rfind("chrome-extension://", 0) != 0) return;
    auto global = context->GetGlobal();
    CefRefPtr<CefV8Value> result; CefRefPtr<CefV8Exception> exception;
    global->SetValue("__derivativePopupSize", CefV8Value::CreateFunction("size", new ReloadTab(browser)), V8_PROPERTY_ATTRIBUTE_NONE);
    context->Eval(kSizeShim, CefString(), 0, result, exception);
    if (!found->second->HasKey("derivativeTab")) return;
    const auto info = found->second->GetDictionary("derivativeTab");
    auto tab = CefV8Value::CreateObject(nullptr, nullptr);
    auto set = [&](const char* key, CefRefPtr<CefV8Value> value) { tab->SetValue(key, value, V8_PROPERTY_ATTRIBUTE_NONE); };
    set("id", CefV8Value::CreateInt(info->GetInt("id")));
    set("windowId", CefV8Value::CreateInt(1));
    set("index", CefV8Value::CreateInt(0));
    set("groupId", CefV8Value::CreateInt(-1));
    set("url", CefV8Value::CreateString(info->GetString("url")));
    set("pendingUrl", CefV8Value::CreateString(info->GetString("url")));
    set("title", CefV8Value::CreateString(info->GetString("title")));
    set("status", CefV8Value::CreateString("complete"));
    for (const char* key : {"active", "highlighted", "selected", "autoDiscardable"}) set(key, CefV8Value::CreateBool(true));
    for (const char* key : {"pinned", "incognito", "discarded", "audible"}) set(key, CefV8Value::CreateBool(false));
    global->SetValue("__derivativeTab", tab, V8_PROPERTY_ATTRIBUTE_NONE);
    global->SetValue("__derivativeReloadTab", CefV8Value::CreateFunction("reload", new ReloadTab(browser)), V8_PROPERTY_ATTRIBUTE_NONE);
    context->Eval(kTabShim, CefString(), 0, result, exception);
  }
 private:
  std::map<int, CefRefPtr<CefDictionaryValue>> tabs_;
  IMPLEMENT_REFCOUNTING(HelperApp);
};

}  // namespace

int main(int argc, char* argv[]) {
  CefScopedSandboxContext sandbox;
  if (!sandbox.Initialize(argc, argv)) return 1;
  CefScopedLibraryLoader library;
  if (!library.LoadInHelper()) return 1;
  CefRefPtr<CefApp> app = new HelperApp();
  return CefExecuteProcess(CefMainArgs(argc, argv), app, nullptr);
}
