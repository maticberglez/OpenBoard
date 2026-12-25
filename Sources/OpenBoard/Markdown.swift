import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Notes retain Markdown on disk and show formatted blocks while editing.
///
/// Covered: `#` headings, `-`/`*`/`+` bullets, numbered lists, `- [ ]` and `- [x]` checklists, `>`
/// quotes, fenced code, `---` rules, and inline **bold**, *italic*, `code`, ~~strikethrough~~, and
/// [links](https://example.com). ⌘B and ⌘I wrap the selection in bold or italic markers.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder = ""
    /// Called when the editor gains (true) or loses (false) the keyboard.
    var onFocusChange: (Bool) -> Void = { _ in }
    /// Escape closes the containing task editor; the slash menu consumes its own first Escape.
    var onEscape: () -> Void = {}
    var attachment: (String) -> PendingTaskAttachment? = { _ in nil }
    var onAttach: ((Data, String, String) -> String?)?
    var isEditable = true
    var onChecklistToggle: ((String) -> Void)?
    @Environment(\.noteMenu) private var menuPresentation: NoteMenuPresentation?
    @Environment(\.projectTint) private var projectTint

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, for the layout manager delegate that hides Markdown characters.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = MarkdownTextView(frame: .zero, textContainer: container)
        layout.delegate = context.coordinator
        view.delegate = context.coordinator
        view.coordinator = context.coordinator
        view.isRichText = false
        view.selectedTextAttributes = [.backgroundColor: NSColor(projectTint).withAlphaComponent(0.28)]
        view.insertionPointColor = NSColor(projectTint)
        view.isEditable = isEditable
        view.isSelectable = true
        view.allowsUndo = true
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 7, height: 3)
        view.registerForDraggedTypes([.fileURL, .URL])
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.placeholder = placeholder
        view.onEscape = onEscape
        view.attachment = attachment
        view.onAttach = onAttach
        view.onChecklistToggle = onChecklistToggle
        view.menuPresentation = menuPresentation
        if isEditable { menuPresentation?.editor = view }
        view.checklistColor = NSColor(projectTint)
        view.string = text
        view.typingAttributes = MarkdownStyler.baseAttributes

        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.clipsToBounds = true
        scroll.contentView.clipsToBounds = true
        scroll.hasVerticalScroller = isEditable
        scroll.hasHorizontalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        context.coordinator.view = view
        context.coordinator.restyle()
        return scroll
    }

    /// As tall as its text, so a note grows instead of scrolling inside its box (a `frame` can still cap it).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let view = scroll.documentView as? NSTextView, let layout = view.layoutManager, let container = view.textContainer,
              let width = proposal.width, width > 0
        else { return nil }
        // The editable viewport is fixed. AppKit grows the document view inside it.
        if isEditable { return CGSize(width: width, height: proposal.height ?? 420) }
        container.size = NSSize(width: max(1, width - view.textContainerInset.width * 2), height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = layout.usedRect(for: container).height + view.textContainerInset.height * 2 + 6
        if abs(view.frame.height - ceil(height)) > 1 {
            view.setFrameSize(NSSize(width: width, height: ceil(height)))
        }
        return CGSize(width: width, height: ceil(height))
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? MarkdownTextView else { return }
        view.placeholder = placeholder
        view.isEditable = isEditable
        view.isSelectable = true
        view.onEscape = onEscape
        view.attachment = attachment
        view.onAttach = onAttach
        view.onChecklistToggle = onChecklistToggle
        view.menuPresentation = menuPresentation
        if isEditable { menuPresentation?.editor = view }
        let accent = NSColor(projectTint)
        if view.checklistColor != accent {
            view.checklistColor = accent
            view.selectedTextAttributes[.backgroundColor] = accent.withAlphaComponent(0.28)
            view.insertionPointColor = accent
            context.coordinator.restyle()
        }
        if view.string != text {
            let selection = view.selectedRanges
            // New text from outside (another work item, an agent): the old undo steps no longer fit it.
            view.undoManager?.removeAllActions(withTarget: view)
            if let storage = view.textStorage { view.undoManager?.removeAllActions(withTarget: storage) }
            view.string = text
            let length = (text as NSString).length
            view.selectedRanges = selection.map { NSValue(range: NSRange(location: min($0.rangeValue.location, length), length: 0)) }
            context.coordinator.restyle()
            view.scheduleBlockMenuUpdate()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {
        var parent: MarkdownEditor
        weak var view: MarkdownTextView?
        /// The paragraphs shown as raw Markdown: those under the selection while the editor is focused.
        private var activeRange: NSRange?

        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            parent.text = view.string
            restyle()
            view.scheduleBlockMenuUpdate()
            if view.selectedRange().length == 0 { view.closeFormattingToolbar() }
        }

        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange,
                      toCharacterRange new: NSRange) -> NSRange {
            guard textView.isEditable, let storage = textView.textStorage else { return new }
            let source = storage.string as NSString
            func visibleInsertion(at position: Int, backward: Bool = false, skipDividers: Bool = false) -> Int {
                var position = position
                while position < source.length {
                    let line = source.paragraphRange(for: NSRange(location: position, length: 0))
                    let isHiddenBlockLine = storage.attribute(.markdownImageBlock, at: line.location, effectiveRange: nil) != nil
                        || storage.attribute(.markdownFence, at: line.location, effectiveRange: nil) != nil
                        || (skipDividers && storage.attribute(.markdownRule, at: line.location, effectiveRange: nil) != nil)
                    guard isHiddenBlockLine else { break }
                    if backward, line.location > 0 { position = line.location - 1 }
                    else if backward { return old.location }
                    else { position = NSMaxRange(line) }
                }
                guard position < source.length else { return position }
                var formatMarker = NSRange()
                if storage.attribute(.markdownFormatMarker, at: position, effectiveRange: &formatMarker) != nil,
                   position > formatMarker.location {
                    return backward ? formatMarker.location : NSMaxRange(formatMarker)
                }
                let line = source.paragraphRange(for: NSRange(location: position, length: 0))
                guard storage.attribute(.markdownCodeBlock, at: line.location, effectiveRange: nil) == nil,
                      let marker = MarkdownTextView.blockPrefix(in: source.substring(with: line)) else { return position }
                return max(position, line.location + marker.length)
            }
            if new.length > 0 {
                if new.location == 0, new.length == source.length { return new }
                let start = visibleInsertion(at: new.location)
                let end = visibleInsertion(at: NSMaxRange(new))
                return NSRange(location: start, length: max(0, end - start))
            }
            return NSRange(location: visibleInsertion(at: new.location, backward: new.location < old.location,
                                                      skipDividers: true), length: 0)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view else { return }
            if currentActiveRange(view) != activeRange { restyle() }
            view.needsDisplay = true
            view.scheduleBlockMenuUpdate()
            if NSEvent.pressedMouseButtons & 1 == 0 { view.updateFormattingToolbar() }
        }

        func focusChanged(_ isFocused: Bool) {
            restyle()
            parent.onFocusChange(isFocused)
        }

        private func currentActiveRange(_ view: MarkdownTextView) -> NSRange? {
            guard view.isEditable, view.isFocused else { return nil }
            return (view.string as NSString).paragraphRange(for: view.selectedRange())
        }

        func restyle() {
            guard let view, let storage = view.textStorage else { return }
            let scroll = view.enclosingScrollView
            let previousOrigin = scroll?.contentView.bounds.origin
            activeRange = currentActiveRange(view)
            MarkdownStyler.style(storage, active: nil, projectColor: view.checklistColor)
            if let layout = view.layoutManager {
                let all = NSRange(location: 0, length: storage.length)
                layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
                layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
            }
            view.applyImagePreviews()
            if let scroll, let previousOrigin, let layout = view.layoutManager, let container = view.textContainer,
               view.isEditable, previousOrigin.y > 0 {
                layout.ensureLayout(for: container)
                scroll.contentView.scroll(to: previousOrigin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            view.typingAttributes = MarkdownStyler.baseAttributes
            view.needsDisplay = true
        }

        // Hides the Markdown characters marked by the styler, and draws a bullet or a box in place
        // of a list marker.
        func layoutManager(
            _ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
            properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
            font: NSFont, forGlyphRange glyphRange: NSRange
        ) -> Int {
            guard let storage = layoutManager.textStorage else { return 0 }
            let count = glyphRange.length
            var newGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
            var newProperties = Array(UnsafeBufferPointer(start: properties, count: count))
            var changed = false
            for index in 0..<count {
                let character = characterIndexes[index]
                guard character < storage.length else { continue }
                if storage.attribute(.markdownHidden, at: character, effectiveRange: nil) != nil {
                    newGlyphs[index] = 0
                    newProperties[index] = .null
                    changed = true
                } else if let symbol = storage.attribute(.markdownSymbol, at: character, effectiveRange: nil) as? String {
                    let glyphFont = storage.attribute(.font, at: character, effectiveRange: nil) as? NSFont ?? font
                    var unichars = Array(symbol.utf16)
                    var glyph = CGGlyph()
                    if CTFontGetGlyphsForCharacters(glyphFont as CTFont, &unichars, &glyph, 1) {
                        newGlyphs[index] = glyph
                        changed = true
                    }
                }
            }
            guard changed else { return 0 }
            layoutManager.setGlyphs(newGlyphs, properties: newProperties, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
            return count
        }
    }
}

final class MarkdownTextView: NSTextView {
    weak var coordinator: MarkdownEditor.Coordinator?
    var placeholder = "" { didSet { needsDisplay = true } }
    var onEscape: () -> Void = {}
    var attachment: (String) -> PendingTaskAttachment? = { _ in nil }
    var onAttach: ((Data, String, String) -> String?)?
    var onChecklistToggle: ((String) -> Void)?
    var checklistColor: NSColor = .systemGray
    private(set) var isFocused = false

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            isFocused = true
            coordinator?.focusChanged(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted {
            closeBlockMenu()
            isFocused = false
            coordinator?.focusChanged(false)
        }
        return accepted
    }

    private var blockMenuUpdatePending = false
    private var blockRange: NSRange?
    private var blockCommands: [MarkdownBlockCommand] = []
    private var selectedBlock = 0
    private var dismissedSlash: Int?
    private var linkRange: NSRange?
    weak var menuPresentation: NoteMenuPresentation?
    private var menuMonitor: Any?
    private var presentedMenuKind: NoteMenuPresentation.Kind? {
        guard let item = menuPresentation?.item, item.owner == ObjectIdentifier(self) else { return nil }
        return item.kind
    }
    private var imageClickMonitor: Any?
    fileprivate static let linkPattern = try! NSRegularExpression(pattern: #"\[((?:\\.|[^\]\\\n])+)\]\(([^)\s]+)\)"#)

    fileprivate func scheduleBlockMenuUpdate() {
        guard !blockMenuUpdatePending else { return }
        blockMenuUpdatePending = true
        // AppKit can run its layout loop when a popover changes size. Let TextKit finish editing first.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            blockMenuUpdatePending = false
            updateBlockMenu()
        }
    }

    func updateBlockMenu() {
        guard isEditable, isFocused, codeBlockRange(at: selectedRange().location) == nil,
              let trigger = MarkdownBlockCommand.trigger(in: string, selection: selectedRange()) else {
            dismissedSlash = nil
            closeBlockMenu()
            return
        }
        guard trigger.range.location != dismissedSlash else { return }
        let commands = MarkdownBlockCommand.matching(trigger.query)
        if blockRange != trigger.range || blockCommands.map(\.id) != commands.map(\.id) { selectedBlock = 0 }
        blockRange = trigger.range
        blockCommands = commands
        showBlockMenu()
    }

    private func showBlockMenu() {
        guard menuPresentation != nil, let range = blockRange, let anchor = blockAnchor(at: range.location),
              visibleRect.intersects(anchor), window != nil else { return }
        let content = MarkdownBlockMenu(commands: blockCommands, selection: selectedBlock, choose: { [weak self] command in
            self?.insertBlock(command)
        }, close: { [weak self] in self?.dismissBlockMenu() })
        let size = NSSize(width: 260, height: MarkdownBlockMenu.height(for: blockCommands.count))
        if presentedMenuKind != .blocks { enclosingScrollView?.hasVerticalScroller = false }
        showMenu(.blocks, content: content, at: anchor, size: size)
    }

    private func blockAnchor(at character: Int) -> NSRect? {
        guard let layout = layoutManager, let container = textContainer,
              character < (string as NSString).length else { return nil }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: character, length: 1), actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        let glyph = layout.boundingRect(forGlyphRange: glyphs, in: container)
        let row = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        return NSRect(x: textContainerOrigin.x + glyph.minX, y: textContainerOrigin.y + row.maxY,
                      width: max(glyph.width, 1), height: 1)
    }

    private func insertBlock(_ command: MarkdownBlockCommand) {
        guard let range = blockRange else { return }
        closeBlockMenu()
        if command.id == "image", onAttach != nil {
            showImagePicker(replacing: range)
            return
        }
        let source = string as NSString
        let line = source.paragraphRange(for: range)
        let before = source.substring(with: NSRange(location: line.location, length: range.location - line.location))
        let after = source.substring(with: NSRange(location: NSMaxRange(range), length: NSMaxRange(line) - NSMaxRange(range)))
        let leading = before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n"
        let trailing = after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || command.insertion.hasSuffix("\n") ? "" : "\n"
        insertText(leading + command.insertion + trailing, replacementRange: range)
        let selected = command.selection ?? NSRange(location: (command.insertion as NSString).length, length: 0)
        setSelectedRange(NSRange(location: range.location + leading.utf16.count + selected.location, length: selected.length))
        window?.makeFirstResponder(self)
    }

    private func closeBlockMenu() {
        if presentedMenuKind == .blocks {
            enclosingScrollView?.hasVerticalScroller = isEditable
        }
        closeMenu(.blocks)
        blockRange = nil
        blockCommands = []
    }

    private func dismissBlockMenu() {
        dismissedSlash = blockRange?.location
        closeBlockMenu()
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode != 51 { selectImage(nil) }
        if presentedMenuKind == .blocks {
            switch event.keyCode {
            case 125, 126:
                if !blockCommands.isEmpty {
                    selectedBlock = (selectedBlock + (event.keyCode == 125 ? 1 : blockCommands.count - 1)) % blockCommands.count
                    showBlockMenu()
                }
                return
            case 36, 48, 76:
                if blockCommands.indices.contains(selectedBlock) { insertBlock(blockCommands[selectedBlock]) }
                return
            case 53:
                dismissBlockMenu()
                return
            default: break
            }
        }
        if presentedMenuKind == .image {
            closeImagePicker()
            if event.keyCode == 53 { return }
        }
        if event.keyCode == 53 {
            if presentedMenuKind == .link { closeLinkPopover(); return }
            if presentedMenuKind == .formatting { closeFormattingToolbar(); return }
        }
        if !isEditable {
            if event.keyCode == 53 { onEscape(); return }
            super.keyDown(with: event)
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76), event.modifierFlags.contains(.shift) {
            insertBlockBreak(shifted: true)
            return
        }
        if event.keyCode == 48 {
            indentSelection(outdent: event.modifierFlags.contains(.shift))
            return
        }
        if event.keyCode == 53 {
            onEscape()
            return
        }
        super.keyDown(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            closeBlockMenu()
            closeLinkPopover()
            closeFormattingToolbar()
            closeImagePicker()
            stopMenuMonitoring()
            if let imageClickMonitor {
                NSEvent.removeMonitor(imageClickMonitor)
                self.imageClickMonitor = nil
            }
            imageTasks.values.forEach { $0.cancel() }
            attemptedImages.subtract(imageTasks.keys)
            imageTasks.removeAll()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, imageClickMonitor == nil else { return }
        imageClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.clickCount == 2, event.window === window,
                  menuPresentation?.item == nil, menuPresentation?.zoomedImage == nil else { return event }
            let point = convert(event.locationInWindow, from: nil)
            guard visibleRect.contains(point), openImage(at: point) else { return event }
            return nil
        }
    }

    private var imageTasks: [String: Task<Void, Never>] = [:]
    private var documents: [String: NoteDocument] = [:]
    private var filePanels: [(rect: NSRect, document: NoteDocument)] = []
    private var imageCache: [String: NSImage] = [:]
    private var attemptedImages = Set<String>()
    private var imagePanels: [(rect: NSRect, image: NSImage, block: NSRange)] = []
    private var selectedImage: NSRange?
    private var hoveredImage: Int?
    private var preservingViewport = false
    private var imageResize: (block: NSRange, startX: CGFloat, initialWidth: CGFloat, direction: CGFloat, width: CGFloat)?
    private static let imageWidthPattern = try! NSRegularExpression(pattern: #"\|width=([0-9]+)$"#)
    private static let incompleteAttachmentPattern = try! NSRegularExpression(
        pattern: #"^[ \t]*!\[[^\]\n]*\]\(openboard-(?:pending|attachment)://[^)\n]*$"#, options: .anchorsMatchLines
    )
    private static let imagePattern = try! NSRegularExpression(pattern: #"^[ \t]*!\[([^\]\n]*)\]\(((?:https?://|file://|openboard-attachment://|openboard-pending://)[^)\s]+)\)[ \t]*$"#, options: .anchorsMatchLines)

    /// Standalone image blocks preview in place, while the Markdown URL remains editable and exportable.
    func applyImagePreviews() {
        guard let storage = textStorage else { return }
        let source = string as NSString
        let matches = Self.imagePattern.matches(in: string, range: NSRange(location: 0, length: source.length))
        let wanted = Set(matches.map { source.substring(with: $0.range(at: 2)) })
        for url in Array(imageTasks.keys) where !wanted.contains(url) {
            imageTasks.removeValue(forKey: url)?.cancel()
        }
        documents = documents.filter { wanted.contains($0.key) }
        imageCache = imageCache.filter { wanted.contains($0.key) }
        attemptedImages.formIntersection(wanted)
        for match in matches {
            let address = source.substring(with: match.range(at: 2))
            let block = source.paragraphRange(for: match.range)
            let label = source.substring(with: match.range(at: 1))
            let widthMatch = Self.imageWidthPattern.firstMatch(in: label, range: NSRange(location: 0, length: label.utf16.count))
            let storedWidth = widthMatch.flatMap { Int((label as NSString).substring(with: $0.range(at: 1))) }
            let width = imageResize?.block.location == block.location ? imageResize?.width : storedWidth.map { CGFloat($0) }
            let marker = NSRange(location: match.range.location, length: 1)
            storage.addAttribute(.markdownImageBlock, value: true, range: match.range)
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: marker)
            storage.addAttribute(.markdownHidden, value: true,
                                 range: NSRange(location: match.range.location + 1, length: match.range.length - 1))
            let embedded = address.hasPrefix("openboard-attachment://") || address.hasPrefix("openboard-pending://")
            if embedded, attemptedImages.insert(address).inserted,
               let id = address.split(separator: "/").last, let file = attachment(String(id)) {
                if file.mimeType == "application/pdf" || file.mimeType == "text/plain" {
                    documents[address] = NoteDocument(file)
                } else if let thumbnail = Self.thumbnail(from: file.data) {
                    imageCache[address] = NSImage(cgImage: thumbnail, size: .zero)
                }
            }
            if documents[address] != nil {
                let paragraph = NSMutableParagraphStyle()
                paragraph.minimumLineHeight = NoteDocument.height + 12
                paragraph.maximumLineHeight = paragraph.minimumLineHeight
                storage.addAttribute(.paragraphStyle, value: paragraph, range: block)
                storage.addAttribute(.markdownDocument, value: address, range: marker)
            } else if let image = imageCache[address] {
                let paragraph = NSMutableParagraphStyle()
                let reservedHeight = imageSize(image, width: width).height + 12
                paragraph.minimumLineHeight = reservedHeight
                paragraph.maximumLineHeight = reservedHeight
                storage.addAttribute(.paragraphStyle, value: paragraph, range: block)
                storage.addAttribute(.markdownImage, value: image, range: marker)
                if let width { storage.addAttribute(.markdownImageWidth, value: width, range: marker) }
            } else if !address.hasPrefix("openboard-"), imageTasks.count < 2, imageCache.count < 6, !attemptedImages.contains(address), let url = URL(string: address) {
                attemptedImages.insert(address)
                imageTasks[address] = Task { [weak self] in
                    let data = await Self.imageData(from: url)
                    guard !Task.isCancelled, let self else { return }
                    self.imageTasks.removeValue(forKey: address)
                    if self.imageCache.count < 6, let data, let thumbnail = Self.thumbnail(from: data) {
                        self.imageCache[address] = NSImage(cgImage: thumbnail, size: .zero)
                    }
                    self.coordinator?.restyle()
                }
            }
        }
        for match in Self.incompleteAttachmentPattern.matches(in: string, range: NSRange(location: 0, length: source.length))
        where storage.attribute(.markdownImageBlock, at: match.range.location, effectiveRange: nil) == nil {
            storage.addAttribute(.markdownImageBlock, value: true, range: match.range)
            storage.addAttribute(.markdownHidden, value: true, range: match.range)
        }
    }

    private func imageSize(_ image: NSImage, width: CGFloat?) -> NSSize {
        let available = (textContainer?.size.width ?? 0)
        let limit = available > 1 ? available : 740
        let ratio = image.size.width / max(image.size.height, 1)
        let desired = width ?? min(image.size.width, 320 * ratio)
        let fitted = min(limit, max(48, desired))
        return NSSize(width: fitted, height: fitted / max(0.01, ratio))
    }

    private static func thumbnail(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1000,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    }

    /// Bound both network bytes and decoded image size; failed images keep their editable link.
    nonisolated private static func imageData(from url: URL) async -> Data? {
        do {
            if url.isFileURL {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                return data.count <= 6 * 1024 * 1024 ? data : nil
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            defer { bytes.task.cancel() }
            let limit = 6 * 1024 * 1024
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  response.expectedContentLength <= limit,
                  response.mimeType?.hasPrefix("image/") == true else { return nil }
            var data = Data()
            for try await byte in bytes {
                if Task.isCancelled || data.count >= limit { return nil }
                data.append(byte)
            }
            return data
        } catch { return nil }
    }

    private var imageInsertionRange: NSRange?

    private func closeImagePicker() {
        closeMenu(.image)
        imageInsertionRange = nil
    }

    private func showImagePicker(replacing range: NSRange) {
        guard let anchor = blockAnchor(at: range.location) else { return }
        imageInsertionRange = range
        let content = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Attach a file").font(.headline)
                Spacer()
                Button { [weak self] in self?.closeImagePicker() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .background { NoteMenuCursor(cursor: .pointingHand) }
                    .accessibilityLabel("Close attachment chooser")
            }
            HStack {
                Button { [weak self] in self?.chooseAttachment(replacing: self?.imageInsertionRange) } label: {
                    Label("Choose file", systemImage: "paperclip")
                }
                .glassButton()
                Button { [weak self] in
                    guard let self, let range = imageInsertionRange else { return }
                    closeImagePicker()
                    if pasteAttachment(replacing: range) != true { NSSound.beep() }
                } label: {
                    Label("Paste", systemImage: "clipboard")
                }
                .glassButton()
            }
            .background { NoteMenuCursor(cursor: .pointingHand) }
        }
        .padding(12)
        .background { NoteMenuCursor(cursor: .arrow) }
        .contentShape(Rectangle())
        showMenu(.image, content: content, at: anchor, size: NSSize(width: 240, height: 74))
    }

    func chooseAttachment(replacing selection: NSRange? = nil) {
        guard isEditable, let window else { return }
        let range = selection ?? selectedRange()
        closeImagePicker()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.clipboardImageFormats + [.pdf, .plainText]
        panel.message = "Choose an image, PDF or UTF-8 text file up to 10 MiB."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            if !self.insertAttachment(url, replacing: range) { self.attachmentError() }
        }
    }

    private func attachmentError() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Couldn’t attach this file"
        alert.informativeText = "Choose a nonempty image, PDF or UTF-8 text file up to 10 MiB. Use a short filename without colons or backslashes."
        alert.beginSheetModal(for: window)
    }

    private var imageDropPosition: Int? {
        didSet { if imageDropPosition != oldValue { needsDisplay = true } }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isEditable, onAttach != nil, Self.droppedAttachmentURL(from: sender.draggingPasteboard) != nil else {
            imageDropPosition = nil
            return []
        }
        let point = convert(sender.draggingLocation, from: nil)
        let source = string as NSString
        let index = min(characterIndexForInsertion(at: point), source.length)
        if let code = codeBlockRange(at: index) {
            imageDropPosition = NSMaxRange(code)
        } else if index == source.length {
            imageDropPosition = index
        } else {
            let paragraph = source.paragraphRange(for: NSRange(location: index, length: 0))
            let row = blockAnchor(at: paragraph.location)
            let lineHeight = MarkdownStyler.bodyFont.boundingRectForFont.height
            imageDropPosition = point.y < (row?.minY ?? point.y) - lineHeight / 2
                ? paragraph.location : NSMaxRange(paragraph)
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { imageDropPosition = nil }
    override func draggingEnded(_ sender: NSDraggingInfo) { imageDropPosition = nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { imageDropPosition = nil }
        guard let url = Self.droppedAttachmentURL(from: sender.draggingPasteboard),
              let index = imageDropPosition else { return false }
        closeImagePicker()
        let inserted = insertAttachment(url, replacing: NSRange(location: index, length: 0))
        if !inserted { attachmentError() }
        return inserted
    }

    private func insertAttachment(_ url: URL, replacing selection: NSRange) -> Bool {
        let name = url.lastPathComponent
        guard isEditable, let onAttach, NSMaxRange(selection) <= string.utf16.count,
              name.unicodeScalars.count <= 180, !name.contains(":"), !name.contains("\\"),
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey]),
              info.isRegularFile == true, let size = info.fileSize, (1...10 * 1024 * 1024).contains(size),
              let type = info.contentType, let data = try? Data(contentsOf: url), data.count == size
        else { return false }
        if Self.clipboardImageFormats.contains(type) {
            return insertImage(data, name: url.lastPathComponent, replacing: selection)
        }
        let mime: String
        if type == .pdf, data.starts(with: "%PDF-".utf8), data.range(of: Data("%%EOF".utf8)) != nil {
            mime = "application/pdf"
        } else if type.conforms(to: .plainText), !data.contains(0), String(data: data, encoding: .utf8) != nil {
            mime = "text/plain"
        } else { return false }
        guard let address = onAttach(data, name, mime) else { return false }
        insertAttachmentReference(name: name, address: address, replacing: selection)
        return true
    }

    override func paste(_ sender: Any?) {
        switch pasteAttachment(from: .general, replacing: selectedRange()) {
        case true?: break
        case false?: attachmentError()
        case nil: super.paste(sender)
        }
    }

    private static let clipboardImageFormats: [UTType] = [.png, .jpeg, .gif, .webP, .heic, .heif, .tiff]

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        let standard = super.readablePasteboardTypes
        guard isEditable, onAttach != nil else { return standard }
        return [.fileURL] + Self.clipboardImageFormats.map { .init($0.identifier) } + standard
    }

    private func pasteAttachment(from board: NSPasteboard = .general, replacing selection: NSRange) -> Bool? {
        guard isEditable, onAttach != nil else { return nil }
        if let url = Self.droppedAttachmentURL(from: board) {
            return insertAttachment(url, replacing: selection)
        }
        for format in Self.clipboardImageFormats {
            if let data = board.data(forType: .init(format.identifier)) {
                let name = "Pasted image." + (format.preferredFilenameExtension ?? "image")
                return insertImage(data, name: name, replacing: selection)
            }
        }
        return nil
    }

    private func insertImage(_ data: Data, name: String, replacing selection: NSRange) -> Bool {
        guard isEditable, let onAttach, NSMaxRange(selection) <= (string as NSString).length,
              data.count <= 10 * 1024 * 1024,
              let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 20_000, height <= 20_000,
              width.multipliedReportingOverflow(by: height).overflow == false,
              width * height <= 100_000_000,
              Self.thumbnail(from: data) != nil,
              let mime = CGImageSourceGetType(imageSource).flatMap({ UTType($0 as String)?.preferredMIMEType }),
              let address = onAttach(data, name, mime)
        else { return false }
        insertAttachmentReference(name: (name as NSString).deletingPathExtension, address: address, replacing: selection)
        return true
    }

    private func insertAttachmentReference(name: String, address: String, replacing selection: NSRange) {
        let label = name.components(separatedBy: .newlines).joined()
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
        let source = string as NSString
        let before = selection.location > 0 ? source.substring(with: NSRange(location: selection.location - 1, length: 1)) : "\n"
        let afterLocation = NSMaxRange(selection)
        let after = afterLocation < source.length ? source.substring(with: NSRange(location: afterLocation, length: 1)) : ""
        let insertion = "\(before == "\n" ? "" : "\n")![\(label)](\(address))\(after == "\n" ? "" : "\n")"
        let start = selection.location
        insertText(insertion, replacementRange: selection)
        setSelectedRange(NSRange(location: start + (insertion as NSString).length, length: 0))
    }

    private static func droppedAttachmentURL(from pasteboard: NSPasteboard) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              let url = urls.first, let type = UTType(filenameExtension: url.pathExtension),
              Self.clipboardImageFormats.contains(type) || type == .pdf || type.conforms(to: .plainText) else { return nil }
        return url
    }

    #if TEST_TOOLS
    func pasteAttachmentForTesting(from board: NSPasteboard) -> Bool {
        pasteAttachment(from: board, replacing: selectedRange()) == true
    }

    func checkDocumentForTesting(_ expected: Data) async {
        guard let panel = filePanels.first, let window, let menuPresentation,
              let event = NSEvent.mouseEvent(with: .leftMouseDown,
                  location: convert(NSPoint(x: panel.rect.midX, y: panel.rect.midY), to: nil),
                  modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        else { preconditionFailure("Missing inline document") }
        mouseDown(with: event)
        guard let url = menuPresentation.previewURL else { preconditionFailure("Missing preview URL") }
        precondition((try? Data(contentsOf: url)) == expected)
        try? await Task.sleep(for: .milliseconds(500))
        precondition(NSApp.windows.contains { $0.isVisible && $0.className.contains("QLPreview") }, "Quick Look did not open")
        menuPresentation.closePreview()
        try? await Task.sleep(for: .milliseconds(450))
        window.makeKeyAndOrderFront(nil)
        precondition(!FileManager.default.fileExists(atPath: url.path))
    }

    var imagePreviewCountForTesting: Int { imagePanels.count }
    var blockMenuShownForTesting: Bool { presentedMenuKind == .blocks }

    func doubleClickImageForTesting() {
        guard let window, let panel = imagePanels.first,
              let click = NSEvent.mouseEvent(with: .leftMouseDown,
                  location: convert(NSPoint(x: panel.rect.midX, y: panel.rect.midY), to: nil),
                  modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                  context: nil, eventNumber: 0, clickCount: 2, pressure: 1)
        else { preconditionFailure("No image to open") }
        NSApp.postEvent(click, atStart: false)
    }
    #endif

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEditable, isFocused, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "b": applyFormat(.bold, to: selectedRange())
        case "i": applyFormat(.italic, to: selectedRange())
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// The code blocks on screen: their panels and the code a copy button copies.
    private var codeBlocks: [(panel: NSRect, code: String)] = []
    private var copiedBlock: Int?

    private func copyButtonRect(for panel: NSRect) -> NSRect {
        NSRect(x: panel.maxX - 28, y: panel.minY + 6, width: 20, height: 20)
    }

    /// Each code block is one rounded panel across the editor's width, behind its text.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        codeBlocks = []
        imagePanels = []
        filePanels = []
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return }
        let text = storage.string as NSString
        storage.enumerateAttribute(.markdownDocument, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let address = value as? String, let file = documents[address] else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let panel = NSRect(x: textContainerOrigin.x + 1, y: line.minY + textContainerOrigin.y + 6,
                               width: min(390, max(0, line.width - 2)), height: NoteDocument.height)
            filePanels.append((panel, file))
            file.draw(in: panel, tint: checklistColor)
            if selectedImage?.location == range.location {
                checklistColor.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: panel, xRadius: 9, yRadius: 9).fill()
            }
        }
        storage.enumerateAttribute(.markdownImage, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let image = value as? NSImage else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let width = storage.attribute(.markdownImageWidth, at: range.location, effectiveRange: nil) as? CGFloat
            let size = imageSize(image, width: width)
            let panel = NSRect(origin: NSPoint(x: textContainerOrigin.x, y: line.minY + textContainerOrigin.y + 6), size: size)
            imagePanels.append((panel, image, text.paragraphRange(for: range)))
        }
        for panel in imagePanels {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: panel.rect, xRadius: 8, yRadius: 8).addClip()
            panel.image.draw(in: panel.rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if selectedImage?.location == panel.block.location {
                checklistColor.withAlphaComponent(0.28).setFill()
                NSBezierPath(rect: panel.rect).fill()
            }
            let opacity = isEditable ? handleOpacity(at: panel.block.location) : 0
            if opacity > 0 {
                for edge in [-1, 1] {
                    let handle = resizeHandle(in: panel.rect, edge: edge)
                    let shape = NSBezierPath(roundedRect: handle, xRadius: 4, yRadius: 4)
                    NSColor.black.withAlphaComponent(0.62 * opacity).setFill()
                    shape.fill()
                    NSColor.white.withAlphaComponent(opacity).setStroke()
                    shape.lineWidth = 1.5
                    shape.stroke()
                }
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        storage.enumerateAttribute(.markdownChecklist, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let checked = value as? Bool else { return }
            let rect = checklistRect(at: range.location, layout: layout, container: container)
            let progress = checklistProgress(at: range.location, checked: checked)
            let circle = NSBezierPath(ovalIn: rect)
            NSColor.secondaryLabelColor.withAlphaComponent(1 - progress).setStroke()
            circle.lineWidth = 1.4
            circle.stroke()
            if progress > 0 {
                checklistColor.withAlphaComponent(progress).setFill()
                circle.fill()
                let check = NSBezierPath()
                check.lineWidth = 1.6
                check.lineCapStyle = .round
                let start = NSPoint(x: rect.minX + 4, y: rect.midY)
                let bend = NSPoint(x: rect.midX - 1, y: rect.midY + 3)
                let end = NSPoint(x: rect.maxX - 4, y: rect.midY - 3)
                func interpolate(_ a: NSPoint, _ b: NSPoint, _ t: CGFloat) -> NSPoint {
                    NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                }
                check.move(to: start)
                check.line(to: interpolate(start, bend, min(1, progress / 0.4)))
                if progress > 0.4 { check.line(to: interpolate(bend, end, (progress - 0.4) / 0.6)) }
                let rgb = checklistColor.usingColorSpace(.deviceRGB)
                let luminance = rgb.map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent } ?? 0
                (luminance > 0.66 ? NSColor.black : NSColor.white).setStroke()
                check.stroke()
            }
        }
        storage.enumerateAttribute(.markdownLink, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                .insetBy(dx: -5, dy: -2)
            checklistColor.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        }
        storage.enumerateAttribute(.markdownRule, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            var rowGlyphs = NSRange()
            let row = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &rowGlyphs)
            var above = row.minY
            var below = row.maxY
            // TextKit puts paragraph gaps on the surrounding rows and includes line spacing in the preceding used rect.
            if rowGlyphs.location > 0 {
                var previousGlyphs = NSRange()
                let previous = layout.lineFragmentUsedRect(forGlyphAt: rowGlyphs.location - 1,
                                                           effectiveRange: &previousGlyphs)
                let first = layout.characterIndexForGlyph(at: previousGlyphs.location)
                let style = storage.attribute(.paragraphStyle, at: first, effectiveRange: nil) as? NSParagraphStyle
                above = previous.maxY - (style?.lineSpacing ?? 0)
            }
            if NSMaxRange(rowGlyphs) < layout.numberOfGlyphs {
                below = layout.lineFragmentUsedRect(forGlyphAt: NSMaxRange(rowGlyphs), effectiveRange: nil).minY
            }
            let y = ((above + below) / 2).clamped(to: row.minY...row.maxY) + textContainerOrigin.y
            let selected = isEditable && NSIntersectionRange(selectedRange(), range).length > 0
            (selected ? checklistColor : NSColor.separatorColor).setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1
            path.move(to: NSPoint(x: textContainerOrigin.x, y: y))
            path.line(to: NSPoint(x: textContainerOrigin.x + container.size.width, y: y))
            path.stroke()
        }
        storage.enumerateAttribute(.markdownInlineCode, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, line, _ in
                let part = NSIntersectionRange(line, glyphs)
                guard part.length > 0 else { return }
                let chip = layout.boundingRect(forGlyphRange: part, in: container)
                    .offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
                    .insetBy(dx: -4, dy: 1)
                NSColor.secondaryLabelColor.withAlphaComponent(0.13).setFill()
                NSBezierPath(roundedRect: chip, xRadius: 4, yRadius: 4).fill()
            }
        }
        storage.enumerateAttribute(.markdownQuote, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let first = layout.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = layout.lineFragmentUsedRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let padding = MarkdownStyler.quotePadding
            let panel = NSRect(x: textContainerOrigin.x, y: textContainerOrigin.y + first.minY - padding,
                               width: container.size.width, height: last.maxY - first.minY + 2 * padding)
            checklistColor.setFill()
            NSBezierPath(rect: NSRect(x: panel.minX, y: panel.minY, width: 3, height: panel.height)).fill()
        }
        // A block's lines are separate runs (the newlines between them carry no attribute): join them.
        var ranges: [(block: Int, range: NSRange)] = []
        storage.enumerateAttribute(.markdownCodeBlock, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let block = value as? Int else { return }
            if let last = ranges.last, last.block == block {
                ranges[ranges.count - 1].range = NSUnionRange(last.range, range)
            } else {
                ranges.append((block, range))
            }
        }
        for (_, range) in ranges {
            let opening = text.paragraphRange(for: NSRange(location: range.location, length: 0))
            let closing = text.paragraphRange(for: NSRange(location: NSMaxRange(range) - 1, length: 0))
            let bodyStart = NSMaxRange(opening)
            let hasClosingFence = closing.location > opening.location &&
                storage.attribute(.markdownFence, at: closing.location, effectiveRange: nil) != nil
            let bodyEnd = hasClosingFence ? closing.location : NSMaxRange(range)
            let body = bodyEnd > bodyStart ? NSRange(location: bodyStart, length: bodyEnd - bodyStart) : opening
            let glyphs = layout.glyphRange(forCharacterRange: body, actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            let first = layout.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = layout.lineFragmentUsedRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let panel = NSRect(x: textContainerOrigin.x, y: textContainerOrigin.y + first.minY - 10,
                               width: container.size.width, height: last.maxY - first.minY + 20)
            NSColor.secondaryLabelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: panel, xRadius: 8, yRadius: 8).fill()
            // The code: the block's lines without its fence lines.
            var lines = text.substring(with: range).components(separatedBy: "\n")
            if lines.first?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true { lines.removeFirst() }
            while let last = lines.last, last.isEmpty || last.trimmingCharacters(in: .whitespaces).hasPrefix("```") { lines.removeLast() }
            codeBlocks.append((panel, lines.joined(separator: "\n")))
        }
        window?.invalidateCursorRects(for: self)
    }

    private func drawBlockPlaceholder() {
        guard imageDropPosition == nil, isEditable, isFocused, !placeholder.isEmpty, selectedRange().length == 0 else { return }
        let source = string as NSString
        let caret = selectedRange()
        let paragraph = source.paragraphRange(for: caret)
        let probe = min(paragraph.location, source.length - 1)
        if probe >= 0, textStorage?.attribute(.markdownCodeBlock, at: probe, effectiveRange: nil) != nil { return }
        let line = source.substring(with: paragraph)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let headings: [String: CGFloat] = ["#": 22, "##": 18, "###": 16]
        let headingSize = headings[line]
        guard line.isEmpty || headingSize != nil else { return }
        if headingSize != nil {
            let raw = source.substring(with: paragraph).trimmingCharacters(in: .newlines)
            guard raw.last?.isWhitespace == true, caret.location == paragraph.location + (raw as NSString).length else { return }
        }
        guard let layout = layoutManager, let container = textContainer else { return }
        layout.ensureLayout(for: container)
        let font = headingSize.map { NSFont.systemFont(ofSize: $0, weight: .semibold) } ?? MarkdownStyler.bodyFont
        let fragment: NSRect
        var baseline = layout.defaultBaselineOffset(for: font)
        if headingSize != nil {
            let glyph = layout.glyphIndexForCharacter(at: caret.location - 1)
            var glyphRange = NSRange()
            fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphRange)
            let characters = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            guard characters.location >= paragraph.location else { return }
            baseline = layout.location(forGlyphAt: glyph).y
        } else if paragraph.location < source.length {
            let glyph = layout.glyphIndexForCharacter(at: paragraph.location)
            fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        } else {
            fragment = layout.extraLineFragmentRect
        }
        let x: CGFloat
        if headingSize != nil {
            x = textContainerOrigin.x + fragment.minX
        } else if let window {
            let caretRect = firstRect(forCharacterRange: caret, actualRange: nil)
            let localCaret = convert(window.convertFromScreen(caretRect), from: nil)
            x = max(textContainerOrigin.x + fragment.minX, localCaret.maxX) + 3
        } else {
            x = textContainerOrigin.x + fragment.minX + 3
        }
        let origin = NSPoint(x: x,
                             y: textContainerOrigin.y + fragment.minY + baseline - font.ascender)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.placeholderTextColor,
        ]
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: fragment.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)).addClip()
        ((headingSize != nil ? "Heading" : placeholder) as NSString).draw(at: origin, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()

    }

    fileprivate static func blockPrefix(in line: String) -> NSRange? {
        if let checklist = MarkdownStyler.checklist.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
            return checklist.range
        }
        guard let marker = line.range(of: #"^(?:#{1,6}[ \t]+|>+[ \t]*)"#, options: .regularExpression)
        else { return nil }
        return NSRange(marker, in: line)
    }

    private func divider(at position: Int) -> NSRange? {
        guard let storage = textStorage, position >= 0, position < storage.length,
              storage.attribute(.markdownRule, at: position, effectiveRange: nil) != nil else { return nil }
        return (storage.string as NSString).paragraphRange(for: NSRange(location: position, length: 0))
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let replacementString, let storage = textStorage,
           undoManager?.isUndoing != true, undoManager?.isRedoing != true {
            let source = storage.string as NSString
            let start = max(0, affectedCharRange.location - 1)
            let end = min(source.length, NSMaxRange(affectedCharRange) + 1)
            var allowed = true
            storage.enumerateAttribute(.markdownFormatMarker, in: NSRange(location: start, length: end - start)) { value, hit, stop in
                guard let marker = value as? InlineFormatSpan else { return }
                let changeStart = affectedCharRange.location
                let changeEnd = NSMaxRange(affectedCharRange)
                let delimiter = NSLocationInRange(hit.location, marker.opening) ? marker.opening : marker.closing
                if affectedCharRange.length == 0 {
                    allowed = !(changeStart > delimiter.location && changeStart < NSMaxRange(delimiter))
                } else if NSIntersectionRange(affectedCharRange, delimiter).length > 0 {
                    allowed = changeStart <= marker.opening.location && changeEnd >= NSMaxRange(marker.closing)
                }
                if !allowed { stop.pointee = true }
            }
            if !allowed { return false }
            storage.enumerateAttribute(.markdownRule, in: NSRange(location: start, length: end - start)) { rule, hit, stop in
                guard rule != nil, let paragraph = divider(at: hit.location) else { return }
                var separator = NSRange()
                _ = storage.attribute(.markdownRule, at: hit.location, longestEffectiveRange: &separator, in: paragraph)
                let changeStart = affectedCharRange.location
                let changeEnd = NSMaxRange(affectedCharRange)
                let ruleEnd = NSMaxRange(separator)
                if affectedCharRange.length == 0 {
                    if changeStart == separator.location { allowed = replacementString.last?.isNewline == true }
                    else if changeStart == ruleEnd { allowed = replacementString.first?.isNewline == true }
                    else if NSLocationInRange(changeStart, separator) { allowed = false }
                } else if changeStart <= separator.location && changeEnd >= ruleEnd {
                    return
                } else if NSIntersectionRange(affectedCharRange, separator).length > 0 {
                    allowed = false
                } else if changeEnd == separator.location {
                    allowed = replacementString.last?.isNewline == true
                } else if changeStart == ruleEnd && ruleEnd < NSMaxRange(paragraph) {
                    allowed = replacementString.first?.isNewline == true
                }
                if !allowed { stop.pointee = true }
            }
            if !allowed { return false }
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        let source = string as NSString
        if deleteInlineFormatting(selection, backward: true) { return }
        if selection.length == 0, selection.location > 0 {
            let previous = selection.location - 1
            if let block = divider(at: previous) ?? divider(at: previous - 1),
               selection.location <= NSMaxRange(block) {
                insertText("", replacementRange: block)
                return
            }
        }
        if let block = selectedImage {
            selectedImage = nil
            if NSMaxRange(block) <= source.length,
               textStorage?.attribute(.markdownImageBlock, at: block.location, effectiveRange: nil) != nil {
                insertText("", replacementRange: block)
            }
            needsDisplay = true
            return
        }
        if selection.length == 0, selection.location > 0 {
            let previous = source.paragraphRange(for: NSRange(location: selection.location - 1, length: 0))
            if NSMaxRange(previous) == selection.location,
               textStorage?.attribute(.markdownImageBlock, at: previous.location, effectiveRange: nil) != nil {
                selectedImage = previous
                needsDisplay = true
                return
            }
        }
        let paragraph = source.paragraphRange(for: selection)
        let raw = source.substring(with: paragraph)
        if selection.length == 0, let block = emptyBlock(at: selection.location, paragraph: paragraph, raw: raw) {
            insertText("", replacementRange: block)
            return
        }
        guard selection.length == 0, let marker = Self.blockPrefix(in: raw),
              selection.location <= paragraph.location + marker.length,
              textStorage?.attribute(.markdownCodeBlock, at: paragraph.location, effectiveRange: nil) == nil
        else { super.deleteBackward(sender); return }

        guard paragraph.location > 0 else { return }
        let previous = source.paragraphRange(for: NSRange(location: paragraph.location - 1, length: 0))
        let previousText = source.substring(with: previous)
        if previousText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            insertText("", replacementRange: previous)
            let caret = NSRange(location: previous.location + marker.length, length: 0)
            if let layoutManager, let textContainer { layoutManager.ensureLayout(for: textContainer) }
            setSelectedRange(caret, affinity: .downstream, stillSelecting: false)
            scrollRangeToVisible(caret)
        } else if raw.hasPrefix(">"), previousText.hasPrefix(">") {
            let previousContent = previousText.trimmingCharacters(in: .newlines)
            let join = previous.location + (previousContent as NSString).length
            insertText("", replacementRange: NSRange(location: join, length: paragraph.location + marker.length - join))
            setSelectedRange(NSRange(location: join, length: 0))
        }
    }

    private func emptyBlock(at position: Int, paragraph: NSRange, raw: String) -> NSRange? {
        if let block = codeBlockRange(at: position),
           textStorage?.attribute(.markdownFence, at: position, effectiveRange: nil) == nil {
            let source = string as NSString
            let opening = source.paragraphRange(for: NSRange(location: block.location, length: 0))
            let closing = source.paragraphRange(for: NSRange(location: NSMaxRange(block) - 1, length: 0))
            if closing.location >= NSMaxRange(opening),
               textStorage?.attribute(.markdownFence, at: closing.location, effectiveRange: nil) as? Bool == false,
               source.substring(with: NSRange(location: NSMaxRange(opening), length: closing.location - NSMaxRange(opening)))
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return block
            }
            return nil
        }
        let marker = Self.blockPrefix(in: raw)
            ?? raw.range(of: #"^[ \t]*(?:[-*+]\s+\[[ xX]\]|[-*+]|\d+[.)])[ \t]*"#, options: .regularExpression).map { NSRange($0, in: raw) }
        guard let marker, marker.length > 0,
              (raw as NSString).substring(from: NSMaxRange(marker)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return paragraph
    }

    override func deleteForward(_ sender: Any?) {
        let selection = selectedRange()
        let source = string as NSString
        if deleteInlineFormatting(selection, backward: false) { return }
        let line = source.paragraphRange(for: selection)
        let nextStart = NSMaxRange(line)
        if selection.length == 0, selection.location < source.length,
           let block = divider(at: selection.location) ?? divider(at: selection.location + 1) {
            insertText("", replacementRange: block)
            return
        }
        if selection.length == 0, nextStart < source.length {
            let next = source.paragraphRange(for: NSRange(location: nextStart, length: 0))
            let raw = source.substring(with: next)
            let current = source.substring(with: line).trimmingCharacters(in: .newlines)
            if selection.location == line.location + (current as NSString).length,
               let marker = Self.blockPrefix(in: raw),
               textStorage?.attribute(.markdownCodeBlock, at: nextStart, effectiveRange: nil) == nil {
                if current.hasPrefix(">"), raw.hasPrefix(">") {
                    insertText("", replacementRange: NSRange(location: selection.location,
                                                           length: nextStart + marker.length - selection.location))
                }
                return
            }
        }
        super.deleteForward(sender)
    }

    /// Delete visible text across a formatting boundary without leaving half of the stored markup.
    private func deleteInlineFormatting(_ selection: NSRange, backward: Bool) -> Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        let source = storage.string as NSString
        var target = selection
        var skippedMarkup = false
        if target.length == 0 {
            var character = selection.location - (backward ? 1 : 0)
            while character >= 0, character < storage.length {
                var boundary = NSRange()
                guard storage.attribute(.markdownFormatMarker, at: character, effectiveRange: &boundary) != nil else { break }
                skippedMarkup = true
                character = backward ? boundary.location - 1 : NSMaxRange(boundary)
            }
            guard character >= 0, character < storage.length else { return skippedMarkup }
            target = source.rangeOfComposedCharacterSequence(at: character)
        }
        let search = source.paragraphRange(for: target)
        let removals = NSMutableIndexSet(indexesIn: target)
        var removesMarkup = false
        storage.enumerateAttribute(.markdownFormatMarker, in: search) { value, _, _ in
            guard let marker = value as? InlineFormatSpan,
                  NSIntersectionRange(target, marker.opening).length > 0
                    || NSIntersectionRange(target, marker.closing).length > 0
                    || (target.location <= NSMaxRange(marker.opening) && NSMaxRange(target) >= marker.closing.location)
            else { return }
            removesMarkup = true
            removals.add(in: marker.opening)
            removals.add(in: marker.closing)
        }
        guard removesMarkup || skippedMarkup else { return false }
        let changed = NSRange(location: removals.firstIndex, length: removals.lastIndex - removals.firstIndex + 1)
        let replacement = NSMutableString(string: source.substring(with: changed))
        removals.enumerateRanges(options: .reverse) { removed, _ in
            replacement.deleteCharacters(in: NSRange(location: removed.location - changed.location, length: removed.length))
        }
        let originalPrefix = NSRange(location: changed.location, length: target.location - changed.location)
        let caret = target.location - removals.countOfIndexes(in: originalPrefix)
        replaceKeepingSelection(replacement as String, range: changed, selection: NSRange(location: caret, length: 0))
        return true
    }

    private func codeBlockRange(at index: Int) -> NSRange? {
        guard let storage = textStorage, index < storage.length else { return nil }
        var range = NSRange()
        guard storage.attribute(.markdownCodeBlock, at: index, longestEffectiveRange: &range,
                                in: NSRange(location: 0, length: storage.length)) != nil else { return nil }
        return range
    }

    override func insertNewline(_ sender: Any?) { insertBlockBreak(shifted: false) }

    private func insertBlockBreak(shifted: Bool) {
        let selection = selectedRange()
        guard selection.length == 0 else { super.insertNewline(nil); return }
        let source = string as NSString
        if let code = codeBlockRange(at: selection.location) {
            if shifted {
                let end = NSMaxRange(code)
                let needsLine = end == source.length && end > 0 &&
                    !CharacterSet.newlines.contains(UnicodeScalar(source.character(at: end - 1)) ?? " ")
                if needsLine { insertText("\n", replacementRange: NSRange(location: end, length: 0)) }
                let caret = NSRange(location: end + (needsLine ? 1 : 0), length: 0)
                setSelectedRange(caret)
                scrollRangeToVisible(caret)
            } else {
                super.insertNewline(nil)
            }
            return
        }
        let paragraph = source.paragraphRange(for: selection)
        let prefix = source.substring(with: NSRange(location: paragraph.location, length: selection.location - paragraph.location))
        let currentLine = source.substring(with: paragraph).trimmingCharacters(in: .newlines)
        if currentLine.hasPrefix(">"), let marker = Self.blockPrefix(in: currentLine) {
            if shifted {
                insertText("\n> ", replacementRange: selection)
            } else if (currentLine as NSString).substring(from: marker.length).isEmpty {
                insertText("", replacementRange: NSRange(location: paragraph.location, length: (currentLine as NSString).length))
            } else {
                // Leave the entire contiguous quote, even when the caret is on an earlier line.
                var end = NSMaxRange(paragraph)
                while end < source.length {
                    let next = source.paragraphRange(for: NSRange(location: end, length: 0))
                    guard source.substring(with: next).hasPrefix(">") else { break }
                    end = NSMaxRange(next)
                }
                let terminated = end > 0 && source.character(at: end - 1) == 10
                let insertion = NSRange(location: end, length: 0)
                if !terminated || end < source.length { insertText("\n", replacementRange: insertion) }
                let caret = NSRange(location: end + (terminated ? 0 : 1), length: 0)
                setSelectedRange(caret)
                scrollRangeToVisible(caret)
            }
            return
        }
        if shifted { super.insertNewline(nil); return }
        let pattern = #"^(\s*)(?:([-*+])\s+(\[[ xX]\][ \t]*)?|(\d+)([.)])\s+)"#
        let regex = try! NSRegularExpression(pattern: pattern)
        guard let match = regex.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) else {
            super.insertNewline(nil); return
        }
        let ns = prefix as NSString
        if ns.substring(from: match.range.length).trimmingCharacters(in: .whitespaces).isEmpty {
            insertText("", replacementRange: NSRange(location: paragraph.location, length: match.range.length))
            return
        }
        let indent = ns.substring(with: match.range(at: 1))
        let marker: String
        if match.range(at: 4).location != NSNotFound {
            marker = "\((Int(ns.substring(with: match.range(at: 4))) ?? 0) + 1)\(ns.substring(with: match.range(at: 5))) "
        } else {
            marker = ns.substring(with: match.range(at: 2)) + (match.range(at: 3).location != NSNotFound ? " [ ] " : " ")
        }
        insertText("\n" + indent + marker, replacementRange: selection)
    }

    private struct DecorationAnimation {
        let start: CGFloat
        let end: CGFloat
        let time: TimeInterval

        func value(duration: TimeInterval) -> CGFloat {
            let fraction = CGFloat(min(1, (ProcessInfo.processInfo.systemUptime - time) / duration))
            let eased = fraction * fraction * (3 - 2 * fraction)
            return start + (end - start) * eased
        }
    }

    private var checklistAnimations: [Int: DecorationAnimation] = [:]
    private var handleAnimations: [Int: DecorationAnimation] = [:]
    private var decorationRedraw: Task<Void, Never>?

    private func checklistProgress(at marker: Int, checked: Bool) -> CGFloat {
        checklistAnimations[marker]?.value(duration: 0.22) ?? (checked ? 1 : 0)
    }

    private func animateChecklist(at marker: Int, checked: Bool) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        checklistAnimations[marker] = DecorationAnimation(
            start: checklistProgress(at: marker, checked: checked), end: checked ? 0 : 1,
            time: ProcessInfo.processInfo.systemUptime
        )
        redrawDecorations()
    }

    private func handleOpacity(at block: Int) -> CGFloat {
        if imageResize?.block.location == block { return 1 }
        return handleAnimations[block]?.value(duration: 0.16) ?? (hoveredImage == block ? 1 : 0)
    }

    private func hoverImage(_ block: Int?) {
        guard hoveredImage != block else { return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let now = ProcessInfo.processInfo.systemUptime
            if let old = hoveredImage {
                handleAnimations[old] = DecorationAnimation(start: handleOpacity(at: old), end: 0, time: now)
            }
            if let block {
                handleAnimations[block] = DecorationAnimation(start: handleOpacity(at: block), end: 1, time: now)
            }
            redrawDecorations()
        }
        hoveredImage = block
        needsDisplay = true
    }

    private func redrawDecorations() {
        guard decorationRedraw == nil else { return }
        decorationRedraw = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.checklistAnimations = self.checklistAnimations.filter { now - $0.value.time < 0.22 }
                self.handleAnimations = self.handleAnimations.filter { now - $0.value.time < 0.16 }
                self.needsDisplay = true
                if self.checklistAnimations.isEmpty && self.handleAnimations.isEmpty {
                    self.decorationRedraw = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func drawChecklistStrikes() {
        guard let storage = textStorage, let layout = layoutManager, let container = textContainer,
              storage.length > 0 else { return }
        storage.enumerateAttribute(.markdownChecklistText, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let marker = value as? Int,
                  let checked = storage.attribute(.markdownChecklist, at: marker, effectiveRange: nil) as? Bool
            else { return }
            let progress = checklistProgress(at: marker, checked: checked)
            guard progress > 0 else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rects: [NSRect] = []
            layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, line, _ in
                let intersection = NSIntersectionRange(line, glyphs)
                if intersection.length > 0 {
                    rects.append(layout.boundingRect(forGlyphRange: intersection, in: container))
                }
            }
            var remaining = rects.reduce(0) { $0 + $1.width } * progress
            NSColor.secondaryLabelColor.setStroke()
            for rect in rects where remaining > 0 {
                let frame = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                let stroke = NSBezierPath()
                stroke.lineWidth = 1
                stroke.move(to: NSPoint(x: frame.minX, y: frame.midY))
                stroke.line(to: NSPoint(x: frame.minX + min(remaining, frame.width), y: frame.midY))
                stroke.stroke()
                remaining -= frame.width
            }
        }
    }

    private func checklistRect(at character: Int, layout: NSLayoutManager, container: NSTextContainer) -> NSRect {
        let glyph = layout.glyphIndexForCharacter(at: character)
        let row = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let location = layout.location(forGlyphAt: glyph)
        return NSRect(x: row.minX + location.x + textContainerOrigin.x,
                      y: row.midY + textContainerOrigin.y - 8, width: 16, height: 16)
    }

    private func resizeHandle(in rect: NSRect, edge: Int) -> NSRect {
        let height = min(36, max(8, rect.height - 8))
        return NSRect(x: edge < 0 ? rect.minX + 6 : rect.maxX - 12, y: rect.midY - height / 2, width: 6, height: height)
    }

    private func selectImage(_ block: NSRange?) {
        guard selectedImage != block else { return }
        selectedImage = block
        needsDisplay = true
    }

    private func keepViewport(resizingDocument: Bool = false, _ change: () -> Void) {
        let scroll = enclosingScrollView
        let origin = scroll?.contentView.bounds.origin
        preservingViewport = true
        defer { preservingViewport = false }
        change()
        guard let scroll, let origin, let layout = layoutManager, let container = textContainer else { return }
        layout.ensureLayout(for: container)
        if resizingDocument {
            let height = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY) + textContainerInset.height * 2
            setFrameSize(NSSize(width: frame.width, height: max(ceil(height), scroll.contentSize.height)))
        }
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        if !preservingViewport { super.scrollRangeToVisible(range) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard var resize = imageResize else { super.mouseDragged(with: event); return }
        let x = convert(event.locationInWindow, from: nil).x
        resize.width = min(max(48, textContainer?.size.width ?? 740), max(48, resize.initialWidth + (x - resize.startX) * resize.direction))
        keepViewport(resizingDocument: true) {
            imageResize = resize
            coordinator?.restyle()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let resize = imageResize else {
            super.mouseUp(with: event)
            updateFormattingToolbar()
            return
        }
        imageResize = nil
        let source = string as NSString
        let raw = source.substring(with: resize.block).trimmingCharacters(in: .newlines)
        let scope = NSRange(location: 0, length: raw.utf16.count)
        guard let match = Self.imagePattern.firstMatch(in: raw, range: scope) else { return }
        let labelRange = match.range(at: 1)
        let label = (raw as NSString).substring(with: labelRange)
        let plainLabel = Self.imageWidthPattern.stringByReplacingMatches(in: label, range: NSRange(location: 0, length: label.utf16.count), withTemplate: "")
        let selection = selectedRange()
        let replacement = plainLabel + "|width=\(Int(resize.width.rounded()))"
        keepViewport(resizingDocument: true) {
            let shift = replacement.utf16.count - labelRange.length
            insertText(replacement, replacementRange: NSRange(location: resize.block.location + labelRange.location, length: labelRange.length))
            let caret = selection.location >= NSMaxRange(resize.block) ? selection.location + shift : selection.location
            setSelectedRange(NSRange(location: max(0, min(caret, (string as NSString).length)), length: 0))
            if selectedImage?.location == resize.block.location {
                selectImage(NSRange(location: resize.block.location, length: resize.block.length + shift))
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        closeFormattingToolbar()
        let point = convert(event.locationInWindow, from: nil)
        updatePointer(at: point)
        if let panel = filePanels.first(where: { $0.rect.contains(point) }), let window {
            guard let file = attachment(panel.document.id) else { NSSound.beep(); return }
            if point.x >= panel.rect.maxX - 42 {
                panel.document.save(file.data, in: window)
            } else {
                menuPresentation?.preview(panel.document, data: file.data)
            }
            return
        }
        if let image = imagePanels.first(where: { $0.rect.contains(point) }) {
            if event.clickCount == 2 {
                _ = openImage(at: point)
                return
            }
            if isEditable, let edge = [-1, 1].first(where: { resizeHandle(in: image.rect, edge: $0).insetBy(dx: -3, dy: -4).contains(point) }) {
                imageResize = (image.block, point.x, image.rect.width, CGFloat(edge), image.rect.width)
                NSCursor.resizeLeftRight.set()
                return
            }
            if isEditable {
                window?.makeFirstResponder(self)
                setSelectedRange(NSRange(location: NSMaxRange(image.block), length: 0))
            }
            selectImage(image.block)
            return
        }
        selectImage(nil)
        if let layout = layoutManager, let container = textContainer, !string.isEmpty {
            let location = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let glyph = layout.glyphIndex(for: location, in: container)
            let character = layout.characterIndexForGlyph(at: glyph)
            let source = string as NSString
            let line = source.paragraphRange(for: NSRange(location: min(character, source.length), length: 0))
            let raw = source.substring(with: line)
            if isEditable, divider(at: line.location) != nil,
               layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).contains(location) {
                window?.makeFirstResponder(self)
                setSelectedRange(NSRange(location: line.location, length: raw.trimmingCharacters(in: .newlines).utf16.count))
                return
            }
            for match in Self.linkPattern.matches(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)) {
                let labelRange = NSRange(location: line.location + match.range(at: 1).location, length: match.range(at: 1).length)
                let glyphs = layout.glyphRange(forCharacterRange: labelRange, actualCharacterRange: nil)
                let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                    .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                if rect.insetBy(dx: -5, dy: -3).contains(point) {
                    let link = (raw as NSString).substring(with: match.range(at: 2))
                    if link.hasPrefix("openboard-attachment://") || link.hasPrefix("openboard-pending://") {
                        guard let id = link.split(separator: "/").last, let file = attachment(String(id)) else { return }
                        if file.mimeType.hasPrefix("image/") {
                            menuPresentation?.zoomedImage = NSImage(data: file.data)
                        } else {
                            menuPresentation?.preview(NoteDocument(file), data: file.data)
                        }
                        return
                    }
                    if event.modifierFlags.contains(.command),
                       let url = URL(string: Self.normalizedLinkURL(link)) {
                        NSWorkspace.shared.open(url)
                        return
                    }
                    showLinkPopover(range: NSRange(location: line.location + match.range.location, length: match.range.length),
                                    url: link, anchor: rect)
                    return
                }
            }
            if isEditable || onChecklistToggle != nil,
               let match = MarkdownStyler.checklist.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                let box = NSRange(location: line.location + match.range(at: 3).location, length: 1)
                let marker = line.location + match.range(at: 2).location
                let rect = checklistRect(at: marker, layout: layout, container: container)
                if rect.insetBy(dx: -5, dy: -4).contains(point) {
                    let checked = source.substring(with: box) != " "
                    let replacement = checked ? " " : "x"
                    animateChecklist(at: marker, checked: checked)
                    if isEditable {
                        insertText(replacement, replacementRange: box)
                    } else {
                        onChecklistToggle?(source.replacingCharacters(in: box, with: replacement))
                    }
                    return
                }
            }
        }
        if let index = codeBlocks.firstIndex(where: { copyButtonRect(for: $0.panel).insetBy(dx: -4, dy: -4).contains(point) }) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(codeBlocks[index].code, forType: .string)
            copiedBlock = index
            needsDisplay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.copiedBlock = nil
                self?.needsDisplay = true
            }
            return
        }
        super.mouseDown(with: event)
        if isEditable { updateFormattingToolbar() }
    }

    override func copy(_ sender: Any?) {
        guard !isEditable, let storage = textStorage else {
            super.copy(sender)
            return
        }
        let selection = selectedRange()
        guard selection.length > 0 else { return }
        let source = storage.string as NSString
        var visible = ""
        storage.enumerateAttributes(in: selection) { attributes, range, _ in
            guard attributes[.markdownHidden] == nil else { return }
            if let checked = attributes[.markdownChecklist] as? Bool {
                visible += checked ? "☑ " : "☐ "
            } else if let symbol = attributes[.markdownSymbol] as? String {
                visible += symbol
            } else {
                visible += source.substring(with: range)
            }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(visible, forType: .string)
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        guard isEditable else { return }
        super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)
    }

    private var pointerTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
        pointerTracking = tracking
    }

    override func cursorUpdate(with event: NSEvent) {
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hoverImage(nil)
    }

    private func updatePointer(at point: NSPoint) {
        if let item = menuPresentation?.item,
           let content = window?.contentView, item.frame.contains(content.convert(point, from: self)) {
            if item.kind == .formatting { NSCursor.arrow.set() }
            if item.kind == .formatting || item.kind == .image { return }
        }
        let image = imagePanels.first(where: { $0.rect.contains(point) })
        if isEditable { hoverImage(image?.block.location) }
        if isEditable, let image,
           [-1, 1].contains(where: { resizeHandle(in: image.rect, edge: $0).insetBy(dx: -3, dy: -4).contains(point) }) {
            NSCursor.resizeLeftRight.set()
        }
        else if actionRects().contains(where: { $0.contains(point) }) { NSCursor.pointingHand.set() }
        else if image != nil { NSCursor.pointingHand.set() }
        else { NSCursor.iBeam.set() }
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .iBeam)
        for panel in imagePanels { addCursorRect(panel.rect, cursor: .pointingHand) }
        for rect in actionRects() { addCursorRect(rect, cursor: .pointingHand) }
    }

    private func actionRects() -> [NSRect] {
        var rects = codeBlocks.map { copyButtonRect(for: $0.panel).insetBy(dx: -4, dy: -4) }
        rects += filePanels.map(\.rect)
        guard let storage = textStorage, let layout = layoutManager, let container = textContainer,
              storage.length > 0 else { return rects }
        storage.enumerateAttribute(.markdownLink, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            rects.append(rect.insetBy(dx: -5, dy: -3))
        }
        return rects
    }

    private func indentSelection(outdent: Bool) {
        let selection = selectedRange()
        let source = string as NSString
        guard source.length > 0 else { insertText(outdent ? "" : "    ", replacementRange: selection); return }
        let caretOffset = selection.location
        let first = source.paragraphRange(for: NSRange(location: min(selection.location, source.length), length: 0))
        let lastLocation = selection.length == 0 ? selection.location : max(selection.location, NSMaxRange(selection) - 1)
        let last = source.paragraphRange(for: NSRange(location: min(lastLocation, source.length), length: 0))
        let block = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
        let lines = source.substring(with: block).components(separatedBy: "\n")
        let indented = lines.enumerated().map { index, line -> String in
            guard index < lines.count - 1 || !line.isEmpty else { return line }
            if outdent { return line.hasPrefix("    ") ? String(line.dropFirst(4)) : (line.hasPrefix("\t") ? String(line.dropFirst()) : line) }
            return "    " + line
        }
        let replacement = indented.joined(separator: "\n")
        let firstLine = lines.first ?? ""
        let firstIndented = indented.first ?? ""
        let indentChange = (firstIndented as NSString).length - (firstLine as NSString).length
        let isOrdered = Self.orderedMarker(in: firstLine) != nil
        let isCode = first.location < source.length &&
            textStorage?.attribute(.markdownCodeBlock, at: first.location, effectiveRange: nil) != nil

        if isOrdered, !isCode {
            var start = block.location
            var end = NSMaxRange(block)
            while start > 0 {
                let previous = source.paragraphRange(for: NSRange(location: start - 1, length: 0))
                guard Self.orderedMarker(in: source.substring(with: previous)) != nil else { break }
                start = previous.location
            }
            while end < source.length {
                let next = source.paragraphRange(for: NSRange(location: end, length: 0))
                guard Self.orderedMarker(in: source.substring(with: next)) != nil else { break }
                end = NSMaxRange(next)
            }
            let before = source.substring(with: NSRange(location: start, length: block.location - start))
            let after = source.substring(with: NSRange(location: NSMaxRange(block), length: end - NSMaxRange(block)))
            let combined = (before + replacement + after).components(separatedBy: "\n")
            let lineIndex = before.filter { $0 == "\n" }.count
            let normalized = Self.renumberedList(combined)
            let prefixLength = normalized.prefix(lineIndex).reduce(0) { $0 + ($1 as NSString).length + 1 }
            let digitChange = (normalized[lineIndex] as NSString).length - (combined[lineIndex] as NSString).length
            insertText(normalized.joined(separator: "\n"), replacementRange: NSRange(location: start, length: end - start))
            if selection.length == 0 {
                let offset = max(0, caretOffset - first.location + indentChange + digitChange)
                setSelectedRange(NSRange(location: start + prefixLength + min(offset, (normalized[lineIndex] as NSString).length), length: 0))
            } else {
                let length = normalized.dropFirst(lineIndex).prefix(lines.count).joined(separator: "\n").utf16.count
                setSelectedRange(NSRange(location: start + prefixLength, length: length))
            }
            return
        }

        insertText(replacement, replacementRange: block)
        if selection.length == 0 {
            setSelectedRange(NSRange(location: max(first.location, caretOffset + indentChange), length: 0))
        } else {
            setSelectedRange(NSRange(location: first.location, length: (replacement as NSString).length))
        }
    }

    private static let orderedMarkerPattern = try! NSRegularExpression(pattern: #"^([ \t]*)([0-9]+)[.)][ \t]+"#)

    private static func orderedMarker(in line: String) -> NSTextCheckingResult? {
        orderedMarkerPattern.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count))
    }

    private static func renumberedList(_ lines: [String]) -> [String] {
        var counters: [Int: Int] = [:]
        let topIndent = lines.compactMap { line -> Int? in
            guard let marker = orderedMarker(in: line) else { return nil }
            return indentationWidth((line as NSString).substring(with: marker.range(at: 1)))
        }.min()
        return lines.map { line in
            guard let marker = orderedMarker(in: line) else {
                counters.removeAll()
                return line
            }
            let source = line as NSString
            let depth = indentationWidth(source.substring(with: marker.range(at: 1)))
            counters = counters.filter { $0.key <= depth }
            let start = depth == topIndent && counters.isEmpty ? Int(source.substring(with: marker.range(at: 2))) ?? 1 : 1
            let number = counters[depth].map { $0 == Int.max ? $0 : $0 + 1 } ?? start
            counters[depth] = number
            return source.replacingCharacters(in: marker.range(at: 2), with: String(number))
        }
    }

    private static func indentationWidth(_ indent: String) -> Int {
        indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private func selectionAnchor(_ range: NSRange) -> NSRect? {
        guard let layout = layoutManager, let container = textContainer else { return nil }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var anchor: NSRect?
        layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: container) { rect, stop in
            let visible = rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)
                .intersection(self.visibleRect)
            if !visible.isEmpty { anchor = visible; stop.pointee = true }
        }
        return anchor
    }

    private func canFormat(_ range: NSRange) -> Bool {
        guard isEditable, range.length > 0, let storage = textStorage,
              NSMaxRange(range) <= storage.length,
              !((storage.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        else { return false }
        var protectedBlock = false
        storage.enumerateAttributes(in: range) { attributes, _, stop in
            if attributes[.markdownCodeBlock] != nil || attributes[.markdownImageBlock] != nil || attributes[.markdownRule] != nil {
                protectedBlock = true
                stop.pointee = true
            }
        }
        return !protectedBlock
    }

    fileprivate func updateFormattingToolbar() {
        guard !preservingViewport else { return }
        let range = selectedRange()
        guard presentedMenuKind != .link, isFocused, canFormat(range),
              let anchor = selectionAnchor(range) else {
            closeFormattingToolbar()
            return
        }
        let source = string as NSString
        let selected = formattingPieces(in: range) { _ in true }.filter(\.selected)
        let active = Set(NoteInlineFormat.allCases.filter { format in
            !selected.isEmpty && selected.allSatisfy { piece in
                piece.spans.contains { span in
                    if let trait = format.emphasisTrait { return span.traits.contains(trait) }
                    return Self.matches(span.delimiters(in: source), format.delimiters)
                }
            }
        })
        let content = NoteFormattingToolbar(active: active, apply: { [weak self] format in
            self?.applyFormat(format, to: range)
        }, color: { [weak self] color in
            self?.applyColor(color, to: range)
        }, link: { [weak self] in self?.linkSelection(range) })
        showMenu(.formatting, content: content, at: anchor, size: NoteFormattingToolbar.size)
    }

    private func showMenu(_ kind: NoteMenuPresentation.Kind, content: some View, at anchor: NSRect, size: NSSize) {
        guard let windowContent = window?.contentView, let menuPresentation else { return }
        let anchor = windowContent.convert(anchor, from: self)
        let bounds = windowContent.bounds.insetBy(dx: 8, dy: 8)
        let top = windowContent.isFlipped ? anchor.minY : windowContent.bounds.maxY - anchor.maxY
        let bottom = top + anchor.height
        let above = top - size.height - 5
        let below = bottom + 5
        let prefersAbove = kind == .formatting
        let fitsAbove = above >= 8
        let fitsBelow = below + size.height <= bounds.height + 8
        let desiredY = (prefersAbove ? fitsAbove || !fitsBelow : !fitsBelow && fitsAbove) ? above : below
        let y = min(max(8, desiredY), max(8, bounds.height + 8 - size.height))
        let x = min(max(bounds.minX, anchor.midX - size.width / 2), max(bounds.minX, bounds.maxX - size.width))
        let frame = NSRect(x: x, y: windowContent.isFlipped ? y : windowContent.bounds.maxY - y - size.height,
                           width: size.width, height: size.height)
        let position = CGPoint(x: x - windowContent.bounds.minX + size.width / 2, y: y + size.height / 2)
        menuPresentation.item = .init(owner: ObjectIdentifier(self), kind: kind,
                                      content: AnyView(content.frame(width: size.width, height: size.height)),
                                      frame: frame, position: position)
        guard menuMonitor == nil else { return }
        menuMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            guard let self, let item = self.menuPresentation?.item, item.owner == ObjectIdentifier(self),
                  let windowContent = window?.contentView else { return event }
            if event.type == .keyDown {
                guard event.window === window, event.keyCode == 53 else { return event }
                dismissMenu(item.kind)
                if item.kind == .link { window?.makeFirstResponder(self) }
                return nil
            }
            let inside = event.window === window && item.frame.contains(windowContent.convert(event.locationInWindow, from: nil))
            if !inside { dismissMenu(item.kind) }
            return event
        }
    }

    private func dismissMenu(_ kind: NoteMenuPresentation.Kind) {
        switch kind {
        case .formatting: closeFormattingToolbar()
        case .blocks: dismissBlockMenu()
        case .link: closeLinkPopover()
        case .image: closeImagePicker()
        }
    }

    private func closeMenu(_ kind: NoteMenuPresentation.Kind) {
        guard presentedMenuKind == kind else { return }
        menuPresentation?.item = nil
        stopMenuMonitoring()
    }

    private func stopMenuMonitoring() {
        if let menuMonitor {
            NSEvent.removeMonitor(menuMonitor)
            self.menuMonitor = nil
        }
    }

    fileprivate func closeFormattingToolbar() { closeMenu(.formatting) }

    fileprivate typealias Delimiters = (open: String, close: String)

    private static func isCode(_ pair: Delimiters) -> Bool {
        pair.open == NoteInlineFormat.code.delimiters.open || pair.open.hasPrefix("`")
    }

    private static func matches(_ pair: Delimiters, _ format: Delimiters) -> Bool {
        switch format.open {
        case NoteInlineFormat.code.delimiters.open: return isCode(pair)
        case NoteInlineFormat.strike.delimiters.open: return pair == format || pair.open == "~~"
        default: return pair == format
        }
    }

    private func applyFormat(_ format: NoteInlineFormat, to range: NSRange) {
        guard let trait = format.emphasisTrait else {
            formatSelection(range, with: format.delimiters, toggles: true) { pair in
                if format == .subscriptText || format == .superscriptText {
                    return pair.open == "<sub>" || pair.open == "<sup>"
                }
                return Self.matches(pair, format.delimiters)
            }
            return
        }
        if range.length == 0 {
            let pair = format.delimiters
            let caret = NSRange(location: range.location + pair.open.utf16.count, length: 0)
            replaceKeepingSelection(pair.open + pair.close, range: range, selection: caret)
            return
        }
        guard canFormat(range) else { return }
        let source = string as NSString
        let pieces = formattingPieces(in: range) {
            !$0.traits.isEmpty || Self.isCode($0.delimiters(in: source))
        }
        let selected = pieces.filter(\.selected)
        guard !selected.isEmpty else { return }
        let remove = selected.allSatisfy { $0.traits.contains(trait) }
        replaceFormatting(pieces, in: range) { piece in
            var traits = piece.traits
            if piece.selected {
                if remove { traits.remove(trait) } else { traits.insert(trait) }
            }
            var pairs = [NoteInlineFormat.bold, .italic].compactMap { format -> Delimiters? in
                guard let trait = format.emphasisTrait, traits.contains(trait) else { return nil }
                return format.delimiters
            }
            if piece.spans.contains(where: { Self.isCode($0.delimiters(in: source)) }) {
                pairs.append(NoteInlineFormat.code.delimiters)
            }
            return pairs
        }
    }

    private func applyColor(_ color: NoteTextColor?, to range: NSRange) {
        formatSelection(range, with: color.map { ($0.openingTag, NoteTextColor.closingTag) }) {
            $0.close == NoteTextColor.closingTag
        }
    }

    private func formatSelection(_ range: NSRange, with delimiters: Delimiters?, toggles: Bool = false,
                                 matching: @escaping (Delimiters) -> Bool) {
        guard canFormat(range) else { return }
        let source = string as NSString
        let isCode = delimiters.map(Self.isCode) ?? false
        let pieces = formattingPieces(in: range) { span in
            let pair = span.delimiters(in: source)
            return matching(pair) || Self.isCode(pair)
        }
        let selected = pieces.filter(\.selected)
        guard !selected.isEmpty else { return }
        let containsFormat: (FormattingPiece) -> Bool = { piece in
            piece.spans.contains { matching($0.delimiters(in: source)) }
        }
        let remove = delimiters.map { target in
            toggles && selected.allSatisfy { piece in
                piece.spans.contains { Self.matches($0.delimiters(in: source), target) }
            }
        } ?? true
        if remove && !selected.contains(where: containsFormat) { return }
        let code = NoteInlineFormat.code.delimiters
        replaceFormatting(pieces, in: range) { piece in
            let existing = piece.spans.map { $0.delimiters(in: source) }
            let previous = existing.first(where: matching)
            let applied = piece.selected ? (remove ? nil : delimiters) : previous
            if isCode { return applied.map { _ in [code] } ?? [] }
            var pairs = applied.map { [$0] } ?? []
            if existing.contains(where: Self.isCode) { pairs.append(code) }
            return pairs
        }
    }

    private func replaceFormatting(_ pieces: [FormattingPiece], in range: NSRange,
                                   delimiters: (FormattingPiece) -> [Delimiters]) {
        // Replacing whole paragraphs includes both ends of any hidden pair that crosses the selection.
        let changed = (string as NSString).paragraphRange(for: range)
        let replacement = NSMutableString()
        var current: [Delimiters] = []
        var start: Int?
        var end = 0

        for piece in pieces {
            let pairs = delimiters(piece)
            let shared = zip(current, pairs).prefix(while: { $0 == $1 }).count
            for pair in current.dropFirst(shared).reversed() { replacement.append(pair.close) }
            for pair in pairs.dropFirst(shared) { replacement.append(pair.open) }
            current = pairs
            if piece.selected, start == nil { start = replacement.length }
            let text = pairs.first?.open == "["
                ? Self.unescapedLinkBracket.stringByReplacingMatches(in: piece.text,
                    range: NSRange(location: 0, length: piece.text.utf16.count), withTemplate: "\\\\]")
                : piece.text
            replacement.append(text)
            if piece.selected { end = replacement.length }
        }
        for pair in current.reversed() { replacement.append(pair.close) }
        guard let start else { return }
        closeFormattingToolbar()
        replaceKeepingSelection(replacement as String, range: changed,
                                selection: NSRange(location: changed.location + start, length: end - start))
        updateFormattingToolbar()
    }

    private func formattingPieces(in selection: NSRange,
                                  rewriting: @escaping (InlineFormatSpan) -> Bool) -> [FormattingPiece] {
        guard let storage = textStorage else { return [] }
        let source = storage.string as NSString
        let paragraphs = source.paragraphRange(for: selection)
        var pieces: [FormattingPiece] = []
        source.enumerateSubstrings(in: paragraphs, options: [.byParagraphs, .substringNotRequired]) { _, line, paragraph, _ in
            let raw = source.substring(with: line)
            let prefix = Self.formattingPrefix.firstMatch(in: raw, range: NSRange(location: 0, length: line.length))?.range.length ?? 0
            let body = NSRange(location: line.location + prefix, length: line.length - prefix)
            let picked = NSIntersectionRange(body, selection)
            var spans: [InlineFormatSpan] = []
            storage.enumerateAttribute(.markdownFormatMarker, in: line) { value, range, _ in
                if let span = value as? InlineFormatSpan, range.location == span.opening.location, rewriting(span) {
                    spans.append(span)
                }
            }
            // Rewrite only spans connected to the selection, including nested pairs.
            var scope = picked
            if scope.length > 0 {
                var previous: NSRange
                repeat {
                    previous = scope
                    for span in spans where NSIntersectionRange(scope, span.whole).length > 0 {
                        scope = NSUnionRange(scope, span.whole)
                    }
                } while scope != previous
            }
            spans.removeAll { NSIntersectionRange(scope, $0.whole).length == 0 }

            var boundaries = Set([paragraph.location, NSMaxRange(line), NSMaxRange(paragraph)])
            if picked.length > 0 { boundaries.formUnion([picked.location, NSMaxRange(picked)]) }
            for span in spans {
                boundaries.formUnion([span.opening.location, NSMaxRange(span.opening),
                                      span.closing.location, NSMaxRange(span.closing)])
            }
            storage.enumerateAttributes(in: line) { _, run, _ in
                boundaries.formUnion([run.location, NSMaxRange(run)])
            }
            let cuts = boundaries.sorted()
            for (start, end) in zip(cuts, cuts.dropFirst()) {
                if spans.contains(where: { NSLocationInRange(start, $0.opening) || NSLocationInRange(start, $0.closing) }) { continue }
                let attributes = storage.attributes(at: start, effectiveRange: nil)
                let visible = start >= body.location && start < NSMaxRange(line)
                    && attributes[.markdownHidden] == nil
                    && attributes[.foregroundColor] as? NSColor != .clear
                let covering = visible ? spans.filter { start >= NSMaxRange($0.opening) && start < $0.closing.location } : []
                pieces.append(FormattingPiece(text: source.substring(with: NSRange(location: start, length: end - start)),
                                              spans: covering, selected: visible && NSLocationInRange(start, picked)))
            }
        }
        return pieces
    }

    private func replaceKeepingSelection(_ text: String, range: NSRange, selection: NSRange) {
        keepViewport {
            let inserted = NSRange(location: range.location, length: text.utf16.count)
            let expectedLength = (string as NSString).length - range.length + inserted.length
            insertText(text, replacementRange: range)
            let updated = string as NSString
            guard updated.length == expectedLength, NSMaxRange(selection) <= updated.length,
                  updated.substring(with: inserted) == text else { return }
            window?.makeFirstResponder(self)
            setSelectedRange(selection)
        }
    }

    private static let unescapedLinkBracket = try! NSRegularExpression(pattern: #"(?<!\\)\]"#)

    private static let formattingPrefix = try! NSRegularExpression(
        pattern: #"^(?:#{1,6}[ \t]+|>+[ \t]*|[ \t]*(?:[-*+]\s+\[[ xX]\]|[-*+]|\d+[.)])[ \t]+)"#
    )

    private func linkSelection(_ range: NSRange) {
        guard canFormat(range), let anchor = selectionAnchor(range) else { return }
        let source = string as NSString
        let pieces = formattingPieces(in: range) { $0.delimiters(in: source).open == "[" }.filter(\.selected)
        guard !pieces.isEmpty else { return }
        let linked = pieces.compactMap { $0.spans.first?.delimiters(in: source).close }
        let url: String
        if let first = linked.first, linked.count == pieces.count, linked.allSatisfy({ $0 == first }) {
            url = String(first.dropFirst(2).dropLast())
        } else {
            url = ""
        }
        showLinkPopover(range: range, url: url, anchor: anchor)
    }

    private func showLinkPopover(range: NSRange, url: String, anchor: NSRect) {
        closeFormattingToolbar()
        let content = MarkdownLinkPopover(url: url, save: { [weak self] url in
            guard let self, let current = self.linkRange else { return }
            self.closeLinkPopover()
            self.applyLink(url, to: current)
        }, unlink: { [weak self] in
            guard let self, let current = linkRange else { return }
            closeLinkPopover()
            applyLink(nil, to: current)
        }, open: { [weak self] in
            if let target = URL(string: Self.normalizedLinkURL(url)) { NSWorkspace.shared.open(target) }
            self?.closeLinkPopover()
        }, canEdit: isEditable, dismiss: { [weak self] in
            self?.closeLinkPopover()
            self?.window?.makeFirstResponder(self)
        })
        linkRange = range
        showMenu(.link, content: content, at: anchor, size: NSSize(width: 326, height: 46))
    }

    private func applyLink(_ url: String?, to range: NSRange) {
        let pair: Delimiters? = url.map {
            let target = Self.normalizedLinkURL($0)
                .replacingOccurrences(of: ")", with: "%29")
                .replacingOccurrences(of: " ", with: "%20")
            return ("[", "](\(target))")
        }
        formatSelection(range, with: pair) { $0.open == "[" }
    }

    private func openImage(at point: NSPoint) -> Bool {
        guard let menuPresentation, menuPresentation.zoomedImage == nil,
              let image = imagePanels.first(where: { $0.rect.contains(point) }) else { return false }
        imageResize = nil
        closeFormattingToolbar()
        menuPresentation.zoomedImage = image.image
        return true
    }

    private func closeLinkPopover() {
        closeMenu(.link)
        linkRange = nil
    }

    fileprivate static func normalizedLinkURL(_ value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return URLComponents(string: value)?.scheme == nil ? "https://\(value)" : value
    }

    override func cancelOperation(_ sender: Any?) {
        if presentedMenuKind == .link { closeLinkPopover(); return }
        if presentedMenuKind == .formatting { closeFormattingToolbar(); return }
        super.cancelOperation(sender)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawBlockPlaceholder()
        drawChecklistStrikes()
        if let position = imageDropPosition {
            let source = string as NSString
            let y = position < source.length ? (blockAnchor(at: position)?.minY ?? textContainerOrigin.y)
                - MarkdownStyler.bodyFont.boundingRectForFont.height : (layoutManager?.extraLineFragmentRect.minY ?? 0) + textContainerOrigin.y
            let width = textContainer?.size.width ?? bounds.width
            let guide = NSRect(x: textContainerOrigin.x, y: max(textContainerOrigin.y, y), width: width, height: 3)
            checklistColor.setFill()
            NSBezierPath(roundedRect: guide, xRadius: 1.5, yRadius: 1.5).fill()
        }
        // A copy button in each code block's top right corner; a check for a moment after a copy.
        for (index, block) in codeBlocks.enumerated() {
            let symbol = copiedBlock == index ? "checkmark" : "doc.on.doc"
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
                .applying(.init(paletteColors: [copiedBlock == index ? checklistColor : .secondaryLabelColor]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Copy code")?.withSymbolConfiguration(configuration) {
                let button = copyButtonRect(for: block.panel)
                let size = image.size
                image.draw(in: NSRect(x: button.midX - size.width / 2, y: button.midY - size.height / 2, width: size.width, height: size.height))
            }
        }

    }
}

private struct MarkdownLinkPopover: View {
    @ViewState private var url: String
    let save: (String) -> Void
    let unlink: () -> Void
    let open: () -> Void
    let canEdit: Bool
    let editsExistingLink: Bool
    let dismiss: () -> Void

    init(url: String, save: @escaping (String) -> Void, unlink: @escaping () -> Void, open: @escaping () -> Void,
         canEdit: Bool, dismiss: @escaping () -> Void) {
        _url = State(initialValue: url)
        self.save = save
        self.unlink = unlink
        self.open = open
        self.canEdit = canEdit
        self.editsExistingLink = !url.isEmpty
        self.dismiss = dismiss
    }

    var body: some View {
        HStack(spacing: 8) {
            if canEdit {
                PlainTextField(placeholder: "Enter a link", text: $url, focusesOnAppear: true,
                               onSubmit: submit, onCancel: dismiss)
                    .frame(height: 26)
                Button("Link", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .disabled(!canSubmit)
                    .help("Link the selected text")
                if editsExistingLink {
                    Button(action: unlink) {
                        Image(systemName: "minus.circle")
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove link")
                    .help("Remove link")
                }
            } else {
                Text(url)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
                Spacer()
                Button("Open", action: open).glassButton()
            }
        }
        .padding(.horizontal, 12)
        .onExitCommand(perform: dismiss)
    }

    private var canSubmit: Bool {
        return URLComponents(string: MarkdownTextView.normalizedLinkURL(url))?.host?.isEmpty == false
    }

    private func submit() {
        if canSubmit { save(url) }
    }
}

struct NoteMenuCursor: NSViewRepresentable {
    let cursor: NSCursor

    func makeNSView(context: Context) -> CursorView { CursorView(cursor: cursor) }
    func updateNSView(_ view: CursorView, context: Context) {}

    final class CursorView: NSView {
        let cursor: NSCursor

        init(cursor: NSCursor) {
            self.cursor = cursor
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func resetCursorRects() { addCursorRect(visibleRect, cursor: cursor) }
    }
}

struct NoteImagePreview: NSViewRepresentable {
    let image: NSImage
    let close: () -> Void

    func makeNSView(context: Context) -> ImagePreviewAnchor {
        ImagePreviewAnchor(image: image, close: close)
    }

    func updateNSView(_ view: ImagePreviewAnchor, context: Context) {}

    static func dismantleNSView(_ view: ImagePreviewAnchor, coordinator: ()) { view.dismiss() }
}

final class ImagePreviewAnchor: NSView {
    private let image: NSImage
    private let close: () -> Void
    private var preview: NSPanel?
    private weak var responder: NSResponder?

    init(image: NSImage, close: @escaping () -> Void) {
        self.image = image
        self.close = close
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { dismiss() }
        else { DispatchQueue.main.async { [weak self] in self?.present() } }
    }

    private func present() {
        guard let owner = window, preview == nil else { return }
        var main = owner
        while let parent = main.sheetParent { main = parent }
        let panel = ImagePreviewPanel(contentRect: main.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        let overlay = ImageZoomOverlay(image: image, close: close)
        panel.contentView = overlay
        responder = owner.firstResponder
        preview = panel
        let animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animates { panel.alphaValue = 0 }
        owner.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        if animates {
            let duration = 0.2
            let easing = CAMediaTimingFunction(name: .easeOut)
            overlay.animateOpening(duration: duration, easing: easing)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = easing
                panel.animator().alphaValue = 1
            }
        }
    }

    func dismiss() {
        guard let preview else { return }
        self.preview = nil
        let owner = preview.parent
        let wasKey = preview.isKeyWindow
        owner?.removeChildWindow(preview)
        preview.orderOut(nil)
        preview.contentView = nil
        if wasKey {
            owner?.makeKey()
            owner?.makeFirstResponder(responder)
        }
    }

    private final class ImagePreviewPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

final class ImageZoomOverlay: NSView {
    private var eventMonitor: Any?
    private let imageView = NSImageView(frame: .zero)
    private let scroll = ImageZoomScrollView(frame: .zero)

    let onClose: () -> Void

    init(image: NSImage, close: @escaping () -> Void) {
        onClose = close
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        setAccessibilityLabel("Image preview")
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        scroll.documentView = imageView
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 8
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.onEscape = { [weak self] in self?.close() }
        let closeButton = NSHostingView(rootView:
            Button(action: close) { Image(systemName: "xmark") }
                .glassButton(circle: true)
                .accessibilityLabel("Close image")
                .preferredColorScheme(.dark)
        )
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        addSubview(closeButton)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 26),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -26),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 44),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -26),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func animateOpening(duration: TimeInterval, easing: CAMediaTimingFunction) {
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.93
        scale.toValue = 1
        scale.duration = duration
        scale.timingFunction = easing
        scroll.layer?.add(scale, forKey: "imageOpening")
    }

    override func layout() {
        super.layout()
        if scroll.magnification == 1 { imageView.setFrameSize(scroll.contentSize) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, eventMonitor == nil else { return }
        window.makeFirstResponder(scroll)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                close()
                return nil
            }
            if event.type == .scrollWheel, event.modifierFlags.contains(.command),
               bounds.contains(convert(event.locationInWindow, from: nil)) {
                scroll.zoom(with: event)
                return nil
            }
            return event
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func close() {
        onClose()
    }

    override func mouseDown(with event: NSEvent) { close() }

    #if TEST_TOOLS
    func checkMagnificationForTesting() {
        precondition(imageView.bounds.width > 0 && imageView.bounds.height > 0 && !visibleRect.isEmpty)
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                  wheel1: 5, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else { preconditionFailure("No scroll event") }
        scroll.zoom(with: event)
        precondition(scroll.magnification > 1)
        close()
    }
    #endif
}

private final class ImageZoomScrollView: NSScrollView {
    var onEscape: () -> Void = {}
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape() }
        else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    func zoom(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        let factor = exp(delta * (event.hasPreciseScrollingDeltas ? 0.012 : 0.08))
        let zoom = (magnification * factor).clamped(to: minMagnification...maxMagnification)
        let clip = contentView
        let cursor = clip.convert(event.locationInWindow, from: nil)
        let point = clip.bounds.contains(cursor) ? cursor : NSPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        setMagnification(zoom, centeredAt: point)
    }
}

private struct MarkdownBlockMenu: View {
    @ViewState private var scroll = CGRect.zero
    @ViewState private var showsIndicator = false
    let commands: [MarkdownBlockCommand]
    let selection: Int
    let choose: (MarkdownBlockCommand) -> Void
    let close: () -> Void
    private static let visibleRows = 8
    private static let rowHeight: CGFloat = 32
    private static let rowSpacing: CGFloat = 2

    static func height(for count: Int) -> CGFloat {
        rowsHeight(for: max(1, count)) + 56
    }

    private static func rowsHeight(for count: Int) -> CGFloat {
        let rows = CGFloat(min(count, visibleRows))
        return rows * rowHeight + max(0, rows - 1) * rowSpacing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if commands.isEmpty {
                Text("No matching blocks")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: Self.rowHeight)
            } else if commands.count > Self.visibleRows {
                scrollingRows
            } else {
                rows
            }
            Rectangle().fill(.primary.opacity(0.28)).frame(height: 1)
            Button(action: close) {
                HStack {
                    Text("Close menu")
                    Spacer()
                    Text("esc").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 27)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.callout)
            .accessibilityLabel("Close menu")
            .help("Close menu (Escape)")
        }
        .padding(8)
    }

    private var scrollingRows: some View {
        ScrollViewReader { proxy in
            ScrollView { rows }
                .frame(height: Self.rowsHeight(for: commands.count))
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: CGRect.self, of: { geometry in
                    CGRect(x: 0, y: geometry.contentOffset.y, width: geometry.contentSize.height, height: geometry.containerSize.height)
                }) { old, geometry in
                    scroll = geometry
                    if old.height > 0, old.minY != geometry.minY { showsIndicator = true }
                }
                .overlay(alignment: .topTrailing) {
                    if showsIndicator, scroll.width > scroll.height, scroll.height > 0 {
                        let thumb = max(14, scroll.height * scroll.height / scroll.width)
                        let fraction = (scroll.minY / (scroll.width - scroll.height)).clamped(to: 0...1)
                        Capsule().fill(.secondary.opacity(0.65)).frame(width: 3, height: thumb)
                            .offset(y: fraction * (scroll.height - thumb))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .task(id: scroll.minY) {
                    guard showsIndicator else { return }
                    try? await Task.sleep(for: .milliseconds(500))
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.15)) { showsIndicator = false } }
                }
                .onChange(of: selection) { proxy.scrollTo(selection) }
                .onDisappear {
                    showsIndicator = false
                    scroll = .zero
                }
        }
    }

    private var rows: some View {
        VStack(spacing: Self.rowSpacing) {
            ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                HStack(spacing: 10) {
                    Image(systemName: command.symbol)
                        .font(.system(size: command.iconSize))
                        .frame(width: 24)
                    Text(command.title)
                    Spacer()
                }
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .frame(height: Self.rowHeight)
                .background(index == selection ? Color.accentColor.opacity(0.15) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onTapGesture { choose(command) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { choose(command) }
                .id(index)
            }
        }
    }
}

private struct InlineFormatSpan {
    let opening: NSRange
    let closing: NSRange
    var traits: NSFontTraitMask = []
    var whole: NSRange { NSUnionRange(opening, closing) }

    func delimiters(in source: NSString) -> MarkdownTextView.Delimiters {
        (source.substring(with: opening), source.substring(with: closing))
    }
}

private struct FormattingPiece {
    let text: String
    let spans: [InlineFormatSpan]
    let selected: Bool

    var traits: NSFontTraitMask { spans.reduce(into: []) { $0.formUnion($1.traits) } }
}

extension NSAttributedString.Key {
    /// A Markdown character drawn with no width while its line isn't being edited.
    static let markdownHidden = NSAttributedString.Key("OAMarkdownHidden")
    /// A list marker drawn as this symbol (a bullet, a box) while its line isn't being edited.
    static let markdownChecklistText = NSAttributedString.Key("OAMarkdownChecklistText")
    static let markdownChecklist = NSAttributedString.Key("OAMarkdownChecklist")
    static let markdownSymbol = NSAttributedString.Key("OAMarkdownSymbol")
    /// The number of the code block a line belongs to, its fence lines included.
    static let markdownFence = NSAttributedString.Key("OAMarkdownFence")
    static let markdownCodeBlock = NSAttributedString.Key("OAMarkdownCodeBlock")
    static let markdownDocument = NSAttributedString.Key("OAMarkdownDocument")
    static let markdownImageBlock = NSAttributedString.Key("OAMarkdownImageBlock")
    static let markdownImageWidth = NSAttributedString.Key("OAMarkdownImageWidth")
    static let markdownImage = NSAttributedString.Key("OAMarkdownImage")
    static let markdownLink = NSAttributedString.Key("OAMarkdownLink")
    static let markdownRule = NSAttributedString.Key("OAMarkdownRule")
    static let markdownInlineCode = NSAttributedString.Key("OAMarkdownInlineCode")
    static let markdownFormatMarker = NSAttributedString.Key("OAMarkdownFormatMarker")
    static let markdownQuote = NSAttributedString.Key("OAMarkdownQuote")
}

/// Sets the attributes Live Preview needs: styles everywhere, and hidden characters and symbols on
/// lines outside `active`.
enum MarkdownStyler {
    static let quotePadding: CGFloat = 8

    static let bodyFont = NSFont.systemFont(ofSize: NSFont.systemFontSize + 1)
    static let codeFont = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    static var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        paragraph.paragraphSpacing = 7
        return [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants; a typo should fail loudly in development.
        try! NSRegularExpression(pattern: pattern)
    }

    private static let heading = regex(#"^(#{1,6})[ \t]+"#)
    // Text pasted immediately after the marker may leave no separator in older notes.
    static let checklist = regex(#"^([ \t]*)([-*+])[ \t]+\[([ xX])\][ \t]*"#)
    private static let bullet = regex(#"^(\s*)([-*+])\s+"#)
    private static let numbered = regex(#"^(\s*)\d+[.)]\s+"#)
    private static let quote = regex(#"^>+[ \t]?"#)
    private static let rule = regex(#"^\s*(-{3,}|\*{3,}|_{3,})\s*$"#)
    private static let code = regex(#"<code>(.*?)</code>|`([^`\n]+)`"#)
    private static let fence = regex(#"^\s*(```)"#)
    private static let oneLineFence = regex(#"^\s*(```)(.+?)(```)\s*$"#)
    private static let bold = regex(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let boldItalic = regex(#"(\*{3}|_{3})(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = regex(#"((?<![*_\w])\*(?!\*)|(?<![_\w])_(?!_))(?=\S)(.+?)(?<=\S)\1(?![_\w])"#)
    private static let strike = regex(#"<s>(.*?)</s>|~~(?=\S)(.+?)(?<=\S)~~"#)
    private static let emphasisTag = regex(#"<(/?)(em|strong)>"#)
    private static let underline = regex(#"<u>(.*?)</u>"#)
    private static let subscriptText = regex(#"<sub>(.*?)</sub>"#)
    private static let superscriptText = regex(#"<sup>(.*?)</sup>"#)
    private static let textColor = regex(#"<span style="color: (red|orange|green|blue|purple)">(.*?)</span>"#)

    static func style(_ storage: NSTextStorage, active: NSRange?, projectColor: NSColor = .controlAccentColor) {
        let text = storage.string as NSString
        let all = NSRange(location: 0, length: text.length)
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: all)
        var inFence = false
        var language = ""
        var block = 0
        text.enumerateSubstrings(in: all, options: [.byParagraphs, .substringNotRequired]) { _, line, paragraph, _ in
            let isActive = active.map { NSIntersectionRange($0, line).length > 0 || ($0.length == 0 && $0.location == line.location) } ?? false
            let raw = text.substring(with: line)
            let local = NSRange(location: 0, length: (raw as NSString).length)
            func absolute(_ range: NSRange) -> NSRange { NSRange(location: line.location + range.location, length: range.length) }
            // ```code``` on one line is inline code, not a fence.
            if !inFence, let match = oneLineFence.firstMatch(in: raw, range: local) {
                storage.addAttributes(inlineCodeAttributes, range: absolute(match.range(at: 2)))
                let span = InlineFormatSpan(opening: absolute(match.range(at: 1)), closing: absolute(match.range(at: 3)))
                for marker in [span.opening, span.closing] {
                    storage.addAttribute(.markdownFormatMarker, value: span, range: marker)
                    storage.addAttributes([.font: codeFont, .foregroundColor: NSColor.secondaryLabelColor], range: marker)
                    if !isActive { storage.addAttribute(.markdownHidden, value: true, range: marker) }
                }
                return
            }
            // A fence line opens or closes a code block, drawn as one panel (`MarkdownTextView`). Its
            // backticks hide while you're elsewhere; the language name stays as the panel's label.
            if let match = fence.firstMatch(in: raw, range: local) {
                if !inFence {
                    block += 1
                    language = (raw as NSString).substring(from: NSMaxRange(match.range(at: 1)))
                        .trimmingCharacters(in: .whitespaces).lowercased()
                }
                inFence.toggle()
                storage.addAttributes([
                    .font: codeFont, .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: codeParagraph, .markdownCodeBlock: block,
                ], range: paragraph)
                storage.addAttribute(.markdownFence, value: inFence, range: paragraph)
                storage.addAttribute(.markdownHidden, value: true, range: line)
                let spacing = NSMutableParagraphStyle()
                spacing.minimumLineHeight = 12
                spacing.maximumLineHeight = 12
                spacing.paragraphSpacingBefore = inFence ? 10 : 0
                spacing.paragraphSpacing = inFence ? 0 : 10
                storage.addAttributes([.font: codeFont, .paragraphStyle: spacing], range: paragraph)
                return
            }
            if inFence {
                storage.addAttributes([.font: codeFont, .paragraphStyle: codeParagraph, .markdownCodeBlock: block], range: paragraph)
                for (range, color) in SyntaxHighlighter.colors(for: raw, language: language) {
                    storage.addAttribute(.foregroundColor, value: color, range: absolute(range))
                }
                return
            }
            styleLine(storage, raw: raw, line: line, isActive: isActive, projectColor: projectColor)
        }
        storage.endEditing()
    }

    private static var inlineCodeAttributes: [NSAttributedString.Key: Any] {
        [.font: codeFont, .foregroundColor: NSColor.systemRed, .markdownInlineCode: true]
    }

    /// Lines of a code block sit inset in their panel.
    static let codePadding: CGFloat = 12
    private static let codeParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = codePadding
        style.headIndent = codePadding
        style.tailIndent = -codePadding
        style.lineSpacing = 2
        return style
    }()

    private static func styleLine(_ storage: NSTextStorage, raw: String, line: NSRange, isActive: Bool, projectColor: NSColor) {
        let local = NSRange(location: 0, length: (raw as NSString).length)
        func absolute(_ range: NSRange) -> NSRange { NSRange(location: line.location + range.location, length: range.length) }
        func hide(_ range: NSRange) {
            if !isActive, range.length > 0 { storage.addAttribute(.markdownHidden, value: true, range: absolute(range)) }
        }
        func dim(_ range: NSRange) {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: absolute(range))
        }
        var contentStart = 0

        if let match = heading.firstMatch(in: raw, range: local) {
            let level = match.range(at: 1).length
            let size: CGFloat = [22, 18, 16, 15, 14, 14][level - 1]
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacingBefore = level == 1 ? 18 : (level == 2 ? 14 : 10)
            style.paragraphSpacing = level == 1 ? 8 : 6
            storage.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: .semibold), .paragraphStyle: style], range: line)
            dim(match.range)
            hide(NSRange(location: match.range.location, length: match.range.length - 1))
            let spacer = absolute(NSRange(location: NSMaxRange(match.range) - 1, length: 1))
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let width = (" " as NSString).size(withAttributes: [.font: font]).width
            storage.addAttributes([.foregroundColor: NSColor.clear, .kern: -width], range: spacer)
            contentStart = match.range.length
        } else if let match = checklist.firstMatch(in: raw, range: local) {
            let isDone = (raw as NSString).substring(with: match.range(at: 3)) != " "
            let box = NSRange(location: match.range(at: 2).location, length: match.range.length - match.range(at: 2).location + match.range.location)
            dim(box)
            // The marker remains formatted on the active line so it stays a visible click target.
            let marker = absolute(NSRange(location: box.location, length: 1))
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 17), range: marker)
            storage.addAttributes([.markdownChecklist: isDone, .foregroundColor: NSColor.clear, .kern: 12], range: marker)
            let delimiterEnd = NSMaxRange(match.range(at: 3)) + 1
            storage.addAttribute(.markdownHidden, value: true, range: absolute(NSRange(
                location: box.location + 1, length: delimiterEnd - box.location - 1
            )))
            let rest = NSRange(location: match.range.length, length: local.length - match.range.length)
            if rest.length > 0 {
                storage.addAttribute(.markdownChecklistText, value: marker.location, range: absolute(rest))
                if isDone { storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: absolute(rest)) }
            }
            contentStart = match.range.length
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = 3
            storage.addAttribute(.paragraphStyle, value: style, range: line)
        } else if let match = bullet.firstMatch(in: raw, range: local) {
            let marker = match.range(at: 2)
            dim(marker)
            if !isActive {
                storage.addAttribute(.markdownSymbol, value: "•", range: absolute(marker))
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: absolute(marker))
            }
            contentStart = match.range.length
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = 3
            storage.addAttribute(.paragraphStyle, value: style, range: line)
        } else if let match = numbered.firstMatch(in: raw, range: local) {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: absolute(match.range))
            contentStart = match.range.length
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = 3
            storage.addAttribute(.paragraphStyle, value: style, range: line)
        } else if let match = quote.firstMatch(in: raw, range: local) {
            let marker = NSRange(location: match.range.location, length: 1)
            if match.range.length > 1 {
                hide(NSRange(location: match.range.location + 1, length: match.range.length - 1))
            }
            let source = storage.string as NSString
            let paragraph = source.paragraphRange(for: line)
            func isQuote(at position: Int) -> Bool {
                guard position >= 0, position < source.length else { return false }
                let adjacent = source.paragraphRange(for: NSRange(location: position, length: 0))
                return source.substring(with: adjacent).hasPrefix(">")
            }
            let continuesFromPrevious = isQuote(at: paragraph.location - 1)
            let continuesOnNext = isQuote(at: NSMaxRange(paragraph))
            // Mark the newline only between quote lines so TextKit draws one continuous panel.
            storage.addAttributes([.foregroundColor: NSColor.labelColor, .markdownQuote: true],
                                  range: continuesOnNext ? paragraph : line)
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = 12
            style.headIndent = 12
            style.tailIndent = -12
            style.lineSpacing = 5
            style.paragraphSpacingBefore = continuesFromPrevious ? 0 : quotePadding + 5
            style.paragraphSpacing = continuesOnNext ? 0 : quotePadding + 7
            storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: absolute(marker))
            contentStart = match.range.length
        } else if rule.firstMatch(in: raw, range: local) != nil {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = 24
            style.maximumLineHeight = 24
            style.paragraphSpacingBefore = 4
            storage.addAttributes([.foregroundColor: NSColor.clear, .paragraphStyle: style, .markdownRule: true], range: line)
            if line.length > 1 {
                storage.addAttribute(.markdownHidden, value: true, range: NSRange(location: line.location + 1, length: line.length - 1))
            }
            return
        }

        let content = NSRange(location: contentStart, length: local.length - contentStart)
        guard content.length > 0 else { return }

        // Inline code first; nothing else applies inside it.
        var codeRanges: [NSRange] = []
        for match in code.matches(in: raw, range: content) {
            codeRanges.append(match.range)
            let isTag = match.range(at: 1).location != NSNotFound
            let body = match.range(at: isTag ? 1 : 2)
            storage.addAttributes(inlineCodeAttributes, range: absolute(body))
            let open = NSRange(location: match.range.location, length: body.location - match.range.location)
            let close = NSRange(location: NSMaxRange(body), length: NSMaxRange(match.range) - NSMaxRange(body))
            markPair(open, close, hidesMarkers: isTag)
            if !isTag {
                for marker in [open, close] {
                    let markerWidth = ("`" as NSString).size(withAttributes: [.font: codeFont]).width
                    storage.addAttributes([.font: codeFont, .foregroundColor: NSColor.clear, .kern: 4 - markerWidth], range: absolute(marker))
                }
            }
        }
        func outsideCode(_ range: NSRange) -> Bool {
            !codeRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }
        func hideMarker(_ marker: NSRange) {
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: absolute(marker))
            hide(marker)
        }
        func markPair(_ open: NSRange, _ close: NSRange, traits: NSFontTraitMask = [], hidesMarkers: Bool = true) {
            let span = InlineFormatSpan(opening: absolute(open), closing: absolute(close), traits: traits)
            storage.addAttribute(.markdownFormatMarker, value: span, range: span.opening)
            storage.addAttribute(.markdownFormatMarker, value: span, range: span.closing)
            if hidesMarkers {
                hideMarker(open)
                hideMarker(close)
            }
        }
        func markers(_ match: NSTextCheckingResult, inner: Int, traits: NSFontTraitMask = []) {
            let body = match.range(at: inner)
            let open = NSRange(location: match.range.location, length: body.location - match.range.location)
            let close = NSRange(location: NSMaxRange(body), length: NSMaxRange(match.range) - NSMaxRange(body))
            markPair(open, close, traits: traits)
        }
        func addTrait(_ trait: NSFontTraitMask, to range: NSRange) {
            storage.enumerateAttribute(.font, in: absolute(range)) { value, subrange, _ in
                let font = value as? NSFont ?? bodyFont
                storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: subrange)
            }
        }

        func delimitersOutsideCode(_ range: NSRange) -> Bool {
            !codeRanges.contains { NSLocationInRange(range.location, $0) || NSLocationInRange(NSMaxRange(range) - 1, $0) }
        }
        let combined = boldItalic.matches(in: raw, range: content).filter { delimitersOutsideCode($0.range) }
        for match in combined {
            addTrait([.boldFontMask, .italicFontMask], to: match.range(at: 2))
            markers(match, inner: 2, traits: [.boldFontMask, .italicFontMask])
        }
        let combinedRanges = combined.map(\.range)
        func outsideCombined(_ range: NSRange) -> Bool {
            !combinedRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }
        for match in bold.matches(in: raw, range: content)
            where delimitersOutsideCode(match.range) && outsideCombined(match.range) {
            addTrait(.boldFontMask, to: match.range(at: 2))
            markers(match, inner: 2, traits: .boldFontMask)
        }
        for match in italic.matches(in: raw, range: content)
            where delimitersOutsideCode(match.range) && outsideCombined(match.range) {
            addTrait(.italicFontMask, to: match.range(at: 2))
            markers(match, inner: 2, traits: .italicFontMask)
        }
        var openTags: [String: [NSRange]] = [:]
        for token in emphasisTag.matches(in: raw, range: content) where outsideCode(token.range) {
            let tag = (raw as NSString).substring(with: token.range(at: 2))
            hideMarker(token.range)
            if token.range(at: 1).length == 0 {
                openTags[tag, default: []].append(token.range)
            } else if let open = openTags[tag]?.popLast() {
                let body = NSRange(location: NSMaxRange(open), length: token.range.location - NSMaxRange(open))
                let trait: NSFontTraitMask = tag == "em" ? .italicFontMask : .boldFontMask
                addTrait(trait, to: body)
                markPair(open, token.range, traits: trait)
            }
        }
        for match in strike.matches(in: raw, range: content) where delimitersOutsideCode(match.range) {
            let body = match.range(at: 1).location != NSNotFound ? 1 : 2
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: absolute(match.range(at: body)))
            markers(match, inner: body)
        }
        for match in MarkdownTextView.linkPattern.matches(in: raw, range: content) where delimitersOutsideCode(match.range) {
            let label = match.range(at: 1)
            let target = (raw as NSString).substring(with: match.range(at: 2))
            // iPhone attachments can sit in the middle of a sentence.
            if match.range.location > 0, (raw as NSString).substring(with: NSRange(location: match.range.location - 1, length: 1)) == "!" {
                guard target.hasPrefix("openboard-attachment://") || target.hasPrefix("openboard-pending://") else { continue }
                let embedded = NSRange(location: match.range.location - 1, length: match.range.length + 1)
                let surroundingText = (raw as NSString).replacingCharacters(in: embedded, with: "")
                guard !surroundingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                markPair(NSRange(location: embedded.location, length: 2),
                         NSRange(location: NSMaxRange(label), length: NSMaxRange(match.range) - NSMaxRange(label)))
                storage.addAttributes([.foregroundColor: projectColor, .markdownLink: target], range: absolute(label))
                continue
            }
            storage.addAttributes([.foregroundColor: projectColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .markdownLink: target], range: absolute(label))
            let open = NSRange(location: match.range.location, length: 1)
            let close = NSRange(location: NSMaxRange(label), length: NSMaxRange(match.range) - NSMaxRange(label))
            markPair(open, close, hidesMarkers: false)
            let end = NSRange(location: NSMaxRange(close) - 1, length: 1)
            for padding in [open, end] {
                storage.addAttributes([.foregroundColor: NSColor.clear, .kern: 3], range: absolute(padding))
            }
            hide(NSRange(location: close.location, length: close.length - 1))
        }
        for match in underline.matches(in: raw, range: content) where delimitersOutsideCode(match.range) {
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: absolute(match.range(at: 1)))
            markers(match, inner: 1)
        }
        for (pattern, offset) in [(subscriptText, -3), (superscriptText, 4)] {
            for match in pattern.matches(in: raw, range: content) where delimitersOutsideCode(match.range) {
                let body = absolute(match.range(at: 1))
                storage.enumerateAttribute(.font, in: body) { value, range, _ in
                    let font = value as? NSFont ?? bodyFont
                    storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toSize: font.pointSize * 0.76), range: range)
                }
                storage.addAttribute(.baselineOffset, value: offset, range: body)
                markers(match, inner: 1)
            }
        }
        for match in textColor.matches(in: raw, range: content) where delimitersOutsideCode(match.range) {
            if let color = NoteTextColor(rawValue: (raw as NSString).substring(with: match.range(at: 1))) {
                storage.addAttribute(.foregroundColor, value: color.color, range: absolute(match.range(at: 2)))
                markers(match, inner: 2)
            }
        }
        storage.enumerateAttribute(.markdownHidden, in: line) { value, range, _ in
            if value != nil { storage.addAttribute(.foregroundColor, value: NSColor.clear, range: range) }
        }
    }
}

/// Colors code by language, a line at a time: keywords, strings, numbers, comments, and the keys and
/// tags of YAML, JSON, HTML, and CSS. Enough to read code in a note; not a parser.
enum SyntaxHighlighter {
    private struct Language {
        var keywords: Set<String> = []
        var caseInsensitive = false
        var lineComments: [String] = []
        var keys: NSRegularExpression?
        var tags = false
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static let cLike = ["//"]
    private static let languages: [String: Language] = {
        func words(_ list: String) -> Set<String> { Set(list.split(separator: " ").map(String.init)) }
        let swift = Language(keywords: words("let var func if else guard return struct class enum protocol extension import for in while repeat switch case default break continue true false nil self Self init deinit throw throws rethrows try catch async await static private public internal fileprivate open some any where as is inout mutating final override lazy weak defer do"), lineComments: cLike)
        let script = Language(keywords: words("const let var function return if else for of in while do switch case default break continue new class extends import from export as async await try catch finally throw true false null undefined this typeof instanceof interface type enum implements readonly public private protected static yield delete void"), lineComments: cLike)
        let python = Language(keywords: words("def class return if elif else for while in import from as with try except finally raise True False None and or not is lambda yield pass break continue async await global nonlocal assert del self"), lineComments: ["#"])
        let go = Language(keywords: words("func package import var const type struct interface map chan go defer return if else for range switch case default break continue fallthrough select nil true false"), lineComments: cLike)
        let rust = Language(keywords: words("fn let mut pub struct enum impl trait use mod match if else for while loop return true false self Self as ref where async await crate super const static move dyn unsafe type in break continue"), lineComments: cLike)
        let jvm = Language(keywords: words("public private protected class interface extends implements static final abstract void int long double float boolean char byte short new return if else for while do switch case default break continue try catch finally throw throws import package true false null this super fun val var object when is in out data sealed override open companion suspend"), lineComments: cLike)
        let c = Language(keywords: words("int long short char float double void unsigned signed const static struct union enum typedef return if else for while do switch case default break continue sizeof include define class public private protected virtual template typename namespace using new delete true false nullptr auto"), lineComments: cLike)
        let ruby = Language(keywords: words("def end class module if elsif else unless do while until for in return require require_relative true false nil self yield begin rescue ensure then case when attr_accessor"), lineComments: ["#"])
        let shell = Language(keywords: words("if then else elif fi for do done while until case esac function return export local in echo cd exit source set unset readonly"), lineComments: ["#"])
        let sql = Language(keywords: words("select from where insert into update set delete create table alter drop join left right inner outer full on as and or not null is in order by group having limit offset values primary key foreign references distinct union all case when then else end count sum avg min max"), caseInsensitive: true, lineComments: ["--"])
        let yaml = Language(keywords: words("true false null yes no on off"), lineComments: ["#"], keys: regex(#"^\s*-?\s*([\w.-]+)\s*:"#))
        let json = Language(keywords: words("true false null"), keys: regex(#"("[^"\n]*")\s*:"#))
        let css = Language(lineComments: [], keys: regex(#"([\w-]+)\s*:"#))
        let html = Language(tags: true)
        return [
            "swift": swift, "js": script, "javascript": script, "ts": script, "typescript": script, "jsx": script, "tsx": script,
            "python": python, "py": python, "go": go, "golang": go, "rust": rust, "rs": rust,
            "java": jvm, "kotlin": jvm, "kt": jvm, "scala": jvm, "c": c, "cpp": c, "c++": c, "h": c, "objc": c, "cs": jvm, "csharp": jvm,
            "ruby": ruby, "rb": ruby, "sh": shell, "bash": shell, "zsh": shell, "shell": shell, "console": shell,
            "sql": sql, "yaml": yaml, "yml": yaml, "json": json, "css": css, "scss": css,
            "html": html, "xml": html, "svg": html, "vue": html,
        ]
    }()

    private static let string = regex(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`[^`\n]*`"#)
    private static let number = regex(#"\b\d+(?:\.\d+)?\b"#)
    private static let word = regex(#"\b[A-Za-z_][A-Za-z0-9_]*\b"#)
    private static let tag = regex(#"</?([\w:-]+)|/?>"#)
    private static let attribute = regex(#"\s([\w:-]+)="#)
    private static let htmlComment = regex(#"<!--.*?(-->|$)"#)

    static func colors(for line: String, language name: String) -> [(NSRange, NSColor)] {
        let language = languages[name] ?? Language(lineComments: ["//", "#"])
        let text = line as NSString
        let all = NSRange(location: 0, length: text.length)
        var colors: [(NSRange, NSColor)] = []

        for match in number.matches(in: line, range: all) { colors.append((match.range, .systemPurple)) }
        for match in word.matches(in: line, range: all) {
            let token = text.substring(with: match.range)
            if language.keywords.contains(language.caseInsensitive ? token.lowercased() : token) {
                colors.append((match.range, .systemPink))
            } else if token.first?.isUppercase == true, !language.caseInsensitive, !language.tags {
                colors.append((match.range, .systemTeal))
            }
        }
        if language.tags {
            for match in tag.matches(in: line, range: all) { colors.append((match.range, .systemBlue)) }
            for match in attribute.matches(in: line, range: all) { colors.append((match.range(at: 1), .systemOrange)) }
        }
        if let keys = language.keys {
            for match in keys.matches(in: line, range: all) { colors.append((match.range(at: 1), .systemTeal)) }
        }
        let strings = string.matches(in: line, range: all).map(\.range)
        for range in strings { colors.append((range, .systemRed)) }

        // Comments last: they win over anything inside them, but a marker inside a string isn't one.
        for marker in language.lineComments {
            var search = NSRange(location: 0, length: text.length)
            while case let found = text.range(of: marker, range: search), found.location != NSNotFound {
                if !strings.contains(where: { NSLocationInRange(found.location, $0) }) {
                    colors.append((NSRange(location: found.location, length: text.length - found.location), .secondaryLabelColor))
                    break
                }
                search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
            }
        }
        if language.tags {
            for match in htmlComment.matches(in: line, range: all) { colors.append((match.range, .secondaryLabelColor)) }
        }
        return colors
    }
}
