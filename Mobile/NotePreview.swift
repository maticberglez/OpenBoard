import SwiftUI

struct NotePreview: View {
    @Binding var notes: String

    private struct Line {
        var text: String
        var code: Bool
    }

    private var lines: [Line] {
        var code = false
        return notes.components(separatedBy: "\n").map { line in
            if line.hasPrefix("```") { code.toggle() }
            return Line(text: line, code: code)
        }
    }

    var body: some View {
        let content = lines
        VStack(alignment: .leading, spacing: 6) {
            ForEach(content.indices, id: \.self) { i in
                let line = content[i].text
                if line.hasPrefix("```") {
                    Divider()
                } else if content[i].code {
                    Text(verbatim: line).font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading).background(.primary.opacity(0.06))
                } else if line.hasPrefix("- [ ] ") || line.lowercased().hasPrefix("- [x] ") {
                    let checked = !line.hasPrefix("- [ ] ")
                    Button {
                        var updated = content.map(\.text)
                        updated[i] = (checked ? "- [ ] " : "- [x] ") + line.dropFirst(6)
                        notes = updated.joined(separator: "\n")
                    } label: {
                        HStack {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            inline(String(line.dropFirst(6))).strikethrough(checked)
                        }.frame(minHeight: 34)
                    }
                } else if line == "---" { Divider() }
                else if line.hasPrefix("# ") { inline(String(line.dropFirst(2))).font(.title2.bold()) }
                else if line.hasPrefix("## ") { inline(String(line.dropFirst(3))).font(.title3.bold()) }
                else if line.hasPrefix("### ") { inline(String(line.dropFirst(4))).font(.headline) }
                else if line.hasPrefix("> ") {
                    inline(String(line.dropFirst(2))).foregroundStyle(.secondary).padding(.leading, 10)
                        .overlay(alignment: .leading) { Capsule().fill(.secondary).frame(width: 3) }
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    inline("• " + line.dropFirst(2))
                } else if !line.hasPrefix("![") || !line.contains("openboard-attachment://") {
                    inline(line)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding().tile()
    }

    // Interpret the same inline tags that the desktop formatting toolbar writes.
    private func inline(_ source: String, depth: Int = 0) -> Text {
        let pairs = NoteInlineFormat.allCases.map(\.delimiters)
            + NoteTextColor.allCases.map { (open: $0.openingTag, close: NoteTextColor.closingTag) }
        guard depth < 24, let tag = pairs.compactMap({ pair in
            source.range(of: pair.open).map { (range: $0, pair: pair) }
        }).min(by: { $0.range.lowerBound < $1.range.lowerBound }),
              let end = source.range(of: tag.pair.close, range: tag.range.upperBound..<source.endIndex)
        else { return Text((try? AttributedString(markdown: source)) ?? AttributedString(source)) }
        let raw = String(source[tag.range.upperBound..<end.lowerBound])
        let inner = inline(raw, depth: depth + 1)
        let styled: Text
        switch tag.pair.open {
        case "<strong>": styled = inner.bold()
        case "<em>": styled = inner.italic()
        case "<s>": styled = inner.strikethrough()
        case "<u>": styled = inner.underline()
        case "<code>": styled = Text(verbatim: raw).monospaced()
        case "<sup>": styled = inner.font(.caption).baselineOffset(5)
        case "<sub>": styled = inner.font(.caption).baselineOffset(-3)
        default:
            let color = NoteTextColor.allCases.first { $0.openingTag == tag.pair.open }
            styled = inner.foregroundColor(Palette.color(color?.rawValue ?? "gray"))
        }
        let before = inline(String(source[..<tag.range.lowerBound]), depth: depth + 1)
        let after = inline(String(source[end.upperBound...]), depth: depth + 1)
        return Text("\(before)\(styled)\(after)")
    }
}
