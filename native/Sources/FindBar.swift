import AppKit

/// Find in page (⌘F). A small AppKit bar floats over the page's top edge;
/// Chromium does the searching and reports match counts back through the bridge.
@MainActor final class FindBar: NSVisualEffectView, NSSearchFieldDelegate {
    let field = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private var previous: NSButton!
    private var next: NSButton!
    private var done: NSButton!
    var onClose: () -> Void = {}
    var statusText: String { count.stringValue }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover; blendingMode = .withinWindow; state = .active
        wantsLayer = true; layer?.cornerRadius = 12; layer?.masksToBounds = true
        layer?.borderWidth = 0.5; layer?.borderColor = NSColor.separatorColor.cgColor
        field.placeholderString = "Find in page"; field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false; field.focusRingType = .none
        field.delegate = self; field.target = self; field.action = #selector(changed)
        field.setAccessibilityLabel("Find in page")
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); count.textColor = .secondaryLabelColor
        count.alignment = .right
        previous = button("chevron.up", "Previous match", #selector(findPrevious))
        next = button("chevron.down", "Next match", #selector(findNext))
        done = button("xmark", "Close find bar", #selector(close))
        for view in [field, count, previous!, next!, done!] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func button(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(), target: self, action: action)
        button.isBordered = false; button.bezelStyle = .regularSquare; button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel(label); button.toolTip = label
        return button
    }
    override func layout() {
        super.layout()
        let h = bounds.height
        done.frame = NSRect(x: bounds.width-30, y: (h-22)/2, width: 22, height: 22)
        next.frame = NSRect(x: done.frame.minX-26, y: (h-22)/2, width: 22, height: 22)
        previous.frame = NSRect(x: next.frame.minX-24, y: (h-22)/2, width: 22, height: 22)
        count.frame = NSRect(x: previous.frame.minX-66, y: (h-16)/2, width: 60, height: 16)
        field.frame = NSRect(x: 8, y: (h-24)/2, width: max(60, count.frame.minX-14), height: 24)
    }
    func show(count matches: Int, active: Int) {
        if field.stringValue.isEmpty { count.stringValue = "" }
        else if matches == 0 { count.stringValue = "No results" }
        else { count.stringValue = active > 0 ? "\(active) of \(matches)" : "\(matches) found" }
        count.textColor = matches == 0 && !field.stringValue.isEmpty ? .systemRed : .secondaryLabelColor
        previous.isEnabled = matches > 0; next.isEnabled = matches > 0
    }
    private func search(forward: Bool, continuing: Bool) {
        field.stringValue.withCString { DerivativeFind($0, forward, continuing) }
    }
    @objc private func changed() { search(forward: true, continuing: false) }
    @objc func findNext() { search(forward: true, continuing: true) }
    @objc func findPrevious() { search(forward: false, continuing: true) }
    @objc private func close() { onClose() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            NSEvent.modifierFlags.contains(.shift) ? findPrevious() : findNext(); return true
        case #selector(NSResponder.cancelOperation(_:)): onClose(); return true
        default: return false
        }
    }
}

extension BrowserController {
    func showFind() {
        guard store.active != nil else { NSSound.beep(); return }
        if findBar == nil {
            let bar = FindBar(frame: .zero)
            bar.onClose = { [weak self] in self?.hideFind() }
            root.addSubview(bar, positioned: .above, relativeTo: pageHost)
            findBar = bar; layoutFindBar()
            bar.show(count: 0, active: 0)
        }
        guard let bar = findBar else { return }
        window.makeFirstResponder(bar.field); bar.field.currentEditor()?.selectAll(nil)
        if !bar.field.stringValue.isEmpty { bar.findNext() }
    }
    func hideFind(focusPage: Bool = true) {
        guard let bar = findBar else { return }
        DerivativeStopFind(); bar.removeFromSuperview(); findBar = nil
        if focusPage { DerivativeFocusPage() }
    }
    func layoutFindBar() {
        guard let bar = findBar else { return }
        let width = min(360, max(220, pageHost.frame.width-32))
        bar.frame = NSRect(x: pageHost.frame.maxX-width-12, y: pageHost.frame.minY+12, width: width, height: 38)
        if bar.superview !== root { root.addSubview(bar, positioned: .above, relativeTo: pageHost) }
    }
}

@_cdecl("DerivativeFindResult") @MainActor func findResult(_ count: Int32, _ active: Int32, _ final: Bool) {
    currentController?.findBar?.show(count: Int(count), active: Int(active))
}
