import AppKit
import SwiftUI

/// Little-Arc-style peek: a link from another app, or a ⇧-clicked link, opens
/// in a floating card over the current page. Keep moves it into the Space as a
/// normal tab; Close (or clicking outside, or Esc) discards it.
struct PeekBar: View {
    @ObservedObject var model: BrowserModel
    let keep: () -> Void
    let close: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            SiteIcon(url: model.peekURL, title: model.peekTitle, size: 16, allowsNetwork: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.peekTitle.isEmpty ? "Loading…" : model.peekTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(SavedBrowserState.displayAddress(model.peekURL)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: keep) {
                Text("Open in \(model.store.space.name)").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(model.accent.opacity(model.dark ? 0.30 : 0.18), in: Capsule())
            }.help("Keep this page as a tab in this Space").accessibilityLabel("Keep peek as a tab")
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24).background(model.wash, in: Circle())
            }.help("Close (Esc)").accessibilityLabel("Close peek")
        }
        .buttonStyle(.plain).padding(.horizontal, 12).frame(maxHeight: .infinity)
        .foregroundStyle(model.ink).derivativeGlass(model, radius: 12, kind: .panel, elevated: true)
        .preferredColorScheme(model.dark ? .dark : .light)
    }
}

final class PeekScrim: NSView {
    override var isFlipped: Bool { true }
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
}

extension BrowserController {
    /// The card's frame inside the page area; the bar sits just above it.
    func peekFrame() -> NSRect {
        let bounds = pageHost.bounds
        let width = min(max(bounds.width * 0.82, min(560, bounds.width - 24)), 1100)
        return NSRect(x: (bounds.width - width) / 2, y: 62, width: width, height: max(200, bounds.height - 62 - 22))
    }
    func openPeek(_ url: String) {
        guard ready, SavedBrowserState.webURL(url) != nil else { return }
        closePeek(keep: false, animated: false)
        closeOverlay(focus: false)
        let tab: BrowserTab
        if let warm = peekPrewarm, warm.url == url, warm.spaceId == store.state.activeSpaceId {
            // Already loading (or loaded) since ⇧ was held over the link.
            peekPrewarmWork?.cancel(); peekPrewarm = nil; tab = warm
        } else {
            discardPeekPrewarm()
            tab = BrowserTab(id: "peek-" + UUID().uuidString.prefix(8).lowercased(), spaceId: store.state.activeSpaceId, url: url, title: URL(string: url)?.host ?? url, lastActive: Date().timeIntervalSince1970)
        }
        peekTab = tab; model.peekTitle = tab.title == (URL(string: url)?.host ?? url) ? "" : tab.title; model.peekURL = url
        let scrim = PeekScrim(); scrim.wantsLayer = true
        scrim.layer?.backgroundColor = NSColor.black.withAlphaComponent(model.dark ? 0.45 : 0.28).cgColor
        scrim.onClick = { [weak self] in self?.closePeek(keep: false) }
        pageHost.addSubview(scrim, positioned: .above, relativeTo: nil); peekScrim = scrim
        let bar = NSHostingView(rootView: PeekBar(model: model, keep: { [weak self] in self?.closePeek(keep: true) }, close: { [weak self] in self?.closePeek(keep: false) }))
        bar.safeAreaRegions = []; bar.sizingOptions = []
        root.addSubview(bar, positioned: .above, relativeTo: nil); peekBar = bar
        layoutPeek()
        tab.id.withCString { DerivativeSetPeek($0) }
        ensurePage(tab)
        animateIn(scrim); animateIn(bar)
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
    }
    func layoutPeek() {
        guard peekTab != nil else { return }
        let card = peekFrame()
        peekScrim?.frame = pageHost.bounds
        peekBar?.frame = NSRect(x: pageHost.frame.minX + card.minX, y: pageHost.frame.minY + 12, width: card.width, height: 42)
        DerivativeSetPeekFrame(card.minX, card.minY, card.width, card.height)
    }
    func closePeek(keep: Bool, animated: Bool = true) {
        guard let tab = peekTab else { return }
        peekTab = nil
        let scrim = peekScrim, bar = peekBar
        peekScrim = nil; peekBar = nil
        let card = DerivativePeekView().map { Unmanaged<NSView>.fromOpaque($0).takeUnretainedValue() }
        let finish = { [weak self] in
            scrim?.removeFromSuperview(); bar?.removeFromSuperview()
            card?.layer?.cornerRadius = 0
            guard let self else { return }
            // A new peek may have opened while this one was animating away.
            if self.peekTab == nil { "".withCString { DerivativeSetPeek($0) } }
            self.finishPeek(tab, keep: keep)
        }
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { finish(); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = keep ? 0.24 : 0.16
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            scrim?.animator().alphaValue = 0; bar?.animator().alphaValue = 0
            // Keep grows the card into the page; close fades it away.
            if keep { card?.animator().frame = pageHost.bounds } else { card?.animator().alphaValue = 0 }
        }, completionHandler: { MainActor.assumeIsolated { finish() } })
    }
    private func finishPeek(_ tab: BrowserTab, keep: Bool) {
        var tab = tab
        if keep {
            tab.spaceId = store.state.activeSpaceId
            tab.url = model.peekURL.isEmpty ? tab.url : model.peekURL
            tab.title = model.peekTitle.isEmpty ? tab.title : model.peekTitle
            tab.lastActive = Date().timeIntervalSince1970
            store.state.tabs.append(tab); store.select(tab.id); showActive()
        } else {
            tab.id.withCString { DerivativeClosePage($0) }
            if let active = store.state.activeTabId { active.withCString { DerivativeSelectPage($0) } }
        }
    }
    /// Holding ⇧ over a link starts loading it out of sight, so the peek card
    /// appears with the page already drawn.
    func prewarmPeek(_ url: String) {
        guard ready, peekTab == nil, SavedBrowserState.webURL(url) != nil else { return }
        if peekPrewarm?.url == url { peekPrewarmWork?.cancel(); return }
        discardPeekPrewarm()
        let tab = BrowserTab(id: "peek-" + UUID().uuidString.prefix(8).lowercased(), spaceId: store.state.activeSpaceId, url: url, title: URL(string: url)?.host ?? url, lastActive: Date().timeIntervalSince1970)
        peekPrewarm = tab; ensurePage(tab)
    }
    func discardPeekPrewarm(after delay: Double = 0) {
        peekPrewarmWork?.cancel()
        guard let tab = peekPrewarm else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.peekPrewarm?.id == tab.id else { return }
            self.peekPrewarm = nil; tab.id.withCString { DerivativeClosePage($0) }
        }
        peekPrewarmWork = work
        if delay <= 0 { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }
    }
    /// Links handed over by macOS (Derivative as the default browser, or `open -a`).
    func application(_ application: NSApplication, open urls: [URL]) {
        let web = urls.map(\.absoluteString).filter { SavedBrowserState.webURL($0) != nil }
        guard let last = web.last else { return }
        if !ready { pendingPeekURLs.append(contentsOf: web); return }
        for url in web.dropLast() { store.open(url, select: false) }
        openPeek(last)
    }
}
