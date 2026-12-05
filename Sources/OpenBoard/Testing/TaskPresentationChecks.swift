#if TEST_TOOLS
import Foundation
import OpenBoardCore

/// Sorting uses copies; reorder checks use a separate in-memory store.
enum TaskPresentationChecks {
    static func run(model: AppModel) {
        guard var a = model.tasks.first else { return }
        a.title = "Alpha"
        a.createdAt = 100
        a.priority = .low
        a.dueDate = nil
        var b = a
        b.title = "Beta"
        b.createdAt = 300
        b.priority = .urgent
        b.dueDate = Day.today
        var c = a
        c.title = "Gamma"
        c.createdAt = 200
        c.priority = .urgent
        c.dueDate = Day.string(daysFromToday: -1)
        c.status = .todo
        let tasks = [a, b, c]
        precondition(TaskSort.manual.sorted(tasks).map(\.title) == ["Alpha", "Beta", "Gamma"])
        precondition(TaskSort.newest.sorted(tasks).map(\.title) == ["Beta", "Gamma", "Alpha"])
        precondition(TaskSort.oldest.sorted(tasks).map(\.title) == ["Alpha", "Gamma", "Beta"])
        precondition(TaskSort.priority.sorted(tasks).map(\.title) == ["Beta", "Gamma", "Alpha"])
        precondition(TaskSort.dueDate.sorted(tasks).map(\.title) == ["Gamma", "Beta", "Alpha"])
        precondition(TaskSort.title.sorted([c, b, a]).map(\.title) == ["Alpha", "Beta", "Gamma"])
        precondition(DueFilter.overdue.matches(c))
        c.status = .done
        precondition(!DueFilter.overdue.matches(c))
        precondition(DueFilter.today.matches(b) && DueFilter.week.matches(b))
        precondition(DueFilter.none.matches(a) && !DueFilter.none.matches(b))
        precondition(!DueFilter.week.matches(c))
        checkListMoves()
        print("ORDER sort ties, missing dates, due filters, and filtered/cross-lane drops passed")
    }

    private static func checkListMoves() {
        do {
            let store = try ProjectStore.open(path: ":memory:")
            let project = try store.createProject(name: "List drop checks")
            let foreign = try store.createProject(name: "Other project")
            let lanes = try store.lanes(projectId: project.id)
            let lane = lanes.first { $0.status == .todo }!
            let other = lanes.first { $0.status == .doing }!
            let foreignLane = try store.lanes(projectId: foreign.id).first!
            let a = try store.createTask(laneId: lane.id, title: "Hidden neighbour", atTop: false)
            let b = try store.createTask(laneId: lane.id, title: "Visible target", atTop: false)
            let c = try store.createTask(laneId: lane.id, title: "Dragged", atTop: false)
            let suite = "OpenBoard.ListDropChecks.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            SettingKey.registerDefaults(in: defaults)
            let model = AppModel(store: store, storePath: ":memory:", defaults: defaults)
            model.destination = .project(project.id)
            model.taskSort = .newest
            model.priorityFilter = [.urgent]
            // Every row is filtered out; placement still uses actual lane order.
            precondition(model.visibleTasks(in: lane).isEmpty)
            precondition(model.moveTaskFromList(c.id, to: lane, relativeTo: b.id))
            precondition(model.tasks(in: lane).map(\.id) == [a.id, c.id, b.id])
            precondition(model.taskSort == .manual)
            precondition(model.moveTaskFromList(c.id, to: lane, relativeTo: b.id, after: true))
            precondition(model.tasks(in: lane).map(\.id) == [a.id, b.id, c.id])
            precondition(model.moveTaskFromList(c.id, to: other))
            precondition(model.tasks(in: other).map(\.id) == [c.id])
            precondition(!model.moveTaskFromList(c.id, to: foreignLane))
            precondition(!model.moveTaskFromList(c.id, to: lane, relativeTo: "missing"))
            precondition(!model.moveTaskFromList(c.id, to: other, relativeTo: c.id))
        } catch {
            preconditionFailure("List drop check failed: \(error)")
        }
    }
}
#endif
