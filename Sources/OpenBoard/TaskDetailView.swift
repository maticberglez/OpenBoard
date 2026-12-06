import OpenBoardCore
import SwiftUI

/// A read-only work item preview in a centered panel, with editing available in the header.
struct TaskPanel: View {
    let model: AppModel
    let task: TaskItem
    @ViewState private var showsHistory = false
    @ViewState private var confirmsDeletion = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    if let project = model.project(of: task) {
                        HStack(spacing: 6) {
                            ProjectTile(icon: project.icon, size: 18)
                                .accessibilityHidden(true)
                            Text(project.name)
                                .font(.body)
                                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                                .lineLimit(1)
                        }
                    }
                    Text(task.title)
                        .font(.system(size: 28, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button { showsHistory.toggle() } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .glassButton(circle: true)
                .accessibilityLabel("Task history")
                .help("Task history")
                .appKitPopover(isPresented: $showsHistory, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Task History")
                            .font(.headline)
                            .padding(.horizontal, 12)
                        TaskHistoryView(model: model, task: task)
                    }
                    .padding(.top, 12)
                    .frame(width: 350, height: 325)
                    .onExitCommand { showsHistory = false }
                }
                Button { model.openInSheet(task) } label: {
                    Image(systemName: "square.and.pencil")
                }
                .glassButton(prominent: true, circle: true)
                .accessibilityLabel("Edit task")
                .help("Edit Task (⌘O)")
                Button(role: .destructive) { confirmsDeletion = true } label: {
                    Image(systemName: "trash")
                }
                .glassButton(circle: true)
                .accessibilityLabel("Delete task")
                .help("Delete task")
                .alert("Delete “\(task.title)”?", isPresented: $confirmsDeletion) {
                    Button("Delete Task", role: .destructive) { model.deleteTasks([task]) }
                        .keyboardShortcut(.defaultAction)
                    Button("Cancel", role: .cancel) {}
                } message: { Text("You can’t undo this.") }
                Button { model.selectedTaskID = nil } label: {
                    Image(systemName: "xmark")
                }
                .glassButton(circle: true)
                .accessibilityLabel("Close task")
                .help("Close (Escape)")
            }
            .controlSize(.regular)
            .padding(.horizontal, NewTaskSheet.editPadding)
            .padding(.top, NewTaskSheet.editPadding)

            TaskDetailView(model: model, task: task)
        }
        .background(PreviewOutsideClick(close: {
            guard model.taskDraft == nil else { return }
            model.selectedTaskID = nil
        }))
        .onDeleteCommand { confirmsDeletion = true }
        .onExitCommand {
            if showsHistory { showsHistory = false }
            else { model.selectedTaskID = nil }
        }
    }
}

/// A native sheet blocks its parent, so watch for clicks outside the preview before AppKit dispatches them.
private struct PreviewOutsideClick: NSViewRepresentable {
    let close: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.close = close
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.close = close
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class MonitorView: NSView {
        var close: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let sheet = window, sheet.attachedSheet == nil,
                      let parent = sheet.sheetParent, event.window === parent
                else { return event }
                let location = parent.convertPoint(toScreen: event.locationInWindow)
                guard !sheet.frame.contains(location) else { return event }
                close()
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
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
            VStack(alignment: .leading, spacing: 14) {
                FlowLayout(spacing: 8) {
                    if let lane = lanes.first(where: { $0.id == task.laneId }) {
                        detailChip("Status") { StatusIcon(status: lane.status); Text(lane.name) }
                    }
                    detailChip("Type") { KindIcon(kind: task.kind); Text(task.kind.title) }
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

                GlassGroup {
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
                                checklistColor: NSColor(model.project(of: task).flatMap { SpaceTheme.colors(of: $0).first } ?? .gray),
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
                    .padding(14)
                }

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    timestampRow("Created", task.createdAt)
                    if let updated = model.history(of: task).first?.at, updated > task.createdAt + 1000 {
                        timestampRow("Updated", updated)
                    }
                    if let completedAt = task.completedAt {
                        timestampRow("Completed", completedAt)
                    }
                }
                .font(.body)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
            .padding(.horizontal, NewTaskSheet.editPadding)
            .padding(.bottom, NewTaskSheet.editPadding)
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

    private func timestampRow(_ title: String, _ millis: Int64) -> some View {
        GridRow {
            Text(title)
            Text(Self.timestamp(millis))
        }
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
                    .font(.body)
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
                .font(.body)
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
