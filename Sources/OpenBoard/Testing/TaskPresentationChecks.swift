#if TEST_TOOLS
import Foundation
import OpenBoardCore
import UserNotifications

/// Sorting uses copies; reorder checks use a separate in-memory store.
enum TaskPresentationChecks {
    static func run(model: AppModel) {
        guard var a = model.tasks.first else { return }
        checkDueReminders(using: a)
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

    private static func checkDueReminders(using sample: TaskItem) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Ljubljana")!
        func atNine(month: Int, day: Int) -> Date {
            calendar.date(from: DateComponents(year: 2030, month: month, day: day, hour: 9))!
        }
        var task = sample
        task.status = .todo
        task.archivedAt = nil
        task.dueDate = "2030-04-01"
        let now = atNine(month: 3, day: 24)
        func requests(_ task: TaskItem, offsets: Set<Int> = [0, 7], after date: Date? = nil) -> [UNNotificationRequest] {
            DueReminders.requests(for: [task], project: "Project", offsets: offsets, now: date ?? now, calendar: calendar)
        }
        let planned = requests(task)
        precondition(planned.count == 2 && Set(planned.map(\.identifier)).count == 2)
        func dates(_ requests: [UNNotificationRequest]) -> [Date] {
            requests.compactMap {
                guard let trigger = $0.trigger as? UNCalendarNotificationTrigger, !trigger.repeats else { return nil }
                return calendar.date(from: trigger.dateComponents)
            }
        }
        precondition(dates(planned) == [atNine(month: 4, day: 1), atNine(month: 3, day: 25)])
        precondition(dates(requests(task, offsets: [1, 2])) == [atNine(month: 3, day: 31), atNine(month: 3, day: 30)])
        precondition(requests(task, after: atNine(month: 3, day: 25)).count == 1)
        precondition(requests(task, offsets: []).isEmpty)
        let unchanged = DueReminders.changes(pending: planned, desired: requests(task))
        precondition(unchanged.add.isEmpty && unchanged.remove.isEmpty)
        task.title = "Renamed task"
        precondition(DueReminders.changes(pending: planned, desired: requests(task)).add.count == 2)
        task.title = sample.title
        task.dueDate = "2030-04-02"
        let moved = DueReminders.changes(pending: planned, desired: requests(task, offsets: [0]))
        precondition(moved.add.map(\.identifier) == [planned[0].identifier] && moved.remove == [planned[1].identifier])
        task.status = .done
        let other = UNNotificationRequest(identifier: "other-notification", content: UNMutableNotificationContent(), trigger: nil)
        let completed = DueReminders.changes(pending: planned + [other], desired: requests(task))
        precondition(completed.remove == planned.map(\.identifier) && completed.add.isEmpty)
        task.status = .todo
        task.archivedAt = 1
        precondition(requests(task).isEmpty)
        task.archivedAt = nil
        task.dueDate = nil
        precondition(requests(task).isEmpty)
        print("REMINDERS two timings, local calendar dates across DST, changes, and completed or archived tasks passed")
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
            precondition(model.moveTaskForDrop(c.id, to: lane, relativeTo: b.id))
            precondition(model.tasks(in: lane).map(\.id) == [a.id, c.id, b.id])
            precondition(model.taskSort == .manual)
            precondition(model.moveTaskForDrop(c.id, to: lane, relativeTo: b.id, after: true))
            precondition(model.tasks(in: lane).map(\.id) == [a.id, b.id, c.id])
            precondition(model.moveTaskForDrop(c.id, to: other))
            precondition(model.tasks(in: other).map(\.id) == [c.id])
            precondition(!model.moveTaskForDrop(c.id, to: foreignLane))
            precondition(!model.moveTaskForDrop(c.id, to: lane, relativeTo: "missing"))
            precondition(!model.moveTaskForDrop(c.id, to: other, relativeTo: c.id))
        } catch {
            preconditionFailure("List drop check failed: \(error)")
        }
    }
}
#endif
