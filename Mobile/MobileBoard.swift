import SwiftUI
#if os(iOS)
import UserNotifications

private final class ReminderPresentation: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderPresentation()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
#endif

enum DueReminderTiming: String, CaseIterable {
    case off, dueDate, oneDay, twoDays, oneWeek

    var title: String {
        switch self {
        case .off: "Off"
        case .dueDate: "On the due date"
        case .oneDay: "1 day before"
        case .twoDays: "2 days before"
        case .oneWeek: "1 week before"
        }
    }

    var daysBefore: Int? {
        switch self {
        case .off: nil
        case .dueDate: 0
        case .oneDay: 1
        case .twoDays: 2
        case .oneWeek: 7
        }
    }
}

struct BoardOptions: Equatable {
    var list = false
    var sort = TaskSort.manual
    var due = DueFilter.any
    var priorities: [Priority] = []
    var priority: Priority? {
        get { priorities.first }
        set { priorities = newValue.map { [$0] } ?? [] }
    }
    // Keep selection order stable for the chip row and new-task defaults.
    var modules: [String] = []
    var labels: [String] = []
    var kinds: [TaskKind] = []
    var lane: String?
    var hideDone = false

    var filtered: Bool { due != .any || priority != nil || !modules.isEmpty || !labels.isEmpty || !kinds.isEmpty || hideDone }

    func matches(_ item: TaskItem) -> Bool {
        due.matches(item) && (priorities.isEmpty || priorities.contains(item.priority))
            && (modules.isEmpty || item.moduleId.map(modules.contains) == true)
            && (labels.isEmpty || labels.contains(where: item.labelIds.contains))
            && (kinds.isEmpty || kinds.contains(item.kind))
            && !(hideDone && item.status == .done)
    }
}

enum MainTab: String {
    case spaces, overview, board, search
}

enum Panel: Identifiable {
    case general, sidebar, search, types, archive, overview, settings, newProject
    case task(TaskItem), create(Lane), labels, modules, lanes

    var id: String {
        switch self {
        case .task(let item): "task-" + item.id
        case .create(let lane): "create-" + lane.id
        default: String(describing: self)
        }
    }
}

@MainActor
final class MobileBoard: ObservableObject {
    static let cardGap: CGFloat = 8
    @Published var moving: TaskItem?
    @Published var choosingLane = false
    @Published var targetLane: String?
    @Published var nearLanes = false
    var hoverDestination: String? {
        guard let moving, let targetLane, targetLane != moving.laneId else { return nil }
        return lanes.first { $0.id == targetLane }?.name
    }
    var presentingTargets: Bool { moving != nil && !landing }
    let drag = DragLocation()
    var cardFrames: [String: CGRect] = [:]
    private(set) var liftFrame: CGRect?
    struct Drop: Equatable {
        let id: String
        let after: Bool
        var listLane: String? = nil
    }
    @Published var drop: Drop?

    private(set) var landing = false
    private var reorderIDs = Set<String>()
    var listFrames: [String: CGRect] = [:]
    private var listSlots: [String: [Drop]] = [:]

    func track(_ item: TaskItem, from start: CGPoint, to point: CGPoint) {
        guard !landing else { return }
        drag.start = start
        drag.point = point
        if moving == nil {
            liftFrame = cardFrames[item.id]
            moving = item
            if options.list {
                prepareListSlots(for: item)
            } else if let lane = lanes.first(where: { $0.id == item.laneId }) {
                let pinned = Set(pins.map(\.itemId))
                reorderIDs = Set(cards(lane).filter {
                    $0.id != item.id && pinned.contains($0.id) == pinned.contains(item.id)
                        && options.sort.sorted([item, $0]).first == item
                        && options.sort.sorted([$0, item]).first == $0
                }.map(\.id))
            }
        }
        updateHover()
    }

    func updateHover() {
        guard presentingTargets, let point = drag.point else { return }
        let near = !dropBounds.isEmpty && point.y >= dropBounds.minY - 10
        if near != nearLanes { nearLanes = near }
        let lane = target(at: point)?.id
        if lane != targetLane { targetLane = lane }
        let next = lane.flatMap { $0 == moving?.laneId ? nil : listSlots[$0]?.last } ?? cardTarget(at: point)
        if next != drop { drop = next }
    }

    // Cache legal insertion points once. Pinned tasks stay above unpinned tasks,
    // and only equal sort keys can swap their manual order.
    private func prepareListSlots(for moving: TaskItem) {
        let pinned = Set(pins.map(\.itemId))
        func canPrecede(_ left: TaskItem, _ right: TaskItem) -> Bool {
            if pinned.contains(left.id) != pinned.contains(right.id) { return pinned.contains(left.id) }
            return options.sort.sorted([left, right]).first == left
        }
        for lane in visibleLanes {
            let rows = cards(lane).filter { $0.id != moving.id }
            let first = rows.prefix { !canPrecede(moving, $0) }.count
            let last = first + rows.dropFirst(first).prefix { canPrecede($0, moving) }.count
            listSlots[lane.id] = (first...last).map { index in
                if index > first {
                    return Drop(id: rows[index - 1].id, after: true, listLane: lane.id)
                }
                if index < rows.count {
                    return Drop(id: rows[index].id, after: false, listLane: lane.id)
                }
                return Drop(id: rows.last?.id ?? lane.id, after: true, listLane: lane.id)
            }
        }
    }

    private func listTarget(at center: CGPoint, moving: TaskItem) -> Drop? {
        guard let lane = listFrames.first(where: { $0.value.insetBy(dx: 0, dy: -5).contains(center) })?.key,
              let slots = listSlots[lane], var choice = slots.first else { return nil }
        for slot in slots.dropFirst() {
            guard let frame = cardFrames[slot.id], center.y >= frame.midY else { break }
            choice = slot
        }
        if lane == moving.laneId, let source = cardFrames[moving.id],
           let edge = boundary(choice), edge == source.minY || edge == source.maxY { return nil }
        return choice
    }

    private func boundary(_ drop: Drop) -> CGFloat? {
        if let frame = cardFrames[drop.id] { return drop.after ? frame.maxY : frame.minY }
        // In an empty lane the only visible element is its header.
        return listFrames[drop.id]?.maxY
    }

    // Move the background and header independently of the measured list frames.
    func listAdjustment(_ lane: Lane) -> (offset: CGFloat, growth: CGFloat) {
        guard let moving, let source = cardFrames[moving.id], let target = drop?.listLane,
              target != moving.laneId, let row = listFrames[lane.id],
              let origin = listFrames[moving.laneId], let destination = listFrames[target] else { return (0, 0) }
        let offset = (row.minY > destination.minY ? source.height : 0) - (row.minY > origin.minY ? source.height : 0)
        let growth: CGFloat = lane.id == target ? source.height : lane.id == moving.laneId ? -source.height : 0
        return (offset, growth)
    }

    // Shift the intervening cards by exactly the space the lifted card occupied.
    // The geometry outside each offset stays fixed until the store commits on release.
    func shift(for item: TaskItem) -> CGFloat {
        guard let moving, let drop, item.id != moving.id,
              let source = cardFrames[moving.id], let row = cardFrames[item.id],
              let boundary = boundary(drop) else { return 0 }
        if options.list {
            guard drop.listLane != nil else { return 0 }
        } else if item.laneId != moving.laneId { return 0 }
        let span = source.height + (options.list ? 0 : Self.cardGap)
        if row.midY > source.midY && row.midY < boundary { return -span }
        if row.midY < source.midY && row.midY > boundary { return span }
        return 0
    }

    func cardTarget(at point: CGPoint) -> Drop? {
        guard let moving, !dropBounds.contains(point) else { return nil }
        var center = point
        if let source = cardFrames[moving.id], drag.point != nil && !choosingLane {
            let dy = point.y - drag.start.y + (liftFrame?.minY ?? source.minY) - source.minY
            if !options.list {
                // Use the leading edge against stationary midpoints. Keep the last crossed
                // slot through gaps and past the ends, including when reversing direction.
                let down = dy > 0
                let edge = (down ? source.maxY : source.minY) + dy
                var crossed: String?
                var limit = source.midY
                for (id, frame) in cardFrames where reorderIDs.contains(id) {
                    let y = frame.midY
                    if down ? (y > limit && y <= edge) : (y < limit && y >= edge) {
                        crossed = id
                        limit = y
                    }
                }
                return crossed.map { Drop(id: $0, after: down) }
            }
            center = CGPoint(x: source.midX, y: source.midY + dy)
            if !listFrames.isEmpty { return listTarget(at: center, moving: moving) }
        }
        let margin = options.list ? 0 : Self.cardGap / 2
        guard let pair = cardFrames.first(where: { $0.key != moving.id && $0.value.insetBy(dx: 0, dy: -margin).contains(center) }),
              let other = tasks.first(where: { $0.id == pair.key }),
              pins.contains(where: { $0.itemId == other.id }) == pins.contains(where: { $0.itemId == moving.id }),
              options.sort.sorted([moving, other]).first == moving,
              options.sort.sorted([other, moving]).first == other else { return nil }
        return Drop(id: pair.key, after: center.y >= pair.value.midY)
    }

    // All coordinates come from the stationary row frames, including during edge scrolling.
    func slotOffset(_ source: CGRect, _ destination: Drop?) -> CGFloat {
        guard let destination, let edge = boundary(destination) else { return 0 }
        let gap = options.list ? 0 : Self.cardGap
        let insertion = edge + (destination.after ? gap : 0)
        return insertion - source.minY - (insertion > source.minY ? source.height + gap : 0)
    }

    func release(at point: CGPoint, reduceMotion: Bool) {
        guard !reduceMotion, !choosingLane, !dropBounds.contains(point), let moving, let source = cardFrames[moving.id] else {
            finishDrag(at: point)
            return
        }
        let destination = cardTarget(at: point)
        let finalY = source.minY + slotOffset(source, destination)
        landing = true
        drop = destination
        withAnimation(.easeOut(duration: options.list ? 0.16 : 0.22)) {
            drag.point = CGPoint(x: drag.start.x, y: drag.start.y + finalY - (liftFrame?.minY ?? source.minY))
        } completion: {
            guard self.landing, self.moving?.id == moving.id else { return }
            self.commitDrop(destination)
        }
    }

    func finishDrag(at point: CGPoint) {
        if let lane = target(at: point) { withAnimation(Board.motion) { finishMove(to: lane) }; return }
        commitDrop(cardTarget(at: point))
    }

    private func commitDrop(_ drop: Drop?) {
        defer { cancelMove() }
        guard let moving, let drop else { return }
        let destination = drop.listLane ?? tasks.first(where: { $0.id == drop.id })?.laneId
        guard let lane = lanes.first(where: { $0.id == destination }) else { return }
        _ = move(moving.id, to: lane, before: drop.id == lane.id ? nil : drop.id, after: drop.after)
    }

    var targets: [String: CGRect] = [:]
    var dropBounds = CGRect.zero

    func target(at point: CGPoint) -> Lane? {
        guard presentingTargets, dropBounds.contains(point) else { return nil }
        return lanes.first { targets[$0.id]?.insetBy(dx: -2.5, dy: -3).contains(point) == true }
    }

    func cancelMove() {
        landing = false
        nearLanes = false
        reorderIDs.removeAll()
        listSlots.removeAll()
        drag.point = nil
        liftFrame = nil
        drop = nil
        moving = nil
        targetLane = nil
        targets.removeAll()
        choosingLane = false
        dropBounds = .zero
    }

    func finishMove(to lane: Lane) {
        defer { cancelMove() }
        guard let moving, lane.id != moving.laneId, move(moving.id, to: lane) else { return }
        if lane.status == .done { options.hideDone = false }
        options.lane = lane.id
    }

    @Published var previewScheme: ColorScheme?
    @Published var projects: [Project] = []
    @Published var project: Project?
    @Published var lanes: [Lane] = []
    @Published var tasks: [TaskItem] = []
    @Published var labels: [TaskLabel] = []
    @Published var modules: [Module] = []
    @Published var types: [TaskType] = []
    @Published var pins: [Pin] = []
    @Published var archived: [TaskItem] = []
    @Published var tab: MainTab = .board
    @Published var searchQuery = "" {
        didSet { if searchQuery != oldValue { refreshSearch() } }
    }
    @Published private(set) var searchResults: [TaskItem] = []

    private func refreshSearch() {
        searchResults = searchQuery.isEmpty ? [] : read { try $0.searchTasks(query: searchQuery, limit: 50) } ?? []
    }

    @Published var panel: Panel?

    func activate(_ destination: MainTab) {
        if destination == .board && tab == .board {
            options.list.toggle()
        } else {
            if destination == .search { refreshSearch() }
            tab = destination
        }
    }

    func showBoard() {
        panel = nil
        tab = .board
    }

    @Published var error: String?
    @Published var options = BoardOptions() {
        didSet {
            guard let project, options != oldValue else { return }
            var values = ["view": options.list ? "list" : "board", "sort": options.sort.rawValue,
                          "due": options.due.rawValue, "hideDone": String(options.hideDone)]
            values["lane"] = options.lane

            var saved: [String: Any] = values
            saved["priorities"] = options.priorities.map(String.init(describing:))
            saved["labels"] = options.labels
            saved["modules"] = options.modules
            saved["types"] = options.kinds.compactMap { kind in types.first { $0.kind == kind }?.id }
            defaults.set(saved, forKey: "board." + project.id)
        }
    }

    private func restoredOptions(_ id: String) -> BoardOptions {
        let saved = defaults.dictionary(forKey: "board." + id) ?? [:]
        func selections(_ key: String) -> [String] {
            // Older versions saved a single ID under the singular key.
            saved[key + "s"] as? [String] ?? (saved[key] as? String).map { [$0] } ?? []
        }
        let values = saved.compactMapValues { $0 as? String }
        return BoardOptions(list: values["view"] == "list",
                            sort: TaskSort(rawValue: values["sort"] ?? "") ?? .manual,
                            due: DueFilter(rawValue: values["due"] ?? "") ?? .any,
                            priorities: Priority.all.filter { priority in
                                (saved["priorities"] as? [String])?.contains(String(describing: priority))
                                    ?? (priority.title == values["priority"])
                            },
                            modules: selections("module").filter { id in modules.contains { $0.id == id } },
                            labels: selections("label").filter { id in labels.contains { $0.id == id } },
                            kinds: selections("type").compactMap { id in types.first { $0.id == id }?.kind },
                            lane: lanes.first { $0.id == values["lane"] }?.id,
                            hideDone: values["hideDone"] == "true")
    }
    @Published private(set) var previewPath: String?
    let defaults = SyncProfile.preview.map { UserDefaults(suiteName: "Preview-" + $0.workspace.uuidString)! } ?? ( ProcessInfo.processInfo.environment["MOBILE_CHECK"] == "1"
        ? UserDefaults(suiteName: "OpenBoardMobileSnapshot-\(UUID().uuidString)")! : UserDefaults.standard)
    private var database: ProjectStore?

    var visibleLanes: [Lane] { lanes.filter { !options.hideDone || $0.status != .done } }

    func cards(_ lane: Lane) -> [TaskItem] {
        let items = options.sort.sorted(tasks.filter { $0.laneId == lane.id && options.matches($0) })
        let pinned = Set(pins.map(\.itemId))
        guard !pinned.isEmpty else { return items }
        return items.filter { pinned.contains($0.id) } + items.filter { !pinned.contains($0.id) }
    }

    func load() {
        if defaults.object(forKey: "firstDueReminder") == nil, defaults.bool(forKey: "dueAlerts") {
            let timing: DueReminderTiming = defaults.bool(forKey: "dueEarly") ? .oneDay : .dueDate
            defaults.set(timing.rawValue, forKey: "firstDueReminder")
        }
        do {
            #if os(macOS)
            var directory = ProcessInfo.processInfo.environment["MOBILE_CHECK"] == "1"
                ? URL(fileURLWithPath: "/tmp/OpenBoard-mobile-check-\(UUID().uuidString)")
                : URL(fileURLWithPath: "/tmp/OpenBoard-mobile-preview-\(NSUserName())")
            #else
            var directory = URL.applicationSupportDirectory
            #endif
            if let profile = SyncProfile.preview {
                directory.appendPathComponent((SyncProfile.dedicated ? "Preview-" : "Sync-") + profile.workspace.uuidString)
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let store = try ProjectStore.open(path: directory.appendingPathComponent("mobile.sqlite").path)
            database = store
            if SyncProfile.preview != nil { previewPath = directory.appendingPathComponent("mobile.sqlite").path }
            #if os(macOS)
            let marker = directory.appendingPathComponent("sample-v1")
            if SyncProfile.preview == nil, !FileManager.default.fileExists(atPath: marker.path),
               let sample = Bundle.main.url(forResource: "sample-data", withExtension: "json") {
                let json = try String(contentsOf: sample, encoding: .utf8)
                _ = try store.importJson(json: json, mode: .merge)
                try Data().write(to: marker)
            }
            #endif
            let spaces = try store.projects(includeArchived: false)
            let last = defaults.string(forKey: "mobileSpace")
            if let space = spaces.first(where: { $0.id == last }) ?? spaces.first(where: { $0.name == "OpenBoard App" }) ?? spaces.first {
                select(space)
            } else if SyncProfile.preview == nil {
                select(try store.createProject(name: "Inbox"))
            }
        } catch { self.error = error.userMessage }
    }

    func read<T>(_ action: (ProjectStore) throws -> T) -> T? {
        guard let database else { return nil }
        do { return try action(database) }
        catch { self.error = error.userMessage; return nil }
    }

    func reloadPreview() {
        guard let spaces = read({ try $0.projects(includeArchived: false) }) else { return }
        if let next = spaces.first(where: { $0.id == project?.id }) ?? spaces.first {
            select(next)
        } else {
            projects = []
            project = nil
            tasks = []
            lanes = []
            archived = []
            labels = []
            modules = []
            pins = []
        }
        if tab == .search { refreshSearch() }
    }

    func select(_ next: Project) {
        guard let data = read({ store in
            try (store.projects(includeArchived: false), store.lanes(projectId: next.id),
                 store.tasks(projectId: next.id), store.labels(projectId: next.id),
                 store.modules(projectId: next.id), store.taskTypes(), store.pins(projectId: next.id),
                 store.archivedTasks(projectId: next.id))
        }) else { return }
        (projects, lanes, tasks, labels, modules, types, pins, archived) = data
        project = projects.first { $0.id == next.id }
        options = restoredOptions(next.id)
        defaults.set(next.id, forKey: "mobileSpace")
    }

    enum CardRefresh { case regular, animated, afterDismissal }
    private var pendingCardRefresh = false

    @discardableResult
    func change(_ action: (ProjectStore) throws -> Void, refresh: CardRefresh = .regular) -> Bool {
        guard project != nil, read(action) != nil else { return false }
        if refresh == .afterDismissal {
            pendingCardRefresh = true
        } else {
            reloadCards(animated: refresh == .animated)
        }
        refreshReminders()
        return true
    }

    func panelDismissed() {
        guard pendingCardRefresh else { return }
        pendingCardRefresh = false
        reloadCards(animated: true)
    }

    private func reloadCards(animated: Bool) {
        guard let project else { return }
        withTransaction(\.animateTaskChanges, animated) { select(project) }
        if tab == .search { refreshSearch() }
    }

    #if os(iOS)
    private var reminderUpdate: Task<Void, Never>?
    @Published var notificationsDenied = false
    #endif

    func refreshReminders(request: Bool = false) {
        #if os(iOS)
        guard !SyncProfile.dedicated || SyncProfile.preview == nil else { return }
        reminderUpdate?.cancel()
        let offsets = Set(["firstDueReminder", "secondDueReminder"].compactMap {
            DueReminderTiming(rawValue: defaults.string(forKey: $0) ?? "")?.daysBefore
        })
        let daily = defaults.bool(forKey: "dailyOverdueReminders")
        let badge = defaults.bool(forKey: "overdueBadge")
        let alertsEnabled = daily || !offsets.isEmpty
        reminderUpdate = Task {
            guard let database else { return }
            let center = UNUserNotificationCenter.current()
            center.delegate = ReminderPresentation.shared
            do {
                if request && (alertsEnabled || badge) {
                    _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                }
                let settings = await center.notificationSettings()
                try Task.checkCancellation()
                notificationsDenied = (alertsEnabled && settings.alertSetting == .disabled)
                    || (badge && settings.badgeSetting == .disabled)
                var alerts: [(Date, UNNotificationRequest)] = []
                var count = 0
                let now = Date()
                let calendar = Calendar(identifier: .gregorian)
                for space in projects where alertsEnabled || badge {
                    for item in try database.tasks(projectId: space.id) where item.status != .done && item.archivedAt == nil {
                        let overdue = DueFilter.overdue.matches(item)
                        if overdue { count += 1 }
                        guard alertsEnabled, settings.alertSetting == .enabled, let due = item.dueDate else { continue }
                        // A future overdue date starts with a single alert, then becomes daily on refresh.
                        for offset in daily ? offsets.union([-1]) : offsets {
                            let repeating = offset == -1 && overdue
                            let parts = repeating ? DateComponents(hour: 9, minute: 0)
                                : Self.reminderComponents(due: due, daysBefore: offset, calendar: calendar)
                            guard let parts else { continue }
                            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: repeating)
                            guard let fire = trigger.nextTriggerDate(), fire > now else { continue }
                            let content = UNMutableNotificationContent()
                            content.title = item.title
                            content.subtitle = space.name
                            content.body = switch offset {
                            case -1: "Overdue"
                            case 0: "Due today"
                            case 1: "Due tomorrow"
                            default: "Due in \(offset) days"
                            }
                            content.sound = .default
                            alerts.append((fire, UNNotificationRequest(identifier: "due.\(item.id).\(offset)", content: content, trigger: trigger)))
                        }
                    }
                }
                let pending = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix("due.") }
                try Task.checkCancellation()
                let desired = alerts.sorted { $0.0 < $1.0 }.prefix(60).map(\.1)
                let ids = Set(desired.map(\.identifier))
                center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { !ids.contains($0) })
                if settings.badgeSetting == .enabled { try await center.setBadgeCount(badge ? count : 0) }
                for alert in desired {
                    try Task.checkCancellation()
                    try await center.add(alert)
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        #endif
    }

    static func reminderComponents(due: String, daysBefore: Int, calendar: Calendar) -> DateComponents? {
        guard let day = Day.date(from: due),
              let date = calendar.date(byAdding: .day, value: -daysBefore, to: day) else { return nil }
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.calendar = calendar
        parts.hour = 9
        parts.minute = 0
        return parts
    }

    func newTask(_ lane: Lane? = nil) {
        if let target = lane ?? visibleLanes.first(where: { $0.id == options.lane })
            ?? visibleLanes.first(where: { $0.status == .todo }) ?? visibleLanes.first {
            panel = .create(target)
        }
    }

    func move(_ id: String, to lane: Lane, before target: String? = nil, after: Bool = false) -> Bool {
        guard let item = tasks.first(where: { $0.id == id }), target != id else { return false }
        let others = tasks.filter { $0.laneId == lane.id && $0.id != id }
        let anchor = target.flatMap { key in others.firstIndex { $0.id == key } } ?? others.count
        // The shared sort is stable. Equal keys retain both possible input orders.
        func ties(_ other: TaskItem) -> Bool {
            options.sort.sorted([item, other]).first == item && options.sort.sorted([other, item]).first == other
        }
        let tie = others.firstIndex(where: ties)
        let index = options.sort == .manual || (anchor < others.count && ties(others[anchor]))
            ? anchor + (after && anchor < others.count ? 1 : 0) : (tie ?? others.count)
        return change { _ = try $0.moveTask(id: id, laneId: lane.id, index: UInt32(index)) }
    }

    func togglePin(_ item: TaskItem) {
        change { store in
            if pins.contains(where: { $0.itemId == item.id }) {
                try store.unpinItem(kind: .task, itemId: item.id)
            } else {
                _ = try store.pinItem(kind: .task, itemId: item.id)
            }
        }
    }

    func filter<Value: Equatable>(by key: WritableKeyPath<BoardOptions, [Value]>, value: Value) {
        var filtered = options
        if let index = filtered[keyPath: key].firstIndex(of: value) {
            filtered[keyPath: key].remove(at: index)
        } else {
            filtered[keyPath: key].append(value)
        }
        if !tasks.contains(where: { $0.laneId == filtered.lane && filtered.matches($0) }) {
            filtered.lane = tasks.first(where: filtered.matches)?.laneId ?? filtered.lane
        }
        options = filtered
        showBoard()
    }

    func resetFilters() {
        options = BoardOptions(list: options.list, sort: options.sort, lane: options.lane)
    }
}
