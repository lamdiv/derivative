import AppKit
import SwiftUI

/// The header above each split pane: back, forward, reload, the page's
/// address, and × to close that tab. The pane you're using is outlined.
struct SplitPaneHeader: View {
    @ObservedObject var model: BrowserModel
    let index: Int
    let close: () -> Void
    @State private var hovered = false
    private var id: String? { model.paneIDs.indices.contains(index) && !model.paneIDs[index].isEmpty ? model.paneIDs[index] : nil }
    private var tab: BrowserTab? { model.store.state.tabs.first { $0.id == id } }
    private var active: Bool { id == nil ? model.paneIDs.count == 2 : model.store.state.activeTabId == id && model.paneIDs.count == 2 && model.splitShown }
    var body: some View {
        HStack(spacing: 2) {
            // The empty pane has no page to go back in or reload.
            ForEach(id == nil ? [] : [("arrow.left", 0, "Back"), ("arrow.right", 1, "Forward"), ("arrow.clockwise", 2, "Reload")], id: \.1) { icon, command, label in
                Button { focus(); id?.withCString { DerivativePageCommand($0, Int32(command)) } } label: {
                    Image(systemName: icon).font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24).contentShape(Rectangle())
                }.help(label).accessibilityLabel(label)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if let tab { SiteIcon(url: tab.url, title: tab.title, size: 13) }
                Text(tab.map { SavedBrowserState.displayAddress($0.url) } ?? "Search or Enter URL…").font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            }.foregroundStyle(active || tab == nil ? model.ink : model.ink.opacity(0.6))
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24).contentShape(Rectangle())
            }.help("Close tab").accessibilityLabel("Close \(tab?.title ?? "tab")")
        }
        .buttonStyle(.plain).foregroundStyle(model.ink.opacity(0.75)).padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(model.wash.opacity(active ? 0.9 : (hovered ? 0.6 : 0.4)), in: UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10))
        .contentShape(Rectangle()).onTapGesture { focus() }.onHover { hovered = $0 }
        .preferredColorScheme(model.dark ? .dark : .light)
    }
    private func focus() {
        if let id { if !active { model.selectTab(id) } }
        else { model.send("split.fill") }  // the empty pane: (re)open the search to fill it
    }
}

/// The outline around the active split pane. Never takes clicks.
final class SplitOutline: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension BrowserController {
    @objc func closeSplitPane(index: Int) {
        let panes = model.paneIDs
        guard panes.indices.contains(index) else { return }
        if panes[index].isEmpty { cancelSplitFill(); return }
        if model.splitPendingBase != nil { cancelSplitFill() }
        model.closeTab(panes[index])
    }
    /// Lays out the two headers and the outline with the panes (Browser.mm uses the same 36pt header).
    func layoutSplitHeaders() {
        let shown = model.paneIDs.count == 2
        for header in splitHeaders { header.isHidden = !shown }
        splitOutline.isHidden = !shown
        guard shown else { return }
        let left = (pageHost.bounds.width-6)*splitRatio
        let panes = [NSRect(x: 0, y: 0, width: left, height: pageHost.bounds.height),
                     NSRect(x: left+6, y: 0, width: pageHost.bounds.width-left-6, height: pageHost.bounds.height)]
        for (index, header) in splitHeaders.enumerated() {
            header.frame = NSRect(x: panes[index].minX, y: 0, width: panes[index].width, height: 36)
            if header.superview !== pageHost { pageHost.addSubview(header, positioned: .above, relativeTo: nil) }
        }
        let active = model.splitPendingBase != nil ? 1 : (model.splitIDs.firstIndex(of: store.state.activeTabId ?? "") ?? 0)
        splitOutline.frame = panes[active].insetBy(dx: 0.5, dy: 0.5)
        splitOutline.layer?.borderColor = NSColor(model.accent).withAlphaComponent(0.9).cgColor
        // Above the pages and divider: the outline, then the headers on top.
        let order = pageHost.subviews
        let lowest = [splitOutline as NSView] + splitHeaders
        let pageAbove = order.last { view in !lowest.contains { $0 === view } }
        if let pageAbove, let mine = order.firstIndex(where: { $0 === splitOutline }), let theirs = order.firstIndex(where: { $0 === pageAbove }), mine > theirs { return }
        pageHost.addSubview(splitOutline, positioned: .above, relativeTo: nil)
        for header in splitHeaders { pageHost.addSubview(header, positioned: .above, relativeTo: nil) }
    }
    /// ⌃⇧=, like Arc: an empty pane opens beside the current tab with the
    /// search, and whatever you pick (an open tab or an address) goes into it.
    @objc func splitWithPrevious() {
        guard let active = store.active else { return }
        if model.splitShown, let other = model.splitIDs.first(where: { $0 != active.id }) { _ = other; perform("split.close") }
        model.splitPendingBase = active.id
        showActive(); showSplitFill()
    }
    func showSplitFill() {
        guard let base = model.splitPendingBase else { return }
        showSearch(edit: false)
        searchFillsSplit = base
        layout()
    }
    /// Puts the chosen tab in the empty pane.
    func fillSplit(with id: String) {
        guard let base = searchFillsSplit ?? model.splitPendingBase else { return }
        model.splitPendingBase = nil; searchFillsSplit = nil
        guard id != base, store.state.tabs.contains(where: { $0.id == id }) else { showActive(); return }
        perform("split.open", ["id": id, "withId": base])
        store.select(id); showActive()
    }
    func cancelSplitFill() {
        guard model.splitPendingBase != nil else { return }
        model.splitPendingBase = nil; searchFillsSplit = nil; showActive(); layout()
    }
}
