import AppKit
import CryptoKit
import WebKit

/// Pages that need protected (DRM) video — Crunchyroll, Netflix, Disney+ — run in
/// WebKit, which has Apple's FairPlay built in. Everything else stays on Chromium.
/// A tab moves here when its page asks for DRM, or straight away for a known
/// video site; the site is remembered so it opens here next time.
@MainActor final class WebKitPages: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let knownSites = ["crunchyroll.com", "netflix.com", "disneyplus.com", "hulu.com", "max.com",
                             "primevideo.com", "tv.apple.com", "peacocktv.com", "paramountplus.com"]
    /// Sites that lock out browsers they don't recognize get Safari's name.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"
    weak var controller: BrowserController?
    private(set) var views: [String: WKWebView] = [:]
    private var observers: [String: [NSKeyValueObservation]] = [:]
    private var stores: [String: WKWebsiteDataStore] = [:]

    static func host(_ url: String) -> String? {
        guard let host = URL(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    /// The part of a host that names the site ("beta.crunchyroll.com" → "crunchyroll.com").
    static func site(_ url: String) -> String? {
        guard let host = host(url) else { return nil }
        let labels = host.split(separator: ".")
        if labels.count <= 2 || host.allSatisfy({ $0.isNumber || $0 == "." }) { return host }
        return labels.suffix(2).joined(separator: ".")
    }
    func wants(_ url: String, remembered: [String]) -> Bool {
        guard let host = Self.host(url), ["http", "https"].contains(URL(string: url)?.scheme?.lowercased() ?? "") else { return false }
        return (Self.knownSites + remembered).contains { host == $0 || host.hasSuffix("." + $0) }
    }
    func has(_ id: String) -> Bool { views[id] != nil }

    /// Each Space keeps its own WebKit cookies and storage; Private keeps nothing.
    private func dataStore(for space: String) -> WKWebsiteDataStore {
        if space == privateSpaceID { return stores[space] ?? { let store = WKWebsiteDataStore.nonPersistent(); stores[space] = store; return store }() }
        if let store = stores[space] { return store }
        var digest = Array(Insecure.MD5.hash(data: Data(("derivative-space-" + space).utf8)))
        digest[6] = (digest[6] & 0x0F) | 0x30; digest[8] = (digest[8] & 0x3F) | 0x80
        let id = UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                             digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
        let store = WKWebsiteDataStore(forIdentifier: id); stores[space] = store
        return store
    }

    @discardableResult func open(_ tab: BrowserTab) -> WKWebView {
        if let view = views[tab.id] { return view }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore(for: tab.spaceId)
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = Self.userAgent
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = self; view.uiDelegate = self
        view.wantsLayer = true; view.layer?.cornerRadius = 0
        view.identifier = NSUserInterfaceItemIdentifier("webkit-page")
        let id = tab.id
        let publish: (WKWebView) -> Void = { [weak self] view in
            MainActor.assumeIsolated {
                guard let self, let controller = self.controller else { return }
                let url = view.url?.absoluteString ?? controller.store.state.tabs.first(where: { $0.id == id })?.url ?? ""
                controller.update(id, title: view.title?.isEmpty == false ? view.title! : (Self.host(url) ?? url), url: url,
                                  loading: view.isLoading, back: view.canGoBack, forward: view.canGoForward)
            }
        }
        observers[id] = [
            view.observe(\.title) { view, _ in publish(view) }, view.observe(\.url) { view, _ in publish(view) },
            view.observe(\.isLoading) { view, _ in publish(view) }, view.observe(\.canGoBack) { view, _ in publish(view) },
        ]
        views[id] = view
        if let url = URL(string: tab.url) { view.load(URLRequest(url: url)) }
        return view
    }
    func close(_ id: String) {
        observers.removeValue(forKey: id)
        guard let view = views.removeValue(forKey: id) else { return }
        view.stopLoading(); view.removeFromSuperview()
    }
    /// Shows the active tab's WebKit page (if it has one) over the page area.
    func layout(active: String?, in host: NSView, below overlay: NSView?) {
        for (id, view) in views where !(controller?.store.state.tabs.contains { $0.id == id } ?? false) { close(id) }
        for (id, view) in views {
            if id == active {
                view.frame = host.bounds; view.autoresizingMask = [.width, .height]
                if view.superview !== host {
                    if let overlay, overlay.superview === host { host.addSubview(view, positioned: .below, relativeTo: overlay) }
                    else { host.addSubview(view) }
                }
                view.isHidden = false
            } else if view.superview != nil { view.removeFromSuperview() }
        }
    }
    func view(_ id: String?) -> WKWebView? { id.flatMap { views[$0] } }

    // MARK: WebKit delegates
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // A link that wants a new window opens as a new tab.
        if let url = action.request.url?.absoluteString, let controller { controller.store.open(url); controller.showActive() }
        return nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { decisionHandler(.allow); return }
        if ["http", "https", "about", "blob", "data"].contains(scheme) { decisionHandler(.allow); return }
        // mailto:, apps and the like open outside, as they do in Chromium tabs.
        NSWorkspace.shared.open(url); decisionHandler(.cancel)
    }
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }
}
