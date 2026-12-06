import OpenBoardCore
import SwiftUI

/// A read-only work item preview in a centered panel, with editing available in the header.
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
                Button { model.openInSheet(task) } label: {
                    Label("Edit task", systemImage: "square.and.pencil")
                        .fixedSize()
                }
                .glassButton(prominent: true)
                .controlSize(.regular)
                .help("Edit Task (⌘O)")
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
                    .frame(height: 340)
            }
        }
        .onExitCommand { model.selectedTaskID = nil }
    }
}

struct TaskDetailView: View {
    let model: AppModel
    let task: TaskItem

    @ViewState private var contentHeight: CGFloat = 340

    private var lanes: [Lane] { model.lanes(forProject: task.projectId) }
    private var labels: [TaskLabel] { model.labels(of: task) }
    private var modules: [Module] { model.modules(forProject: task.projectId) }

    var body: some View {
        ScrollView {
            GlassGroup {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        breadcrumb
                        Text(task.title)
                            .font(.system(size: 28, weight: .semibold))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()

                    FlowLayout(spacing: 8) {
                        if let lane = lanes.first(where: { $0.id == task.laneId }) {
                            detailChip("Status") { Label(lane.name, systemImage: lane.status.symbol) }
                        }
                        detailChip("Type") { Label(task.kind.title, systemImage: task.kind.symbol) }
                        detailChip("Priority") {
                            PriorityIcon(priority: task.priority)
                            Text(task.priority.title)
                        }
                        if let dueDate = task.dueDate {
                            detailChip("Due date") {
                                Label(Day.label(for: dueDate), systemImage: "calendar")
                            }
                            .foregroundStyle(task.status != .done && Day.isOverdue(dueDate) ? Color.red : Color.primary)
                        }
                        if let module = modules.first(where: { $0.id == task.moduleId }) {
                            detailChip("Module") { Label(module.name, systemImage: "shippingbox") }
                        }
                        ForEach(labels, id: \.id) { label in
                            detailChip("Label") {
                                Circle().fill(Palette.color(label.color)).frame(width: 8, height: 8)
                                Text(label.name)
                            }
                        }
                    }
                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Notes")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        if task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("No notes yet.")
                                .foregroundStyle(.secondary)
                        } else {
                            MarkdownEditor(
                                text: .constant(task.notes), placeholder: "",
                                onEscape: { model.selectedTaskID = nil },
                                attachmentData: { model.attachmentData(id: $0) },
                                isEditable: false,
                                onChecklistToggle: { notes in
                                    guard var updated = model.tasks.first(where: { $0.id == task.id }),
                                          updated.notes == task.notes else { return }
                                    updated.notes = notes
                                    model.save(updated)
                                }
                            )
                        }
                    }
                    Divider()

                    VStack(spacing: 6) {
                        LabeledContent("Created", value: Self.timestamp(task.createdAt))
                        if let updated = model.history(of: task).first?.at, updated > task.createdAt + 1000 {
                            LabeledContent("Updated", value: Self.timestamp(updated))
                        }
                        if let completedAt = task.completedAt {
                            LabeledContent("Completed", value: Self.timestamp(completedAt))
                        }
                    }
                    .font(.body)
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                }
                .padding(16)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(height: min(550, max(370, contentHeight)))
        .scrollIndicators(.automatic)
    }

    private func detailChip<Content: View>(_ property: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 5, content: content)
            .font(.body)
            .foregroundStyle(Color(nsColor: .labelColor))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.35), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityHint(property)
            .help(property)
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
