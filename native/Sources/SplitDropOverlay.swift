import AppKit
import Combine

/// Arc-style split: while a tab is dragged from the sidebar, the page area
/// accepts it. Dropping on the left or right half opens a split view with the
/// current tab on the other side.
@MainActor final class SplitDropOverlay: NSView {
    weak var controller: BrowserController?
    private let highlight = NSView()
    private let label = NSTextField(labelWithString: "")
    private(set) var side: String?
    private static let type = NSPasteboard.PasteboardType(derivativeDragType.identifier)
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        registerForDraggedTypes([Self.type])
        highlight.wantsLayer = true; highlight.layer?.cornerRadius = 12; highlight.isHidden = true
        label.font = .systemFont(ofSize: 13, weight: .semibold); label.alignment = .center
        highlight.addSubview(label); addSubview(highlight)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var isFlipped: Bool { true }
    private func token(_ sender: NSDraggingInfo) -> String? {
        guard sender.draggingSource != nil else { return nil }
        if let data = sender.draggingPasteboard.data(forType: Self.type), data.count <= 256, let value = String(data: data, encoding: .utf8) { return value }
        return controller?.model.dragging
    }
    /// The dragged tab, if it can split with the current tab.
    private func source(_ sender: NSDraggingInfo) -> String? {
        guard let controller, let token = token(sender), token.hasPrefix("tab:") else { return nil }
        let id = String(token.dropFirst(4))
        guard let active = controller.store.active, active.id != id,
              controller.store.state.tabs.contains(where: { $0.id == id && $0.spaceId == active.spaceId }) else { return nil }
        return id
    }
    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard source(sender) != nil, let controller else { show(nil); return [] }
        let x = convert(sender.draggingLocation, from: nil).x
        show(x < bounds.midX ? "left" : "right", accent: NSColor(controller.model.accent), dark: controller.model.dark)
        return .move
    }
    func show(_ next: String?, accent: NSColor = .controlAccentColor, dark: Bool = false) {
        side = next
        guard let next else { highlight.isHidden = true; return }
        let inset: CGFloat = 10, width = bounds.width / 2 - inset * 1.5
        let frame = NSRect(x: next == "left" ? inset : bounds.midX + inset / 2, y: inset, width: width, height: bounds.height - inset * 2)
        highlight.layer?.backgroundColor = accent.withAlphaComponent(dark ? 0.28 : 0.20).cgColor
        highlight.layer?.borderColor = accent.withAlphaComponent(0.85).cgColor; highlight.layer?.borderWidth = 2
        label.stringValue = next == "left" ? "Split to the left" : "Split to the right"
        label.textColor = dark ? .white : .black
        label.sizeToFit()
        if highlight.isHidden { highlight.frame = frame; highlight.isHidden = false }
        else { NSAnimationContext.runAnimationGroup { $0.duration = 0.12; highlight.animator().frame = frame } }
        label.frame = NSRect(x: (frame.width - label.frame.width) / 2, y: (frame.height - label.frame.height) / 2, width: label.frame.width, height: label.frame.height)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { show(nil) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { source(sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let id = source(sender), let controller else { return false }
        let left = convert(sender.draggingLocation, from: nil).x < bounds.midX
        show(nil)
        controller.splitWithDropped(id, onLeft: left)
        return true
    }
}

extension BrowserController {
    /// Put `id` beside the current tab; the dropped tab becomes the selected pane.
    func splitWithDropped(_ id: String, onLeft: Bool) {
        guard let active = store.state.activeTabId, active != id else { return }
        if onLeft { perform("split.open", ["id": active, "withId": id]) }
        else { perform("split.open", ["id": id, "withId": active]); store.select(id); showActive() }
        model.dragging = nil; model.dropTarget = nil
    }
    /// Show the page drop target only while a sidebar tab is being dragged.
    func observeSplitDrops() {
        splitDropObservation = model.$dragging.removeDuplicates().sink { [weak self] token in
            DispatchQueue.main.async {
                guard let self else { return }
                let active = token?.hasPrefix("tab:") == true && self.store.active != nil && self.peekTab == nil
                if active {
                    self.splitDrop.controller = self
                    self.splitDrop.frame = self.pageHost.frame
                    if self.splitDrop.superview !== self.root { self.root.addSubview(self.splitDrop, positioned: .above, relativeTo: self.pageHost) }
                } else if self.splitDrop.superview != nil {
                    self.splitDrop.show(nil); self.splitDrop.removeFromSuperview()
                }
            }
        }
    }
}
