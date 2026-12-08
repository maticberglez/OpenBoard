import AppKit
import SwiftUI

/// A borderless AppKit text field for fields that come and go often (the ⌘K search, the task panel's
/// title). SwiftUI's `TextField` registers notification observers each time it joins a window and
/// never removes them, so a field shown thousands of times slowly fills memory; this one doesn't.
/// Return submits, Up and Down move, Escape cancels, and leaving the field ends editing.
struct PlainTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var font: NSFont = .systemFont(ofSize: NSFont.systemFontSize)
    /// Wraps long text onto more lines instead of scrolling it sideways.
    var wraps = false
    /// Takes the keyboard as soon as it is in the window.
    var focusesOnAppear = false
    /// A new request returns focus to an existing field (for example after Create More).
    var focusRequest: UUID?
    var onSubmit: () -> Void = {}
    var onMove: ((Int) -> Void)?
    var onCancel: (() -> Void)?
    var onEndEditing: () -> Void = {}
    @Environment(\.projectTint) private var projectTint

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.usesSingleLineMode = !wraps
        field.cell?.wraps = wraps
        field.cell?.isScrollable = !wraps
        field.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.focusesOnAppear = focusesOnAppear
        field.focusRequest = focusRequest
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.focusRequest != focusRequest {
            field.focusRequest = focusRequest
            field.requestFocus()
        }
        field.font = font
        field.placeholderString = placeholder
        field.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        if field.stringValue != text {
            field.stringValue = text
            field.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: Field, context: Context) -> CGSize? {
        let width = proposal.width ?? field.intrinsicContentSize.width
        guard wraps, let cell = field.cell else {
            return CGSize(width: width, height: field.intrinsicContentSize.height)
        }
        let height = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Field: NSTextField {
        var focusesOnAppear = false
        var focusRequest: UUID?

        func requestFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }

        @objc private func windowBecameKey(_ notification: Notification) {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            requestFocus()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard focusesOnAppear, let window else { return }
            // Sheets may join the view tree before they become key; wait for that handoff as well.
            if !window.isKeyWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey(_:)),
                                                       name: NSWindow.didBecomeKeyNotification, object: window)
            }
            requestFocus()
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PlainTextField

        init(_ parent: PlainTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
            if parent.wraps { field.invalidateIntrinsicContentSize() }
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView else { return }
            let accent = NSColor(parent.projectTint)
            editor.insertionPointColor = accent
            editor.selectedTextAttributes[.backgroundColor] = accent.withAlphaComponent(0.28)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.onEndEditing()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.moveUp(_:)):
                guard let onMove = parent.onMove else { return false }
                onMove(-1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                guard let onMove = parent.onMove else { return false }
                onMove(1)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                let window = control.window
                parent.onCancel?()
                window?.makeFirstResponder(nil)
                return true
            default:
                return false
            }
        }
    }
}
