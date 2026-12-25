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
                let current = model.spaceLayout ?? layout
                BoardChoiceMenu(title: current.title, symbol: current.symbol,
                                selection: Binding(get: { current }, set: { model.spaceLayout = $0 }),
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
        switch model.spaceLayout ?? layout {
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
                ForEach(model.taskKinds.filter { model.kindFilter.contains($0) }, id: \.self) { kind in
                    let style = model.kindStyle(kind)
                    scope(style.symbol, style.title) { model.kindFilter.remove(kind) }
                }
                ForEach(model.labels.filter { model.labelFilter.contains($0.id) }, id: \.id) { label in
                    scope("tag", label.name) { model.labelFilter.remove(label.id) }
                }
                ForEach(model.modules.filter { model.moduleFilters.contains($0.id) }, id: \.id) { module in
                    scope("shippingbox", module.name) { model.moduleFilters.remove(module.id) }
                }
                if model.hideCompleted {
                    scope("eye.slash", "Hide completed") { model.hideCompleted = false }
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

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label(model.hasActiveFilters ? "Filtered" : "Filter", systemImage: model.hasActiveFilters
                ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .glassButton()
        .font(.body)
        .help("Filter by due date, priority, type, labels, or module")
        .appKitPopover(isPresented: $isPresented, arrowEdge: .bottom) {
            FilterMenuContent(model: model)
        }
    }
}

private struct FilterMenuContent: View {
    @Bindable var model: AppModel
    @ViewState private var contentHeight: CGFloat?

    // Match the collapsed rows and footer before the hosting view reports its measured height.
    private var collapsedHeight: CGFloat {
        let sections = 3 + (model.selectedProject == nil ? 0 : 1) + (model.modules.isEmpty ? 0 : 1)
        return 73 + CGFloat(sections) * 32
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                FilterSection(title: "Due date", symbol: "calendar") {
                    ForEach(DueFilter.allCases) { filter in
                        Toggle(isOn: choice($model.dueFilter, filter)) {
                            Label(filter.title, systemImage: filter.symbol)
                        }
                    }
                }
                Toggle("Hide completed", isOn: $model.hideCompleted)
                FilterSection(title: "Priority", symbol: "cellularbars") {
                    ForEach(Priority.all, id: \.self) { priority in
                        Toggle(isOn: membership(\.priorityFilter, priority)) {
                            Label { Text(priority.title) } icon: { PriorityIcon(priority: priority) }
                        }
                    }
                }
                FilterSection(title: "Type", symbol: "square.grid.2x2") {
                    ForEach(model.taskKinds, id: \.self) { kind in
                        Toggle(isOn: membership(\.kindFilter, kind)) {
                            let style = model.kindStyle(kind)
                            Label { Text(style.title) } icon: { KindIcon(style: style) }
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
                            Toggle(isOn: membership(\.moduleFilters, module.id)) {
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
        .frame(width: 260, height: min(360, contentHeight ?? collapsedHeight))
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

struct FilterSection<Content: View>: View {
    let title: String
    let symbol: String
    var animatesLayout = true
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isExpanded = false
    @ViewState private var showsRows = false
    @ViewState private var revealsRows = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(animatesLayout && !reduceMotion ? .easeInOut(duration: 0.18) : nil) { isExpanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 12)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isExpanded)
                        .accessibilityHidden(true)
                    Label(title, systemImage: symbol)
                }
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if animatesLayout ? isExpanded : showsRows {
                VStack(alignment: .leading, spacing: 6) { content }
                    .padding(.leading, 18)
                    .opacity(animatesLayout || revealsRows ? 1 : 0)
                    .offset(y: animatesLayout || revealsRows ? 0 : -5)
                    .allowsHitTesting(isExpanded)
                    .accessibilityHidden(!isExpanded)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: revealsRows)
                    .transition(animatesLayout ? .opacity.combined(with: .offset(y: -3)) : .identity)
            }
        }
        .task(id: isExpanded) {
            guard !animatesLayout else { return }
            // Resize the native popover once, then animate its rows inside the new bounds.
            if isExpanded {
                showsRows = true
                if !reduceMotion {
                    do { try await Task.sleep(for: .milliseconds(20)) }
                    catch { return }
                }
                revealsRows = true
            } else {
                revealsRows = false
                if showsRows && !reduceMotion {
                    do { try await Task.sleep(for: .milliseconds(150)) }
                    catch { return }
                }
                showsRows = false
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
    var footer: ((@escaping () -> Void) -> AnyView)? = nil
    @ViewState private var isPresented = false

    private func dismiss() { isPresented = false }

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
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(options, id: \.value) { option in
                                Button {
                                    selection = option.value
                                    dismiss()
                                } label: {
                                    HStack(spacing: 8) {
                                        Group {
                                            if let icon { icon(option.value) }
                                            else { Image(systemName: option.symbol) }
                                        }
                                        .frame(width: 20)
                                        Text(option.title).lineLimit(1)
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
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .frame(height: min(320, CGFloat(options.count * 32 + 20)))
                    if let footer {
                        VStack(alignment: .leading, spacing: 8) {
                            Divider()
                            footer(dismiss).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                }
                .font(.body)
                .frame(width: footer == nil ? 220 : 300)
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

struct WorkItemRow: View {
    let model: AppModel
    let task: TaskItem
    var showsProject = false
    /// For narrow cards: only the project icon and the due date next to the title.
    var isCompact = false
    var doubleClickRenames = true

    var body: some View {
        if isCompact { compact } else { full }
    }

    private var compact: some View {
        HStack(spacing: 10) {
            KindIcon(style: model.kindStyle(task.kind))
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
            KindIcon(style: model.kindStyle(task.kind))
            if model.renamingTaskID == task.id && !showsProject {
                TitleField(title: task.title, font: .body) { title in
                    if let title { model.renameTask(task, to: title) } else { model.renamingTaskID = nil }
                }
            } else {
                Text(task.title)
                    .lineLimit(1)
                    .foregroundStyle(task.status == .done ? .secondary : .primary)
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        if !showsProject && doubleClickRenames { model.renamingTaskID = task.id }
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
                Chip(style: .capsule) {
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
                Chip(style: .priority) { PriorityIcon(priority: task.priority) }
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
