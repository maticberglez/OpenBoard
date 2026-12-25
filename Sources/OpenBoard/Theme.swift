#if !MOBILE
import OpenBoardCore
#endif
import SwiftUI

/// Color tokens stored with projects and labels. Unknown tokens fall back to gray.
enum Palette {
    static let tokens = ["indigo", "blue", "teal", "green", "yellow", "orange", "red", "pink", "purple", "gray"]

    static func color(_ token: String) -> Color {
        switch token {
        case "indigo": .indigo
        case "blue": .blue
        case "teal": .teal
        case "green": .green
        case "yellow": .yellow
        case "orange": .orange
        case "red": .red
        case "pink": .pink
        case "purple": .purple
        default: .gray
        }
    }
}

enum ProjectIcons {
    /// Filled symbols for the Icon tab of `IconPicker`. Older projects may use outline names; any SF
    /// Symbol name still shows.
    static let all = [
        "star.fill", "bookmark.fill", "heart.fill", "flag.fill", "bolt.fill", "triangle.fill", "asterisk", "bell.fill",
        "lightbulb.fill", "square.on.circle.fill", "square.grid.2x2.fill", "circle.grid.3x3.fill",
        "square.stack.3d.up.fill", "cylinder.split.1x2.fill", "tray.fill", "square.on.square.fill",
        "folder.fill", "tray.full.fill", "calendar", "envelope.fill", "checkmark.square.fill", "doc.fill", "book.fill",
        "ellipsis.bubble.fill", "person.2.fill", "apple.terminal.fill", "wrench.and.screwdriver.fill", "square.fill",
        "oval.fill", "circle.fill", "moon.fill", "sun.max.fill", "globe.americas.fill", "leaf.fill", "cloud.fill",
        "pawprint.fill", "basket.fill", "gift.fill", "bed.double.fill", "fork.knife", "dumbbell.fill", "airplane",
        "music.note", "paintpalette.fill", "video.fill", "bandage.fill", "chevron.left.forwardslash.chevron.right",
        "baseball.fill", "house.fill", "briefcase.fill", "cart.fill", "camera.fill", "gamecontroller.fill",
        "graduationcap.fill", "sparkles", "chart.bar.fill", "paintbrush.fill", "building.2.fill", "car.fill",
        "figure.run", "brain.head.profile", "flame.fill", "tag.fill", "key.fill", "lock.fill", "mappin",
        "cup.and.saucer.fill", "scissors", "wand.and.stars", "puzzlepiece.fill", "trophy.fill", "target", "hammer.fill",
        "globe", "laptopcomputer", "iphone", "headphones", "film.fill", "photo.fill", "newspaper.fill",
        "cross.case.fill", "stethoscope", "pills.fill", "dollarsign.circle.fill", "creditcard.fill", "banknote.fill",
        "chart.pie.fill", "link", "server.rack", "cpu.fill", "antenna.radiowaves.left.and.right", "network",
        "shield.fill", "eye.fill", "hand.raised.fill", "atom", "flask.fill", "tree.fill", "mountain.2.fill", "snowflake",
        "drop.fill", "bicycle", "sailboat.fill", "tram.fill", "shippingbox.fill", "list.bullet.clipboard.fill",
        "pencil", "note.text", "bubble.left.and.bubble.right.fill", "phone.fill", "face.smiling.inverse",
    ]

    /// A project icon is an SF Symbol name or a single emoji.
    static func isEmoji(_ icon: String) -> Bool {
        guard let first = icon.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && first.value > 0x7F)
    }
}

/// A project icon on its own: the SF Symbol, or the emoji.
struct ProjectGlyph: View {
    let icon: String
    var size: CGFloat = 12

    var body: some View {
        if icon.isEmpty {
            // No icon (removed with the picker's trash): a dot, like Arc's spaces without one.
            Circle().frame(width: size * 0.6, height: size * 0.6)
        } else if ProjectIcons.isEmoji(icon) {
            Text(icon).font(.system(size: size * 1.15))
        } else {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
        }
    }
}

struct ProjectTile: View {
    let icon: String
    var size: CGFloat = 20

    /// The project's symbol or emoji on its own, no colored tile behind it.
    var body: some View {
        Group {
            if ProjectIcons.isEmoji(icon) {
                Text(icon)
                    .font(.system(size: size * 0.7))
            } else {
                // No icon shows a folder here; the bottom bar shows a dot instead (`ProjectGlyph`).
                Image(systemName: icon.isEmpty ? "folder.fill" : icon)
                    .font(.system(size: size * 0.62, weight: .medium))
                    .foregroundStyle(.primary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct TaskKindStyle {
    let title: String
    let symbol: String
    let color: Color
}

/// The small tinted tile in front of a task title.
struct KindIcon: View {
    let style: TaskKindStyle
    var size: CGFloat = 16

    var body: some View {
        Image(systemName: style.symbol)
            .font(.system(size: size * 0.62, weight: .semibold))
            .foregroundStyle(style.color)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(style.color.opacity(0.14)))
            .help(style.title)
            .accessibilityLabel(style.title)
    }
}

extension Priority {
    static let all: [Priority] = [.urgent, .high, .medium, .low, .noPriority]

    var symbol: String {
        switch self {
        case .urgent: "exclamationmark.triangle.fill"
        case .high: "arrow.up.circle.fill"
        case .medium: "equal.circle.fill"
        case .low: "arrow.down.circle.fill"
        case .noPriority: "minus.circle"
        }
    }

    var title: String {
        switch self {
        case .urgent: "Urgent"
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        case .noPriority: "No priority"
        }
    }
}

struct PriorityIcon: View {
    let priority: Priority

    var body: some View {
        Group {
            switch priority {
            case .urgent:
                Image(systemName: "exclamationmark.square.fill").foregroundStyle(.red)
            case .high:
                Image(systemName: "cellularbars", variableValue: 1).foregroundStyle(.orange)
            case .medium:
                Image(systemName: "cellularbars", variableValue: 0.67).foregroundStyle(.yellow)
            case .low:
                Image(systemName: "cellularbars", variableValue: 0.34).foregroundStyle(.blue)
            case .noPriority:
                Image(systemName: "minus").foregroundStyle(.tertiary)
            }
        }
        .help(priority.title)
        .accessibilityLabel(priority.title)
    }
}

/// Match the solid swatch in task details across the board and editor.
struct TaskLabelDot: View {
    let color: Color
    #if MOBILE
    nonisolated static let diameter: CGFloat = 10
    #else
    nonisolated static let diameter: CGFloat = 8
    #endif

    var body: some View {
        Circle().fill(color)
            .frame(width: Self.diameter, height: Self.diameter)
            .accessibilityHidden(true)
    }
}

/// A small bordered pill, the building block of card properties.
struct Chip<Content: View>: View {
    enum Style { case standard, priority, capsule }
    var style: Style = .standard
    var tint: Color?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 4) { content }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, style == .capsule ? 8 : 6)
            .frame(height: 20)
            .background {
                if style == .capsule {
                    Capsule().fill(tint?.opacity(0.19) ?? .clear)
                        .overlay(Capsule().strokeBorder(tint?.opacity(0.55) ?? Color.primary.opacity(0.16)))
                } else {
                    let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
                    if style == .priority {
                        shape.fill(.primary.opacity(0.06))
                            .overlay(shape.strokeBorder(.primary.opacity(0.16)))
                    } else {
                        shape.fill(.background.opacity(0.6)).overlay(shape.strokeBorder(.separator))
                    }
                }
            }
    }
}

struct LabelChip: View {
    let label: TaskLabel

    var body: some View {
        let color = Palette.color(label.color)
        Chip(style: .capsule, tint: color) {
            TaskLabelDot(color: color)
            Text(label.name).lineLimit(1)
        }
    }
}

#if !MOBILE
/// Native menus recognise Label's icon slot; a precoloured image keeps the label's swatch there.
struct LabelMenuItem: View {
    let label: TaskLabel

    private var swatch: NSImage {
        let color = NSColor(Palette.color(label.color))
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            color.setFill()
            let inset = (rect.width - TaskLabelDot.diameter) / 2
            NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    var body: some View {
        Label {
            Text(label.name)
        } icon: {
            Image(nsImage: swatch)
        }
    }
}

#endif

/// Lays children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width && !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

extension View {
    /// Liquid Glass on macOS 26 and later; the regular material on macOS 15.
    @ViewBuilder
    func liquidGlass(in shape: some Shape, interactive: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26, iOS 26, *) {
            glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

}

#if !MOBILE
extension View {
    /// A Liquid Glass capsule button on macOS 26 and later (`GlassCapsuleButtonStyle`), bordered before.
    /// Prominent, for a view's main action, makes the label bolder (and bordered-prominent before 26).
    /// Circle, for an icon-only label, makes it round.
    @ViewBuilder
    func glassButton(prominent: Bool = false, circle: Bool = false) -> some View {
        if #available(macOS 26, *) {
            buttonStyle(GlassCapsuleButtonStyle(prominent: prominent, isCircle: circle))
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    /// A menu shown as a glass button, like `glassButton()`.
    @ViewBuilder
    func glassMenu(prominent: Bool = false, circle: Bool = false) -> some View {
        if #available(macOS 26, *) {
            menuStyle(.button)
                .buttonStyle(GlassCapsuleButtonStyle(prominent: prominent, isCircle: circle))
                .menuIndicator(.hidden)
                .fixedSize()
        } else {
            menuStyle(.button)
                .buttonStyle(.bordered)
                .menuIndicator(.hidden)
                .fixedSize()
        }
    }
}

/// A label on a capsule of Liquid Glass (the regular material before macOS 26), sized by the control
/// size. Icon-only labels come out round. The look of every glass button and glass menu in the app.
/// Prominent (a view's main action) is the same clear glass with a bolder label: no accent color.
struct GlassCapsule<Label: View>: View {
    var prominent = false
    var isPressed = false
    /// For icon-only labels: a circle as tall as the capsule would be.
    var isCircle = false
    @ViewBuilder let label: () -> Label
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    private var height: CGFloat {
        switch controlSize {
        case .mini, .small: 24
        case .large, .extraLarge: 34
        default: 28
        }
    }

    var body: some View {
        label()
            .font((controlSize == .mini || controlSize == .small ? Font.callout : .body).weight(prominent ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(Color(nsColor: .labelColor))
            .padding(.horizontal, isCircle ? 0 : height * 0.42)
            .frame(minWidth: height, minHeight: height)
            // A circle is exactly as wide as it is tall, whatever the label measures.
            .frame(width: isCircle ? height : nil, height: isCircle ? height : nil)
            .contentShape(Capsule())
            .liquidGlass(in: Capsule(), interactive: true)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(isPressed ? 0.97 : 1)
    }
}

/// Buttons as `GlassCapsule`s. Use `glassButton()`, which keeps bordered buttons before macOS 26.
struct GlassCapsuleButtonStyle: ButtonStyle {
    var prominent = false
    var isCircle = false

    func makeBody(configuration: Configuration) -> some View {
        GlassCapsule(prominent: prominent, isPressed: configuration.isPressed, isCircle: isCircle) { configuration.label }
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// A row of choices on a glass capsule, the chosen one on an accent thumb that slides between them:
/// the task panel's Details and History, the icon picker's Symbols and Emoji.
struct GlassTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var tabHeight: CGFloat = 22
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isSelected ? Color.white : Color(nsColor: .labelColor))
                        .frame(maxWidth: .infinity)
                        .frame(height: tabHeight)
                        .background {
                            if isSelected {
                                Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .liquidGlass(in: Capsule(), interactive: true)
        .accessibilityElement(children: .contain)
    }
}

/// The same specific-date calendar in task creation and details, with optional quick clear/today actions.
struct GlassDatePicker: View {
    @Binding var day: String?
    @ViewState private var isPicking = false

    var body: some View {
        Button {
            isPicking = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                Text(day.map(Day.label(for:)) ?? "Due date")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        .glassButton()
        .controlSize(.regular)
        .font(.body)
        .accessibilityLabel("Due date")
        .appKitPopover(isPresented: $isPicking, arrowEdge: .bottom) {
            VStack(spacing: 14) {
                MonthCalendar(selection: date) { pick(Day.string(from: $0)) }
                HStack {
                    Button("Today") { pick(Day.today) }
                    Spacer()
                    if day != nil {
                        Button("No Due Date") { pick(nil) }
                    }
                }
                .glassButton()
                .controlSize(.regular)
            }
            .padding(20)
            .frame(width: 360)
        }
    }

    private var date: Binding<Date> {
        Binding(get: { Day.date(from: day) ?? .now }, set: { day = Day.string(from: $0) })
    }

    private func pick(_ newDay: String?) {
        day = newDay
        isPicking = false
    }
}

/// A full-width month grid for selecting a single due date.
private struct MonthCalendar: View {
    @Binding var selection: Date
    let choose: (Date) -> Void
    @ViewState private var displayedMonth = Date()
    @ViewState private var isChoosingYear = false
    private let calendar = Calendar.current

    init(selection: Binding<Date>, choose: @escaping (Date) -> Void) {
        _selection = selection
        _displayedMonth = State(initialValue: selection.wrappedValue)
        self.choose = choose
    }

    var body: some View {
        let start = calendar.dateInterval(of: .month, for: displayedMonth)?.start ?? displayedMonth
        let days = calendar.range(of: .day, in: .month, for: start) ?? 1..<2
        let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        VStack(spacing: 8) {
            HStack {
                Button { isChoosingYear.toggle() } label: {
                    Label(start.formatted(.dateTime.month(.wide).year()), systemImage: "chevron.down")
                        .font(.headline)
                }
                .glassButton()
                .accessibilityLabel("Choose year")
                Spacer()
                monthButton(-1, symbol: "chevron.left", title: "Previous month")
                monthButton(1, symbol: "chevron.right", title: "Next month")
            }
            if isChoosingYear {
                let year = calendar.component(.year, from: start)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                    ForEach((year - 12)...(year + 12), id: \.self) { choice in
                        Button(choice.formatted(.number.grouping(.never))) {
                            displayedMonth = calendar.date(byAdding: .year, value: choice - year, to: start) ?? start
                            isChoosingYear = false
                        }
                        .glassButton()
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(0..<7, id: \.self) { index in
                        Text(calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(0..<(offset + days.count), id: \.self) { index in
                        if index < offset {
                            Color.clear.frame(height: 40).accessibilityHidden(true)
                        } else if let date = calendar.date(byAdding: .day, value: index - offset, to: start) {
                            let selected = calendar.isDate(date, inSameDayAs: selection)
                            Button { choose(date) } label: {
                                Text((index - offset + 1).formatted())
                                    .font(.title3)
                                    .foregroundStyle(selected || calendar.isDateInToday(date) ? Color.accentColor : Color.primary)
                                    .frame(width: 40, height: 40)
                                    .background(selected ? Color.accentColor.opacity(0.16) : .clear, in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
        }

        .onChange(of: selection) { _, date in displayedMonth = date }
    }

    private func monthButton(_ step: Int, symbol: String, title: String) -> some View {
        Button {
            if let date = calendar.date(byAdding: .month, value: step, to: displayedMonth) {
                displayedMonth = date
            }
        } label: {
            Image(systemName: symbol).frame(width: 24, height: 24)
        }
        .glassButton(circle: true)
        .accessibilityLabel(title)
    }
}
#endif
