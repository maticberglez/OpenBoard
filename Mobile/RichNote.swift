import SwiftUI
#if os(macOS)
typealias NoteFont = NSFont
typealias NoteColor = NSColor

private final class ChecklistCell: NSTextAttachmentCell {
    nonisolated override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -4) }
}
#else
import UIKit
typealias NoteFont = UIFont
typealias NoteColor = UIColor
#endif

// The text system edits visible characters only. These attributes carry the
// desktop storage syntax through selection changes, paste and undo.
enum RichNote {
    typealias Attributes = [NSAttributedString.Key: Any]
    static let tags = NSAttributedString.Key("OpenBoard.inline")
    static let source = NSAttributedString.Key("OpenBoard.marker")
    static let listIndent = NSAttributedString.Key("OpenBoard.listIndent")
    static let checked = NSAttributedString.Key("OpenBoard.checked")
    static let quote = NSAttributedString.Key("OpenBoard.quote")
    static let heading = NSAttributedString.Key("OpenBoard.heading")
    static let codeBlock = NSAttributedString.Key("OpenBoard.codeBlock")
    #if os(iOS)
    static var fontSize: CGFloat { UIFont.preferredFont(forTextStyle: .body).pointSize }
    #else
    static let fontSize: CGFloat = 17
    #endif
    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 5
        return style
    }()

    private static let codeParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 8
        style.headIndent = 8
        style.lineSpacing = 3
        style.paragraphSpacing = 2
        return style
    }()

    static func style(_ attributes: Attributes) -> Attributes {
        var result = attributes
        result[.paragraphStyle] = attributes[codeBlock] == nil ? paragraph : codeParagraph
        if let inset = attributes[listIndent] as? CGFloat {
            let list = paragraph.mutableCopy() as! NSMutableParagraphStyle
            list.firstLineHeadIndent = inset
            list.headIndent = inset + fontSize + 12
            list.paragraphSpacing = 7
            result[.paragraphStyle] = list
        }
        if attributes[quote] != nil {
            let quoted = paragraph.mutableCopy() as! NSMutableParagraphStyle
            quoted.firstLineHeadIndent = 3
            quoted.headIndent = 20
            result[.paragraphStyle] = quoted
        }
        if let marker = attributes[source] as? String, marker.hasPrefix("- ") || marker == "* " || marker == "> " {
            result[.kern] = 5
        } else {
            result[.kern] = nil
        }
        let formats = attributes[tags] as? [String] ?? []
        let level = attributes[heading] as? Int ?? 0
        let size = fontSize * ([1: 1.8, 2: 1.45, 3: 1.16][level] ?? 1)
        let bold = level > 0 || formats.contains("<strong>")
        let italic = formats.contains("<em>") || attributes[quote] != nil
        let mono = formats.contains("<code>") || attributes[codeBlock] != nil
        let weight: NoteFont.Weight = bold ? .bold : .regular
        var font = mono ? NoteFont.monospacedSystemFont(ofSize: size - 1, weight: weight)
                        : NoteFont.systemFont(ofSize: size, weight: weight)
        #if os(macOS)
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        result[.foregroundColor] = NoteColor.labelColor
        #else
        if italic, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        result[.foregroundColor] = NoteColor.label
        #endif

        if mono { result[.foregroundColor] = NoteColor.systemRed }
        if let color = NoteTextColor.allCases.first(where: { formats.contains($0.openingTag) }) {
            result[.foregroundColor] = NoteColor(Palette.color(color.rawValue))
        }
        result[.underlineStyle] = formats.contains("<u>") ? 1 : nil
        result[.strikethroughStyle] = formats.contains("<s>") || (attributes[checked] != nil && attributes[source] == nil) ? 1 : nil
        result[.backgroundColor] = mono ? NoteColor.systemGray.withAlphaComponent(0.13) : nil
        let offset = formats.contains("<sub>") ? -3 : formats.contains("<sup>") ? 5 : 0
        result[.baselineOffset] = offset
        result[.font] = offset == 0 ? font : NoteFont.systemFont(ofSize: 12, weight: weight)
        if let marker = attributes[source] as? String, marker.hasPrefix("```") {
            result[.font] = NoteFont.systemFont(ofSize: 1)
            result[.backgroundColor] = nil
        }
        return result
    }

    private static let delimiters = NoteInlineFormat.allCases.map(\.delimiters)
        + NoteTextColor.allCases.map { (open: $0.openingTag, close: NoteTextColor.closingTag) }
    private static let markdown = [("**", "<strong>"), ("__", "<strong>"), ("~~", "<s>"),
                                   ("`", "<code>"), ("*", "<em>"), ("_", "<em>")]

    private static func closing(_ tag: String) -> String {
        if tag.hasPrefix("](") { return tag }
        return delimiters.first { $0.open == tag }?.close ?? ""
    }

    private static func checkbox(_ checked: Bool) -> NSTextAttachment {
        let symbol = checked ? "checkmark.circle.fill" : "circle"
        let size = fontSize + 4
        let attachment = NSTextAttachment()
        #if os(macOS)
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
            .applying(.init(paletteColors: checked ? [.white, .systemOrange] : [.secondaryLabelColor]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: checked ? "Checked" : "Unchecked")?
            .withSymbolConfiguration(config) {
            let padded = NSImage(size: NSSize(width: size + 7, height: size), flipped: false) { _ in
                image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
                return true
            }
            attachment.attachmentCell = ChecklistCell(imageCell: padded)
        }
        #else
        let config = UIImage.SymbolConfiguration(pointSize: size, weight: .regular)
            .applying(UIImage.SymbolConfiguration(paletteColors: checked ? [.white, .systemOrange] : [.secondaryLabel]))
        let padded = CGSize(width: size + 8, height: size)
        attachment.image = UIGraphicsImageRenderer(size: padded).image { _ in
            UIImage(systemName: symbol, withConfiguration: config)?.withRenderingMode(.alwaysOriginal)
                .draw(in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        attachment.bounds = CGRect(origin: CGPoint(x: 0, y: -4), size: padded)
        #endif
        return attachment
    }

    static let saveWidth: CGFloat = 44

    @MainActor
    static func preview(_ file: PendingTaskImage, width: CGFloat, tint: Color, scheme: ColorScheme) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        func fitted(_ size: CGSize) -> CGSize {
            let ratio = min(1, width / max(1, size.width), 150 / max(1, size.height))
            return CGSize(width: size.width * ratio, height: size.height * ratio)
        }
        let isImage = file.mimeType.hasPrefix("image/")
        #if os(macOS)
        if isImage, let original = NSImage(data: file.data) {
            let image = NSImage(size: fitted(original.size), flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).addClip()
                original.draw(in: rect)
                return true
            }
            attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
            return attachment
        }
        #else
        if isImage, let original = UIImage(data: file.data) {
            let size = fitted(original.size)
            attachment.image = UIGraphicsImageRenderer(size: size).image { _ in
                let rect = CGRect(origin: .zero, size: size)
                UIBezierPath(roundedRect: rect, cornerRadius: 10).addClip()
                original.draw(in: rect)
            }
            attachment.bounds = CGRect(origin: .zero, size: size)
            return attachment
        }
        #endif

        let pdf = file.mimeType == "application/pdf"
        let size = ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file)
        let detail = (pdf ? "PDF" : "Plain text") + " · " + size
        let box = CGSize(width: min(width, 390), height: 64)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let row = HStack(spacing: 0) {
            Image(systemName: pdf ? "doc.richtext" : "doc.text")
                .foregroundStyle(tint)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: file.name).font(.system(size: 15, weight: .semibold)).truncationMode(.middle)
                Text(verbatim: detail).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "square.and.arrow.down")
                .foregroundStyle(.secondary)
                .frame(width: saveWidth)
        }
        .font(.system(size: 18, weight: .medium))
        .frame(width: box.width, height: box.height - 6)
        .background(.primary.opacity(scheme == .dark ? 0.08 : 0.035), in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.14), lineWidth: 0.6))
        .padding(.vertical, 3)
        .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: row)
        renderer.scale = 3
        #if os(macOS)
        if let image = renderer.nsImage { attachment.attachmentCell = NSTextAttachmentCell(imageCell: image) }
        #else
        attachment.image = renderer.uiImage
        attachment.bounds = CGRect(origin: .zero, size: box)
        attachment.accessibilityLabel = file.name + ", " + detail
        #endif
        return attachment
    }

    static func rule(width: CGFloat) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        let size = CGSize(width: max(1, width), height: 1)
        #if os(macOS)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.systemGray.withAlphaComponent(0.55).setFill()
            rect.fill()
            return true
        }
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        #else
        attachment.image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemGray.withAlphaComponent(0.55).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        attachment.bounds = CGRect(origin: CGPoint(x: 0, y: 5), size: size)
        #endif
        return attachment
    }

    static func render(_ text: String, width: CGFloat = 240) -> NSMutableAttributedString {
        let output = NSMutableAttributedString()
        var fenced = false
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index > 0 {
                // The preceding newline carries typing attributes even on an empty code line.
                output.append(NSAttributedString(string: "\n", attributes: style(fenced ? [codeBlock: true] : [:])))
            }
            var body = line
            var attributes: Attributes = [:]
            func marker(_ raw: String, _ symbol: String) {
                var info = attributes
                info[source] = raw
                output.append(NSAttributedString(string: symbol, attributes: style(info)))
                body.removeFirst(raw.count)
            }
            if line.hasPrefix("```") {
                fenced.toggle()
                if fenced { attributes[codeBlock] = true }
                marker(line, "\u{200B}")
                continue
            }
            if fenced {
                output.append(NSAttributedString(string: line, attributes: style([codeBlock: true])))
                continue
            }
            if let prefix = ["### ", "## ", "# "].first(where: line.hasPrefix) {
                attributes[heading] = prefix.count - 1
                marker(prefix, "\u{200B}")
            } else if line == "---" {
                attributes[.attachment] = rule(width: width)
                marker(line, "\u{FFFC}")
            }
            else if let list = NoteEdit.listPrefix(line) {
                let indent = list.prefix { $0 == " " || $0 == "\t" }
                let token = String(list.dropFirst(indent.count))
                let columns = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                attributes[listIndent] = CGFloat(min(columns, 24)) * 6
                if token.contains("[") {
                    if token.lowercased().contains("[x]") { attributes[checked] = true }
                    var info = attributes
                    info[source] = list
                    info[.attachment] = checkbox(token.lowercased().contains("[x]"))
                    info = style(info)
                    info[.kern] = nil
                    output.append(NSAttributedString(string: "\u{FFFC}", attributes: info))
                    body.removeFirst(list.count)
                } else {
                    marker(list, token.first?.isNumber == true ? token : "•")
                }
            } else if line.hasPrefix("> ") {
                attributes[quote] = true
                marker("> ", "❝")
            }
            appendInline(body, attributes: attributes, to: output)
        }
        return output
    }

    private static let literals = try! NSRegularExpression(pattern: #"<code>(.+?)</code>|\x60([^\x60]+)\x60"#)
    private static let link = try! NSRegularExpression(pattern: #"!?(?:\[([^\]]*)\])\(([^)]+)\)"#)
    private static func appendInline(_ line: String, attributes: Attributes, to output: NSMutableAttributedString) {
        let run = NSMutableAttributedString(string: line, attributes: attributes)
        // Keep links and emphasis inside inline code literal through the other passes.
        let literal = NSAttributedString.Key("OpenBoard.literal")
        for match in literals.matches(in: line, range: NSRange(location: 0, length: run.length)).reversed() {
            let inner = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
            var info = attributes
            info[literal] = (line as NSString).substring(with: inner)
            run.replaceCharacters(in: match.range, with: NSAttributedString(string: "\u{FFFC}", attributes: info))
        }
        func decorate(_ range: NSRange, _ tag: String) {
            let copy = NSAttributedString(attributedString: run)
            copy.enumerateAttribute(tags, in: range) { value, part, _ in
                run.addAttribute(tags, value: (value as? [String] ?? []) + [tag], range: part)
            }
        }
        let linkedText = run.string
        for match in link.matches(in: linkedText, range: NSRange(location: 0, length: run.length)).reversed() {
            let raw = (linkedText as NSString).substring(with: match.range)
            let url = (linkedText as NSString).substring(with: match.range(at: 2))
            if raw.contains("\u{FFFC}") { continue }
            if raw.hasPrefix("!") {
                run.replaceCharacters(in: match.range, with: NSAttributedString(string: "▧", attributes: [source: raw]))
            } else {
                let name = (linkedText as NSString).substring(with: match.range(at: 1))
                run.replaceCharacters(in: match.range, with: name)
                decorate(NSRange(location: match.range.location, length: name.utf16.count), "](\(url))")
            }
        }
        let pairs = delimiters.map { ($0.open, $0.close, $0.open) } + markdown.map { ($0.0, $0.0, $0.1) }
        for (open, close, tag) in pairs {
            guard run.string.contains(open) else { continue }
            let start = NSRegularExpression.escapedPattern(for: open)
            let end = NSRegularExpression.escapedPattern(for: close)
            let boundary = open.hasPrefix("_") ? #"(?<!\w)"# : ""
            let regex = try! NSRegularExpression(pattern: boundary + start + "(.+?)" + end)
            for match in regex.matches(in: run.string, range: NSRange(location: 0, length: run.length)).reversed() {
                let inner = match.range(at: 1)
                run.deleteCharacters(in: NSRange(location: NSMaxRange(inner), length: close.utf16.count))
                decorate(inner, tag)
                run.deleteCharacters(in: NSRange(location: match.range.location, length: open.utf16.count))
            }
        }
        run.enumerateAttributes(in: NSRange(location: 0, length: run.length)) { info, range, _ in
            var info = info
            let code = info.removeValue(forKey: literal) as? String
            if code != nil { info[tags] = (info[tags] as? [String] ?? []) + ["<code>"] }
            var styled = style(info)
            if let value = (info[tags] as? [String])?.first(where: { $0.hasPrefix("](") }) {
                styled[.link] = String(value.dropFirst(2).dropLast())
            }
            output.append(NSAttributedString(string: code ?? (run.string as NSString).substring(with: range), attributes: styled))
        }
    }

    static func encode(_ text: NSAttributedString) -> String {
        var result = ""
        var stack: [String] = []
        func transition(to next: [String]) {
            let shared = zip(stack, next).prefix { $0 == $1 }.count
            for tag in stack.dropFirst(shared).reversed() { result += closing(tag) }
            for tag in next.dropFirst(shared) { result += tag.hasPrefix("](") ? "[" : tag }
            stack = next
        }
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { info, range, _ in
            let raw = (text.string as NSString).substring(with: range)
            if let marker = info[source] as? String {
                transition(to: [])
                result += marker
                return
            }
            for (index, part) in raw.components(separatedBy: "\n").enumerated() {
                if index > 0 { transition(to: []); result += "\n" }
                if !part.isEmpty {
                    transition(to: info[tags] as? [String] ?? [])
                    result += part
                }
            }
        }
        transition(to: [])
        return result
    }

    static func toggled(_ tag: String, in attributes: Attributes, remove: Bool) -> Attributes {
        var edited = attributes
        var values = attributes[tags] as? [String] ?? []
        if tag.hasPrefix("<span") { values.removeAll { $0.hasPrefix("<span") } }
        if !remove && (tag == "<sup>" || tag == "<sub>") {
            values.removeAll { $0 == "<sub>" || $0 == "<sup>" }
        }
        if remove { values.removeAll { $0 == tag } }
        else if !values.contains(tag) { values.append(tag) }
        edited[tags] = values
        edited[source] = nil
        return style(edited)
    }
}
