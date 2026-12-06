import AppKit
import SwiftUI

@MainActor @Observable
final class NoteFormattingPresentation {
    struct Item {
        let toolbar: NoteFormattingToolbar
        let frame: CGRect
        let position: CGPoint
    }

    var item: Item?
}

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
    case bold, italic, underline, strike, code, subscriptText, superscriptText

    var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strike: "Strikethrough"
        case .code: "Inline code"
        case .subscriptText: "Subscript"
        case .superscriptText: "Superscript"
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
        case .superscriptText: "textformat.superscript"
        }
    }

    var delimiters: (open: String, close: String) {
        switch self {
        case .bold: ("<strong>", "</strong>")
        case .italic: ("<em>", "</em>")
        case .underline: ("<u>", "</u>")
        case .strike: ("~~", "~~")
        case .code: ("`", "`")
        case .subscriptText: ("<sub>", "</sub>")
        case .superscriptText: ("<sup>", "</sup>")
        }
    }

    var supportedDelimiters: [(open: String, close: String)] {
        switch self {
        case .bold: [delimiters, ("**", "**"), ("__", "__")]
        case .italic: [delimiters, ("_", "_"), ("*", "*")]
        default: [delimiters]
        }
    }
}

struct NoteFormattingToolbar: View {
    static let size = CGSize(width: 300, height: 40)
    @ViewState private var showsColors = false
    let active: Set<NoteInlineFormat>
    let apply: (NoteInlineFormat) -> Void
    let color: (NoteTextColor?) -> Void
    let link: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            if showsColors {
                tool("chevron.left", "Back to formatting") { showsColors = false }
                tool("circle.slash", "Default text color") { color(nil) }
                ForEach(NoteTextColor.allCases, id: \.self) { ink in
                    Button { color(ink) } label: {
                        Circle()
                            .fill(Color(nsColor: ink.color))
                            .overlay { Circle().strokeBorder(.primary.opacity(0.20)) }
                            .frame(width: 17, height: 17)
                            .frame(width: 29, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(ink.title)
                    .accessibilityLabel(ink.title)
                }
                Spacer(minLength: 0)
            } else {
                ForEach(NoteInlineFormat.allCases, id: \.self) { format in
                    tool(format.symbol, format.title, active: active.contains(format)) { apply(format) }
                }
                Divider().frame(height: 18).padding(.horizontal, 3)
                tool("link", "Add link", action: link)
                tool("paintpalette", "Text color") { showsColors = true }
            }
        }
        .padding(6)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator) }
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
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
