import AppKit
import SwiftUI

/// Little-Arc-style peek: a link from another app, or a ⇧-clicked link, opens
/// in a floating card over the current page. Keep moves it into the Space as a
/// normal tab; Close (or clicking outside, or Esc) discards it.
/// The peek card's own header: back, forward, reload and the page's address,
/// drawn as the card's rounded top.
struct PeekBar: View {
    @ObservedObject var model: BrowserModel
    let id: String
    var body: some View {
        HStack(spacing: 2) {
            ForEach([("arrow.left", 0, "Back"), ("arrow.right", 1, "Forward"), ("arrow.clockwise", 2, "Reload")], id: \.1) { icon, command, label in
                Button { id.withCString { DerivativePageCommand($0, Int32(command)) } } label: {
                    Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 26, height: 26).contentShape(Rectangle())
                }.help(label).accessibilityLabel(label)
            }
            Spacer(minLength: 10)
            HStack(spacing: 6) {
                SiteIcon(url: model.peekURL, title: model.peekTitle, size: 14, allowsNetwork: true)
                Text(SavedBrowserState.displayAddress(model.peekURL)).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 10)
            Color.clear.frame(width: 82, height: 1)  // balances the buttons so the address stays centered
        }
        .buttonStyle(.plain).foregroundStyle(model.ink.opacity(0.8)).padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(model.dark ? Color(white: 0.15) : Color(white: 0.97), in: UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
        .preferredColorScheme(model.dark ? .dark : .light)
    }
}

/// Round buttons beside the peek card: close, open as a tab, open in split view.
struct PeekActions: View {
    @ObservedObject var model: BrowserModel
    let close: () -> Void
    let keep: () -> Void
    let split: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            button("xmark", "Close (Esc)", "Close peek", close)
            button("arrow.up.left.and.arrow.down.right", "Open in \(model.store.space.name)", "Keep peek as a tab", keep)
            button("rectangle.split.2x1", "Open in split view", "Open peek in split view", split)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(model.dark ? .dark : .light)
    }
    private func button(_ icon: String, _ help: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(model.accent, in: Circle()).shadow(color: .black.opacity(0.25), radius: 4, y: 1)
        }.buttonStyle(.plain).help(help).accessibilityLabel(label)
    }
}

final class PeekScrim: NSView {
    override var isFlipped: Bool { true }
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
}

extension BrowserController {
    /// The whole card (its header plus the page) inside the page area, leaving
    /// room on the right for the round action buttons.
    func peekCard() -> NSRect {
        let bounds = pageHost.bounds
        let width = min(max(bounds.width * 0.8, min(520, bounds.width - 96)), 1100, bounds.width - 96)
        return NSRect(x: (bounds.width - width) / 2 - 20, y: 20, width: width, height: max(240, bounds.height - 40))
    }
    /// Just the page inside the card, under its 38pt header.
    func peekFrame() -> NSRect { let card = peekCard(); return NSRect(x: card.minX, y: card.minY + 38, width: card.width, height: card.height - 38) }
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
        let bar = NSHostingView(rootView: PeekBar(model: model, id: tab.id))
        bar.safeAreaRegions = []; bar.sizingOptions = []
        pageHost.addSubview(bar, positioned: .above, relativeTo: nil); peekBar = bar
        let actions = NSHostingView(rootView: PeekActions(model: model, close: { [weak self] in self?.closePeek(keep: false) },
            keep: { [weak self] in self?.closePeek(keep: true) }, split: { [weak self] in self?.splitPeek() }))
        actions.safeAreaRegions = []; actions.sizingOptions = []
        pageHost.addSubview(actions, positioned: .above, relativeTo: nil); peekActions = actions
        layoutPeek()
        tab.id.withCString { DerivativeSetPeek($0) }
        ensurePage(tab)
        animateIn(scrim); animateIn(bar); animateIn(actions)
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
    }
    func layoutPeek() {
        guard peekTab != nil else { return }
        let card = peekCard(), page = peekFrame()
        peekScrim?.frame = pageHost.bounds
        peekBar?.frame = NSRect(x: card.minX, y: card.minY, width: card.width, height: 38)
        peekActions?.frame = NSRect(x: card.maxX + 12, y: card.minY, width: 44, height: 140)
        DerivativeSetPeekFrame(page.minX, page.minY, page.width, page.height)
    }
    func closePeek(keep: Bool, animated: Bool = true) {
        guard let tab = peekTab else { return }
        peekTab = nil
        let scrim = peekScrim, bar = peekBar, actions = peekActions
        peekScrim = nil; peekBar = nil; peekActions = nil
        let card = DerivativePeekView().map { Unmanaged<NSView>.fromOpaque($0).takeUnretainedValue() }
        let finish = { [weak self] in
            scrim?.removeFromSuperview(); bar?.removeFromSuperview(); actions?.removeFromSuperview()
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
            scrim?.animator().alphaValue = 0; bar?.animator().alphaValue = 0; actions?.animator().alphaValue = 0
            // Keep grows the card into the page; close fades it away.
            if keep { card?.animator().frame = pageHost.bounds } else { card?.animator().alphaValue = 0 }
        }, completionHandler: { MainActor.assumeIsolated { finish() } })
    }
    /// Keeps the peek as a tab and shows it in split view beside the page underneath.
    func splitPeek() {
        guard let tab = peekTab, let base = store.state.activeTabId else { closePeek(keep: true); return }
        closePeek(keep: true, animated: false)
        if model.splitShown { perform("split.close") }
        perform("split.open", ["id": tab.id, "withId": base])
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
