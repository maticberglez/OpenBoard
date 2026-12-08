import OpenBoardCore
import SwiftUI

struct AppCommands: Commands {
    let model: AppModel?
    // SwiftUI re-reads these when AppKit updates the menus, which it does before matching a key
    // press, so they are current whenever a shortcut fires.

    private var selectedTask: TaskItem? {
        model?.selectedTask
    }

    private var editableTask: TaskItem? {
        guard let model, model.taskDraft == nil, model.renamingTaskID == nil, !model.isSearching else { return nil }
        if let selectedTask { return selectedTask }
        guard model.selectedProject != nil, model.projectTab == .workItems,
              model.boardSelection.count == 1, let id = model.boardSelection.first
        else { return nil }
        return model.tasks.first { $0.id == id }
    }

    private var hasProject: Bool {
        model?.selectedProject != nil
    }

    private var hasSpace: Bool {
        model?.spaceProject != nil
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Work Item…") { model?.beginNewTask() }
                .keyboardShortcut("n")
                .disabled(model == nil)
            Button("New Project…") { model?.beginNewProject() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model == nil)
        }

        CommandMenu("Project") {
            Button("Change Icon…") { withSpace { $0.changeIcon(of: $1) } }
                .keyboardShortcut("i", modifiers: [.command, .control])
                .disabled(!hasSpace)
            Button("Rename") { withSpace { $0.beginRename($1) } }
                .keyboardShortcut("r", modifiers: [.command, .control])
                .disabled(!hasSpace)
            Button("Edit Theme…") { withSpace { $0.editTheme(of: $1) } }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!hasSpace)
            Button("Project Settings…") { withSpace { $0.projectBeingEdited = $1 } }
                .keyboardShortcut(",", modifiers: [.command, .option])
                .disabled(!hasSpace)
            Divider()
            Button("New Label…") { withSpace { CreateLabelMenuItem.present(model: $0, project: $1) } }
                .keyboardShortcut("l", modifiers: [.command, .control])
                .disabled(!hasSpace)
            Button("New Module…") { withSpace { $0.newModule(in: $1) } }
                .keyboardShortcut("m", modifiers: [.command, .control])
                .disabled(!hasSpace)
            Divider()
            Button("Export Project…") { withSpace { DataTransfer.exportProject($1, from: $0) } }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(!hasSpace)
            Button("Show Archived Work Items") { withSpace { $0.showArchive(in: $1) } }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(!hasSpace)
            Button("Manage Projects…") { model?.isManagingProjects = true }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(model == nil)
            Divider()
            Button("Archive Project") { withSpace { $0.archiveProject($1) } }
                .keyboardShortcut("a", modifiers: [.command, .control])
                .disabled(!hasSpace)
            Button("Trash…") { model?.showsTrash = true }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(model == nil)
            Button("Move Project to Trash…") { withSpace { $0.projectPendingDeletion = $1 } }
                .disabled(!hasSpace)
        }

        CommandGroup(replacing: .importExport) {
            Button("Import…") {
                if let model { DataTransfer.importFile(into: model) }
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(model == nil)
            Button("Export…") {
                if let model { DataTransfer.exportFile(from: model) }
            }
            .keyboardShortcut(KeyboardShortcut("e", modifiers: [.command, .shift], localization: .custom))
            .disabled(model == nil)
        }

        CommandGroup(replacing: .sidebar) {
            Button("Search…") { model?.isSearching = true }
                .keyboardShortcut("k")
                .disabled(model == nil)
            Divider()
            Button("Home") { model?.destination = .home }
                .keyboardShortcut("0")
                .disabled(model == nil)
            ForEach(Array(ProjectTab.allCases.enumerated()), id: \.element) { index, tab in
                Button(tab.title) { model?.projectTab = tab }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(!hasProject)
            }
            Divider()
            Button("Next Project") {
                if let model { model.pager.showAdjacent(1, model: model) }
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(!hasSpace)
            Button("Previous Project") {
                if let model { model.pager.showAdjacent(-1, model: model) }
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(!hasSpace)
            Button("All Projects…") { model?.showProjectList() }
                .keyboardShortcut("p")
                .disabled(model?.projects.isEmpty ?? true)
            Menu("Go to Project") {
                ForEach(Array((model?.projects ?? []).prefix(9).enumerated()), id: \.element.id) { index, project in
                    Button(project.name) {
                        if let model { model.pager.show(project.id, model: model) }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .control)
                }
            }
            .disabled(model?.projects.isEmpty ?? true)
            Divider()
            Button(model?.showsPageFrame == false ? "Show Page Frame" : "Hide Page Frame") { model?.showsPageFrame.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(model == nil)
            Button(model?.isSidebarVisible == false ? "Show Sidebar" : "Hide Sidebar") { model?.toggleSidebar() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model == nil)
            Divider()
        }

        CommandMenu("Task") {
            Button("Edit Task…") { if let model, let editableTask { model.openInSheet(editableTask) } }
                .keyboardShortcut(KeyboardShortcut("e", localization: .custom))
                .disabled(editableTask == nil)
            Button(model?.isTaskSheetExpanded == true ? "Restore Task View Size" : "Expand Task View") {
                model?.toggleTaskSheetSize()
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
            .disabled(model?.taskSheetID == nil)
            Button("Rename") { if let model, let selectedTask { model.renamingTaskID = selectedTask.id } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(selectedTask == nil)
            Divider()
            Button("Move to Next Lane") { moveSelectedTask(by: 1) }
                .keyboardShortcut("]")
                .disabled(!canMoveSelectedTask(by: 1))
            Button("Move to Previous Lane") { moveSelectedTask(by: -1) }
                .keyboardShortcut("[")
                .disabled(!canMoveSelectedTask(by: -1))
            Button("Mark as Done") {
                if let model, let selectedTask { model.setStatus(.done, of: selectedTask) }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(selectedTask == nil || selectedTask?.status == .done)
            Divider()
            Button("Archive Task") {
                if let model, let selectedTask { model.archiveTask(selectedTask) }
            }
            .disabled(selectedTask == nil)
            Button("Move Task to Trash…") {
                guard let model else { return }
                if let selectedTask { model.requestDelete(selectedTask) }
                else { model.requestDeleteSelection() }
            }
            .disabled(selectedTask == nil && model?.boardSelection.isEmpty != false)
        }
    }

    /// Runs `action` on the project the sidebar shows.
    private func withSpace(_ action: (AppModel, Project) -> Void) {
        if let model, let project = model.spaceProject { action(model, project) }
    }

    private func canMoveSelectedTask(by offset: Int) -> Bool {
        guard let model, let selectedTask else { return false }
        return model.canMove(selectedTask, byLanes: offset)
    }

    private func moveSelectedTask(by offset: Int) {
        if let model, let selectedTask { model.move(selectedTask, byLanes: offset) }
    }
}
