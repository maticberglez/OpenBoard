import OpenBoardCore
import SwiftUI

/// A read-only work item preview in a centered panel, with its editor opened from the footer.
struct TaskPanel: View {
    let model: AppModel
    let task: TaskItem
    @ViewState private var tab = Tab.details

    enum Tab: String, CaseIterable {
        case details = "Details"
        case history = "History"
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                GlassTabs(selection: $tab, options: Tab.allCases.map { ($0, $0.rawValue) }, tabHeight: 32)
                Button {
                    model.selectedTaskID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                        .liquidGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Close (Escape)")
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 4)
            switch tab {
            case .details:
                TaskDetailView(model: model, task: task)
            case .history:
                TaskHistoryView(model: model, task: task)
            }
            HStack {
                Spacer()
                Button { model.openInSheet(task) } label: {
                    Label("Edit task", systemImage: "square.and.pencil")
                }
                .glassButton()
                .controlSize(.regular)
                .help("Edit Task (⌘O)")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onExitCommand { model.selectedTaskID = nil }
    }
}

struct TaskDetailView: View {
    let model: AppModel
    let task: TaskItem

    private var lanes: [Lane] { model.lanes(forProject: task.projectId) }
    private var labels: [TaskLabel] { model.labels(of: task) }
    private var modules: [Module] { model.modules(forProject: task.projectId) }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                GlassGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        breadcrumb
                        Text(task.title)
                            .font(.system(size: 28, weight: .semibold))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                }

                GlassGroup {
                    VStack(spacing: 0) {
                        PropertyRow("Status", symbol: "circle.dashed") {
                            if let lane = lanes.first(where: { $0.id == task.laneId }) {
                                Label(lane.name, systemImage: lane.status.symbol)
                            }
                        }
                        PropertyRow("Type", symbol: "square.grid.2x2") {
                            Label(task.kind.title, systemImage: task.kind.symbol)
                        }
                        PropertyRow("Priority", symbol: "cellularbars") {
                            HStack { PriorityIcon(priority: task.priority); Text(task.priority.title) }
                        }
                        PropertyRow("Labels", symbol: "tag") {
                            if labels.isEmpty {
                                Text("None").foregroundStyle(.secondary)
                            } else {
                                FlowLayout(spacing: 4) {
                                    ForEach(labels, id: \.id) { LabelChip(label: $0) }
                                }
                            }
                        }
                        PropertyRow("Due date", symbol: "calendar") {
                            if let dueDate = task.dueDate {
                                DueChip(dueDate: dueDate, isDone: task.status == .done)
                            } else {
                                Text("None").foregroundStyle(.secondary)
                            }
                        }
                        PropertyRow("Module", symbol: "shippingbox", isLast: true) {
                            Text(modules.first { $0.id == task.moduleId }?.name ?? "None")
                                .foregroundStyle(task.moduleId == nil ? .secondary : .primary)
                        }
                    }
                }

                GlassGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Notes")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(nsColor: .labelColor))
                        MarkdownEditor(
                            text: .constant(task.notes), placeholder: "Add notes…",
                            onEscape: { model.selectedTaskID = nil },
                            attachmentData: { model.attachmentData(id: $0) },
                            isEditable: false
                        )
                        .frame(minHeight: 100, alignment: .topLeading)
                    }
                    .padding(12)
                }

                GlassGroup {
                    VStack(spacing: 6) {
                        LabeledContent("Created", value: Self.timestamp(task.createdAt))
                        if let updated = model.history(of: task).first?.at, updated > task.createdAt + 1000 {
                            LabeledContent("Updated", value: Self.timestamp(updated))
                        }
                        if let completedAt = task.completedAt {
                            LabeledContent("Completed", value: Self.timestamp(completedAt))
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(12)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.never)
    }

    private var breadcrumb: some View {
        HStack(spacing: 6) {
            if let project = model.project(of: task) {
                ProjectTile(icon: project.icon, size: 16)
                Text(project.name)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            Text("Task details")
            Spacer()
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
    }

    static func timestamp(_ millis: Int64) -> String {
        Date(timeIntervalSince1970: Double(millis) / 1000).formatted(date: .abbreviated, time: .shortened)
    }
}

/// Every change to the task, newest first: what changed, from what, to what, and when.
struct TaskHistoryView: View {
    let model: AppModel
    let task: TaskItem

    var body: some View {
        let changes = model.history(of: task)
        ScrollView {
            if changes.isEmpty {
                ContentUnavailableView("No Changes Yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Edits to this work item show here."))
                    .padding(.top, 40)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                        GlassGroup { ChangeRow(change: change) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .scrollIndicators(.never)
    }
}

private struct ChangeRow: View {
    let change: TaskChange

    private var symbol: String {
        switch change.field {
        case "created": "plus.circle"
        case "title": "textformat"
        case "notes": "text.alignleft"
        case "status": "circle.dashed"
        case "type": "square.grid.2x2"
        case "priority": "cellularbars"
        case "due date": "calendar"
        case "module": "shippingbox"
        case "labels": "tag"
        case "archived": "archivebox"
        case "restored": "arrow.uturn.backward"
        case "attachment": "paperclip"
        default: "pencil"
        }
    }

    private var title: String {
        change.field == "created" ? "Created" : change.field.prefix(1).uppercased() + change.field.dropFirst()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(TaskDetailView.timestamp(change.at))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if change.field == "created" {
                Text("In \(change.newValue)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if change.field == "archived" || change.field == "restored" {
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    value(change.oldValue, isOld: true)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        value(change.newValue, isOld: false)
                    }
                }
                .font(.callout)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ text: String, isOld: Bool) -> some View {
        Text(text.isEmpty ? "None" : text)
            .lineLimit(change.field == "notes" ? 4 : 2)
            .foregroundStyle(isOld ? .secondary : .primary)
            .strikethrough(isOld && !text.isEmpty, color: .secondary)
            .italic(text.isEmpty)
    }
}

/// A rounded Liquid Glass group, like the sidebar's controls.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Details and History as a glass track with a sliding selection, like the sidebar's glass controls.
/// A menu picker drawn as a glass capsule showing the current value. The options are a regular picker
/// inside the menu, so they keep their checkmarks and keyboard handling.
private struct GlassPicker<Value: Hashable, Options: View, Current: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder let options: () -> Options
    @ViewBuilder let current: () -> Current

    init(
        _ title: String, selection: Binding<Value>,
        @ViewBuilder options: @escaping () -> Options, @ViewBuilder current: @escaping () -> Current
    ) {
        self.title = title
        _selection = selection
        self.options = options
        self.current = current
    }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { options() }
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            HStack(spacing: 5) {
                current()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        .glassMenu()
        .controlSize(.regular)
        .accessibilityLabel(title)
    }
}

/// ✓ beside a title or notes with unsaved typing.
private struct SaveTextButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
        }
        .glassButton(prominent: true)
        .controlSize(.small)
        .help("Save")
        .transition(.scale.combined(with: .opacity))
    }
}

/// A property line in the task panel: icon and name on the left, its control on the right.
private struct PropertyRow<Control: View>: View {
    let title: String
    let symbol: String
    var isLast = false
    @ViewBuilder let control: () -> Control

    init(_ title: String, symbol: String, isLast: Bool = false, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.symbol = symbol
        self.isLast = isLast
        self.control = control
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
            Spacer(minLength: 8)
            control()
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
        }
        .foregroundStyle(Color(nsColor: .labelColor))
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) {
            if !isLast { Divider().padding(.leading, 38) }
        }
    }
}
