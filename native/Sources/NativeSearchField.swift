import AppKit
import SwiftUI

/// Keep AppKit's field editor and input-method composition alive while the
/// suggestion list changes. No SwiftUI text binding or layout is on each key.
struct NativeSearchField: NSViewRepresentable {
    let model: SearchModel
    let ink: NSColor
    let submit: () -> Void
    let dismiss: () -> Void
    /// ⇧⌫ / ⇧⌦ on a highlighted history suggestion; returns true if it removed one.
    var removeSelected: () -> Bool = { false }

    /// The key event the test driver is replaying (macOS only sets NSApp.currentEvent for real input).
    @MainActor static var replayedEvent: NSEvent?

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 20, weight: .medium)
        field.lineBreakMode = .byClipping; field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.target = context.coordinator; field.action = #selector(Coordinator.confirm(_:))
        field.setAccessibilityLabel("Search or enter URL")
        field.identifier = NSUserInterfaceItemIdentifier("search-input")
        updateNSView(field, context: context)
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.textColor = ink
        field.placeholderAttributedString = NSAttributedString(string: "Search or enter URL", attributes: [.foregroundColor: ink.withAlphaComponent(0.62), .font: NSFont.systemFont(ofSize: 20, weight: .medium)])
        // Native keystrokes already match the model. Sync programmatic edits
        // without interfering with an input method's marked composition.
        let editor = field.currentEditor() as? NSTextView
        if field.stringValue != model.query, editor?.hasMarkedText() != true {
            field.stringValue = model.query
            if let editor {
                editor.string = model.query
                editor.selectedRange = NSRange(location: (model.query as NSString).length, length: 0)
            }
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeSearchField
        init(_ parent: NativeSearchField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.model.query = field.stringValue
        }
        @objc func confirm(_ sender: Any?) { parent.submit() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) { parent.dismiss(); return true }
            if selector == #selector(NSResponder.deleteBackward(_:)) || selector == #selector(NSResponder.deleteForward(_:)),
               (NativeSearchField.replayedEvent ?? NSApp.currentEvent)?.modifierFlags.contains(.shift) == true, parent.removeSelected() { return true }
            return false
        }
    }
}
