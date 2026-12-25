import Foundation
import OpenBoardCore
import SwiftUI

/// Work items, and export and import.
extension AppModel {
    // MARK: Tasks

    var newTasksGoOnTop: Bool {
        defaults.choice(SettingKey.newTaskPosition, default: NewTaskPosition.bottom) == .top
    }

    /// Opens the "New work item" sheet for `lane`, or the first lane of the project on screen
    /// (from Home, the one whose page the sidebar shows).
    func beginNewTask(in lane: Lane? = nil) {
        let projectID = lane?.projectId ?? selectedProject?.id ?? spaceProject?.id ?? projects.first?.id
        guard let projectID else {
            beginNewProject()
            return
        }
        let projectLanes = lanes(forProject: projectID)
        let target = lane ?? projectLanes.first
        guard let target else { return }
        var draft = TaskDraft(projectID: projectID, laneID: target.id, kind: defaultTaskKind)
        if projectID == selectedProject?.id {
            draft.moduleID = moduleFilter
        }
        clearTaskSelection()
        addingTaskInLaneID = nil
        taskDraft = draft
    }

    func clearTaskSelection() {
        selectedTaskID = nil
        boardSelection = []
        boardSelectionAnchor = nil
    }

    // The store commits immediately. Let a covering sheet finish dismissing
    // before inserting or removing the card, so the transition stays visible.
    private func refreshCards(afterDismissal: Bool = false) {
        if afterDismissal {
            refreshTasksAfterDismissal = true
        } else {
            withTransaction(\.animateTaskChanges, true) { reloadTasks() }
        }
    }

    func taskSheetDismissed() {
        guard refreshTasksAfterDismissal else { return }
        refreshTasksAfterDismissal = false
        refreshCards()
    }

    /// Creates the task described by `draft`. Returns `false` and shows the error when the store refuses.
    @discardableResult
    func create(_ draft: TaskDraft, dismissing: Bool = false) -> Bool {
        guard var task = attempt({ try store.createTask(laneId: draft.laneID, title: draft.title, atTop: newTasksGoOnTop) })
        else { return false }
        var notes = draft.notes
        for pending in draft.pendingAttachments {
            guard notes.contains("openboard-pending://\(pending.id)") else { continue }
            if let attachment = addTaskAttachment(data: pending.data, name: pending.name, mimeType: pending.mimeType, taskID: task.id) {
                notes = notes.replacingOccurrences(of: "openboard-pending://\(pending.id)",
                                                   with: "openboard-attachment://\(attachment.id)")
            } else {
                notes = removingPendingImage(notes, id: pending.id)
            }
        }
        task.notes = notes
        task.kind = draft.kind
        task.priority = draft.priority
        task.dueDate = draft.dueDate
        task.moduleId = draft.moduleID
        attempt { try store.updateTask(task: task) }
        if !draft.labelIDs.isEmpty {
            attempt { try store.setTaskLabels(taskId: task.id, labelIds: Array(draft.labelIDs)) }
        }
        refreshCards(afterDismissal: dismissing)
        return true
    }

    func noteAttachment(id: String, taskID: String) -> PendingTaskAttachment? {
        guard let files = attempt({ try store.taskAttachments(taskId: taskID) }),
              let file = files.first(where: { $0.id == id }), let data = attachmentData(id: id) else { return nil }
        return PendingTaskAttachment(id: id, name: file.name, mimeType: file.mimeType, data: data)
    }

    func attachmentData(id: String) -> Data? {
        attempt { Data(try store.attachmentData(id: id)) }
    }

    @discardableResult
    func addTaskAttachment(data: Data, name: String, mimeType: String, taskID: String) -> TaskAttachment? {
        attempt { try store.addTaskAttachment(taskId: taskID, name: name, mimeType: mimeType, data: data) }
    }

    /// Opens a work item in the large sheet, the one New work item uses.
    func openInSheet(_ task: TaskItem) {
        guard task.archivedAt == nil else { return }
        taskDraft = TaskDraft(editing: task)
    }

    /// Persists edited fields and newly referenced images in one transaction.
    func apply(_ draft: TaskDraft, since previous: TaskDraft, pruneAttachments: Bool) -> Bool {
        guard let id = draft.editingTaskID, var task = tasks.first(where: { $0.id == id }) else {
            errorMessage = "This task is no longer available."
            return false
        }
        let expected = task
        if draft.title != previous.title { task.title = draft.title }
        if draft.notes != previous.notes { task.notes = draft.notes }
        if draft.kind != previous.kind { task.kind = draft.kind }
        if draft.priority != previous.priority { task.priority = draft.priority }
        if draft.dueDate != previous.dueDate { task.dueDate = draft.dueDate }
        if draft.moduleID != previous.moduleID { task.moduleId = draft.moduleID }
        if draft.labelIDs != previous.labelIDs { task.labelIds = Array(draft.labelIDs) }
        if draft.laneID != previous.laneID { task.laneId = draft.laneID }
        let images = draft.pendingAttachments.map {
            PendingTaskImage(id: $0.id, name: $0.name, mimeType: $0.mimeType, data: $0.data)
        }
        guard attempt({
            try store.saveTaskEdit(task: task, expected: expected, pendingImages: images, pruneAttachments: pruneAttachments)
        }) != nil else {
            reloadTasks()
            return false
        }
        reloadTasks()
        return true
    }

    @discardableResult
    func addTask(titled title: String, in lane: Lane) -> Bool {
        guard var task = attempt({ try store.createTask(laneId: lane.id, title: title, atTop: newTasksGoOnTop) })
        else { return false }
        if moduleFilter != nil {
            task.moduleId = moduleFilter
            attempt { try store.updateTask(task: task) }
        }
        refreshCards()
        return true
    }

    /// `index` counts the lane's tasks without the moved one.
    func moveTask(_ taskID: String, to lane: Lane, at index: Int) {
        attempt { try store.moveTask(id: taskID, laneId: lane.id, index: UInt32(max(index, 0))) }
        reloadTasks()
    }

    func canMove(_ task: TaskItem, byLanes offset: Int) -> Bool {
        let order = lanes(forProject: task.projectId)
        guard let index = order.firstIndex(where: { $0.id == task.laneId }) else { return false }
        return order.indices.contains(index + offset)
    }

    func move(_ task: TaskItem, byLanes offset: Int) {
        let order = lanes(forProject: task.projectId)
        guard let index = order.firstIndex(where: { $0.id == task.laneId }),
              order.indices.contains(index + offset)
        else { return }
        moveTask(task.id, to: order[index + offset], at: 0)
    }

    func setStatus(_ status: TaskStatus, of task: TaskItem) {
        attempt { try store.setTaskStatus(id: task.id, status: status) }
        reloadTasks()
    }

    func setPriority(_ priority: Priority, of task: TaskItem) {
        var edited = task
        edited.priority = priority
        save(edited)
    }

    /// Saves edits from the inspector without reloading, so nothing reorders while someone types.
    /// Saves a title edited in place. An empty title keeps the old one.
    func renameTask(_ task: TaskItem, to title: String) {
        renamingTaskID = nil
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != task.title else { return }
        var edited = task
        edited.title = trimmed
        save(edited)
    }

    /// Selects the task, or starts renaming it when it is already selected (like a name in Finder).
    func clickTitle(of task: TaskItem) {
        if selectedTaskID == task.id {
            renamingTaskID = task.id
        } else {
            selectedTaskID = task.id
        }
    }

    @discardableResult
    func save(_ task: TaskItem) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }),
              tasks[index] != task,
              !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let saved = attempt({ try store.updateTask(task: task) })
        else { return false }
        replaceLocally(saved, at: index)
        return true
    }

    /// Marks a just-dropped task so its card skips the move animation while the board settles.
    func settle(_ taskID: String) {
        settlingTaskID = taskID
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            if self?.settlingTaskID == taskID { self?.settlingTaskID = nil }
        }
    }

    func endDrag() {
        dragging = nil
    }

    func selectTaskOnBoard(_ task: TaskItem, extending: Bool, visibleOrder: [String]) {
        if extending {
            let anchor = boardSelectionAnchor ?? task.id
            if let first = visibleOrder.firstIndex(of: anchor), let last = visibleOrder.firstIndex(of: task.id) {
                boardSelection = Set(visibleOrder[min(first, last)...max(first, last)])
            } else {
                boardSelection = [task.id]
            }
            boardSelectionAnchor = visibleOrder.contains(anchor) ? anchor : task.id
        } else {
            boardSelection = [task.id]
            boardSelectionAnchor = task.id
        }
    }

    func requestDelete(_ task: TaskItem) {
        requestDelete([task])
    }

    func requestDelete(_ items: [TaskItem]) {
        guard !items.isEmpty else { return }
        taskPendingDeletion = items
    }

    func requestDeleteSelection() {
        requestDelete(tasks.filter { boardSelection.contains($0.id) })
    }

    func deleteTasks(_ items: [TaskItem]) {
        let closing = showsInspector && items.contains { $0.id == selectedTaskID }
        for task in items {
            attempt { try store.moveToTrash(kind: .task, id: task.id) }
            boardSelection.remove(task.id)
        }
        if closing { selectedTaskID = nil }
        refreshCards(afterDismissal: closing)
        reloadPins()
        trashRevision += 1
    }

    /// Hides the task from the board; it waits in the project's archive until restored.
    func archiveTask(_ task: TaskItem) {
        let closing = showsInspector && selectedTaskID == task.id
        if selectedTaskID == task.id { selectedTaskID = nil }
        attempt { try store.archiveTask(id: task.id) }
        refreshCards(afterDismissal: closing)
        reloadPins()
    }

    func restoreTask(_ task: TaskItem) {
        attempt { try store.restoreTask(id: task.id) }
        refreshCards()
    }

    func showArchive(in project: Project) {
        destination = .project(project.id)
        projectTab = .workItems
        archiveRequest = ArchiveRequest(projectID: project.id)
    }

    func archivedTasks(forProject projectID: String) -> [TaskItem] {
        attempt { try store.archivedTasks(projectId: projectID) } ?? []
    }

    func deleteTask(_ task: TaskItem) {
        deleteTasks([task])
    }

    // MARK: Export and import

    func exportJSON() -> String? {
        attempt { try store.exportJson() }
    }

    func importJSON(_ json: String, mode: ImportMode) -> ImportSummary? {
        let summary = attempt { try store.importJson(json: json, mode: mode) }
        reload()
        return summary
    }
}

private func removingPendingImage(_ notes: String, id: String) -> String {
    let pattern = #"!\[[^\]\n]*\]\(openboard-pending://\#(NSRegularExpression.escapedPattern(for: id))\)"#
    guard let expression = try? NSRegularExpression(pattern: pattern) else { return notes }
    return expression.stringByReplacingMatches(in: notes, range: NSRange(notes.startIndex..., in: notes), withTemplate: "")
}
