import SwiftUI

struct NoteEdit {
    var text: String
    var range: NSRange

    mutating func replace(_ replacement: String, selecting selected: NSRange? = nil) {
        let start = range.location
        text = (text as NSString).replacingCharacters(in: range, with: replacement)
        range = selected.map { NSRange(location: start + $0.location, length: $0.length) }
            ?? NSRange(location: start + replacement.utf16.count, length: 0)
    }

    mutating func wrap(_ open: String, _ close: String) {
        let source = text as NSString
        let value = source.substring(with: range)
        let before = source.substring(to: range.location)
        let after = source.substring(from: NSMaxRange(range))
        if before.hasSuffix(open), after.hasPrefix(close) {
            range.location -= open.utf16.count
            range.length += (open + close).utf16.count
            replace(value, selecting: NSRange(location: 0, length: value.utf16.count))
        } else {
            replace(open + value + close, selecting: NSRange(location: open.utf16.count, length: range.length))
        }
    }

    mutating func block(_ command: MarkdownBlockCommand) {
        if let trigger = MarkdownBlockCommand.trigger(in: text, selection: range) {
            range = trigger.range
            replace(command.insertion, selecting: command.selection)
            return
        }
        let source = text as NSString
        if command.id == "image" || command.id == "divider" || command.id == "code" {
            if command.id == "code", range.length > 0 { wrap("```\n", "\n```") }
            else { replace(command.insertion, selecting: command.selection) }
            return
        }
        range = source.lineRange(for: range)
        let lines = source.substring(with: range)
        let newline = lines.hasSuffix("\n")
        let content = newline ? String(lines.dropLast()) : lines
        let parts = content.components(separatedBy: "\n")
        let result = parts.enumerated().map { index, line in
            let prefix = command.id == "number" ? "\(index + 1). " : command.insertion
            if line.hasPrefix(prefix) { return String(line.dropFirst(prefix.count)) }
            let body = line.replacingOccurrences(of: #"^(?:#{1,3} |[-*] (?:\[[xX ]\] )?|\d+\. |> )"#,
                                                 with: "", options: .regularExpression)
            return prefix + body
        }.joined(separator: "\n")
        replace(result + (newline ? "\n" : ""), selecting: NSRange(location: result.utf16.count, length: 0))
    }

    mutating func continueList() {
        let source = text as NSString
        guard range.length == 0, range.location > 0, source.character(at: range.location - 1) == 10 else { return }
        let previous = source.substring(to: range.location - 1).components(separatedBy: "\n").last ?? ""
        guard let match = previous.range(of: #"^\s*(?:[-*] (?:\[[xX ]\] )?|\d+\. |> )"#, options: .regularExpression) else { return }
        var prefix = String(previous[match])
        if prefix == previous {
            range = NSRange(location: range.location - 1 - previous.utf16.count, length: previous.utf16.count + 1)
            replace("")
            return
        }
        if let digits = prefix.range(of: #"\d+"#, options: .regularExpression),
           let number = Int(prefix[digits]), number < Int.max {
            prefix.replaceSubrange(digits, with: String(number + 1))
        }
        replace(prefix.replacingOccurrences(of: "[x]", with: "[ ]", options: .caseInsensitive))
    }
}

struct NoteTools: View {
    let edit: ((inout NoteEdit) -> Void) -> Void
    let attach: () -> Void
    let done: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(NoteInlineFormat.allCases, id: \.title) { format in
                    Button(format.title, systemImage: format.symbol) {
                        edit { $0.wrap(format.delimiters.open, format.delimiters.close) }
                    }
                }
                Divider()
                ForEach(NoteTextColor.allCases, id: \.rawValue) { color in
                    Button { edit { $0.wrap(color.openingTag, NoteTextColor.closingTag) } } label: {
                        Label(color.title, systemImage: "circle.fill").foregroundStyle(Palette.color(color.rawValue))
                    }
                }
            } label: { icon("textformat", "Format") }
            Menu {
                ForEach(MarkdownBlockCommand.all) { command in
                    Button(command.title, systemImage: command.symbol) { edit { $0.block(command) } }
                }
            } label: { icon("list.bullet", "Lists and blocks") }
            Button {
                if let check = MarkdownBlockCommand.all.first(where: { $0.id == "check" }) {
                    edit { $0.block(check) }
                }
            } label: { icon("checklist", "Checklist") }
            Button {
                edit { change in
                    let label = (change.text as NSString).substring(with: change.range)
                    let prefix = "[" + (label.isEmpty ? "Link" : label) + "]("
                    change.replace(prefix + "https://)", selecting: NSRange(location: prefix.utf16.count, length: 8))
                }
            } label: { icon("link", "Insert link") }
            Button(action: attach) { icon("paperclip", "Attach image") }
            Button(action: done) { icon("checkmark", "Finish editing notes") }
        }
        .buttonStyle(.plain).menuIndicator(.hidden).padding(.horizontal, 4)
        .phoneGlass(Capsule(), interactive: false)
    }

    private func icon(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 42).contentShape(Rectangle())
            .accessibilityLabel(label).help(label)
    }
}
