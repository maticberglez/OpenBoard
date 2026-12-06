import Foundation

/// Markdown stays the stored format; block commands only insert ordinary Markdown text.
struct MarkdownBlockCommand: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let keywords: String
    let insertion: String
    var selection: NSRange? = nil

    var iconSize: CGFloat {
        switch id {
        case "h1": 17
        case "h2": 14
        case "h3": 11
        default: 13
        }
    }

    static let all: [Self] = [
        .init(id: "h1", title: "Heading 1", symbol: "textformat", keywords: "h1 title", insertion: "# "),
        .init(id: "h2", title: "Heading 2", symbol: "textformat", keywords: "h2 subtitle", insertion: "## "),
        .init(id: "h3", title: "Heading 3", symbol: "textformat", keywords: "h3", insertion: "### "),
        .init(id: "bullet", title: "Bulleted list", symbol: "list.bullet", keywords: "unordered bullet list", insertion: "- "),
        .init(id: "number", title: "Numbered list", symbol: "list.number", keywords: "ordered list", insertion: "1. "),
        .init(id: "check", title: "Checklist", symbol: "checklist", keywords: "todo task check", insertion: "- [ ] "),
        .init(id: "quote", title: "Quote", symbol: "text.quote", keywords: "blockquote", insertion: "> "),
        .init(id: "code", title: "Code block", symbol: "chevron.left.forwardslash.chevron.right", keywords: "code fence", insertion: "```\n\n```", selection: NSRange(location: 4, length: 0)),
        .init(id: "divider", title: "Divider", symbol: "minus", keywords: "rule separator", insertion: "---\n"),
        .init(id: "link", title: "Link", symbol: "link", keywords: "url hyperlink", insertion: "[Link](https://)", selection: NSRange(location: 7, length: 8)),
        .init(id: "image", title: "Image", symbol: "photo", keywords: "picture photo image", insertion: "![Image](https://)", selection: NSRange(location: 9, length: 8)),
    ]

    static func matching(_ query: String) -> [Self] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        return all.filter { command in
            let terms = "\(command.title) \(command.keywords)".lowercased()
            return words.allSatisfy { terms.contains($0) }
        }
    }

    /// An independent slash can start a command anywhere on a line without matching a URL or path.
    static func trigger(in text: String, selection: NSRange) -> (range: NSRange, query: String)? {
        let source = text as NSString
        guard selection.length == 0, selection.location <= source.length else { return nil }
        let paragraph = source.paragraphRange(for: selection)
        let prefixRange = NSRange(location: paragraph.location, length: selection.location - paragraph.location)
        let prefix = source.substring(with: prefixRange)
        guard let slash = prefix.lastIndex(of: "/"),
              slash == prefix.startIndex || prefix[prefix.index(before: slash)].isWhitespace
        else { return nil }
        let query = prefix[prefix.index(after: slash)...]
        guard query.utf16.count <= 40 else { return nil }
        let length = query.utf16.count + 1
        return (NSRange(location: selection.location - length, length: length), String(query))
    }
}
