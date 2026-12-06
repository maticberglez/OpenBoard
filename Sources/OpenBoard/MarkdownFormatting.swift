import AppKit
import SwiftUI

enum NoteTextColor: String, CaseIterable {
    case red, orange, green, blue, purple

    var title: String { rawValue.capitalized }
    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        }
    }

    var openingTag: String { "<span style=\"color: \(rawValue)\">" }
    static let closingTag = "</span>"
}

enum NoteInlineFormat: CaseIterable {
    case bold, italic, underline, strike, code, subscriptText

    var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strike: "Strikethrough"
        case .code: "Inline code"
        case .subscriptText: "Subscript"
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strike: "strikethrough"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .subscriptText: "textformat.subscript"
        }
    }

    var delimiters: (open: String, close: String) {
        switch self {
        case .bold: ("**", "**")
        case .italic: ("_", "_")
        case .underline: ("<u>", "</u>")
        case .strike: ("~~", "~~")
        case .code: ("`", "`")
        case .subscriptText: ("<sub>", "</sub>")
        }
    }
}

struct NoteFormattingToolbar: View {
    let active: Set<NoteInlineFormat>
    let apply: (NoteInlineFormat) -> Void
    let color: (NoteTextColor?) -> Void
    let link: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(NoteInlineFormat.allCases, id: \.self) { format in
                tool(format.symbol, format.title, active: active.contains(format)) { apply(format) }
            }
            Divider().frame(height: 18).padding(.horizontal, 3)
            tool("link", "Add link", action: link)
            Menu {
                Button("Default") { color(nil) }
                ForEach(NoteTextColor.allCases, id: \.self) { ink in
                    Button { color(ink) } label: {
                        Label(ink.title, systemImage: "circle.fill")
                            .foregroundStyle(Color(nsColor: ink.color))
                    }
                }
            } label: {
                Image(systemName: "paintpalette").font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Text color")
            .accessibilityLabel("Text color")
        }
        .padding(6)
        .fixedSize()
    }

    private func tool(_ symbol: String, _ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 29, height: 28)
                .background(active ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}
