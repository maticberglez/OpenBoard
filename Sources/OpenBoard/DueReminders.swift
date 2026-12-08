import OpenBoardCore
import SwiftUI
import UserNotifications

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

@Observable
final class DueReminders: NSObject, UNUserNotificationCenterDelegate {
    private static let prefix = "openboard.due."
    private static let hasPendingRequests = "hasPendingDueReminders"
    private let store: ProjectStore
    private let defaults: UserDefaults
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private var wantsAuthorization = false
    @ObservationIgnored private var isRefreshing = false

    private(set) var authorization: UNAuthorizationStatus?
    private(set) var errorMessage: String?

    init(store: ProjectStore, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
    }

    private var offsets: Set<Int> {
        Set([SettingKey.firstDueReminder, SettingKey.secondDueReminder].compactMap { key in
            defaults.choice(key, default: DueReminderTiming.off).daysBefore
        })
    }

    func refresh(requestingAuthorization: Bool = false) {
        guard !Launch.isTest, isRefreshing || !offsets.isEmpty || defaults.bool(forKey: Self.hasPendingRequests)
        else { return }
        needsRefresh = true
        wantsAuthorization = wantsAuthorization || requestingAuthorization
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            while needsRefresh {
                needsRefresh = false
                let ask = wantsAuthorization
                wantsAuthorization = false
                do {
                    try await reconcile(askingAuthorization: ask)
                    errorMessage = nil
                } catch {
                    errorMessage = "OpenBoard couldn’t update your reminders. \(error.localizedDescription)"
                }
            }
            isRefreshing = false
        }
    }

    private func reconcile(askingAuthorization: Bool) async throws {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        var settings = await center.notificationSettings()
        authorization = settings.authorizationStatus
        if askingAuthorization, !offsets.isEmpty, settings.authorizationStatus == .notDetermined {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
            authorization = settings.authorizationStatus
        }

        let requestedOffsets = offsets
        let desired: [UNNotificationRequest]
        if !requestedOffsets.isEmpty, settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .autoupdatingCurrent
            let now = Date.now
            desired = try store.projects(includeArchived: false).flatMap { project in
                Self.requests(for: try store.tasks(projectId: project.id), project: project.name,
                              offsets: requestedOffsets, now: now, calendar: calendar)
            }
        } else {
            desired = []
        }

        let pending = await center.pendingNotificationRequests()
        // A change during an asynchronous read gets its own pass with fresh preferences and tasks.
        guard !needsRefresh else { return }
        let changes = Self.changes(pending: pending, desired: desired)
        if !changes.remove.isEmpty { center.removePendingNotificationRequests(withIdentifiers: changes.remove) }
        defaults.set(!desired.isEmpty, forKey: Self.hasPendingRequests)
        var schedulingError: (any Error)?
        for request in changes.add {
            guard !needsRefresh else { return }
            do {
                try await center.add(request)
            } catch {
                center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                schedulingError = error
            }
        }
        if let schedulingError { throw schedulingError }
    }

    static func requests(for tasks: [TaskItem], project: String, offsets: Set<Int>,
                         now: Date, calendar: Calendar) -> [UNNotificationRequest] {
        tasks.flatMap { task -> [UNNotificationRequest] in
            guard task.status != .done, task.archivedAt == nil, let dueDate = task.dueDate else { return [] }
            let parts = dueDate.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let morning = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 9))
            else { return [] }
            return offsets.sorted().compactMap { offset in
                guard let date = calendar.date(byAdding: .day, value: -offset, to: morning), date > now else { return nil }
                var matching = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                matching.calendar = calendar
                let content = UNMutableNotificationContent()
                content.title = task.title
                content.subtitle = project
                content.body = switch offset {
                case 0: "Due today"
                case 1: "Due tomorrow"
                default: "Due in \(offset) days"
                }
                content.sound = .default
                return UNNotificationRequest(identifier: "\(prefix)\(task.id).\(offset)", content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: matching, repeats: false))
            }
        }
    }

    static func changes(pending: [UNNotificationRequest], desired: [UNNotificationRequest])
        -> (remove: [String], add: [UNNotificationRequest]) {
        let ours = pending.filter { $0.identifier.hasPrefix(prefix) }
        let existing = Dictionary(uniqueKeysWithValues: ours.map { ($0.identifier, $0) })
        let desiredIDs = Set(desired.map(\.identifier))
        let remove = ours.map(\.identifier).filter { !desiredIDs.contains($0) }
        let add = desired.filter { request in
            guard let previous = existing[request.identifier] else { return true }
            return !matches(previous, request)
        }
        return (remove, add)
    }

    private static func matches(_ pending: UNNotificationRequest, _ desired: UNNotificationRequest) -> Bool {
        (pending.trigger as? UNCalendarNotificationTrigger)?.dateComponents
            == (desired.trigger as? UNCalendarNotificationTrigger)?.dateComponents
            && pending.content.title == desired.content.title
            && pending.content.subtitle == desired.content.subtitle
            && pending.content.body == desired.content.body
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

struct DueReminderSettings: View {
    let reminders: DueReminders?
    @AppStorage(SettingKey.firstDueReminder) private var first: DueReminderTiming = .off
    @AppStorage(SettingKey.secondDueReminder) private var second: DueReminderTiming = .off

    var body: some View {
        Form {
            Section {
                timingPicker("First reminder", selection: $first)
                timingPicker("Second reminder", selection: $second)
                if first != .off || second != .off {
                    if reminders?.authorization == .denied {
                        Text("Allow OpenBoard notifications in System Settings → Notifications.")
                            .foregroundStyle(.secondary)
                    } else if reminders?.authorization == .notDetermined {
                        Button("Allow Notifications") { reminders?.refresh(requestingAuthorization: true) }
                    }
                    if let error = reminders?.errorMessage {
                        Text(error).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Task due dates")
            } footer: {
                Text("Reminders arrive at 9:00 AM local time for open tasks. Matching reminders are sent once.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .task { reminders?.refresh() }
        .onChange(of: first) { reminders?.refresh(requestingAuthorization: true) }
        .onChange(of: second) { reminders?.refresh(requestingAuthorization: true) }
    }

    private func timingPicker(_ title: String, selection: Binding<DueReminderTiming>) -> some View {
        Picker(title, selection: selection) {
            ForEach(DueReminderTiming.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }
}
