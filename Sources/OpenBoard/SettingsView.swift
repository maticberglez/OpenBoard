import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, appearance, sidebar, board, layout, taskTypes, notifications, data, icon

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .sidebar: "Sidebar"
        case .board: "Cards"
        case .layout: "Layout"
        case .taskTypes: "Task Types"
        case .notifications: "Notifications"
        case .data: "Data & Backups"
        case .icon: "App Icon"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .sidebar: "sidebar.left"
        case .board: "rectangle.on.rectangle"
        case .layout: "rectangle.split.3x1"
        case .taskTypes: "square.grid.2x2"
        case .notifications: "bell"
        case .data: "externaldrive"
        case .icon: "app.dashed"
        }
    }
}

struct SettingsView: View {
    let model: AppModel?
    @AppStorage(SettingKey.settingsTab) private var tab: SettingsTab = .general

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsTab.allCases, id: \.self, selection: $tab) { category in
                Label(category.title, systemImage: category.symbol)
                    .padding(.vertical, 5)
                    .tag(category)
            }
            .listStyle(.sidebar)
            .frame(width: 170)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(tab.title)
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.top, 20)
                Group {
                    switch tab {
                    case .general: GeneralSettings()
                    case .appearance: AppearanceSettings()
                    case .sidebar: SidebarSettings()
                    case .board: BoardSettings()
                    case .layout: LayoutSettings(model: model)
                    case .taskTypes: if let model { TaskTypeSettings(model: model) }
                    case .notifications: DueReminderSettings(reminders: model?.dueReminders)
                    case .data: DataSettings(model: model)
                    case .icon: IconSettings()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 720, height: 560)
        .background(SettingsTitleBar())
    }
}

private struct SettingsTitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleBarView { TitleBarView() }

    func updateNSView(_ view: TitleBarView, context: Context) {}

    final class TitleBarView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titlebarAppearsTransparent = false
            window.styleMask.remove(.fullSizeContentView)
            window.toolbarStyle = .expanded
        }
    }
}

private struct GeneralSettings: View {
    @AppStorage(SettingKey.launchPage) private var launchPage: LaunchPage = .lastProject

    var body: some View {
        Form {
            if SyncProfile.preview != nil {
                Section("Sync") { SyncSettings() }
            }
            Picker("Open at launch", selection: $launchPage) {
                ForEach(LaunchPage.allCases) { Text($0.title).tag($0) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SidebarSettings: View {
    @AppStorage(SettingKey.themeTint) private var tint: ThemeTint = .window
    @AppStorage(SettingKey.swipeBetweenProjects) private var swipes = true
    @AppStorage(SettingKey.sidebarShowsPlanning) private var showsPlanning = true
    @AppStorage(SettingKey.sidebarAutoHides) private var autoHides = true

    var body: some View {
        Form {
            Section {
                Toggle("Show the hidden sidebar when pointing at the left edge", isOn: $autoHides)
                Picker("Project theme", selection: $tint) {
                    ForEach(ThemeTint.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Switch projects with a two-finger swipe", isOn: $swipes)
                Toggle("Show modules and labels", isOn: $showsPlanning)
            } footer: {
                Text("Each project has its own color, gradient, intensity, and grain in Project Settings. Pin tasks and modules to a project's page from their menus, and click a section title to fold it. Click a project's dot at the bottom of the sidebar, press ⌥⌘← or ⌥⌘→, or ⌃1 to ⌃9 to switch.")
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppearanceSettings: View {
    @AppStorage(SettingKey.appearance) private var appearance: AppAppearance = .system

    var body: some View {
        Form {
            Picker("Theme", selection: $appearance) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            PageFrameSection()
        }
        .formStyle(.grouped)
    }
}

/// The frame around the page: on or off, its width and corners, and full screen.
private struct PageFrameSection: View {
    @AppStorage(SettingKey.pageFrame) private var showsFrame = true
    @AppStorage(SettingKey.pageFrameWidth) private var frameWidth = PageFrame.defaultWidth
    @AppStorage(SettingKey.pageCornerRadius) private var cornerRadius = PageFrame.defaultCornerRadius
    @AppStorage(SettingKey.pageFrameInFullScreen) private var inFullScreen: FullScreenFrame = .keep

    var body: some View {
        Section {
            Toggle("Frame around the page", isOn: $showsFrame)
            LabeledContent("Frame width") {
                HStack {
                    Slider(value: $frameWidth, in: PageFrame.widths, step: 1)
                        .frame(width: 160)
                    Text("\(Int(frameWidth)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            .disabled(!showsFrame)
            LabeledContent("Page corners") {
                HStack {
                    Slider(value: $cornerRadius, in: PageFrame.cornerRadii, step: 1)
                        .frame(width: 160)
                    Text("\(Int(cornerRadius)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            .disabled(!showsFrame)
            Picker("In full screen", selection: $inFullScreen) {
                ForEach(FullScreenFrame.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!showsFrame)
        } header: {
            Text("Page frame")
        } footer: {
            Text("The page sits on a rounded card with the project’s theme around it. ⌥⌘F turns the frame on or off.")
                .font(.caption)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.secondary)
        }
    }
}

private struct IconSettings: View {
    @AppStorage(SettingKey.appIconLook) private var look: AppIconLook = .light

    var body: some View {
        Form {
            Section {
                Picker("Look", selection: $look) {
                    ForEach(AppIconLook.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                AppIconPicker(look: look)
            } header: {
                Text("App icon")
            } footer: {
                Text("The Dock icon changes right away and keeps its look in light and dark mode. Finder picks it up on the next build.")
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppIconPicker: View {
    let look: AppIconLook
    @AppStorage(SettingKey.appIcon) private var appIcon: AppIconStyle = .standard

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
            ForEach(AppIconStyle.allCases) { style in
                Button {
                    appIcon = style
                } label: {
                    VStack(spacing: 6) {
                        AppIconTile(style: style, isDark: look.isDark)
                            .frame(width: 52, height: 52)
                            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                            .padding(4)
                            .overlay {
                                if appIcon == style {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(.tint, lineWidth: 2.5)
                                }
                            }
                        Text(style.title)
                            .font(.caption)
                            .foregroundStyle(appIcon == style ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(appIcon == style ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

struct CardPropertyToggles: View {
    @AppStorage(SettingKey.showPriority) private var showsPriority = true
    @AppStorage(SettingKey.showLabels) private var showsLabels = true
    @AppStorage(SettingKey.showDueDate) private var showsDueDate = true
    @AppStorage(SettingKey.showModule) private var showsModule = true

    var body: some View {
        Toggle("Priority", isOn: $showsPriority)
        Toggle("Labels", isOn: $showsLabels)
        Toggle("Due date", isOn: $showsDueDate)
        Toggle("Module", isOn: $showsModule)
    }
}

private struct BoardSettings: View {
    @AppStorage(SettingKey.cardStyle) private var cardStyle: CardStyle = .glass
    @AppStorage(SettingKey.density) private var density: CardDensity = .comfortable

    var body: some View {
        Form {
            Section {
                Picker("Cards", selection: $cardStyle) {
                    ForEach(CardStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Liquid Glass cards let the project's theme show through the board.")
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
            }
            Section("Density") {
                Picker("Spacing", selection: $density) {
                    ForEach(CardDensity.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Show on cards") {
                CardPropertyToggles()
            }
        }
        .formStyle(.grouped)
    }
}

private struct LayoutSettings: View {
    let model: AppModel?
    @AppStorage(SettingKey.doneArchiveDelay) private var doneArchiveDelay: DoneArchiveDelay = .threeDays
    @AppStorage(SettingKey.workLayout) private var layout: WorkLayout = .kanban
    @AppStorage(SettingKey.doneWindow) private var doneWindow: DoneWindow = .month
    @AppStorage(SettingKey.showBacklogColumn) private var showsBacklog = true
    @AppStorage(SettingKey.newTaskPosition) private var newTaskPosition: NewTaskPosition = .bottom

    var body: some View {
        Form {
            Section("Work items") {
                Picker("View", selection: Binding(get: { model?.spaceLayout ?? layout }, set: { layout = $0; model?.spaceLayout = $0 })) {
                    ForEach(WorkLayout.allCases) { Text($0.title).tag($0) }
                }
                Picker("Add new tasks to", selection: $newTaskPosition) {
                    ForEach(NewTaskPosition.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Kanban") {
                Toggle("Show the Backlog column", isOn: $showsBacklog)
            }
            Section {
                Picker("Show completed tasks", selection: $doneWindow) {
                    ForEach(DoneWindow.allCases) { Text($0.title).tag($0) }
                }
                Picker("Automatically archive", selection: $doneArchiveDelay) {
                    ForEach(DoneArchiveDelay.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: doneArchiveDelay) { model?.archiveCompletedTasksIfDue() }
            } header: {
                Text("Completed tasks")
            } footer: {
                Text("Archive time starts when a task enters Done. View the archive below Done on the board or at the bottom of the list.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct DataSettings: View {
    let model: AppModel?
    @AppStorage(SettingKey.trashRetention) private var trashRetention = TrashRetention.never
    @AppStorage(SettingKey.automaticBackups) private var automaticBackups = true
    @AppStorage(SettingKey.lastBackupAt) private var lastBackupAt: Double = 0

    var body: some View {
        Form {
            if let model {
                Section {
                    LabeledContent("Data file") {
                        Text(model.storePath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Spacer()
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.storePath)])
                        }
                    }
                }
                Section {
                    Picker("Permanently delete items from Trash", selection: $trashRetention) {
                        ForEach(TrashRetention.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .onChange(of: trashRetention) { model.purgeExpiredTrash() }
                } header: {
                    Text("Trash")
                }
                Section {
                    Toggle("Back up automatically every day", isOn: $automaticBackups)
                    LabeledContent("Last backup", value: lastBackupText)
                    HStack {
                        Spacer()
                        Button("Show Backups") {
                            let folder = Backups.folder(for: model.storePath)
                            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(folder)
                        }
                        Button("Back Up Now") { Backups.backUp(model: model) }
                    }
                } footer: {
                    Text("Backups are JSON exports kept next to your data. The newest \(Backups.kept) are kept.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    HStack {
                        Text("Move your data to another Mac or keep a copy anywhere.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Import…") { DataTransfer.importFile(into: model) }
                        Button("Export…") { DataTransfer.exportFile(from: model) }
                    }
                }
            } else {
                Text("Your data could not be opened.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var lastBackupText: String {
        guard lastBackupAt > 0 else { return "Never" }
        return Date(timeIntervalSince1970: lastBackupAt).formatted(date: .abbreviated, time: .shortened)
    }
}
