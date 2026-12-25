import OpenBoardCore
import SwiftUI

/// The work item sheet: title, description, and a row of property pickers. It creates a new work item,
/// or edits an existing work item with automatic saving.
struct NewTaskSheet: View {
    static let editPadding: CGFloat = 34

    let model: AppModel
    let compact: Bool
    @Environment(\.noteMenu) private var noteMenu
    @ViewState private var draft: TaskDraft
    @ViewState private var savedDraft: TaskDraft
    @ViewState private var confirmsUnsavedChanges = false
    @ViewState private var saveError: String?
    @ViewState private var createsMore = false
    @ViewState private var titleFocus = UUID()
    private func dismiss() { model.taskDraft = nil }

    init(model: AppModel, draft: TaskDraft, compact: Bool) {
        self.model = model
        self.compact = compact
        _draft = State(initialValue: draft)
        _savedDraft = State(initialValue: draft)
    }

    private var lanes: [Lane] { model.lanes(forProject: draft.projectID) }
    private var labels: [TaskLabel] { model.labels(forProject: draft.projectID) }
    private var modules: [Module] { model.modules(forProject: draft.projectID) }

    private var canCreate: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isEditing: Bool { draft.editingTaskID != nil }
    private var hasUnsavedChanges: Bool { draft != savedDraft }
    private var autosaveDraft: TaskDraft? {
        isEditing && hasUnsavedChanges && canCreate && !confirmsUnsavedChanges ? draft : nil
    }

    private var heading: String {
        guard draft.editingTaskID != nil else { return "New work item" }
        return "Edit work item"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 14) {
            // The work item goes on the board you're on; its project shows here, not as a choice.
            HStack(spacing: 6) {
                if let project = model.project(withID: draft.projectID) {
                    TaskProjectLabel(project: project)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(heading).font(.headline)
                if isEditing {
                    Spacer()
                    TaskSheetSizeButton(model: model)
                }
            }
            // Return in the title creates the work item; the description takes new lines.
            PlainTextField(
                placeholder: "Task title", text: $draft.title,
                font: .systemFont(ofSize: 28, weight: .semibold), wraps: true,
                focusesOnAppear: true, focusRequest: titleFocus,
                onSubmit: finish,
                onCancel: requestClose
            )
            .frame(minHeight: 36, alignment: .topLeading)

            FlowLayout(spacing: 6) {
                BoardChoiceMenu(title: lanes.first { $0.id == draft.laneID }?.name ?? "Status",
                                symbol: lanes.first { $0.id == draft.laneID }?.status.symbol ?? "circle",
                                selection: $draft.laneID, options: lanes.map { ($0.id, $0.name, $0.status.symbol) },
                                icon: { id in
                                    AnyView(StatusIcon(status: lanes.first { $0.id == id }?.status ?? .backlog))
                                })
                TaskTypeMenu(model: model, selection: $draft.kind)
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
                PropertyMenu(title: labelSummary, colors: labels.filter { draft.labelIDs.contains($0.id) }.map { Palette.color($0.color) },
                             count: labels.count) { dismiss in
                    ForEach(labels, id: \.id) { label in
                        Toggle(isOn: Binding(
                            get: { draft.labelIDs.contains(label.id) },
                            set: { if $0 { draft.labelIDs.insert(label.id) } else { draft.labelIDs.remove(label.id) } }
                        )) { LabelMenuItem(label: label) }
                    }
                    if let project = model.project(withID: draft.projectID) {
                        if !labels.isEmpty { Divider() }
                        CreateLabelMenuItem(model: model, project: project, beforePresent: dismiss) { draft.labelIDs.insert($0.id) }
                            .glassButton()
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
                    Button("Attach file", systemImage: "paperclip") { noteMenu?.editor?.chooseAttachment() }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                        .glassButton()
                        .controlSize(.small)
                        .help("Attach an image, PDF or text file up to 10 MiB")
                }
                MarkdownEditor(
                    text: $draft.notes, placeholder: "Write, or press / for commands", onEscape: requestClose,
                    attachment: { id in
                        if let pending = draft.pendingAttachments.first(where: { $0.id == id }) { return pending }
                        guard let taskID = draft.editingTaskID else { return nil }
                        return model.noteAttachment(id: id, taskID: taskID)
                    },
                    onAttach: { data, name, mimeType in
                        let id = UUID().uuidString
                        draft.pendingAttachments.append(PendingTaskAttachment(id: id, name: name, mimeType: mimeType, data: data))
                        return isEditing ? "openboard-attachment://\(id)" : "openboard-pending://\(id)"
                    }
                )
                    .frame(minHeight: isEditing ? (compact ? 36 : 200) : 290,
                           maxHeight: isEditing ? .infinity : 490, alignment: .topLeading)
                    .clipped()
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            Divider()
            HStack(spacing: 12) {
                if isEditing {
                    Text(saveStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Toggle("Create more", isOn: $createsMore)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                Spacer()
                Button(isEditing ? "Close" : "Cancel", role: .cancel, action: requestClose)
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button(isEditing ? "Done" : "Create", action: finish)
                    .keyboardShortcut(.return, modifiers: .command)
                    .glassButton(prominent: true)
                    .disabled(!canCreate)
                    .help(isEditing ? "Save and close (⌘↩)" : "Create (⌘↩)")
            }
        }
        .foregroundStyle(Color(nsColor: .labelColor))
        .padding(compact ? 16 : isEditing ? Self.editPadding : 24)
        .overlay {
            if isEditing {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [7, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .interactiveDismissDisabled(isEditing)
        .onExitCommand(perform: requestClose)
        .task(id: autosaveDraft) {
            guard let pending = autosaveDraft else { return }
            do { try await Task.sleep(for: .milliseconds(500)) }
            catch { return }
            guard !Task.isCancelled, autosaveDraft == pending, model.taskDraft?.id == pending.id else { return }
            saveEdits(closing: false)
        }
        .alert("Unsaved Changes", isPresented: $confirmsUnsavedChanges) {
            Button("Keep Editing", role: .cancel) {}
            Button("Discard Unsaved Changes", role: .destructive) { dismiss() }
            if canCreate { Button("Save and Close", action: finish) }
        } message: {
            if let saveError {
                Text(saveError)
            } else {
                Text("Changes that were already saved will be kept.")
            }
        }
    }

    private var labelSummary: String {
        let chosen = labels.filter { draft.labelIDs.contains($0.id) }
        switch chosen.count {
        case 0: return "Labels"
        case 1: return chosen[0].name
        default: return "\(chosen.count) labels"
        }
    }

    private var saveStatus: String {
        if !canCreate { return "Enter a title to save" }
        if let saveError { return saveError }
        return hasUnsavedChanges ? "Saving…" : "Saved"
    }

    private func requestClose() {
        if isEditing && hasUnsavedChanges { confirmsUnsavedChanges = true }
        else { dismiss() }
    }

    @discardableResult
    private func saveEdits(closing: Bool) -> Bool {
        guard model.apply(draft, since: savedDraft, pruneAttachments: closing) else {
            saveError = model.errorMessage
            model.errorMessage = nil
            return false
        }
        // Keep uncommitted images available if Undo restores their links before the editor closes.
        let notes = draft.notes
        draft.pendingAttachments.removeAll { notes.contains("openboard-attachment://\($0.id)") }
        savedDraft = draft
        saveError = nil
        return true
    }

    /// Return in the title and ⌘↩: create the new work item, or save the one being edited.
    private func finish() {
        guard canCreate else { return }
        if isEditing {
            if saveEdits(closing: true) {
                model.selectedTaskID = draft.editingTaskID
                dismiss()
            }
            return
        }
        guard model.create(draft, dismissing: !createsMore) else { return }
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
    let count: Int
    @ViewBuilder let content: (_ dismiss: @escaping () -> Void) -> Content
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
                            TaskLabelDot(color: color)
                        }
                    }
                }
            }
        }
            .glassButton()
            .font(.body)
            .controlSize(.regular)
            .appKitPopover(isPresented: $isPresented, arrowEdge: .bottom) {
                // A fixed proposal keeps AppKit from re-entering the hosting view's size negotiation.
                ScrollView { choices }
                    .frame(width: 220, height: min(212, 54 + CGFloat(count) * 29))
                    .scrollDisabled(count <= 5)
            }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) { content { isPresented = false } }
            .labelStyle(BoardFilterLabelStyle())
            .font(.body)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
    }
}
