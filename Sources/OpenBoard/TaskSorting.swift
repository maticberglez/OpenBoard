import Foundation
#if !MOBILE
import OpenBoardCore
#endif

/// Sorting is a view choice; manual ordering remains stored in the lanes.
enum TaskSort: String, CaseIterable, Identifiable {
    case manual, newest, oldest, priority, dueDate, title

    var id: Self { self }

    var title: String {
        switch self {
        case .manual: "Manual order"
        case .newest: "Newest first"
        case .oldest: "Oldest first"
        case .priority: "Highest priority"
        case .dueDate: "Due date"
        case .title: "Title A–Z"
        }
    }

    var symbol: String {
        switch self {
        case .manual: "hand.draw"
        case .newest: "clock.arrow.circlepath"
        case .oldest: "clock"
        case .priority: "cellularbars"
        case .dueDate: "calendar"
        case .title: "textformat.abc"
        }
    }

    func sorted(_ tasks: [TaskItem]) -> [TaskItem] {
        guard self != .manual else { return tasks }
        // The original lane order breaks ties, so equal priorities/dates don't jump around.
        return tasks.enumerated().sorted { left, right in
            let a = left.element
            let b = right.element
            switch self {
            case .newest where a.createdAt != b.createdAt: return a.createdAt > b.createdAt
            case .oldest where a.createdAt != b.createdAt: return a.createdAt < b.createdAt
            case .priority where a.priority != b.priority:
                return (Priority.all.firstIndex(of: a.priority) ?? 5) < (Priority.all.firstIndex(of: b.priority) ?? 5)
            case .dueDate where a.dueDate != b.dueDate:
                return (a.dueDate ?? "9999-12-31") < (b.dueDate ?? "9999-12-31")
            case .title:
                let result = a.title.localizedStandardCompare(b.title)
                if result != .orderedSame { return result == .orderedAscending }
            default: break
            }
            return left.offset < right.offset
        }.map(\.element)
    }
}

enum DueFilter: String, CaseIterable, Identifiable {
    case any, overdue, today, week, none

    var id: Self { self }

    var title: String {
        switch self {
        case .any: "Any due date"
        case .overdue: "Overdue"
        case .today: "Due today"
        case .week: "Next 7 days"
        case .none: "No due date"
        }
    }

    var symbol: String {
        switch self {
        case .any: "calendar"
        case .overdue: "exclamationmark.triangle"
        case .today: "sun.max"
        case .week: "calendar.badge.clock"
        case .none: "calendar.badge.minus"
        }
    }

    func matches(_ task: TaskItem) -> Bool {
        switch self {
        case .any: true
        case .none: task.dueDate == nil
        case .overdue: task.status != .done && task.dueDate.map { $0 < Day.today } == true
        case .today: task.dueDate == Day.today
        case .week: task.dueDate.map { $0 >= Day.today && $0 <= Day.string(daysFromToday: 6) } == true
        }
    }
}

#if !MOBILE
extension AppModel {
    /// A drop is anchored to a real task, including while filters hide its neighbours.
    @discardableResult
    func moveTaskForDrop(_ taskID: String, to lane: Lane, relativeTo targetID: String? = nil, after: Bool = false) -> Bool {
        guard let task = tasks.first(where: { $0.id == taskID }), task.projectId == lane.projectId,
              targetID != taskID else { return false }
        let others = tasks(in: lane).filter { $0.id != taskID }
        let index: Int
        if let targetID {
            guard let target = others.firstIndex(where: { $0.id == targetID }) else { return false }
            index = target + (after ? 1 : 0)
        } else {
            index = others.count
        }
        taskSort = .manual
        moveTask(taskID, to: lane, at: index)
        return true
    }
}
#endif
