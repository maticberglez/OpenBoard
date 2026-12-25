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
    @Published private(set) var inList = false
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

    var files: [String: PendingTaskImage] = [:]
    var saveFile: (PendingTaskImage) -> Void = { _ in }
    private var tint: Color = .gray
    private var scheme: ColorScheme = .light

    func setAppearance(tint: Color, scheme: ColorScheme) {
        guard tint != self.tint || scheme != self.scheme else { return }
        self.tint = tint
        self.scheme = scheme
        refreshFiles()
    }

    var openFile: (PendingTaskImage) -> Void = { _ in }
    private var insertion: NSRange?
    private var lineWidth: CGFloat = 240

    func rememberInsertion() { insertion = selection }

    func attach(_ file: PendingTaskImage) {
        files[file.id] = file
        let range = insertion ?? selection
        insertion = nil
        guard let storage, NSMaxRange(range) <= storage.length else { return }
        let name = file.name.replacingOccurrences(of: "]", with: "）")
        let marker = "![\(name)](openboard-attachment://\(file.id))"
        // Insert at the saved caret even if presenting the picker changed focus.
        replace(NSRange(location: range.location, length: 0), with: render(marker))
    }

    private func file(for source: String) -> PendingTaskImage? {
        guard let start = source.range(of: "](openboard-attachment://") else { return nil }
        return files[String(source[start.upperBound...].dropLast())]
    }

    func refreshFiles() { resize(to: lineWidth, force: true) }

    func resize(to width: CGFloat, force: Bool = false) {
        guard let storage, width > 40, force || abs(width - lineWidth) > 1 else { return }
        lineWidth = floor(width)
        updating = true
        decorate(storage)
        #if os(macOS)
        // Replacing a full-width attachment during layout invalidates its glyphs.
        if let container = view?.textContainer { view?.layoutManager?.ensureLayout(for: container) }
        #endif
        updating = false
    }

    private func render(_ text: String) -> NSMutableAttributedString {
        let result = RichNote.render(text, width: lineWidth)
        if text.contains("openboard-attachment://") { decorate(result) }
        return result
    }

    private func decorate(_ text: NSMutableAttributedString) {
        let copy = NSAttributedString(attributedString: text)
        copy.enumerateAttribute(RichNote.source, in: NSRange(location: 0, length: copy.length)) { raw, range, _ in
            guard let marker = raw as? String else { return }
            if marker == "---" {
                text.addAttribute(.attachment, value: RichNote.rule(width: lineWidth), range: range)
            } else if let file = file(for: marker) {
                var info = copy.attributes(at: range.location, effectiveRange: nil)
                info[.attachment] = nil
                let preview = RichNote.preview(file, width: lineWidth, tint: tint, scheme: scheme)
                info[.attachment] = preview
                text.replaceCharacters(in: range, with: NSAttributedString(string: "\u{FFFC}", attributes: info))
            }
        }
    }

    func display(_ text: String) {
        guard saved != text else { return }
        saved = text
        updating = true
        storage?.setAttributedString(render(text))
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
        let start = (storage.string as NSString).lineRange(for: selection).location
        let list = start < storage.length && storage.attribute(RichNote.listIndent, at: start, effectiveRange: nil) != nil
        if inList != list { inList = list }
        var info: RichNote.Attributes = [:]
        if cursor > 0, code || (storage.string as NSString).character(at: cursor - 1) != 10 {
            info = storage.attributes(at: cursor - 1, effectiveRange: nil)
        }
        if let marker = info[RichNote.source] as? String, marker == "---" || marker.hasPrefix("![") { info = [:] }
        info[RichNote.source] = nil
        info[.link] = nil
        info[.attachment] = nil
        if let values = info[RichNote.tags] as? [String] {
            info[RichNote.tags] = values.filter { !$0.hasPrefix("](") }
        }
        if selection.length == 0 { view?.typingAttributes = RichNote.style(info) }
    }

    // Number only actual list markers, never digits in prose or in a fenced block.
    private func renumber(_ storage: NSTextStorage) {
        var counters: [Int: Int] = [:]
        var edits: [(NSRange, NSAttributedString)] = []
        let text = storage.string as NSString
        var position = 0
        while position < text.length {
            let start = position
            position = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
            var range = NSRange()
            guard let marker = storage.attribute(RichNote.source, at: start, effectiveRange: &range) as? String,
                  let prefix = NoteEdit.listPrefix(marker) else { counters.removeAll(); continue }
            let indent = prefix.prefix(while: { $0 == " " || $0 == "\t" })
            let depth = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            counters = counters.filter { $0.key <= depth }
            guard prefix.dropFirst(indent.count).first?.isNumber == true else { counters[depth] = nil; continue }
            counters[depth, default: 0] += 1
            let expected = "\(indent)\(counters[depth]!). "
            if marker != expected { edits.append((range, render(expected))) }
        }
        guard !edits.isEmpty else { return }
        updating = true
        var caret = selection
        for (range, value) in edits.reversed() {
            storage.replaceCharacters(in: range, with: value)
            let delta = value.length - range.length
            if NSMaxRange(range) <= caret.location { caret.location += delta }
            else if NSMaxRange(range) <= NSMaxRange(caret) { caret.length += delta }
        }
        select(caret)
        updating = false
        updateTyping()
    }

    private func publish() {
        guard !updating, let storage else { return }
        renumber(storage)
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
            replace(selection, with: render(markdown))
        }
    }

    func insertLink(_ url: String) {
        let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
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
            close.append(render("\n"))
            replace(NSRange(location: text.length, length: 0), with: close)
            return
        }
        if pos == text.length {
            replace(NSRange(location: pos, length: 0), with: render("\n"))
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
            let result = render(prefix + block + "\n")
            replace(target, with: result, cursor: code ? prefix.utf16.count + 2 + value.utf16.count : nil)
            return
        }
        if let trigger {
            replace(trigger.range, with: render(command.insertion))
            return
        }
        let line = (storage.string as NSString).lineRange(for: range)
        let raw = RichNote.encode(storage.attributedSubstring(from: line))
        var edit = NoteEdit(text: raw, range: NSRange(location: 0, length: raw.utf16.count))
        edit.block(command)
        let result = render(edit.text)
        replace(line, with: result, cursor: result.length - (edit.text.hasSuffix("\n") ? 1 : 0))
    }

    func indent(out: Bool) {
        guard let storage, !insideCode(selection) else { return }
        let caret = selection
        let lines = (storage.string as NSString).lineRange(for: caret)
        let raw = RichNote.encode(storage.attributedSubstring(from: lines))
        let updated = raw.components(separatedBy: "\n").map { line -> String in
            guard let prefix = NoteEdit.listPrefix(line) else { return line }
            if out { return NoteEdit.outdent(line) }
            let columns = prefix.prefix(while: { $0.isWhitespace }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            return columns >= 24 ? line : "    " + line
        }.joined(separator: "\n")
        guard raw != updated else { return }
        let replacement = render(updated)
        replace(lines, with: replacement, cursor: min(caret.location - lines.location, replacement.length))
        if caret.length > 0 && NSMaxRange(caret) <= storage.length { select(caret) }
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
        if input == "\t" && inList {
            indent(out: false)
            return false
        }
        if input == "\n", range.length == 0 {
            if range.location > 0, storage.attribute(RichNote.quote, at: range.location - 1, effectiveRange: nil) != nil {
                replace(range, with: render("\n"))
                return false
            }
            let line = (storage.string as NSString).lineRange(for: range)
            let prefix = NSRange(location: line.location, length: range.location - line.location)
            let raw = RichNote.encode(storage.attributedSubstring(from: prefix)) + "\n"
            var change = NoteEdit(text: raw, range: NSRange(location: raw.utf16.count, length: 0))
            change.continueList()
            if change.text != raw {
                replace(prefix, with: render(change.text))
                return false
            }
        }
        if input.count > 1 && (input.contains("<") || input.contains("**") || input.contains("\n")) {
            replace(range, with: render(input))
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
                    replace(NSRange(location: line.location, length: 3), with: render(command.insertion + "\n"), cursor: 2)
                    return
                }
                let formatted = render(raw)
                let newNumber = NoteEdit.listPrefix(raw)?.first?.isNumber == true &&
                    storage.attribute(RichNote.listIndent, at: line.location, effectiveRange: nil) == nil
                if formatted.string != visible || newNumber {
                    replace(line, with: formatted, cursor: max(0, min(formatted.length, caret.location - line.location + formatted.length - line.length)))
                    return
                }
            }
        }
        publish()
    }

    func activate(at index: Int, save: Bool = false) -> Bool {
        guard let storage, index >= 0, index < storage.length else { return false }
        if let marker = storage.attribute(RichNote.source, at: index, effectiveRange: nil) as? String,
           let file = file(for: marker) {
            if save && !file.mimeType.hasPrefix("image/") { saveFile(file) }
            else { openFile(file) }
            return true
        }
        if let link = storage.attribute(.link, at: index, effectiveRange: nil),
           let url = URL(string: String(describing: link)), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
            return true
        }
        return check(at: index)
    }

    @discardableResult
    func check(at index: Int) -> Bool {
        guard view?.isEditable == true, let storage, index >= 0, index < storage.length,
              storage.attribute(.attachment, at: index, effectiveRange: nil) != nil,
              let source = storage.attribute(RichNote.source, at: index, effectiveRange: nil) as? String else { return false }
        guard source.contains("[ ]") || source.lowercased().contains("[x]") else { return false }
        let toggled = source.contains("[ ]") ? source.replacingOccurrences(of: "[ ]", with: "[x]")
            : source.replacingOccurrences(of: "[x]", with: "[ ]", options: .caseInsensitive)
        let caret = selection
        let line = (storage.string as NSString).lineRange(for: NSRange(location: index, length: 0))
        let raw = RichNote.encode(storage.attributedSubstring(from: line))
        let updated = render(toggled + raw.dropFirst(source.count))
        #if os(iOS)
        if let view, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: view, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.replace(line, with: updated)
                view.layoutIfNeeded()
            }
        } else {
            replace(line, with: updated)
        }
        #else
        replace(line, with: updated)
        #endif
        select(caret)
        updateTyping()
        return true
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
    override func layout() {
        super.layout()
        (delegate as? NoteSession)?.resize(to: bounds.width - 2 * (textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5)) - 1)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if isEditable { (delegate as? NoteSession)?.focused = true }
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        (delegate as? NoteSession)?.focused = false
        return true
    }

    override func insertTab(_ sender: Any?) {
        if isEditable, let session = delegate as? NoteSession, session.inList { session.indent(out: false) }
        else { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if isEditable, let session = delegate as? NoteSession, session.inList { session.indent(out: true) }
        else { super.insertBacktab(sender) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let manager = layoutManager, let container = textContainer {
            let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let glyph = manager.glyphIndex(for: local, in: container)
            if glyph < manager.numberOfGlyphs {
                let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                if rect.contains(local), (delegate as? NoteSession)?.activate(at: manager.characterIndexForGlyph(at: glyph),
                    save: local.x >= rect.maxX - RichNote.saveWidth) == true { return }
            }
        }
        super.mouseDown(with: event)
    }
}

struct NoteEditor: NSViewRepresentable {
    let session: NoteSession
    @Binding var text: String
    let readOnly: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let view = MacNotes(frame: NSRect(x: 0, y: 0, width: 280, height: 130))
        view.isEditable = !readOnly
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

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard readOnly, let width = proposal.width, width > 40,
              let view = scroll.documentView as? NSTextView, let container = view.textContainer,
              let manager = view.layoutManager else { return nil }
        let inset = view.textContainerInset
        container.containerSize = CGSize(width: width - 2 * inset.width, height: CGFloat.greatestFiniteMagnitude)
        session.resize(to: container.containerSize.width - 2 * container.lineFragmentPadding - 1)
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(manager.usedRect(for: container).height + 2 * inset.height))
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        session.onChange = { [binding = $text] in binding.wrappedValue = $0 }
        session.display(text)
    }
}
#else
extension NoteSession: UITextViewDelegate, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UITapGestureRecognizer
    }

    func textViewDidBeginEditing(_ textView: UITextView) { focused = true }
    func textViewDidEndEditing(_ textView: UITextView) { focused = false }
    func textViewDidChange(_ textView: UITextView) { if textView.markedTextRange == nil { changed() } }
    func textViewDidChangeSelection(_ textView: UITextView) { if textView.markedTextRange == nil { updateTyping() } }
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        shouldEdit(range, text)
    }

    @objc func swipeList(_ gesture: UISwipeGestureRecognizer) {
        guard let view, let position = view.closestPosition(to: gesture.location(in: view)) else { return }
        let index = view.offset(from: view.beginningOfDocument, to: position)
        let line = (view.textStorage.string as NSString).lineRange(for: NSRange(location: index, length: 0))
        guard line.location < view.textStorage.length,
              view.textStorage.attribute(RichNote.listIndent, at: line.location, effectiveRange: nil) != nil else { return }
        select(NSRange(location: index, length: 0))
        indent(out: gesture.direction == .left)
    }

    @objc func tapped(_ gesture: UITapGestureRecognizer) {
        guard let view else { return }
        let point = gesture.location(in: view)
        // A wide attachment is one character. Caret hit testing can resolve to the next
        // character over most of its image, so test the rendered glyph first.
        if !files.isEmpty {
            let local = CGPoint(x: point.x - view.textContainerInset.left, y: point.y - view.textContainerInset.top)
            let manager = view.layoutManager
            let glyph = manager.glyphIndex(for: local, in: view.textContainer)
            if glyph < manager.numberOfGlyphs {
                let index = manager.characterIndexForGlyph(at: glyph)
                let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: view.textContainer)
                if rect.contains(local), let marker = view.textStorage.attribute(RichNote.source, at: index, effectiveRange: nil) as? String,
                   marker.hasPrefix("!["), activate(at: index, save: local.x >= rect.maxX - RichNote.saveWidth) { return }
            }
        }
        // Find the closest checkbox even when UIKit maps the tap to adjacent whitespace.
        let beginning = view.beginningOfDocument
        var nearest: (index: Int, distance: CGFloat)?
        for dy: CGFloat in [0, -20, 20] {
            guard let caret = view.closestPosition(to: CGPoint(x: point.x, y: point.y + dy)) else { continue }
            let index = view.offset(from: beginning, to: caret)
            let start = (view.textStorage.string as NSString).lineRange(for: NSRange(location: index, length: 0)).location
            guard start < view.textStorage.length,
                  view.textStorage.attribute(RichNote.listIndent, at: start, effectiveRange: nil) != nil,
                  view.textStorage.attribute(.attachment, at: start, effectiveRange: nil) != nil,
                  let a = view.position(from: beginning, offset: start),
                  let b = view.position(from: a, offset: 1), let range = view.textRange(from: a, to: b) else { continue }
            let rect = view.firstRect(for: range)
            let dx = abs(point.x - rect.midX), distance = abs(point.y - rect.midY)
            if dx <= 22, distance <= 22, distance < (nearest?.distance ?? .infinity) {
                nearest = (start, distance)
            }
        }
        if let nearest, check(at: nearest.index) { return }
        if let range = view.characterRange(at: point), view.firstRect(for: range).insetBy(dx: -4, dy: -5).contains(point),
           activate(at: view.offset(from: view.beginningOfDocument, to: range.start)) { return }
        if view.isEditable && !view.isFirstResponder {
            focus()
            if let position = view.closestPosition(to: point) { view.selectedTextRange = view.textRange(from: position, to: position) }
        }
    }
}

private final class PhoneNotes: UITextView {
    override func layoutSubviews() {
        super.layoutSubviews()
        (delegate as? NoteSession)?.resize(to: bounds.width - textContainerInset.left - textContainerInset.right - 2 * textContainer.lineFragmentPadding - 1)
    }

    override var keyCommands: [UIKeyCommand]? {
        guard isEditable, (delegate as? NoteSession)?.inList == true else { return super.keyCommands }
        return [UIKeyModifierFlags(), .shift].map { flags in
            let key = UIKeyCommand(input: "\t", modifierFlags: flags, action: #selector(changeIndent(_:)))
            key.wantsPriorityOverSystemBehavior = true
            return key
        }
    }

    @objc private func changeIndent(_ key: UIKeyCommand) {
        (delegate as? NoteSession)?.indent(out: key.modifierFlags.contains(.shift))
    }
}

struct NoteEditor: UIViewRepresentable {
    let session: NoteSession
    @Binding var text: String
    let tools: NoteTools
    let readOnly: Bool

    func makeCoordinator() -> UIHostingController<NoteTools> { UIHostingController(rootView: tools) }

    func makeUIView(context: Context) -> UITextView {
        let view = PhoneNotes(usingTextLayoutManager: false)
        view.isScrollEnabled = !readOnly
        if readOnly { view.contentInsetAdjustmentBehavior = .never }
        view.isEditable = !readOnly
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
        tap.delegate = session
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        session.view = view
        guard !readOnly else { return view }
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: session, action: #selector(NoteSession.swipeList(_:)))
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }
        let accessory = context.coordinator.view!
        accessory.backgroundColor = .clear
        accessory.frame.size.height = 62
        accessory.autoresizingMask = .flexibleWidth
        view.inputAccessoryView = accessory
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        guard readOnly, let width = proposal.width, width > 40 else { return nil }
        let inset = view.textContainerInset
        session.resize(to: width - inset.left - inset.right - 2 * view.textContainer.lineFragmentPadding - 1)
        let size = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }

    func updateUIView(_ view: UITextView, context: Context) {
        session.onChange = { [binding = $text] in binding.wrappedValue = $0 }
        session.display(text)
    }
}
#endif
