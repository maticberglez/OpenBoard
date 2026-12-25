import SwiftUI
#if !MOBILE
import AppKit
import QuickLook

@MainActor @Observable
final class NoteMenuPresentation {
    enum Kind { case formatting, blocks, link, image }

    struct Item {
        let owner: ObjectIdentifier
        let kind: Kind
        let content: AnyView
        let frame: CGRect
        let position: CGPoint
    }

    var item: Item?
    var zoomedImage: NSImage?
    @ObservationIgnored weak var editor: MarkdownTextView?
    private(set) var previewURL: URL? {
        didSet {
            if let oldValue, oldValue != previewURL {
                try? FileManager.default.removeItem(at: oldValue.deletingLastPathComponent())
            }
        }
    }

    func closePreview() { previewURL = nil }

    func preview(_ document: NoteDocument, data: Data) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            let url = directory.appendingPathComponent(document.name)
            try data.write(to: url, options: .atomic)
            previewURL = url
        } catch {
            try? FileManager.default.removeItem(at: directory)
            NSApp.presentError(error)
        }
    }
}

private struct NoteMenuKey: EnvironmentKey {
    static let defaultValue: NoteMenuPresentation? = nil
}

extension EnvironmentValues {
    var noteMenu: NoteMenuPresentation? {
        get { self[NoteMenuKey.self] }
        set { self[NoteMenuKey.self] = newValue }
    }
}

struct NoteMenus: ViewModifier {
    @ViewState private var menu = NoteMenuPresentation()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.noteMenu, menu)
            .quickLookPreview(Binding(get: { menu.previewURL }, set: { if $0 == nil { menu.closePreview() } }))
            .onDisappear { menu.closePreview() }
            .overlay {
                if let item = menu.item {
                    item.content
                        .noteMenuSurface()
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .id(item.kind)
                        .position(item.position)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: menu.item?.kind)
            .overlay {
                if let image = menu.zoomedImage {
                    NoteImagePreview(image: image) { menu.zoomedImage = nil }
                        .frame(width: 0, height: 0)
                }
            }
    }
}

private extension View {
    func noteMenuSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        return background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(.separator).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
    }
}

#endif

enum NoteTextColor: String, CaseIterable {
    case red, orange, green, blue, purple

    var title: String { rawValue.capitalized }
    #if !MOBILE
    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        }
    }

    #endif
    var openingTag: String { "<span style=\"color: \(rawValue)\">" }
    static let closingTag = "</span>"
}

enum NoteInlineFormat: CaseIterable {
    case bold, italic, underline, strike, code, subscriptText, superscriptText

    #if !MOBILE
    var emphasisTrait: NSFontTraitMask? {
        switch self {
        case .bold: .boldFontMask
        case .italic: .italicFontMask
        default: nil
        }
    }

    #endif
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
        case .strike: ("<s>", "</s>")
        case .code: ("<code>", "</code>")
        case .subscriptText: ("<sub>", "</sub>")
        case .superscriptText: ("<sup>", "</sup>")
        }
    }

}

#if !MOBILE
struct NoteFormattingToolbar: View {
    static let size = CGSize(width: 300, height: 40)
    @ViewState private var showsColors = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let active: Set<NoteInlineFormat>
    let apply: (NoteInlineFormat) -> Void
    let color: (NoteTextColor?) -> Void
    let link: () -> Void

    var body: some View {
        ZStack {
            if showsColors {
                HStack(spacing: 2) {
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
                        .buttonStyle(FormattingToolStyle())
                        .help(ink.title)
                        .accessibilityLabel(ink.title)
                    }
                    Spacer(minLength: 0)
                }
                .transition(.opacity.combined(with: .offset(x: 4)))
            } else {
                HStack(spacing: 2) {
                    ForEach(NoteInlineFormat.allCases, id: \.self) { format in
                        tool(format.symbol, format.title, active: active.contains(format)) { apply(format) }
                    }
                    Divider().frame(height: 18).padding(.horizontal, 3)
                    tool("link", "Add link", action: link)
                    tool("paintpalette", "Text color") { showsColors = true }
                }
                .transition(.opacity.combined(with: .offset(x: -4)))
            }
        }
        .padding(6)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { NoteMenuCursor(cursor: .arrow) }
        .onContinuousHover { phase in
            if case .active = phase { NSCursor.arrow.set() }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showsColors)
    }

    private func tool(_ symbol: String, _ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 29, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(FormattingToolStyle(active: active))
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct FormattingToolStyle: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        FormattingToolLabel(label: configuration.label, active: active)
    }

    private struct FormattingToolLabel: View {
        let label: ButtonStyleConfiguration.Label
        let active: Bool
        @ViewState private var hovered = false

        var body: some View {
            label
                .background(
                    hovered ? Color.gray.opacity(0.28) : active ? Color.accentColor.opacity(0.18) : .clear,
                    in: RoundedRectangle(cornerRadius: 5)
                )
                .onHover { hovered = $0 }
        }
    }
}
#endif
