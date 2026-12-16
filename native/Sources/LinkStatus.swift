import AppKit
import SwiftUI

/// Arc-style link hint: hovering a link shows where it goes in a small pill at
/// the bottom of the page, and what a modifier-click will do.
struct LinkStatusView: View {
    @ObservedObject var model: BrowserModel
    var body: some View {
        let (verb, tail) = phrase
        HStack(spacing: 0) {
            if !verb.isEmpty { Text(verb + " ").foregroundStyle(.white.opacity(0.7)) }
            Text(display).fontWeight(.semibold).foregroundStyle(.white)
            if !tail.isEmpty { Text(" " + tail).foregroundStyle(.white.opacity(0.7)) }
        }
        .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Capsule().fill(Color(nsColor: NSColor(white: 0.08, alpha: 0.88))))
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .fixedSize()
    }
    /// The link as people read it: no scheme, no trailing slash.
    private var display: String {
        var text = model.linkStatusText
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if text.hasPrefix("www.") { text.removeFirst(4) }
        if text.hasSuffix("/") && text.filter({ $0 == "/" }).count == 1 { text.removeLast() }
        return text.count > 90 ? String(text.prefix(87)) + "…" : text
    }
    private var phrase: (String, String) {
        let web = model.linkStatusText.hasPrefix("http://") || model.linkStatusText.hasPrefix("https://")
        guard web else { return ("", "") }
        let flags = model.hoverModifiers
        if flags.contains(.command) && flags.contains(.shift) { return ("Open", "in a new tab and focus it") }
        if flags.contains(.command) { return ("Open", "in a background tab") }
        if flags.contains(.shift) { return ("Peek", "") }
        return ("", "")
    }
}

final class LinkStatusHost: NSHostingView<LinkStatusView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension BrowserController {
    func layoutLinkStatus() {
        let hidden = model.linkStatusText.isEmpty || peekTab != nil
        if linkStatus.isHidden != hidden { linkStatus.isHidden = hidden }
        guard !hidden else { return }
        // Measure off-screen: a hosting view that sizes itself fights the manual frame.
        let size = NSHostingController(rootView: LinkStatusView(model: model)).sizeThatFits(in: CGSize(width: 4000, height: 200))
        let width = min(size.width, max(120, pageHost.frame.width - 24))
        // Bottom-left corner of the page area, so it never sits over the sidebar.
        linkStatus.frame = NSRect(x: pageHost.frame.minX + 10, y: pageHost.frame.maxY - size.height - 10, width: width, height: size.height)
        if root.subviews.last !== linkStatus { root.addSubview(linkStatus, positioned: .above, relativeTo: nil) }
    }
    /// Arc's timing: the first hint waits a moment; once one is showing (or just
    /// hid), moving to another link updates it at once.
    func setHoverLink(_ url: String) {
        guard model.hoverLink != url else { return }
        model.hoverLink = url
        linkStatusWork?.cancel()
        if url.isEmpty {
            discardPeekPrewarm(after: 2)
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.model.linkStatusText = ""; self.linkStatusLastShown = Date(); self.layoutLinkStatus()
            }
            linkStatusWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
            return
        }
        model.hoverModifiers = NSEvent.modifierFlags.intersection([.command, .shift])
        if model.hoverModifiers == .shift { prewarmPeek(url) }
        let warm = !model.linkStatusText.isEmpty || Date().timeIntervalSince(linkStatusLastShown) < 0.6
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.model.hoverLink == url else { return }
            self.model.linkStatusText = url
            DispatchQueue.main.async { self.layoutLinkStatus() }
        }
        linkStatusWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (warm ? 0 : 0.6), execute: work)
    }
}

@_cdecl("DerivativeLinkHover") @MainActor func linkHover(_ id: UnsafePointer<CChar>, _ url: UnsafePointer<CChar>) {
    guard let controller = currentController else { return }
    let id = String(cString: id)
    // Only the page you're looking at (or the peek) may show a hint.
    guard id == controller.store.state.activeTabId || (controller.model.splitShown && controller.model.splitIDs.contains(id)) || id == controller.peekTab?.id else { return }
    controller.setHoverLink(String(cString: url))
}
