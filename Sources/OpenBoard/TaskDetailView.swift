import OpenBoardCore
import SwiftUI

/// A read-only work item preview in a centered panel, with editing available in the header.
struct TaskPanel: View {
    let model: AppModel
    let task: TaskItem
    @Environment(\.noteMenu) private var noteMenu
    @ViewState private var showsHistory = false
    @ViewState private var confirmsDeletion = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    if let project = model.project(of: task) {
                        TaskProjectLabel(project: project)
                    }
                    Text(task.title)
                        .textSelection(.enabled)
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
                if task.archivedAt == nil {
                    Button { model.openInSheet(task) } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .glassButton(prominent: true, circle: true)
                    .accessibilityLabel("Edit task")
                    .help("Edit Task (⌘E)")
                    Button(role: .destructive) { confirmsDeletion = true } label: {
                        Image(systemName: "trash")
                    }
                    .glassButton(circle: true)
                    .accessibilityLabel("Move task to Trash")
                    .help("Move to Trash…")
                    .alert("Move “\(task.title)” to Trash?", isPresented: $confirmsDeletion) {
                        Button("Move to Trash", role: .destructive) { model.deleteTasks([task]) }
                            .keyboardShortcut(.defaultAction)
                        Button("Cancel", role: .cancel) {}
                    } message: { Text("You can restore this task from Trash.") }
                }
                TaskSheetSizeButton(model: model)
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
        .background(TaskPreviewEvents(close: close, escape: escape))
        .onDeleteCommand { if task.archivedAt == nil { confirmsDeletion = true } }
        .onExitCommand { _ = escape() }
    }

    private func close() -> Bool {
        guard model.taskDraft == nil, model.selectedTaskID == task.id else { return false }
        model.selectedTaskID = nil
        return true
    }

    private func escape() -> Bool {
        guard model.taskDraft == nil, !confirmsDeletion, noteMenu?.item == nil else { return false }
        if showsHistory {
            showsHistory = false
            return true
        }
        return close()
    }
}

struct TaskSheetSizeButton: View {
    let model: AppModel

    var body: some View {
        let expanded = model.isTaskSheetExpanded
        let title = expanded ? "Restore task view size" : "Expand task view"
        Button(action: model.toggleTaskSheetSize) {
            Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        }
        .glassButton(circle: true)
        .accessibilityLabel(title)
        .help("\(title) (⌥⌘U)")
    }
}

struct TaskProjectLabel: View {
    let project: Project

    var body: some View {
        HStack(spacing: 6) {
            ProjectTile(icon: project.icon, size: 18)
                .accessibilityHidden(true)
            Text(project.name)
                .font(.body)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .lineLimit(1)
        }
    }
}

/// Watches for outside clicks and Escape even when the editor has just released keyboard focus.
private struct TaskPreviewEvents: NSViewRepresentable {
    let close: () -> Bool
    let escape: () -> Bool

    func makeNSView(context: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.close = close
        view.escape = escape
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class MonitorView: NSView {
        var close: () -> Bool = { false }
        var escape: () -> Bool = { false }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                guard let self, let sheet = window, sheet.attachedSheet == nil else { return event }
                if event.type == .keyDown {
                    guard event.keyCode == 53, !event.isARepeat,
                          (event.window ?? NSApp.keyWindow) === sheet
                    else { return event }
                    return escape() ? nil : event
                }
                guard let parent = sheet.sheetParent, event.window === parent
                else { return event }
                let location = parent.convertPoint(toScreen: event.locationInWindow)
                guard !sheet.frame.contains(location) else { return event }
                return close() ? nil : event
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

    private var lanes: [Lane] { model.lanes(forProject: task.projectId) }
    private var labels: [TaskLabel] { model.labels(of: task) }
    private var modules: [Module] { model.modules(forProject: task.projectId) }
    private var checklistAction: ((String) -> Void)? {
        guard task.archivedAt == nil else { return nil }
        return { notes in updateChecklist(notes) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlowLayout(spacing: 8) {
                if task.archivedAt != nil {
                    detailChip("Archive") { Label("Archived", systemImage: "archivebox") }
                }
                if let lane = lanes.first(where: { $0.id == task.laneId }) {
                    detailChip("Status") { StatusIcon(status: lane.status); Text(lane.name) }
                }
                let kind = model.kindStyle(task.kind)
                detailChip("Type") { KindIcon(style: kind); Text(kind.title) }
                if task.priority != .noPriority {
                    detailChip("Priority") {
                        PriorityIcon(priority: task.priority)
                        Text(task.priority.title)
                    }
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

            GeometryReader { viewport in
                ScrollView {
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
                                    isEditable: false,
                                    onChecklistToggle: checklistAction
                                )
                            }
                        }
                        .padding(14)
                        .frame(minHeight: viewport.size.height, alignment: .topLeading)
                    }
                }
                .scrollIndicators(.automatic)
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
    }

    private func updateChecklist(_ notes: String) {
        guard var updated = model.tasks.first(where: { $0.id == task.id }),
              updated.notes == task.notes else { return }
        updated.notes = notes
        model.save(updated)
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
