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

    static func listPrefix(_ line: String) -> String? {
        guard let range = line.range(of: #"^[ \t]*(?:[-*] (?:\[[xX ]\] )?|\d+\. )"#, options: .regularExpression) else { return nil }
        return String(line[range])
    }

    static func outdent(_ line: String) -> String {
        if line.first == "\t" { return String(line.dropFirst()) }
        return String(line.dropFirst(min(4, line.prefix { $0 == " " }.count)))
    }

    mutating func block(_ command: MarkdownBlockCommand) {
        if let trigger = MarkdownBlockCommand.trigger(in: text, selection: range) {
            range = trigger.range
            replace(command.insertion, selecting: command.selection)
            return
        }
        let source = text as NSString
        range = source.lineRange(for: range)
        let lines = source.substring(with: range)
        let newline = lines.hasSuffix("\n")
        let content = newline ? String(lines.dropLast()) : lines
        let parts = content.components(separatedBy: "\n")
        let result = parts.enumerated().map { index, line in
            let prefix = command.id == "number" ? "\(index + 1). " : command.insertion
            if let existing = Self.listPrefix(line) {
                let indent = existing.prefix { $0 == " " || $0 == "\t" }
                let token = existing.dropFirst(indent.count)
                let body = String(line.dropFirst(existing.count))
                if (command.id == "check" && token.contains("[")) ||
                    (command.id == "number" && token.first?.isNumber == true) ||
                    (command.id == "bullet" && (token == "- " || token == "* ")) { return body }
                let padding = ["check", "bullet", "number"].contains(command.id) ? String(indent) : ""
                return padding + prefix + body
            }
            if line.hasPrefix(prefix) { return String(line.dropFirst(prefix.count)) }
            let body = line.replacingOccurrences(of: #"^(?:#{1,3} |> )"#, with: "", options: .regularExpression)
            return prefix + body
        }.joined(separator: "\n")
        replace(result + (newline ? "\n" : ""), selecting: NSRange(location: result.utf16.count, length: 0))
    }

    mutating func continueList() {
        let source = text as NSString
        guard range.length == 0, range.location > 0, source.character(at: range.location - 1) == 10 else { return }
        let previous = source.substring(to: range.location - 1).components(separatedBy: "\n").last ?? ""
        guard let match = previous.range(of: #"^\s*(?:[-*] (?:\[[xX ]\] )?|\d+\. )"#, options: .regularExpression) else { return }
        var prefix = String(previous[match])
        if prefix == previous {
            range = NSRange(location: range.location - 1 - previous.utf16.count, length: previous.utf16.count + 1)
            replace(prefix.first?.isWhitespace == true ? Self.outdent(prefix) : "")
            return
        }
        if let digits = prefix.range(of: #"\d+"#, options: .regularExpression),
           let number = Int(prefix[digits]), number < Int.max {
            prefix.replaceSubrange(digits, with: String(number + 1))
        }
        replace(prefix.replacingOccurrences(of: "[x]", with: "[ ]", options: .caseInsensitive))
    }
}

private extension NoteTextColor {
    var swatch: Image {
        let size = CGSize(width: 16, height: 16)
        let rect = CGRect(origin: .zero, size: size)
        let ink = NoteColor(Palette.color(rawValue))
        #if os(iOS)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            ink.setFill()
            UIBezierPath(ovalIn: rect).fill()
        }
        return Image(uiImage: image.withRenderingMode(.alwaysOriginal)).renderingMode(.original)
        #else
        return Image(nsImage: NSImage(size: size, flipped: false) { bounds in
            ink.setFill()
            NSBezierPath(ovalIn: bounds).fill()
            return true
        }).renderingMode(.original)
        #endif
    }
}

struct NoteTools: View {
    @ObservedObject var session: NoteSession
    let block: (MarkdownBlockCommand) -> Void
    let link: () -> Void
    let attach: () -> Void
    let photo: () -> Void

    @ViewBuilder private var attachmentOptions: some View {
        #if os(iOS)
        Button("Photo Library", systemImage: "photo.on.rectangle", action: photo)
        #endif
        Button("Choose File", systemImage: "folder", action: attach)
    }

    var body: some View {
        HStack(spacing: 0) {
            if session.coding {
                Button(action: session.exitCode) {
                    Label("Exit code", systemImage: "arrow.turn.down.right")
                        .font(.phoneBody.weight(.medium)).frame(minHeight: 44)
                }.padding(.leading, 14)
                Spacer()
            } else {
                Menu {
                    ForEach(NoteInlineFormat.allCases, id: \.title) { format in
                        Button(format.title, systemImage: format.symbol) {
                            session.toggle(format.delimiters.open)
                        }
                    }
                    Divider()
                    ForEach(NoteTextColor.allCases, id: \.rawValue) { color in
                        Button { session.toggle(color.openingTag) } label: {
                            Label { Text(color.title) } icon: { color.swatch }
                        }
                    }
                    if session.inList {
                        Divider()
                        Button("Insert link", systemImage: "link", action: link)
                        Menu("Attach", systemImage: "paperclip") { attachmentOptions }
                    }
                } label: { icon("textformat", "Format") }
                Menu {
                    ForEach(MarkdownBlockCommand.all.filter { $0.id != "image" }) { command in
                        Button(command.title, systemImage: command.symbol) { block(command) }
                    }
                } label: { icon("list.bullet", "Lists and blocks") }
                Button {
                    if let check = MarkdownBlockCommand.all.first(where: { $0.id == "check" }) {
                        block(check)
                    }
                } label: { icon("checklist", "Checklist") }
                if session.inList {
                    Button { session.indent(out: true) } label: { icon("decrease.indent", "Outdent") }
                    Button { session.indent(out: false) } label: { icon("increase.indent", "Indent") }
                } else {
                    Button(action: link) { icon("link", "Insert link") }
                    Menu { attachmentOptions } label: { icon("paperclip", "Attach file") }
                }
            }
            Button(action: session.finish) { icon("checkmark", "Finish editing notes").frame(maxWidth: session.coding ? 48 : nil) }
        }
        .tint(.primary).buttonStyle(PhonePress()).menuIndicator(.hidden).padding(.horizontal, 4)
        .phoneGlass(Capsule(), interactive: false)
        #if os(iOS)
        .padding(.horizontal, 14)
        #endif
    }

    private func icon(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol).font(.system(size: 21, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            .accessibilityLabel(label).help(label)
    }
}
