#if !MOBILE
import OpenBoardCore
#endif
import SwiftUI

enum Board {
    static let laneWidth: CGFloat = 300
    static let minLaneWidth: CGFloat = 240
    static let laneSpacing: CGFloat = 12
    static let cardCorner: CGFloat = 8
    static let laneCorner: CGFloat = 12
    static let taskTitleFont = Font.system(size: 13, weight: .medium)
    nonisolated static let space = "board"
    /// One curve for every board movement, so hover, drop, and reflow feel like one motion.
    static let motion = Animation.spring(duration: 0.28, bounce: 0.12)
}

struct StatusIcon: View {
    let status: TaskStatus

    var body: some View {
        Image(systemName: status.symbol)
            .foregroundStyle(status.color)
            .fontWeight(.semibold)
            .accessibilityLabel(status.title)
    }
}

struct DueChip: View {
    let dueDate: String
    let isDone: Bool

    private var isOverdue: Bool {
        !isDone && Day.isOverdue(dueDate)
    }

    var body: some View {
        Chip {
            Image(systemName: "calendar")
            Text(Day.label(for: dueDate))
        }
        .foregroundStyle(isOverdue ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
    }
}

#if !MOBILE
/// A board card: type, title, then a row of property chips. Which properties show is a display setting.
struct TaskCard: View {
    let task: TaskItem
    let kindStyle: TaskKindStyle
    let labels: [TaskLabel]
    var module: Module?
    let isSelected: Bool
    /// In-place rename: the card shows a text field while `isRenaming`; a click on the title calls
    /// `onTitleClick`, and the field reports the new title (or `nil` for Escape) to `onRename`.
    var isRenaming = false
    var onTitleClick: (() -> Void)?
    var onRename: ((String?) -> Void)?
    @AppStorage(SettingKey.density) private var density: CardDensity = .comfortable
    @AppStorage(SettingKey.showPriority) private var showsPriority = true
    @AppStorage(SettingKey.showDueDate) private var showsDueDate = true
    @AppStorage(SettingKey.showLabels) private var showsLabels = true
    @AppStorage(SettingKey.showModule) private var showsModule = true
    @AppStorage(SettingKey.cardStyle) private var style: CardStyle = .glass
    @ViewState private var isHovered = false

    private var isDone: Bool {
        task.status == .done
    }

    private var priorityShown: Bool {
        showsPriority && task.priority != .noPriority
    }

    private var hasProperties: Bool {
        priorityShown
            || (showsDueDate && task.dueDate != nil)
            || (showsLabels && !labels.isEmpty)
            || (showsModule && module != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: density.spacing) {
            if isRenaming, let onRename {
                TitleField(title: task.title, font: Board.taskTitleFont, commit: onRename)
            } else {
                Label {
                    Text(task.title)
                } icon: {
                    KindIcon(style: kindStyle)
                }
                    .font(Board.taskTitleFont)
                    .foregroundStyle(isDone ? .secondary : .primary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { onTitleClick?() }
                    .allowsHitTesting(onTitleClick != nil)
            }
            if hasProperties {
                FlowLayout(spacing: 4) {
                    if priorityShown {
                        Chip(style: .priority) { PriorityIcon(priority: task.priority) }
                    }
                    if showsLabels {
                        if labels.count > 2 {
                            let color = Palette.color(labels[0].color)
                            Chip(style: .capsule, tint: color) {
                                TaskLabelDot(color: color)
                                Text("\(labels.count) labels")
                            }
                            .help(labels.map(\.name).joined(separator: ", "))
                        } else {
                            ForEach(labels, id: \.id) { LabelChip(label: $0) }
                        }
                    }
                    if showsModule, let module {
                        Chip(style: .capsule) {
                            Image(systemName: "shippingbox").foregroundStyle(.secondary)
                            Text(module.name).lineLimit(1).foregroundStyle(.secondary)
                        }
                        .help("Module: \(module.name)")
                    }
                    if showsDueDate, let dueDate = task.dueDate {
                        DueChip(dueDate: dueDate, isDone: isDone)
                    }
                }
            }
        }
        .padding(density.padding)
        .modifier(CardSurface(style: style, isSelected: isSelected, isHovered: isHovered))
        .contentShape(RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous))
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

/// Context menu for a task, shared by the board and the backlog.
struct TaskMenu: View {
    let model: AppModel
    let task: TaskItem

    var body: some View {
        let lanes = model.lanes(forProject: task.projectId)
        let labels = model.labels(forProject: task.projectId)
        Button("Rename") {
            model.selectedTaskID = task.id
            model.renamingTaskID = task.id
        }
        PinMenuItem(model: model, kind: .task, itemID: task.id, projectID: task.projectId)
        Divider()
        Picker("Status", selection: Binding(
            get: { task.laneId },
            set: { laneID in
                if let lane = lanes.first(where: { $0.id == laneID }) { model.moveTask(task.id, to: lane, at: 0) }
            }
        )) {
            ForEach(lanes, id: \.id) { lane in
                Label(lane.name, systemImage: lane.status.symbol).tag(lane.id)
            }
        }
        Picker("Priority", selection: Binding(get: { task.priority }, set: { model.setPriority($0, of: task) })) {
            ForEach(Priority.all, id: \.self) { priority in
                Label { Text(priority.title) } icon: { PriorityIcon(priority: priority) }.tag(priority)
            }
        }
        Picker("Type", selection: Binding(get: { task.kind }, set: { kind in
            var edited = task
            edited.kind = kind
            model.save(edited)
        })) {
            ForEach(model.taskKinds, id: \.self) { kind in
                let style = model.kindStyle(kind)
                Label { Text(style.title) } icon: { KindIcon(style: style) }.tag(kind)
            }
        }
        if let project = model.project(withID: task.projectId) {
            Menu {
                ForEach(labels, id: \.id) { label in
                    Toggle(isOn: Binding(
                        get: { task.labelIds.contains(label.id) },
                        set: { _ in model.toggle(label, on: task) }
                    )) { LabelMenuItem(label: label) }
                }
                if !labels.isEmpty { Divider() }
                CreateLabelMenuItem(model: model, project: project, onCreate: { label in
                    if let current = model.tasks.first(where: { $0.id == task.id }) {
                        model.toggle(label, on: current)
                    }
                })
            } label: {
                Label("Labels", systemImage: "tag")
            }
        }
        Divider()
        Button("Copy ID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(model.identifier(of: task), forType: .string)
        }
        Divider()
        Button("Archive") { model.archiveTask(task) }
        Button("Move to Trash…", role: .destructive) { model.requestDelete(task) }
    }
}

/// A one-line field that adds tasks to `lane` on Return and closes on Escape or when emptied and left.
struct NewTaskField: View {
    let model: AppModel
    let lane: Lane
    var cardStyle = true
    @ViewState private var title = ""

    var body: some View {
        PlainTextField(
            placeholder: "Task title", text: $title,
            font: .systemFont(ofSize: 13, weight: .medium),
            focusesOnAppear: true,
            onSubmit: {
                if model.addTask(titled: title, in: lane) { title = "" }
            },
            onCancel: close,
            onEndEditing: { if title.isEmpty { close() } }
        )
            .padding(cardStyle ? 12 : 0)
            .background {
                if cardStyle {
                    RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                }
            }
            .overlay {
                if cardStyle {
                    RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous)
                        .strokeBorder(.tint, lineWidth: 1.5)
                }
            }
    }

    private func close() {
        title = ""
        if model.addingTaskInLaneID == lane.id { model.addingTaskInLaneID = nil }
    }
}

/// A board card's background: solid with a hairline, or Liquid Glass (Settings > Board > Cards).
private struct CardSurface: ViewModifier {
    let style: CardStyle
    let isSelected: Bool
    let isHovered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous)
        switch style {
        case .solid:
            content
                .background(
                    shape
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(isHovered ? 0.10 : 0.04), radius: isHovered ? 4 : 1, y: 1)
                )
                .overlay(
                    shape.strokeBorder(.separator.opacity(isHovered ? 1 : 0.7), lineWidth: 1)
                )
                .overlay { TaskSelectionOutline(shape: shape, isSelected: isSelected) }
        case .glass:
            content
                .liquidGlass(in: shape, interactive: true)
                .overlay {
                    TaskSelectionOutline(shape: shape, isSelected: isSelected)
                }
        }
    }
}

struct TaskSelectionOutline: View {
    let shape: RoundedRectangle
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        shape.strokeBorder(.tint, lineWidth: isSelected ? 1.5 : 0.5)
            .opacity(isSelected ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isSelected)
            .allowsHitTesting(false)
    }
}

/// A task title edited in place. Return saves, Escape cancels, clicking elsewhere saves.
struct TitleField: View {
    let title: String
    let font: Font
    let commit: (String?) -> Void
    @ViewState private var text = ""
    @ViewState private var isDone = false
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Title", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(font)
            .lineLimit(1...4)
            .focused($isFocused)
            .onSubmit { finish(text) }
            .onExitCommand { finish(nil) }
            .onChange(of: isFocused) { if !isFocused { finish(text) } }
            .task {
                text = title
                try? await Task.sleep(for: .milliseconds(40))
                isFocused = true
            }
    }

    private func finish(_ value: String?) {
        guard !isDone else { return }
        isDone = true
        commit(value)
    }
}
#endif
