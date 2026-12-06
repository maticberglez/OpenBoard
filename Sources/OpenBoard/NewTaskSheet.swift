import OpenBoardCore
import SwiftUI

/// The work item sheet: title, description, and a row of property pickers. It creates a new work item,
/// or edits one opened from the task panel (Save and Cancel instead of Create).
struct NewTaskSheet: View {
    static let editPadding: CGFloat = 34

    let model: AppModel
    @ViewState private var draft: TaskDraft
    @ViewState private var createsMore = false
    @ViewState private var titleFocus = UUID()
    private func dismiss() { model.taskDraft = nil }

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
                BoardChoiceMenu(title: lanes.first { $0.id == draft.laneID }?.name ?? "Status",
                                symbol: lanes.first { $0.id == draft.laneID }?.status.symbol ?? "circle",
                                selection: $draft.laneID, options: lanes.map { ($0.id, $0.name, $0.status.symbol) },
                                icon: { id in
                                    AnyView(StatusIcon(status: lanes.first { $0.id == id }?.status ?? .backlog))
                                })
                BoardChoiceMenu(title: draft.kind.title, symbol: draft.kind.symbol, selection: $draft.kind,
                                options: TaskKind.all.map { ($0, $0.title, $0.symbol) },
                                icon: { AnyView(KindIcon(kind: $0)) })
                BoardChoiceMenu(title: draft.priority == .noPriority ? "Priority" : draft.priority.title,
                                symbol: draft.priority.symbol, selection: $draft.priority,
                                options: Priority.all.map { ($0, $0.title, $0.symbol) },
                                icon: { AnyView(PriorityIcon(priority: $0)) })
                GlassDatePicker(day: $draft.dueDate)
                if !modules.isEmpty {
                    BoardChoiceMenu(title: modules.first { $0.id == draft.moduleID }?.name ?? "Module",
                                    symbol: "shippingbox", selection: $draft.moduleID,
                                    options: [(nil, "No module", "minus")] +
                                        modules.map { (Optional($0.id), $0.name, "shippingbox") })
                }
                PropertyMenu(title: labelSummary, colors: labels.filter { draft.labelIDs.contains($0.id) }.map { Palette.color($0.color) }) {
                    if let project = model.project(withID: draft.projectID) {
                        CreateLabelMenuItem(model: model, project: project) { draft.labelIDs.insert($0.id) }
                            .glassButton()
                        if !labels.isEmpty { Divider() }
                    }
                    ForEach(labels, id: \.id) { label in
                        Toggle(isOn: Binding(
                            get: { draft.labelIDs.contains(label.id) },
                            set: { if $0 { draft.labelIDs.insert(label.id) } else { draft.labelIDs.remove(label.id) } }
                        )) { LabelMenuItem(label: label) }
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
                    },
                    checklistColor: NSColor(model.project(withID: draft.projectID).flatMap { SpaceTheme.colors(of: $0).first } ?? .gray)
                )
                    .frame(minHeight: 290, maxHeight: 490, alignment: .topLeading)
                    .clipped()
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
        .padding(isEditing ? Self.editPadding : 24)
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
            if model.apply(draft) {
                model.selectedTaskID = draft.editingTaskID
                dismiss()
            }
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
    let title: String
    let colors: [Color]
    @ViewBuilder let content: Content
    @ViewState private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label {
                Text(title)
            } icon: {
                if colors.isEmpty {
                    Image(systemName: "tag")
                } else {
                    HStack(spacing: 3) {
                        ForEach(Array(colors.prefix(3).enumerated()), id: \.offset) { _, color in
                            Circle().fill(color).frame(width: 8, height: 8)
                        }
                    }
                }
            }
        }
            .glassButton()
            .font(.body)
            .controlSize(.regular)
            .appKitPopover(isPresented: $isPresented, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) { content }
                        .labelStyle(BoardFilterLabelStyle())
                        .font(.body)
                        .padding(12)
                }
                .frame(width: 220, height: 205)
            }
    }
}
