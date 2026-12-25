import AppKit
import Foundation
import OpenBoardCore
import SwiftUI

enum Destination: Hashable {
    case home
    case project(String)
}

enum ProjectTab: String, CaseIterable, Identifiable {
    case overview, workItems, modules, labels

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .workItems: "Board"
        case .modules: "Modules"
        case .labels: "Labels"
        }
    }
}

struct DraggedTask: Equatable {
    let taskID: String
    let height: CGFloat
    var target: DropTarget?
    /// Released: the lifted card is gliding home and the real card waits, unseen, in its final spot.
    var isLanding = false
}

/// The lane under a dragged card, and where the card would land among that lane's other cards.
struct DropTarget: Equatable {
    let laneID: String
    let slot: Int
}

/// What the work item sheet edits: a new work item before it exists, or an existing one opened from
/// the task panel (`editingTaskID`).
struct TaskDraft: Identifiable, Equatable {
    let id = UUID()
    var projectID: String
    var laneID: String
    var title = ""
    var notes = ""
    var kind: TaskKind = .task
    var priority: Priority = .noPriority
    var labelIDs: Set<String> = []
    var dueDate: String?
    var moduleID: String?
    /// The work item being edited; `nil` for a new one.
    var editingTaskID: String?
    var pendingAttachments: [PendingTaskAttachment] = []
}

struct PendingTaskAttachment: Identifiable, Equatable {
    let id: String
    let name: String
    let mimeType: String
    let data: Data
}

extension TaskDraft {
    init(editing task: TaskItem) {
        self.init(
            projectID: task.projectId, laneID: task.laneId, title: task.title, notes: task.notes, kind: task.kind,
            priority: task.priority, labelIDs: Set(task.labelIds), dueDate: task.dueDate, moduleID: task.moduleId,
            editingTaskID: task.id
        )
    }
}

@Observable
final class AppModel {
    let store: ProjectStore
    let storePath: String
    let defaults: UserDefaults
    let dueReminders: DueReminders

    private(set) var projects: [Project] = []
    /// Lanes of the selected project, backlog first.
    private(set) var lanes: [Lane] = []
    private(set) var labels: [TaskLabel] = []
    private(set) var modules: [Module] = []
    private(set) var taskTypes: [TaskType] = []
    /// Tasks of the selected project, or of every active project on Home.
    private(set) var tasks: [TaskItem] = []
    private var tasksByLane: [String: [TaskItem]] = [:]
    /// Sidebar pins of every active project.
    private(set) var pinsByProject: [String: [Pin]] = [:]

    var destination: Destination? = .home {
        didSet {
            guard destination != oldValue else { return }
            archiveRequest = nil
            clearTaskSelection()
            addingTaskInLaneID = nil
            if case .project(let id) = destination {
                defaults.set(id, forKey: SettingKey.lastProjectID)
                lastSpaceID = id
            }
            reloadTasks(restoringBoardPreferences: true)
        }
    }
    var projectTab: ProjectTab = .workItems {
        didSet {
            guard projectTab != oldValue else { return }
            selectedTaskID = nil
            addingTaskInLaneID = nil
        }
    }
    var boardSelection: Set<String> = []
    var boardSelectionAnchor: String?
    private var archivedTaskPreview: TaskItem?
    var selectedTaskID: String? {
        didSet {
            if selectedTaskID != archivedTaskPreview?.id { archivedTaskPreview = nil }
            if expandedTaskSheetID != taskSheetID { expandedTaskSheetID = nil }
            if renamingTaskID != nil && renamingTaskID != selectedTaskID { renamingTaskID = nil }
            if selectedTaskID != nil && selectedTaskID != oldValue { opened(.taskDetails) }
        }
    }
    /// The task whose title is being edited in place on its card or row.
    var renamingTaskID: String?
    var addingTaskInLaneID: String? {
        didSet { if addingTaskInLaneID != nil { clearTaskSelection() } }
    }
    var dragging: DraggedTask?
    /// The task that was just dropped; its card skips the move animation for a moment.
    var settlingTaskID: String?
    @ObservationIgnored let boardDrag = BoardDrag()
    @ObservationIgnored let listDrag = BoardDrag(axis: .vertical)
    @ObservationIgnored let pager = SpacePager()
    /// The project the sidebar showed last, kept while Home is open.
    private var lastSpaceID: String?

    @ObservationIgnored private var isRestoringBoardPreferences = false
    var priorityFilter: Set<Priority> = [] {
        didSet { if priorityFilter != oldValue { saveBoardFilters() } }
    }
    var labelFilter: Set<String> = [] {
        didSet { if labelFilter != oldValue { saveBoardFilters() } }
    }
    var kindFilter: Set<TaskKind> = [] {
        didSet { if kindFilter != oldValue { saveBoardFilters() } }
    }
    var moduleFilter: String? {
        get { moduleFilters.sorted().first }
        set { moduleFilters = newValue.map { [$0] } ?? [] }
    }
    var moduleFilters: Set<String> = [] {
        didSet { if moduleFilters != oldValue { saveBoardFilters() } }
    }
    var hideCompleted = false {
        didSet { if hideCompleted != oldValue { saveBoardFilters() } }
    }
    var spaceLayout: WorkLayout? {
        didSet {
            guard !isRestoringBoardPreferences, case .project(let id) = destination else { return }
            defaults.set(spaceLayout?.rawValue, forKey: "boardLayout." + id)
        }
    }
    var dueFilter: DueFilter = .any {
        didSet { if dueFilter != oldValue { saveBoardFilters() } }
    }
    var taskSort: TaskSort = .manual {
        didSet {
            guard taskSort != oldValue, !isRestoringBoardPreferences, case .project(let id) = destination else { return }
            defaults.set(taskSort.rawValue, forKey: SettingKey.boardSort(forProject: id))
        }
    }

    var isSidebarVisible = true

    // Things that open over the window: the search bar, sheets, popovers, and prompts. Only one is
    // open at a time: opening one closes the rest (see `opened`), so ⌘K over the New work item sheet,
    // or ⌘N over search, swaps one for the other.

    var isSearching = false {
        didSet {
            if isSearching {
                expandedTaskSheetID = nil
                opened(.search)
            } else {
                searchQuery = ""
            }
        }
    }
    var searchQuery = ""
    var taskDraft: TaskDraft? {
        didSet {
            if expandedTaskSheetID != taskSheetID { expandedTaskSheetID = nil }
            if taskDraft != nil { opened(.newTask) }
        }
    }
    private var expandedTaskSheetID: String?
    var taskSheetID: String? {
        if let taskDraft { return taskDraft.editingTaskID }
        return showsInspector ? selectedTaskID : nil
    }
    var isTaskSheetExpanded: Bool {
        taskSheetID != nil && expandedTaskSheetID == taskSheetID
    }
    func toggleTaskSheetSize() {
        expandedTaskSheetID = isTaskSheetExpanded ? nil : taskSheetID
    }
    /// The project being set up on the sidebar's New Project page. Saved only by Create.
    var projectDraft: Project?
    /// Whether the key on the New Project page was typed rather than suggested from the name.
    var draftKeyEdited = false
    /// The project whose theme editor is open beside the sidebar.
    var themeEditorProjectID: String? {
        didSet { if themeEditorProjectID != nil { opened(.themeEditor) } }
    }
    /// The project whose name is being edited in place in the sidebar.
    var renamingProjectID: String?
    /// The project whose icon popover is open beside the sidebar.
    var iconEditorProjectID: String? {
        didSet { if iconEditorProjectID != nil { opened(.iconEditor) } }
    }
    var showsTrash = false {
        didSet { if showsTrash { opened(.trash) } }
    }
    var trashRevision = 0

    var isManagingProjects = false {
        didSet { if isManagingProjects { opened(.manageProjects) } }
    }
    /// The list of all projects, a popover over the sidebar's bottom bar.
    var isShowingProjectList = false {
        didSet { if isShowingProjectList { opened(.projectList) } }
    }
    struct ArchiveRequest: Equatable {
        let projectID: String
        let id = UUID()
    }

    var archiveRequest: ArchiveRequest?
    var labelsProject: Project? {
        didSet { if labelsProject != nil { opened(.projectLabels) } }
    }
    var projectBeingEdited: Project? {
        didSet { if projectBeingEdited != nil { opened(.projectSettings) } }
    }
    var projectPendingDeletion: Project? {
        didSet { if projectPendingDeletion != nil { opened(.projectDeletion) } }
    }
    var laneBeingRenamed: Lane? {
        didSet { if laneBeingRenamed != nil { opened(.laneRename) } }
    }
    var lanePendingDeletion: Lane? {
        didSet { if lanePendingDeletion != nil { opened(.laneDeletion) } }
    }
    var taskPendingDeletion: [TaskItem]? {
        didSet { if taskPendingDeletion != nil { opened(.taskDeletion) } }
    }
    var moduleBeingEdited: Module? {
        didSet { if moduleBeingEdited != nil { opened(.moduleEditor) } }
    }
    var isCreatingModule = false {
        didSet { if isCreatingModule { opened(.newModule) } }
    }
    var errorMessage: String?

    init(store: ProjectStore, storePath: String, defaults: UserDefaults) {
        self.store = store
        self.storePath = storePath
        self.defaults = defaults
        dueReminders = DueReminders(store: store, defaults: defaults)
        projects = attempt { try store.projects(includeArchived: false) } ?? []
        lastSpaceID = defaults.string(forKey: SettingKey.lastProjectID)
        migrateLegacySort()
        if defaults.choice(SettingKey.launchPage, default: LaunchPage.lastProject) == .lastProject,
           let lastProject = defaults.string(forKey: SettingKey.lastProjectID),
           projects.contains(where: { $0.id == lastProject }) {
            destination = .project(lastProject)
        }
        purgeExpiredTrash()
        reload()
        restoreBoardPreferences()
        watchOutsideChanges()
        watchTrashExpiration()
        archiveCompletedTasksIfDue()
        watchCompletedTasks()
    }

    @ObservationIgnored var refreshTasksAfterDismissal = false
    @ObservationIgnored private var seenDataVersion: Int64 = 0

    /// The `openboard` command and agents write to the same store. Once a second, if another connection
    /// committed since the last look, reload, unless a card is being dragged or a title edited; those
    /// pick the change up on the next tick.
    private func watchOutsideChanges() {
        seenDataVersion = (try? store.dataVersion()) ?? 0
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.reloadOutsideChanges()
            }
        }
    }

    // The sync callback and the database watcher can observe the same commit.
    // Whichever reaches it first owns the single refresh.
    func reloadOutsideChanges() {
        guard let version = try? store.dataVersion(), version != seenDataVersion else { return }
        guard dragging == nil, renamingTaskID == nil, projectDraft == nil else { return }
        seenDataVersion = version
        withTransaction(\.animateTaskChanges, SyncProfile.dedicated || storePath == SyncProfile.liveStore.path) { reload() }
        if showsTrash { trashRevision += 1 }
    }

    private func watchTrashExpiration() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                guard let self, !Task.isCancelled else { return }
                self.purgeExpiredTrash()
            }
        }
    }

    func archiveCompletedTasksIfDue() {
        guard dragging == nil, renamingTaskID == nil, taskDraft == nil, selectedTaskID == nil else { return }
        let delay = DoneArchiveDelay(rawValue: defaults.integer(forKey: SettingKey.doneArchiveDelay)) ?? .threeDays
        guard let cutoff = delay.cutoffMillis else { return }
        if attempt({ try store.archiveCompletedTasks(through: cutoff) }) == true {
            reloadTasks()
            if !boardSelection.isEmpty {
                boardSelection.formIntersection(tasks.lazy.map(\.id))
                if let boardSelectionAnchor, !boardSelection.contains(boardSelectionAnchor) {
                    self.boardSelectionAnchor = nil
                }
            }
            reloadPins()
        }
    }

    private func watchCompletedTasks() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled else { return }
                self.archiveCompletedTasksIfDue()
            }
        }
    }

    var selectedProject: Project? {
        guard case .project(let id) = destination else { return nil }
        return projects.first { $0.id == id }
    }

    /// The project whose page the sidebar shows, like the current Space in Arc. Home keeps the last one.
    var spaceID: String? {
        if case .project(let id) = destination { return id }
        if let lastSpaceID, projects.contains(where: { $0.id == lastSpaceID }) { return lastSpaceID }
        return projects.first?.id
    }

    var spaceProject: Project? {
        spaceID.flatMap(project(withID:))
    }

    /// Selected tasks open in a centered detail panel; in-place renaming stays on the board.
    var showsInspector: Bool {
        guard case .project = destination else { return false }
        return projectTab == .workItems && previewedTask != nil && renamingTaskID == nil && !isSearching
    }

    func history(of task: TaskItem) -> [TaskChange] {
        (try? store.taskHistory(taskId: task.id)) ?? []
    }

    var selectedTask: TaskItem? {
        tasks.first { $0.id == selectedTaskID }
    }

    var previewedTask: TaskItem? {
        archivedTaskPreview ?? selectedTask
    }

    func openArchivedTask(_ task: TaskItem) {
        guard task.archivedAt != nil, task.projectId == selectedProject?.id else { return }
        clearTaskSelection()
        archivedTaskPreview = task
        selectedTaskID = task.id
    }

    var backlogLane: Lane? {
        lanes.first { $0.status == .backlog }
    }

    var boardLanes: [Lane] {
        lanes.filter { $0.status != .backlog }
    }

    func tasks(in lane: Lane) -> [TaskItem] {
        tasksByLane[lane.id] ?? []
    }

    /// The lane's tasks that pass the filters; Done lanes also hide tasks finished before `doneCutoff`.
    func visibleTasks(in lane: Lane, doneCutoff: Int64? = nil) -> [TaskItem] {
        taskSort.sorted(tasks(in: lane).filter { task in
            guard matchesFilters(task) else { return false }
            guard lane.status == .done, let doneCutoff, let completedAt = task.completedAt else { return true }
            return completedAt >= doneCutoff
        })
    }

    func project(of task: TaskItem) -> Project? {
        projects.first { $0.id == task.projectId }
    }

    func project(withID id: String) -> Project? {
        if id == SpacePager.draftID { return projectDraft }
        return projects.first { $0.id == id }
    }

    func identifier(of task: TaskItem) -> String {
        "\(project(of: task)?.key ?? "")-\(task.number)"
    }

    func lanes(forProject projectID: String) -> [Lane] {
        if projectID == selectedProject?.id { return lanes }
        return attempt { try store.lanes(projectId: projectID) } ?? []
    }

    func labels(forProject projectID: String) -> [TaskLabel] {
        if projectID == selectedProject?.id { return labels }
        return attempt { try store.labels(projectId: projectID) } ?? []
    }


    func tasks(forProject projectID: String) -> [TaskItem] {
        if projectID == selectedProject?.id { return tasks }
        return attempt { try store.tasks(projectId: projectID) } ?? []
    }

    func pins(forProject projectID: String) -> [Pin] {
        pinsByProject[projectID] ?? []
    }

    func pin(_ kind: PinKind, _ itemID: String) {
        attempt { try store.pinItem(kind: kind, itemId: itemID) }
        reloadPins()
    }

    func unpin(_ kind: PinKind, _ itemID: String) {
        attempt { try store.unpinItem(kind: kind, itemId: itemID) }
        reloadPins()
    }

    func movePin(_ pinID: String, to index: Int) {
        attempt { try store.movePin(id: pinID, index: UInt32(max(0, index))) }
        reloadPins()
    }

    /// Deleting a task or module drops its pin in the store, so this runs after every reload.
    func reloadPins() {
        var loaded: [String: [Pin]] = [:]
        for project in projects {
            let pins = (try? store.pins(projectId: project.id)) ?? []
            if !pins.isEmpty { loaded[project.id] = pins }
        }
        if loaded != pinsByProject { pinsByProject = loaded }
    }

    func modules(forProject projectID: String) -> [Module] {
        if projectID == selectedProject?.id { return modules }
        return attempt { try store.modules(projectId: projectID) } ?? []
    }

    func labels(of task: TaskItem) -> [TaskLabel] {
        let available = labels(forProject: task.projectId)
        return task.labelIds.compactMap { id in available.first { $0.id == id } }
    }

    func module(of task: TaskItem) -> Module? {
        task.moduleId.flatMap { id in modules(forProject: task.projectId).first { $0.id == id } }
    }

    func tasks(withLabel label: TaskLabel) -> [TaskItem] {
        tasks.filter { $0.labelIds.contains(label.id) }
    }

    func tasks(inModule module: Module) -> [TaskItem] {
        tasks.filter { $0.moduleId == module.id }
    }

    var taskKinds: [TaskKind] { taskTypes.map(\.kind) }
    var defaultTaskKind: TaskKind { taskTypes.first?.kind ?? .task }

    func kindStyle(_ kind: TaskKind) -> TaskKindStyle {
        taskTypes.first { $0.kind == kind }?.style
            ?? taskTypes.first?.style
            ?? TaskKindStyle(title: "Task", symbol: "checkmark.square", color: .blue)
    }

    func saveTaskType(_ type: TaskType) -> TaskType? {
        guard let saved = attempt({ try store.saveTaskType(item: type) }) else { return nil }
        reloadTaskTypes()
        return saved
    }

    func deleteTaskType(_ type: TaskType) {
        attempt { try store.deleteTaskType(id: type.id) }
        reloadTaskTypes()
        reloadTasks()
    }

    private func reloadTaskTypes() {
        guard let loaded = attempt({ try store.taskTypes() }), loaded != taskTypes else { return }
        taskTypes = loaded
        kindFilter.formIntersection(taskKinds)
        if let kind = taskDraft?.kind, !taskKinds.contains(kind) { taskDraft?.kind = defaultTaskKind }
    }

    func reload() {
        reloadTaskTypes()
        projects = attempt { try store.projects(includeArchived: false) } ?? []
        reloadPins()
        if case .project(let id) = destination, !projects.contains(where: { $0.id == id }) {
            destination = .home
        }
        reloadTasks()
    }

    func reloadTasks(restoringBoardPreferences: Bool = false) {
        switch destination {
        case .project(let id):
            lanes = attempt { try store.lanes(projectId: id) } ?? []
            labels = attempt { try store.labels(projectId: id) } ?? []
            modules = attempt { try store.modules(projectId: id) } ?? []
            tasks = attempt { try store.tasks(projectId: id) } ?? []
        case .home, nil:
            lanes = []
            labels = []
            modules = []
            tasks = projects.flatMap { project in attempt { try store.tasks(projectId: project.id) } ?? [] }
        }
        if restoringBoardPreferences {
            restoreBoardPreferences()
        } else {
            labelFilter = labelFilter.filter { id in labels.contains { $0.id == id } }
            moduleFilters.formIntersection(modules.map(\.id))
        }
        tasksByLane = Dictionary(grouping: tasks, by: \.laneId)
        if let archivedTaskPreview {
            self.archivedTaskPreview = archivedTasks(forProject: archivedTaskPreview.projectId)
                .first { $0.id == archivedTaskPreview.id }
            if self.archivedTaskPreview == nil { selectedTaskID = nil }
        } else if let selectedTaskID, !tasks.contains(where: { $0.id == selectedTaskID }) {
            self.selectedTaskID = nil
        }
        dueReminders.refresh()
    }

    /// Opens a task from anywhere (Home, search): its project's work items, with the task in the inspector.
    func open(_ task: TaskItem) {
        destination = .project(task.projectId)
        projectTab = .workItems
        clearFilters()
        selectedTaskID = task.id
    }

    // MARK: Filters

    private func migrateLegacySort() {
        guard let sort = defaults.string(forKey: SettingKey.legacyTaskSort) else { return }
        if let lastSpaceID, projects.contains(where: { $0.id == lastSpaceID }), TaskSort(rawValue: sort) != nil {
            let key = SettingKey.boardSort(forProject: lastSpaceID)
            if defaults.object(forKey: key) == nil { defaults.set(sort, forKey: key) }
        }
        defaults.removeObject(forKey: SettingKey.legacyTaskSort)
    }

    private func saveBoardFilters() {
        guard !isRestoringBoardPreferences, case .project(let id) = destination else { return }
        let key = SettingKey.boardFilters(forProject: id)
        guard hasActiveFilters else { defaults.removeObject(forKey: key); return }
        var saved: [String: Any] = [
            "priorities": Priority.all.filter { priorityFilter.contains($0) }.map(String.init(describing:)),
            "labels": labelFilter.sorted(),
            "types": taskTypes.filter { kindFilter.contains($0.kind) }.map(\.id),
            "due": dueFilter.rawValue,
        ]
        saved["modules"] = moduleFilters.sorted()
        saved["hideDone"] = String(hideCompleted)
        defaults.set(saved, forKey: key)
    }

    func restoreBoardPreferences() {
        isRestoringBoardPreferences = true
        defer { isRestoringBoardPreferences = false }
        guard case .project(let id) = destination else {
            spaceLayout = nil
            taskSort = .manual
            clearFilters()
            return
        }

        spaceLayout = defaults.string(forKey: "boardLayout." + id).flatMap(WorkLayout.init(rawValue:))
        taskSort = defaults.choice(SettingKey.boardSort(forProject: id), default: .manual)
        let saved = defaults.dictionary(forKey: SettingKey.boardFilters(forProject: id)) ?? [:]
        let priorities = Set(saved["priorities"] as? [String] ?? [])
        let types = Set(saved["types"] as? [String] ?? [])
        priorityFilter = Set(Priority.all.filter { priorities.contains(String(describing: $0)) })
        labelFilter = Set(saved["labels"] as? [String] ?? []).intersection(labels.map(\.id))
        kindFilter = Set(taskTypes.filter { types.contains($0.id) }.map(\.kind))
        let selected = saved["modules"] as? [String] ?? (saved["module"] as? String).map { [$0] } ?? []
        moduleFilters = Set(selected).intersection(modules.map(\.id))
        hideCompleted = saved["hideDone"] as? String == "true"
        dueFilter = (saved["due"] as? String).flatMap(DueFilter.init(rawValue:)) ?? .any
    }

    var hasActiveFilters: Bool {
        !priorityFilter.isEmpty || !labelFilter.isEmpty || !kindFilter.isEmpty || !moduleFilters.isEmpty || hideCompleted || dueFilter != .any
    }

    func clearFilters() {
        hideCompleted = false
        priorityFilter = []
        labelFilter = []
        kindFilter = []
        moduleFilter = nil
        dueFilter = .any
    }

    func matchesFilters(_ task: TaskItem) -> Bool {
        if !priorityFilter.isEmpty, !priorityFilter.contains(task.priority) { return false }
        if !labelFilter.isEmpty, labelFilter.isDisjoint(with: task.labelIds) { return false }
        if !kindFilter.isEmpty, !kindFilter.contains(task.kind) { return false }
        if hideCompleted && task.status == .done { return false }
        if !moduleFilters.isEmpty, task.moduleId.map(moduleFilters.contains) != true { return false }
        return dueFilter.matches(task)
    }

    /// Shows the work items of one module or label.
    func showWorkItems(module: Module? = nil, label: TaskLabel? = nil) {
        clearFilters()
        moduleFilter = module?.id
        if let label { labelFilter = [label.id] }
        projectTab = .workItems
    }

    // MARK: Search

    func search(_ query: String) -> [TaskItem] {
        searchAll(query).tasks
    }

    /// Projects, work items, and modules across every active project. See `search.rs`.
    func searchAll(_ query: String) -> SearchResults {
        attempt { try store.search(query: query, limit: 40) }
            ?? SearchResults(projects: [], tasks: [], modules: [])
    }

    // MARK: Local updates
    // The loaded arrays are only written here and in `reload`, so the board's lane index stays in step.

    /// Shows a changed project (a theme preview) without saving it.
    func replaceLocally(_ project: Project) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index] = project
    }

    /// Takes the project order the store returned after a move.
    func replaceProjectsLocally(_ projects: [Project]) {
        self.projects = projects
    }

    /// Takes a saved task back from the store.
    func replaceLocally(_ task: TaskItem, at index: Int) {
        tasks[index] = task
        tasksByLane = Dictionary(grouping: tasks, by: \.laneId)
        dueReminders.refresh()
    }

    // MARK: One thing open at a time

    enum Presentation {
        case taskDetails, search, newTask, themeEditor, iconEditor, manageProjects, projectSettings, projectLabels, trash
        case projectDeletion, laneRename, laneDeletion, taskDeletion, moduleEditor, newModule, projectList
    }

    @ObservationIgnored private var isClosingPresentations = false

    /// Closes everything that's open over the window except `kept`, which just opened. (An error
    /// alert isn't closed: it reports something that already happened.)
    private func opened(_ kept: Presentation) {
        guard !isClosingPresentations else { return }
        isClosingPresentations = true
        defer { isClosingPresentations = false }
        if kept != .taskDetails && kept != .search &&
            !(kept == .newTask && taskDraft?.editingTaskID == selectedTaskID) { selectedTaskID = nil }
        if kept != .search { isSearching = false }
        if kept != .newTask { taskDraft = nil }
        if kept != .themeEditor { themeEditorProjectID = nil }
        if kept != .iconEditor { iconEditorProjectID = nil }
        if kept != .trash { showsTrash = false }
        if kept != .manageProjects { isManagingProjects = false }
        if kept != .projectLabels { labelsProject = nil }
        if kept != .projectSettings { projectBeingEdited = nil }
        if kept != .projectDeletion { projectPendingDeletion = nil }
        if kept != .laneRename { laneBeingRenamed = nil }
        if kept != .laneDeletion { lanePendingDeletion = nil }
        if kept != .taskDeletion { taskPendingDeletion = nil }
        if kept != .moduleEditor { moduleBeingEdited = nil }
        if kept != .newModule { isCreatingModule = false }
        if kept != .projectList { isShowingProjectList = false }
    }

    /// Runs a store call. A failure is shown to the user (`errorMessage`) and returns nil, so callers
    /// only handle success. Internal, not private: the `AppModel+…` files use it too.
    @discardableResult
    func attempt<T>(_ operation: () throws -> T) -> T? {
        do {
            return try operation()
        } catch {
            errorMessage = error.userMessage
            return nil
        }
    }
}
