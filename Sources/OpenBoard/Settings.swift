import AppKit
import SwiftUI

enum SettingKey {
    static let appearance = "appearance"
    static let appIcon = "appIcon"
    static let appIconLook = "appIconLook"
    static let density = "cardDensity"
    static let showPriority = "showPriority"
    static let showDueDate = "showDueDate"
    static let showLabels = "showLabels"
    static let showModule = "showModule"
    static let showBacklogColumn = "showBacklogColumn"
    static let workLayout = "workLayout"
    static let legacyTaskSort = "taskSort"
    static let doneWindow = "doneWindow"
    static let doneArchiveDelay = "doneArchiveDelay"
    static let launchPage = "launchPage"
    static let lastProjectID = "lastProjectID"
    static let newTaskPosition = "newTaskPosition"
    static let trashRetention = "trashRetention"
    static let automaticBackups = "automaticBackups"
    static let lastBackupAt = "lastBackupAt"
    static let settingsTab = "settingsTab"
    static let swipeBetweenProjects = "swipeBetweenProjects"
    static let themeTint = "themeTint"
    static let sidebarShowsPlanning = "sidebarShowsPlanning"
    static let sidebarWidth = "sidebarWidth"
    static let foldedSidebarSections = "foldedSidebarSections"
    static let sidebarAutoHides = "sidebarAutoHides"
    static let cardStyle = "cardStyle"
    static let pageFrame = "pageFrame"
    static let pageFrameWidth = "pageFrameWidth"
    static let pageCornerRadius = "pageCornerRadius"
    static let pageFrameInFullScreen = "pageFrameInFullScreen"
    static let firstDueReminder = "firstDueReminder"
    static let secondDueReminder = "secondDueReminder"

    static func boardFilters(forProject id: String) -> String { "boardFilters.\(id)" }
    static func boardSort(forProject id: String) -> String { "boardSort.\(id)" }

    static func registerDefaults(in defaults: UserDefaults) {
        defaults.register(defaults: [
            appearance: AppAppearance.system.rawValue,
            appIcon: AppIconStyle.standard.rawValue,
            appIconLook: AppIconLook.light.rawValue,
            density: CardDensity.comfortable.rawValue,
            showPriority: true,
            showDueDate: true,
            showLabels: true,
            showModule: true,
            showBacklogColumn: true,
            workLayout: WorkLayout.kanban.rawValue,
            doneWindow: DoneWindow.month.rawValue,
            doneArchiveDelay: DoneArchiveDelay.threeDays.rawValue,
            launchPage: LaunchPage.lastProject.rawValue,
            newTaskPosition: NewTaskPosition.bottom.rawValue,
            automaticBackups: true,
            trashRetention: TrashRetention.never.rawValue,
            swipeBetweenProjects: true,
            themeTint: ThemeTint.window.rawValue,
            sidebarShowsPlanning: true,
            sidebarWidth: Sidebar.defaultWidth,
            foldedSidebarSections: "",
            sidebarAutoHides: true,
            cardStyle: CardStyle.glass.rawValue,
            pageFrame: true,
            pageFrameWidth: PageFrame.defaultWidth,
            pageCornerRadius: PageFrame.defaultCornerRadius,
            pageFrameInFullScreen: FullScreenFrame.keep.rawValue,
        ])
    }
}

extension UserDefaults {
    func choice<Value: RawRepresentable>(_ key: String, default fallback: Value) -> Value where Value.RawValue == String {
        guard let raw = string(forKey: key) else { return fallback }
        return Value(rawValue: raw) ?? fallback
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum CardDensity: String, CaseIterable, Identifiable {
    case comfortable, compact

    var id: Self { self }

    var title: String {
        switch self {
        case .comfortable: "Comfortable"
        case .compact: "Compact"
        }
    }

    var padding: CGFloat {
        self == .compact ? 8 : 12
    }

    var spacing: CGFloat {
        self == .compact ? 6 : 8
    }
}

enum DoneWindow: String, CaseIterable, Identifiable {
    case week, month, all

    var id: Self { self }

    var title: String {
        switch self {
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .all: "All tasks"
        }
    }

    /// Done tasks completed before this moment are hidden from Done lanes.
    var cutoffMillis: Int64? {
        let days: Double? = switch self {
        case .week: 7
        case .month: 30
        case .all: nil
        }
        return days.map { Int64((Date.now.timeIntervalSince1970 - $0 * 86_400) * 1000) }
    }
}

enum DoneArchiveDelay: Int, CaseIterable, Identifiable {
    case never = 0
    case oneDay = 1
    case threeDays = 3
    case oneWeek = 7
    case twoWeeks = 14
    case thirtyDays = 30

    var id: Self { self }

    var title: String {
        switch self {
        case .never: "Never"
        case .oneDay: "After 1 day"
        default: "After \(rawValue) days"
        }
    }

    var cutoffMillis: Int64? {
        guard self != .never else { return nil }
        return Int64((Date.now.timeIntervalSince1970 - Double(rawValue) * 86_400) * 1000)
    }
}

enum LaunchPage: String, CaseIterable, Identifiable {
    case home, lastProject

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Home"
        case .lastProject: "Last viewed project"
        }
    }
}

enum WorkLayout: String, CaseIterable, Identifiable {
    case kanban, list

    var id: Self { self }

    var title: String {
        switch self {
        case .kanban: "Kanban"
        case .list: "List"
        }
    }

    var symbol: String {
        switch self {
        case .kanban: "rectangle.split.3x1"
        case .list: "list.bullet"
        }
    }
}

/// Board cards drawn solid, or as Liquid Glass over the lane.
enum CardStyle: String, CaseIterable, Identifiable {
    case solid, glass

    var id: Self { self }

    var title: String {
        switch self {
        case .solid: "Solid"
        case .glass: "Liquid Glass"
        }
    }
}


/// The themed frame around the content area, like Arc's page frame: the content sits on a rounded
/// card and the project's theme shows around it, continuing the sidebar's colors.
enum PageFrame {
    static let defaultWidth = 8.0
    static let defaultCornerRadius = 10.0
    static let widths = 2.0...16.0
    static let cornerRadii = 0.0...20.0
}

enum FullScreenFrame: String, CaseIterable, Identifiable {
    case keep, hide

    var id: Self { self }

    var title: String {
        switch self {
        case .keep: "Keep frame"
        case .hide: "Hide frame"
        }
    }
}

enum NewTaskPosition: String, CaseIterable, Identifiable {
    case top, bottom

    var id: Self { self }

    var title: String {
        switch self {
        case .top: "Top of the lane"
        case .bottom: "Bottom of the lane"
        }
    }
}

/// Applies the chosen light or dark mode to a window's content.
struct Themed: ViewModifier {
    @AppStorage(SettingKey.appearance) private var appearance: AppAppearance = .system

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: appearance, initial: true) { NSApp.appearance = appearance.nsAppearance }
    }
}
