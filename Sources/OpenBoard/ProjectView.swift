import OpenBoardCore
import SwiftUI

/// A project: header with its tabs, then Overview, Board, Modules, or Labels.
struct ProjectView: View {
    @Bindable var model: AppModel
    let project: Project

    var body: some View {
        VStack(spacing: 0) {
            ProjectHeader(model: model, project: project)
            Divider()
            Group {
                switch model.projectTab {
                case .overview: OverviewView(model: model, project: project)
                case .workItems: WorkItemsView(model: model)
                case .modules: ModulesView(model: model)
                case .labels: LabelsView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ProjectHeader: View {
    @Bindable var model: AppModel
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ProjectTitle(model: model, project: project)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                Label(model.projectTab.title, systemImage: model.projectTab.symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
                TabActions(model: model, project: project)
            }
            if model.projectTab == .workItems && model.hasActiveFilters {
                ActiveScopeChips(model: model)
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

}

/// The open tab's actions, on the right of the header: the board's layout, filters, display, and Add
/// work item; New Module; Edit Labels; Edit Project. (The project menu is a right-click on its name.)
private struct TabActions: View {
    @Bindable var model: AppModel
    let project: Project
    @AppStorage(SettingKey.workLayout) private var layout: WorkLayout = .kanban

    var body: some View {
        switch model.projectTab {
        case .overview:
            Button("Edit Project…") { model.projectBeingEdited = project }
                .glassButton()
        case .workItems:
            HStack(spacing: 10) {
                BoardChoiceMenu(title: layout.title, symbol: layout.symbol, selection: $layout,
                                options: WorkLayout.allCases.map { ($0, $0.title, $0.symbol) })
                .help("Layout")
                SortMenu(model: model)
                FilterMenu(model: model)
                Button { model.beginNewTask() } label: { Image(systemName: "plus") }
                    .glassButton(prominent: true, circle: true)
                    .help("Add work item (⌘N)")
            }
        case .modules:
            Button("New Module") { model.isCreatingModule = true }
                .glassButton(prominent: true)
        case .labels:
            Button("Edit Labels") { model.labelsProject = project }
                .glassButton(prominent: true)
        }
    }
}

/// The work items as a board or a list; their controls sit in the project header (`TabActions`).
struct WorkItemsView: View {
    @Bindable var model: AppModel
    @AppStorage(SettingKey.workLayout) private var layout: WorkLayout = .kanban

    var body: some View {
        switch layout {
        case .kanban: BoardView(model: model)
        case .list: ListLayoutView(model: model)
        }
    }
}

/// A single, horizontally scrolling line keeps every active filter visible without crowding actions.
private struct ActiveScopeChips: View {
    let model: AppModel

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if model.dueFilter != .any {
                    scope("calendar", model.dueFilter.title) { model.dueFilter = .any }
                }
                ForEach(Priority.all.filter { model.priorityFilter.contains($0) }, id: \.self) { priority in
                    scope(priority.symbol, priority.title) { model.priorityFilter.remove(priority) }
                }
                ForEach(TaskKind.all.filter { model.kindFilter.contains($0) }, id: \.self) { kind in
                    scope(kind.symbol, kind.title) { model.kindFilter.remove(kind) }
                }
                ForEach(model.labels.filter { model.labelFilter.contains($0.id) }, id: \.id) { label in
                    scope("tag", label.name) { model.labelFilter.remove(label.id) }
                }
                if let id = model.moduleFilter, let module = model.modules.first(where: { $0.id == id }) {
                    scope("shippingbox", module.name) { model.moduleFilter = nil }
                }
                Button("Clear all") { model.clearFilters() }
                    .glassButton()
                    .controlSize(.mini)
            }
        }
        .scrollIndicators(.never)
        .frame(height: 32)
    }

    private func scope(_ symbol: String, _ name: String, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
            Text(name).lineLimit(1)
            Button(action: clear) {
                Image(systemName: "xmark")
            }
            .glassButton(circle: true)
            .controlSize(.mini)
            .help("Remove filter: \(name)")
            .accessibilityLabel("Remove filter: \(name)")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.leading, 9)
        .padding(.trailing, 3)
        .padding(.vertical, 2)
        .background(Capsule().fill(.tint.opacity(0.08)))
    }
}

struct FilterMenu: View {
    @Bindable var model: AppModel
    @ViewState private var isPresented = false
    @ViewState private var contentHeight: CGFloat = 240

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label(model.hasActiveFilters ? "Filtered" : "Filter", systemImage: model.hasActiveFilters
                ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .glassButton()
        .font(.body)
        .help("Filter by due date, priority, type, labels, or module")
        .appKitPopover(isPresented: $isPresented, arrowEdge: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FilterSection(title: "Due date", symbol: "calendar") {
                        ForEach(DueFilter.allCases) { filter in
                            Toggle(isOn: choice($model.dueFilter, filter)) {
                                Label(filter.title, systemImage: filter.symbol)
                            }
                        }
                    }
                    FilterSection(title: "Priority", symbol: "cellularbars") {
                        ForEach(Priority.all, id: \.self) { priority in
                            Toggle(isOn: membership(\.priorityFilter, priority)) {
                                Label { Text(priority.title) } icon: { PriorityIcon(priority: priority) }
                            }
                        }
                    }
                    FilterSection(title: "Type", symbol: "square.grid.2x2") {
                        ForEach(TaskKind.all, id: \.self) { kind in
                            Toggle(isOn: membership(\.kindFilter, kind)) {
                                Label(kind.title, systemImage: kind.symbol)
                            }
                        }
                    }
                    if let project = model.selectedProject {
                        FilterSection(title: "Labels", symbol: "tag") {
                            ForEach(model.labels, id: \.id) { label in
                                Toggle(isOn: membership(\.labelFilter, label.id)) { LabelMenuItem(label: label) }
                            }
                            CreateLabelMenuItem(model: model, project: project).glassButton()
                        }
                    }
                    if !model.modules.isEmpty {
                        FilterSection(title: "Module", symbol: "shippingbox") {
                            Toggle(isOn: choice($model.moduleFilter, nil)) {
                                Label("Any", systemImage: "line.3.horizontal.decrease")
                            }
                            ForEach(model.modules, id: \.id) { module in
                                Toggle(isOn: choice($model.moduleFilter, Optional(module.id))) {
                                    Label(module.name, systemImage: "shippingbox")
                                }
                            }
                        }
                    }
                    Divider()
                    Button { model.clearFilters() } label: {
                        Label("Clear Filters", systemImage: "xmark.circle")
                    }
                    .glassButton()
                    .disabled(!model.hasActiveFilters)
                }
                .labelStyle(BoardFilterLabelStyle())
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .frame(width: 260, height: min(360, contentHeight))
        }
    }

    private func choice<Value: Equatable>(_ selection: Binding<Value>, _ value: Value) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue == value }, set: { if $0 { selection.wrappedValue = value } })
    }

    private func membership<Value: Hashable>(_ keyPath: ReferenceWritableKeyPath<AppModel, Set<Value>>, _ value: Value) -> Binding<Bool> {
        Binding(
            get: { model[keyPath: keyPath].contains(value) },
            set: { isOn in
                if isOn { model[keyPath: keyPath].insert(value) } else { model[keyPath: keyPath].remove(value) }
            }
        )
    }
}

private struct FilterSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content
    @ViewState private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    Label(title, systemImage: symbol)
                }
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                VStack(alignment: .leading, spacing: 6) { content }
                    .padding(.leading, 18)
                    .transition(.opacity.combined(with: .offset(y: -3)))
            }
        }
    }
}

struct BoardFilterLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.frame(width: 20)
            configuration.title
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SortMenu: View {
    @Bindable var model: AppModel

    var body: some View {
        BoardChoiceMenu(title: model.taskSort == .manual ? "Sort" : model.taskSort.title,
                        symbol: "arrow.up.arrow.down", selection: $model.taskSort,
                        options: TaskSort.allCases.map { ($0, $0.title, $0.symbol) })
            .help("Sort within lanes")
    }
}

struct BoardChoiceMenu<Value: Hashable>: View {
    let title: String
    let symbol: String
    @Binding var selection: Value
    let options: [(value: Value, title: String, symbol: String)]
    var icon: ((Value) -> AnyView)? = nil
    @ViewState private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label {
                Text(title)
            } icon: {
                if let icon { icon(selection) }
                else { Image(systemName: symbol) }
            }
        }
            .glassButton()
            .font(.body)
            .appKitPopover(isPresented: $isPresented, arrowEdge: .bottom) {
                ScrollView {
                    VStack(spacing: 4) {
                    ForEach(options, id: \.value) { option in
                        Button {
                            selection = option.value
                            isPresented = false
                        } label: {
                            HStack(spacing: 8) {
                                Group {
                                    if let icon { icon(option.value) }
                                    else { Image(systemName: option.symbol) }
                                }
                                .frame(width: 20)
                                Text(option.title)
                                Spacer()
                                Image(systemName: "checkmark").opacity(selection == option.value ? 1 : 0)
                            }
                            .frame(minHeight: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == option.value ? .isSelected : [])
                    }
                }
                    .padding(12)
                }
                .font(.body)
                .frame(width: 220, height: min(320, CGFloat(options.count * 32 + 20)))
            }
    }
}

struct DisplayMenu: View {
    @AppStorage(SettingKey.density) private var density: CardDensity = .comfortable
    @AppStorage(SettingKey.doneWindow) private var doneWindow: DoneWindow = .month
    @AppStorage(SettingKey.showBacklogColumn) private var showsBacklog = true
    @AppStorage(SettingKey.cardStyle) private var cardStyle: CardStyle = .glass

    var body: some View {
        Menu {
            Menu("Card details") { CardPropertyToggles() }
            Picker("Density", selection: $density) {
                ForEach(CardDensity.allCases) { Text($0.title).tag($0) }
            }
            Picker("Card appearance", selection: $cardStyle) {
                ForEach(CardStyle.allCases) { Text($0.title).tag($0) }
            }
            Divider()
            Toggle("Backlog column", isOn: $showsBacklog)
            Picker("Completed tasks", selection: $doneWindow) {
                ForEach(DoneWindow.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            Label("Display", systemImage: "slider.horizontal.3")
        }
        .glassMenu()
        .help("Card details, density, and lane visibility")
    }
}

/// The list layout: one section per lane, one row per work item.
struct ListLayoutView: View {
    @Bindable var model: AppModel
    @AppStorage(SettingKey.doneWindow) private var doneWindow: DoneWindow = .month
    @ViewState private var selectedRowID: String?

    var body: some View {
        List(selection: $selectedRowID) {
            ForEach(model.lanes, id: \.id) { lane in
                let tasks = model.visibleTasks(in: lane, doneCutoff: doneWindow.cutoffMillis)
                Section {
                    ForEach(tasks, id: \.id) { task in
                        DraggableWorkItemRow(model: model, task: task, lane: lane)
                            .tag(task.id)
                            .listRowBackground(model.boardSelection.contains(task.id) ? Color.accentColor.opacity(0.17) : Color.clear)
                            .onTapGesture {
                                selectedRowID = task.id
                                let extending = NSEvent.modifierFlags.contains(.shift)
                                let order = extending ? model.lanes.flatMap {
                                    model.visibleTasks(in: $0, doneCutoff: doneWindow.cutoffMillis).map(\.id)
                                } : []
                                model.selectTaskOnBoard(task, extending: extending, visibleOrder: order)
                            }
                            .simultaneousGesture(TapGesture(count: 2).onEnded {
                                guard !NSEvent.modifierFlags.contains(.shift) else { return }
                                model.selectedTaskID = task.id
                            })
                            .contextMenu { TaskMenu(model: model, task: task) }
                    }
                } header: {
                    HStack(spacing: 8) {
                        StatusIcon(status: lane.status)
                        Text(lane.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("\(tasks.count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            model.beginNewTask(in: lane)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .glassButton(circle: true)
                        .controlSize(.small)
                        .help("Add a work item to \(lane.name)")
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { ids, _ in
                        drop(ids, in: lane)
                    }
                    .help("Drop a task here to move it to the end of this lane")
                }
            }
        }
        .listStyle(.inset)
        .onChange(of: model.selectedProject?.id) { selectedRowID = nil }
        .onChange(of: model.taskDraft != nil && model.taskDraft?.editingTaskID == nil) { _, isCreating in
            if isCreating { selectedRowID = nil }
        }
        .onKeyPress(.return) {
            guard let selectedRowID else { return .ignored }
            model.selectedTaskID = selectedRowID
            return .handled
        }
        .onDeleteCommand {
            if !model.boardSelection.isEmpty { model.requestDeleteSelection() }
            else if let task = model.tasks.first(where: { $0.id == selectedRowID }) { model.requestDelete(task) }
        }
    }

    private func drop(_ ids: [String], in lane: Lane) -> Bool {
        guard ids.count == 1, let id = ids.first else { return false }
        return withAnimation(Board.motion) { model.moveTaskFromList(id, to: lane) }
    }
}

/// Native dragging preserves List selection and scrolling; rows accept a drop on either half.
private struct DraggableWorkItemRow: View {
    let model: AppModel
    let task: TaskItem
    let lane: Lane
    @ViewState private var isTargeted = false
    @ViewState private var rowHeight: CGFloat = 32
    @AppStorage(SettingKey.density) private var density: CardDensity = .comfortable

    var body: some View {
        WorkItemRow(model: model, task: task)
            .padding(.vertical, density == .comfortable ? 4 : 0)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
            .draggable(task.id)
            .dropDestination(for: String.self) { ids, location in
                guard ids.count == 1, let id = ids.first else { return false }
                return withAnimation(Board.motion) {
                    model.moveTaskFromList(id, to: lane, relativeTo: task.id, after: location.y > rowHeight / 2)
                }
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(.tint, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }
}

struct WorkItemRow: View {
    let model: AppModel
    let task: TaskItem
    var showsProject = false
    /// For narrow cards: only the project icon and the due date next to the title.
    var isCompact = false

    var body: some View {
        if isCompact { compact } else { full }
    }

    private var compact: some View {
        HStack(spacing: 10) {
            KindIcon(kind: task.kind)
            Text(task.title)
                .lineLimit(1)
                .foregroundStyle(task.status == .done ? .secondary : .primary)
            Spacer(minLength: 8)
            if task.priority == .urgent || task.priority == .high {
                PriorityIcon(priority: task.priority)
            }
            if let dueDate = task.dueDate {
                DueChip(dueDate: dueDate, isDone: task.status == .done)
            }
            if showsProject, let project = model.project(of: task) {
                ProjectTile(icon: project.icon, size: 16)
                    .help(project.name)
            }
        }
        .padding(.vertical, 3)
    }

    private var full: some View {
        HStack(spacing: 10) {
            KindIcon(kind: task.kind)
            if model.renamingTaskID == task.id && !showsProject {
                TitleField(title: task.title, font: .body) { title in
                    if let title { model.renameTask(task, to: title) } else { model.renamingTaskID = nil }
                }
            } else {
                Text(task.title)
                    .lineLimit(1)
                    .foregroundStyle(task.status == .done ? .secondary : .primary)
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        if !showsProject { model.renamingTaskID = task.id }
                    })
            }
            Spacer(minLength: 8)
            if showsProject, let project = model.project(of: task) {
                HStack(spacing: 4) {
                    ProjectTile(icon: project.icon, size: 14)
                    Text(project.name).lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let module = model.module(of: task) {
                Chip {
                    Image(systemName: "shippingbox")
                    Text(module.name).lineLimit(1)
                }
                .foregroundStyle(.secondary)
            }
            ForEach(model.labels(of: task).prefix(2), id: \.id) { LabelChip(label: $0) }
            if let dueDate = task.dueDate {
                DueChip(dueDate: dueDate, isDone: task.status == .done)
            }
            if task.priority != .noPriority {
                Chip { PriorityIcon(priority: task.priority) }
            }
        }
        .padding(.vertical, 3)
    }
}

struct ProgressBar: View {
    let fraction: Double
    var tint: Color = .accentColor
    var height: CGFloat = 6

    var body: some View {
        let progress = min(max(fraction, 0), 1)
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(nsColor: .separatorColor).opacity(0.35))
                Capsule().fill(tint)
                    .frame(width: geometry.size.width * progress)
            }
        }
        .frame(height: height)
        .accessibilityLabel("Progress")
        .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// Done and total counts for a set of tasks.
struct TaskProgress {
    let done: Int
    let total: Int

    init(_ tasks: [TaskItem]) {
        done = tasks.filter { $0.status == .done }.count
        total = tasks.count
    }

    var fraction: Double {
        total == 0 ? 0 : Double(done) / Double(total)
    }

    var percent: String {
        "\(Int((fraction * 100).rounded()))%"
    }
}

/// The project's icon and name in the page breadcrumb. Rename (⌃⌘R, or a double-click) edits the name
/// in place; Return saves, Escape cancels. The icon opens the icon popover.
struct ProjectTitle: View {
    let model: AppModel
    let project: Project
    @ViewState private var name = ""
    @FocusState private var isFocused: Bool

    private var isRenaming: Bool {
        model.renamingProjectID == project.id
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.iconEditorProjectID = project.id
            } label: {
                ProjectTile(icon: project.icon, size: 24)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("Change Icon…")
            .appKitPopover(isPresented: isEditingIcon, arrowEdge: .bottom) {
                IconPicker(icon: saving(\.icon))
            }
            if isRenaming {
                TextField("Project name", text: $name)
                    .textFieldStyle(.plain)
                    .frame(minWidth: 140, maxWidth: 320)
                    .font(.title3.weight(.semibold))
                    .focused($isFocused)
                    .onSubmit(save)
                    .onExitCommand { model.renamingProjectID = nil }
                    .onChange(of: isFocused) { if !isFocused { save() } }
                    .task {
                        name = project.name
                        try? await Task.sleep(for: .milliseconds(60))
                        isFocused = true
                    }
            } else {
                Text(project.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .onTapGesture(count: 2) { model.beginRename(project) }
                    .help("Double-click to rename")
            }
        }
        .contextMenu { ProjectMenu(model: model, project: project) }
    }

    private var isEditingIcon: Binding<Bool> {
        Binding(
            get: { model.iconEditorProjectID == project.id },
            set: { if !$0 && model.iconEditorProjectID == project.id { model.iconEditorProjectID = nil } }
        )
    }

    /// Saves each pick right away, so the sidebar and bottom bar update while the popover is open.
    private func saving(_ keyPath: WritableKeyPath<Project, String>) -> Binding<String> {
        Binding(
            get: { model.project(withID: project.id)?[keyPath: keyPath] ?? project[keyPath: keyPath] },
            set: { value in
                guard var current = model.project(withID: project.id) else { return }
                current[keyPath: keyPath] = value
                model.updateProject(current)
            }
        )
    }

    private func save() {
        guard model.renamingProjectID == project.id else { return }
        model.renamingProjectID = nil
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty && trimmed != project.name {
            model.renameProject(project, to: trimmed)
        }
    }
}
