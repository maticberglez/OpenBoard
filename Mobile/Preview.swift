#if os(macOS)
import SwiftUI

@MainActor
func snapshot(_ board: MobileBoard) {
    Task {
        let window = NSApp.windows.first { $0.isVisible }!
        let view = window.contentView!
        for dark in [false, true] {
            board.previewScheme = dark ? .dark : .light
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for mode in ["kanban", "list", "spaces", "task"] {
                board.options.list = mode == "list"
                board.panel = mode == "spaces" ? .sidebar : mode == "task" ? board.tasks.first.map(Panel.task) : nil
                try? await Task.sleep(for: .milliseconds(650))
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let path = "/tmp/mobile-\(mode)-\(dark ? "dark" : "light").png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            }
        }
        board.panel = nil
        let first = board.project!
        let lane = board.lanes.first { $0.status == .todo }!
        let done = board.lanes.first { $0.status == .done }!
        let original = board.read { try $0.createTask(laneId: lane.id, title: "Check mobile", atTop: true) }!
        var edit = original
        edit.priority = .urgent
        edit.labelIds = [board.labels.first!.id]
        edit.moduleId = board.modules.first!.id
        edit.notes = "Verify metadata"
        edit.dueDate = Day.today
        precondition(board.change { _ = try $0.saveTaskEdit(task: edit, expected: original, pendingImages: [], pruneAttachments: false) })
        board.options.priority = .urgent
        board.options.sort = .priority
        precondition(board.cards(lane).contains { $0.id == edit.id && $0.labelIds == edit.labelIds })
        board.select(board.projects[1])
        precondition(board.options.priority == nil)
        board.select(first)
        precondition(board.options.priority == .urgent && board.options.sort == .priority)
        precondition(board.move(edit.id, to: done))
        precondition(board.cards(done).contains { $0.id == edit.id })
        precondition(board.change { _ = try $0.archiveTask(id: edit.id) })
        precondition(board.archived.contains { $0.id == edit.id })
        precondition(board.change { _ = try $0.restoreTask(id: edit.id) })
        precondition(board.tasks.contains { $0.id == edit.id })
        print("Mobile board checks passed")
        NSApp.terminate(nil)
    }
}
#endif
