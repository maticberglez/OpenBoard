import SwiftUI
#if os(macOS)
typealias NoteView = NSTextView
#else
import UIKit
typealias NoteView = UITextView
#endif

@MainActor
final class NoteSession: NSObject, ObservableObject {
    weak var view: NoteView? {
        didSet { if oldValue !== view { saved = nil } }
    }
    @Published var focused = false
    @Published private(set) var coding = false
    @Published var slash: String?
    var onChange: (String) -> Void = { _ in }
    private var saved: String?
    private var updating = false

    private var storage: NSTextStorage? { view?.textStorage }
    private var selection: NSRange {
        #if os(macOS)
        view?.selectedRange() ?? NSRange()
        #else
        view?.selectedRange ?? NSRange()
        #endif
    }

    private func select(_ range: NSRange) {
        #if os(macOS)
        view?.setSelectedRange(range)
        #else
        view?.selectedRange = range
        #endif
    }

    func display(_ text: String) {
        guard saved != text else { return }
        saved = text
        updating = true
        storage?.setAttributedString(RichNote.render(text))
        updating = false
        updateTyping()
    }

    func focus() {
        #if os(macOS)
        view?.window?.makeFirstResponder(view)
        #else
        view?.becomeFirstResponder()
        #endif
    }

    func finish() {
        #if os(macOS)
        view?.window?.makeFirstResponder(nil)
        #else
        view?.resignFirstResponder()
        #endif
    }

    private func updateTyping() {
        guard !updating, let storage, selection.location <= storage.length else { return }
        let code = insideCode(selection)
        if coding != code { coding = code }
        let cursor = selection.location
        var info: RichNote.Attributes = [:]
        if cursor > 0, code || (storage.string as NSString).character(at: cursor - 1) != 10 {
            info = storage.attributes(at: cursor - 1, effectiveRange: nil)
        }
        info[RichNote.source] = nil
        info[.link] = nil
        if let values = info[RichNote.tags] as? [String] {
            info[RichNote.tags] = values.filter { !$0.hasPrefix("](") }
        }
        if selection.length == 0 { view?.typingAttributes = RichNote.style(info) }
    }

    private func publish() {
        guard !updating, let storage else { return }
        let value = RichNote.encode(storage)
        saved = value
        onChange(value)
        slash = insideCode(selection) ? nil : MarkdownBlockCommand.trigger(in: storage.string, selection: selection)?.query
    }

    private func insideCode(_ range: NSRange) -> Bool {
        guard let storage, range.location > 0, range.location <= storage.length else { return false }
        return storage.attribute(RichNote.codeBlock, at: range.location - 1, effectiveRange: nil) != nil
    }

    func toggle(_ tag: String) {
        guard !insideCode(selection) else { return }
        guard let storage, let view else { return }
        let range = selection
        let key = RichNote.tags
        if range.length == 0 {
            let info = view.typingAttributes
            let active = (info[key] as? [String] ?? []).contains(tag)
            view.typingAttributes = RichNote.toggled(tag, in: info, remove: active)
            return
        }
        let copy = storage.attributedSubstring(from: range)
        let all = NSRange(location: 0, length: copy.length)
        var remove = true
        copy.enumerateAttribute(key, in: all) { value, _, _ in
            if !(value as? [String] ?? []).contains(tag) { remove = false }
        }
        updating = true
        storage.beginEditing()
        copy.enumerateAttributes(in: all) { info, part, _ in
            guard info[RichNote.source] == nil else { return }
            let target = NSRange(location: range.location + part.location, length: part.length)
            storage.setAttributes(RichNote.toggled(tag, in: info, remove: remove), range: target)
        }
        storage.endEditing()
        select(range)
        updating = false
        publish()
    }

    private func replace(_ range: NSRange, with replacement: NSAttributedString, cursor: Int? = nil) {
        guard let storage else { return }
        updating = true
        storage.replaceCharacters(in: range, with: replacement)
        select(NSRange(location: range.location + (cursor ?? replacement.length), length: 0))
        updating = false
        updateTyping()
        publish()
    }

    func insert(_ markdown: String) {
        if insideCode(selection) {
            replace(selection, with: NSAttributedString(string: markdown, attributes: RichNote.style([RichNote.codeBlock: true])))
        } else {
            replace(selection, with: RichNote.render(markdown))
        }
    }

    func insertLink(_ url: String) {
        guard let storage, !url.isEmpty else { return }
        let label = (storage.string as NSString).substring(with: selection)
        insert("[\(label.isEmpty ? url : label)](\(url))")
    }

    func exitCode() {
        guard let storage else { return }
        let text = storage.string as NSString
        let range = NSRange(location: selection.location, length: text.length - selection.location)
        var pos = NSNotFound
        storage.enumerateAttribute(RichNote.source, in: range) { value, run, stop in
            if let marker = value as? String, marker.hasPrefix("```") {
                pos = NSMaxRange(run)
                stop.pointee = true
            }
        }
        if pos == NSNotFound {
            let close = NSMutableAttributedString(string: "\n", attributes: RichNote.style([RichNote.codeBlock: true]))
            close.append(NSAttributedString(string: "\u{200B}", attributes: RichNote.style([RichNote.source: "```"])))
            close.append(RichNote.render("\n"))
            replace(NSRange(location: text.length, length: 0), with: close)
            return
        }
        if pos == text.length {
            replace(NSRange(location: pos, length: 0), with: RichNote.render("\n"))
        } else {
            select(NSRange(location: pos + 1, length: 0))
            updateTyping()
        }
    }

    func block(_ command: MarkdownBlockCommand) {
        guard let storage else { return }
        let range = selection
        let trigger = MarkdownBlockCommand.trigger(in: storage.string, selection: range)
        if insideCode(range) {
            if command.id == "code" { exitCode() }
            return
        }
        if command.id == "code" || command.id == "divider" {
            let text = storage.string as NSString
            let target = trigger?.range ?? range
            let prefix = target.location > 0 && text.character(at: target.location - 1) != 10 ? "\n" : ""
            let code = command.id == "code"
            let value = trigger == nil ? text.substring(with: target) : ""
            let block = code ? "```\n\(value)\n```" : "---"
            let result = RichNote.render(prefix + block + "\n")
            replace(target, with: result, cursor: code ? prefix.utf16.count + 2 + value.utf16.count : nil)
            return
        }
        if let trigger {
            replace(trigger.range, with: RichNote.render(command.insertion))
            return
        }
        let line = (storage.string as NSString).lineRange(for: range)
        let raw = RichNote.encode(storage.attributedSubstring(from: line))
        var edit = NoteEdit(text: raw, range: NSRange(location: 0, length: raw.utf16.count))
        edit.block(command)
        let result = RichNote.render(edit.text)
        replace(line, with: result, cursor: result.length - (edit.text.hasSuffix("\n") ? 1 : 0))
    }

    private func shouldEdit(_ range: NSRange, _ input: String) -> Bool {
        guard !updating, let storage else { return true }
        if insideCode(range) {
            if input.count > 1 {
                replace(range, with: NSAttributedString(string: input, attributes: RichNote.style([RichNote.codeBlock: true])))
                return false
            }
            return true
        }
        if input == "\n", range.length == 0 {
            let line = (storage.string as NSString).lineRange(for: range)
            let prefix = NSRange(location: line.location, length: range.location - line.location)
            let raw = RichNote.encode(storage.attributedSubstring(from: prefix)) + "\n"
            var change = NoteEdit(text: raw, range: NSRange(location: raw.utf16.count, length: 0))
            change.continueList()
            if change.text != raw {
                replace(prefix, with: RichNote.render(change.text))
                return false
            }
        }
        if input.count > 1 && (input.contains("<") || input.contains("**") || input.contains("\n")) {
            replace(range, with: RichNote.render(input))
            return false
        }
        return true
    }

    private func changed() {
        guard !updating, let storage else { return }
        let caret = selection
        if caret.location > 0, caret.location <= storage.length, caret.length == 0 {
            let line = (storage.string as NSString).lineRange(for: caret)
            let raw = RichNote.encode(storage.attributedSubstring(from: line))
            let visible = (storage.string as NSString).substring(with: line)
            if raw == visible && !insideCode(caret) {
                if visible.trimmingCharacters(in: .newlines) == "```" {
                    let command = MarkdownBlockCommand.all.first { $0.id == "code" }!
                    replace(NSRange(location: line.location, length: 3), with: RichNote.render(command.insertion + "\n"), cursor: 2)
                    return
                }
                let formatted = RichNote.render(raw)
                if formatted.string != visible {
                    replace(line, with: formatted, cursor: max(0, min(formatted.length, caret.location - line.location + formatted.length - line.length)))
                    return
                }
            }
        }
        publish()
    }

    func check(at index: Int) {
        guard let storage, index >= 0, index < storage.length,
              let source = storage.attribute(RichNote.source, at: index, effectiveRange: nil) as? String,
              source.lowercased() == "- [x] " || source == "- [ ] " else { return }
        replace(NSRange(location: index, length: 1), with: RichNote.render(source == "- [ ] " ? "- [x] " : "- [ ] "))
    }
}

#if os(macOS)
extension NoteSession: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) { changed() }
    func textViewDidChangeSelection(_ notification: Notification) { updateTyping() }
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let replacementString else { return true }
        return shouldEdit(affectedCharRange, replacementString)
    }
}

private final class MacNotes: NSTextView {
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        (delegate as? NoteSession)?.focused = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        (delegate as? NoteSession)?.focused = false
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        (delegate as? NoteSession)?.check(at: characterIndexForInsertion(at: point))
        super.mouseDown(with: event)
    }
}

struct NoteEditor: NSViewRepresentable {
    let session: NoteSession
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let view = MacNotes(frame: NSRect(x: 0, y: 0, width: 280, height: 130))
        view.isRichText = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.linkTextAttributes = [.foregroundColor: NSColor.labelColor, .underlineStyle: 1]
        view.importsGraphics = false
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NSSize(width: 6, height: 10)
        view.typingAttributes = RichNote.style([:])
        view.allowsUndo = true
        view.delegate = session
        scroll.documentView = view
        session.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        session.onChange = { [binding = $text] in binding.wrappedValue = $0 }
        session.display(text)
    }
}
#else
extension NoteSession: UITextViewDelegate {
    func textViewDidBeginEditing(_ textView: UITextView) { focused = true }
    func textViewDidEndEditing(_ textView: UITextView) { focused = false }
    func textViewDidChange(_ textView: UITextView) { if textView.markedTextRange == nil { changed() } }
    func textViewDidChangeSelection(_ textView: UITextView) { if textView.markedTextRange == nil { updateTyping() } }
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        shouldEdit(range, text)
    }

    @objc func tapped(_ gesture: UITapGestureRecognizer) {
        guard let view, let position = view.closestPosition(to: gesture.location(in: view)) else { return }
        check(at: view.offset(from: view.beginningOfDocument, to: position))
    }
}

struct NoteEditor: UIViewRepresentable {
    let session: NoteSession
    @Binding var text: String
    let tools: NoteTools

    func makeCoordinator() -> UIHostingController<NoteTools> { UIHostingController(rootView: tools) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.tintColor = .label
        view.linkTextAttributes = [.foregroundColor: UIColor.label, .underlineStyle: 1]
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.textContainerInset = UIEdgeInsets(top: 12, left: 7, bottom: 12, right: 7)
        view.adjustsFontForContentSizeCategory = true
        view.typingAttributes = RichNote.style([:])
        view.delegate = session
        let tap = UITapGestureRecognizer(target: session, action: #selector(NoteSession.tapped(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        let accessory = context.coordinator.view!
        accessory.backgroundColor = .clear
        accessory.frame.size.height = 62
        accessory.autoresizingMask = .flexibleWidth
        view.inputAccessoryView = accessory
        session.view = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        session.onChange = { [binding = $text] in binding.wrappedValue = $0 }
        session.display(text)
    }
}
#endif
