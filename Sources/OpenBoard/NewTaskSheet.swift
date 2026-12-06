import OpenBoardCore
import SwiftUI

/// The work item sheet: title, description, and a row of property pickers. It creates a new work item,
/// or edits one opened from the task panel (Save and Cancel instead of Create).
struct NewTaskSheet: View {
    let model: AppModel
    @ViewState private var draft: TaskDraft
    @ViewState private var createsMore = false
    @ViewState private var titleFocus = UUID()
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, draft: TaskDraft) {
        self.model = model
        _draft = State(initialValue: draft)
    }

    private var lanes: [Lane] { model.lanes(forProject: draft.projectID) }
    private var labels: [TaskLabel] { model.labels(forProject: draft.projectID) }
    private var modules: [Module] { model.modules(forProject: draft.projectID) }

    private var canCreate: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isEditing: Bool { draft.editingTaskID != nil }

    private var heading: String {
        guard draft.editingTaskID != nil else { return "New work item" }
        return "Edit work item"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The work item goes on the board you're on; its project shows here, not as a choice.
            HStack(spacing: 6) {
                if let project = model.project(withID: draft.projectID) {
                    ProjectTile(icon: project.icon, size: 18)
                    Text(project.name).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(heading)
            }
            .font(.headline)
            // Return in the title creates the work item; the description takes new lines.
            PlainTextField(
                placeholder: "Task title", text: $draft.title,
                font: .systemFont(ofSize: 28, weight: .semibold), wraps: true,
                focusesOnAppear: true, focusRequest: titleFocus,
                onSubmit: finish,
                onCancel: { dismiss() }
            )
            .frame(minHeight: 36, alignment: .topLeading)

            FlowLayout(spacing: 6) {
                PropertyMenu(symbol: lanes.first { $0.id == draft.laneID }?.status.symbol ?? "circle",
                             title: lanes.first { $0.id == draft.laneID }?.name ?? "Status") {
                    Picker("Status", selection: $draft.laneID) {
                        ForEach(lanes, id: \.id) { Label($0.name, systemImage: $0.status.symbol).tag($0.id) }
                    }
                    .pickerStyle(.inline)
                }
                PropertyMenu(symbol: draft.kind.symbol, title: draft.kind.title) {
                    Picker("Type", selection: $draft.kind) {
                        ForEach(TaskKind.all, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                PropertyMenu(symbol: draft.priority.symbol, title: draft.priority == .noPriority ? "Priority" : draft.priority.title) {
                    Picker("Priority", selection: $draft.priority) {
                        ForEach(Priority.all, id: \.self) { priority in
                            Label { Text(priority.title) } icon: { PriorityIcon(priority: priority) }.tag(priority)
                        }
                    }
                    .pickerStyle(.inline)
                }
                PropertyMenu(symbol: "tag", title: labelSummary) {
                    if let project = model.project(withID: draft.projectID) {
                        CreateLabelMenuItem(model: model, project: project) { draft.labelIDs.insert($0.id) }
                        if !labels.isEmpty { Divider() }
                    }
                    ForEach(labels, id: \.id) { label in
                        Toggle(isOn: Binding(
                            get: { draft.labelIDs.contains(label.id) },
                            set: { if $0 { draft.labelIDs.insert(label.id) } else { draft.labelIDs.remove(label.id) } }
                        )) { LabelMenuItem(label: label) }
                    }
                }
                GlassDatePicker(day: $draft.dueDate)
                if !modules.isEmpty {
                    PropertyMenu(symbol: "shippingbox", title: modules.first { $0.id == draft.moduleID }?.name ?? "Module") {
                        Picker("Module", selection: $draft.moduleID) {
                            Text("No module").tag(String?.none)
                            ForEach(modules, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.inline)
                    }
                }
            }
            .padding(.top, 2)
            .padding(.bottom, 8)

            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Description").font(.subheadline.weight(.semibold))
                    Spacer()
                }
                MarkdownEditor(
                    text: $draft.notes, placeholder: "Write, or press / for commands", onEscape: { dismiss() },
                    attachmentData: { id in
                        if let pending = draft.pendingAttachments.first(where: { $0.id == id }) { return pending.data }
                        return model.attachmentData(id: id)
                    },
                    onDropImage: { data, name, mimeType in
                        let id = UUID().uuidString
                        draft.pendingAttachments.append(PendingTaskAttachment(id: id, name: name, mimeType: mimeType, data: data))
                        return "openboard-pending://\(id)"
                    },
                    recentImages: {
                        let saved = model.tasks.filter { $0.projectId == draft.projectID }.flatMap { task in
                            (try? model.store.taskAttachments(taskId: task.id)) ?? []
                        }.sorted { $0.createdAt > $1.createdAt }
                        let pending = Array(draft.pendingAttachments.suffix(6).reversed())
                        return pending + saved.prefix(6 - pending.count).compactMap { image in
                            guard let data = model.attachmentData(id: image.id) else { return nil }
                            return PendingTaskAttachment(id: image.id, name: image.name, mimeType: image.mimeType, data: data)
                        }
                    }
                )
                    .frame(minHeight: 290, maxHeight: 490, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            Divider()
            HStack(spacing: 12) {
                if !isEditing {
                    Toggle("Create more", isOn: $createsMore)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button(isEditing ? "Save" : "Create", action: finish)
                    .keyboardShortcut(.return, modifiers: .command)
                    .glassButton(prominent: true)
                    .disabled(!canCreate)
                    .help(isEditing ? "Save (⌘↩)" : "Create (⌘↩)")
            }
        }
        .foregroundStyle(Color(nsColor: .labelColor))
        .padding(isEditing ? 34 : 24)
        .frame(width: 820)
        .overlay {
            if isEditing {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [7, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onExitCommand { dismiss() }

    }

    private var labelSummary: String {
        let chosen = labels.filter { draft.labelIDs.contains($0.id) }
        switch chosen.count {
        case 0: return "Labels"
        case 1: return chosen[0].name
        default: return "\(chosen.count) labels"
        }
    }

    /// Return in the title and ⌘↩: create the new work item, or save the one being edited.
    private func finish() {
        guard canCreate else { return }
        if isEditing {
            if model.apply(draft) { dismiss() }
            return
        }
        guard model.create(draft) else { return }
        if createsMore {
            draft.title = ""
            draft.notes = ""
            draft.pendingAttachments = []
            titleFocus = UUID()
        } else {
            dismiss()
        }
    }
}

/// A glass chip that opens a menu of one property's values.
private struct PropertyMenu<Content: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            Label(title, systemImage: symbol)
        }
        .glassMenu()
        .controlSize(.regular)
    }
}
