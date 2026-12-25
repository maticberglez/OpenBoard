import OpenBoardCore
import SwiftUI

/// The window: the sidebar and the page side by side on one themed background. The page sits on a
/// rounded card with the theme showing around it (Arc's page frame), so the sidebar and the frame read
/// as one surface. The window has no title bar; the traffic lights sit over the sidebar.
struct ContentView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingKey.sidebarWidth) private var sidebarWidth = Sidebar.defaultWidth
    @AppStorage(SettingKey.pageFrame) private var showsFrame = true
    @AppStorage(SettingKey.pageFrameWidth) private var frameWidth = PageFrame.defaultWidth
    @AppStorage(SettingKey.pageCornerRadius) private var cornerRadius = PageFrame.defaultCornerRadius
    @AppStorage(SettingKey.pageFrameInFullScreen) private var inFullScreen: FullScreenFrame = .keep
    @AppStorage(SettingKey.sidebarAutoHides) private var autoHides = true
    @AppStorage(SettingKey.appearance) private var appearance: AppAppearance = .system
    @ViewState private var isFullScreen = false
    @ViewState private var isPeeking = false
    @ViewState private var windowNumber = 0
    @ViewState private var windowSize: CGSize = .zero

    private var taskSheetSize: CGSize {
        let standard = CGSize(width: 820, height: 620)
        guard windowSize.width > 0, windowSize.height > 0 else { return standard }
        let expanded = CGSize(width: floor(windowSize.width * 0.9), height: floor(windowSize.height * 0.9))
        if model.isTaskSheetExpanded { return expanded }
        return CGSize(width: min(standard.width, expanded.width), height: min(standard.height, expanded.height))
    }

    private var inset: CGFloat {
        guard showsFrame, !(isFullScreen && inFullScreen == .hide) else { return 0 }
        return frameWidth.clamped(to: PageFrame.widths)
    }

    var body: some View {
        let inset = inset
        let width = sidebarWidth.clamped(to: Sidebar.widths)
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                if model.isSidebarVisible {
                    SidebarView(model: model)
                        .frame(width: width)
                        .overlay(alignment: .trailing) {
                            // On the page's left edge, where the line reads as the edge being dragged.
                            // The handle's trailing edge starts on the sidebar's; move its middle line
                            // past the frame onto the page's edge.
                            SidebarResizeHandle(width: $sidebarWidth, verticalInset: inset + cornerRadius)
                                .offset(x: inset + SidebarResizeHandle.hitWidth / 2)
                        }
                        .transition(.move(edge: .leading))
                        .zIndex(1)
                }
                PageCard(model: model, inset: inset, cornerRadius: cornerRadius)
            }
            if !model.isSidebarVisible && autoHides {
                if isPeeking {
                    PeekingSidebar(model: model, width: width, cornerRadius: cornerRadius) {
                        isPeeking = false
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(2)
                } else {
                    // A thin strip along the left edge: pointing at it slides the sidebar in, like Arc.
                    Color.clear
                        .frame(width: 6)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onHover { if $0 { isPeeking = true } }
                }
            }
        }
        .animation(.snappy(duration: 0.22), value: isPeeking)
        .onChange(of: model.isSidebarVisible) { isPeeking = false }
        // The traffic lights belong to the sidebar: they hide with it and come back while it peeks.
        .background(MainWindowSetup(hidesControls: !model.isSidebarVisible && !isPeeking) { window in
            windowNumber = window.windowNumber
            windowSize = window.frame.size
        })
        .background { WindowBackground(model: model) }
        .ignoresSafeArea()
        .overlay {
            if model.isSearching {
                SearchPalette(model: model)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .animation(.snappy(duration: 0.18), value: model.isSearching)
        .projectTint(SpaceTheme.accent(of: model.selectedProject))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { event in
            guard let window = event.object as? NSWindow, window.windowNumber == windowNumber else { return }
            windowSize = window.frame.size
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            isFullScreen = false
        }
        // One native sheet owns task details and the task draft, including switching between them.
        .sheet(isPresented: Binding(
            get: { model.taskDraft != nil || model.showsInspector },
            set: { shown in
                if !shown { model.taskDraft = nil; model.selectedTaskID = nil }
            }
        ), onDismiss: model.taskSheetDismissed) {
            let showsTask = model.taskSheetID != nil
            let projectID = model.taskDraft?.projectID ?? model.previewedTask?.projectId
            TaskSheetContent(model: model, draft: model.taskDraft, task: model.previewedTask,
                             size: showsTask ? taskSheetSize : nil)
                .modifier(NoteMenus())
                .projectTint(SpaceTheme.accent(of: projectID.flatMap(model.project(withID:))))
                .preferredColorScheme(appearance.colorScheme)
                .environment(\.colorScheme, appearance.colorScheme ?? colorScheme)
        }
        .sheet(item: Binding(
            get: { model.projectBeingEdited.map(EditedProject.init) },
            set: { model.projectBeingEdited = $0?.project }
        )) { edited in
            ProjectSettingsView(model: model, project: edited.project)
        }
        .sheet(item: Binding(
            get: { model.labelsProject.map(EditedProject.init) },
            set: { model.labelsProject = $0?.project }
        )) { edited in
            ProjectLabelsView(model: model, project: edited.project)
        }
        .modifier(PlanningEditors(model: model))
        .modifier(ProjectPrompts(model: model))
        .modifier(LanePrompts(model: model))
        .modifier(TaskAndErrorPrompts(model: model))
    }
}

private struct TaskSheetContent: View {
    let model: AppModel
    let draft: TaskDraft?
    let task: TaskItem?
    let size: CGSize?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var displayedDraft: TaskDraft?
    @ViewState private var showsPreview: Bool
    @ViewState private var editProgress: Double
    @ViewState private var displayedSize: CGSize?

    init(model: AppModel, draft: TaskDraft?, task: TaskItem?, size: CGSize?) {
        self.model = model
        self.draft = draft
        self.task = task
        self.size = size
        _displayedDraft = State(initialValue: draft)
        _showsPreview = State(initialValue: draft == nil)
        _editProgress = State(initialValue: draft == nil ? 0 : 1)
        _displayedSize = State(initialValue: size)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if showsPreview, let task {
                TaskPanel(model: model, task: task)
                    .opacity(1 - editProgress)
                    .offset(y: -8 * editProgress)
                    .allowsHitTesting(draft == nil)
                    .accessibilityHidden(draft != nil)
            }
            if let displayedDraft {
                NewTaskSheet(model: model, draft: displayedDraft, compact: (size?.height ?? 620) < 500)
                    .id(displayedDraft.id)
                    .opacity(editProgress)
                    .offset(y: 8 * (1 - editProgress))
                    .allowsHitTesting(draft != nil)
                    .accessibilityHidden(draft == nil)
            }
        }
        .frame(width: displayedSize?.width ?? 820, height: displayedSize?.height, alignment: .top)
        .task(id: draft?.id) { await switchMode() }
        .task(id: size) { await resize() }
    }

    private func resize() async {
        guard !reduceMotion, let start = displayedSize, let size, start != size else {
            displayedSize = size
            return
        }
        // The native sheet snaps to SwiftUI's final layout size, so update its actual size each frame.
        let started = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            let progress = min(elapsed / 0.36, 1)
            let eased = progress * progress * (3 - 2 * progress)
            displayedSize = CGSize(width: start.width + (size.width - start.width) * eased,
                                   height: start.height + (size.height - start.height) * eased)
            if progress == 1 { return }
            do { try await Task.sleep(for: .milliseconds(16)) }
            catch { return }
        }
    }

    private func switchMode() async {
        let target = draft == nil ? 0.0 : 1.0
        if task != nil, editProgress != target, !reduceMotion {
            // Mount both views before animating so the native sheet can't replace the outgoing view.
            if let draft { displayedDraft = draft }
            showsPreview = true
            do {
                try await Task.sleep(for: .milliseconds(20))
                withAnimation(.easeInOut(duration: 0.27)) { editProgress = target }
                try await Task.sleep(for: .milliseconds(270))
            } catch { return }
        }
        displayedDraft = draft
        showsPreview = draft == nil
        editProgress = target
    }
}

/// The hidden sidebar, slid in over the page while the pointer is on it, with the traffic lights and
/// its own sidebar button. Leaving it slides it out.
private struct PeekingSidebar: View {
    let model: AppModel
    let width: CGFloat
    let cornerRadius: Double
    let dismiss: () -> Void
    @ViewState private var leaveTask: Task<Void, Never>?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(10, cornerRadius), style: .continuous)
        SidebarView(model: model)
            .frame(width: width)
            .background { WindowBackground(model: model).clipShape(shape) }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.separator.opacity(0.7), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
            .padding(4)
            .onHover { inside in
                leaveTask?.cancel()
                guard !inside else { return }
                // A short grace period, so crossing the gap to a popover or menu doesn't close it.
                leaveTask = Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    if !Task.isCancelled { dismiss() }
                }
            }
    }
}

enum Sidebar {
    static let defaultWidth = 250.0
    /// Wide enough for long names, never so wide it crowds the board.
    static let widths = 210.0...320.0
    /// Room for the traffic lights at the top left of the window.
    static let trafficLightsWidth = TrafficLights.center.x + TrafficLights.spacing * 2 + 7 + 12
    /// The row at the top of the sidebar that the traffic lights and the sidebar button share.
    static let titleBarRowHeight = TrafficLights.center.y * 2
}

/// The sidebar's material with the current project's theme over it, behind the whole window. Empty
/// parts of it (the frame around the page) drag the window, as a title bar would.
private struct WindowBackground: View {
    let model: AppModel
    @AppStorage(SettingKey.themeTint) private var tint: ThemeTint = .window
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        ZStack {
            SidebarMaterial()
            if tint != .off {
                PagerBackground(model: model, isWash: false)
            }
        }
        .environment(\.colorScheme, model.spaceScheme(tint: tint) ?? systemScheme)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
    }
}

/// The page: Home or a project, on a rounded card inset by the frame width. With the sidebar hidden the
/// card fills the window; the sidebar peeks in from the left edge.
private struct PageCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: AppModel
    let inset: CGFloat
    let cornerRadius: Double
    @AppStorage(SettingKey.themeTint) private var tint: ThemeTint = .window


    var body: some View {
        let card = RoundedRectangle(cornerRadius: inset > 0 ? cornerRadius.clamped(to: PageFrame.cornerRadii) : 0, style: .continuous)
        let animates = !reduceMotion
        ZStack { page }
            .keyframeAnimator(initialValue: 0.0, trigger: model.destination) { page, offset in
                page.offset(x: animates ? offset : 0)
            } keyframes: { _ in
                MoveKeyframe(5)
                CubicKeyframe(0, duration: 0.24)
            }
            .animation(nil, value: showsNewProjectPage)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { cardFill }
            .clipShape(card)
            .overlay {
                if inset == 0 && model.isSidebarVisible {
                    HStack {
                        Rectangle().fill(.separator).frame(width: 1)
                        Spacer()
                    }
                }
            }
            .padding(inset)
    }

    private var showsNewProjectPage: Bool {
        (model.pager.leadingID ?? model.pager.currentID(model: model)) == SpacePager.draftID
    }

    @ViewBuilder
    private var page: some View {
        if showsNewProjectPage {
            Color.clear
        } else {
            destinationPage
        }
    }

    @ViewBuilder
    private var destinationPage: some View {
        switch model.destination {
        case .project:
            if let project = model.selectedProject {
                ProjectView(model: model, project: project)
            }
        case .home, nil:
            HomeView(model: model)
        }
    }

    private var cardFill: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if tint == .window {
                PagerBackground(model: model, isWash: true)
            }
        }
    }
}

/// Drags the sidebar's inner edge to resize it. A thin line shows where to grab while the pointer is
/// on it or a drag is under way.
private struct SidebarResizeHandle: View {
    /// How wide the area that takes the drag is; the line runs down its middle.
    static let hitWidth: CGFloat = 9
    @Binding var width: Double
    /// Keeps the line on the straight part of the page's edge, clear of its rounded corners.
    var verticalInset: CGFloat = 12
    @ViewState private var startWidth: Double?
    @ViewState private var isHovered = false

    var body: some View {
        let isActive = isHovered || startWidth != nil
        ZStack {
            Capsule()
                .fill(startWidth != nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary.opacity(0.6)))
                .frame(width: 2)
                .padding(.vertical, max(12, verticalInset))
                .opacity(isActive ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: isActive)
        }
        .frame(width: Self.hitWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .pointerStyle(.columnResize)
        .onHover { isHovered = $0 }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = startWidth ?? width
                    startWidth = start
                    width = (start + value.translation.width).clamped(to: Sidebar.widths)
                }
                .onEnded { _ in startWidth = nil }
        )
        .help("Drag to resize the sidebar")
    }
}

/// Shows or hides the sidebar (⌘S).
struct SidebarToggle: View {
    let model: AppModel

    var body: some View {
        Button {
            model.toggleSidebar()
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controlSize(.small)
        .focusEffectDisabled()
        .focusable(false)
        .help(model.isSidebarVisible ? "Hide Sidebar (⌘S)" : "Show Sidebar (⌘S)")
    }
}

/// The translucent material AppKit uses behind sidebars.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct EditedProject: Identifiable {
    let project: Project
    var id: String { project.id }
}

private func isPresent<Value>(_ model: AppModel, _ keyPath: ReferenceWritableKeyPath<AppModel, Value?>) -> Binding<Bool> {
    Binding(
        get: { model[keyPath: keyPath] != nil },
        set: { if !$0 { model[keyPath: keyPath] = nil } }
    )
}

private struct PlanningEditors: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.isCreatingModule) {
                if let project = model.selectedProject {
                    ModuleEditor(model: model, module: ModuleEditor.blank(for: project), isNew: true)
                }
            }
            .sheet(item: $model.moduleBeingEdited) { module in
                ModuleEditor(model: model, module: module, isNew: false)
            }
    }
}

extension Module: Identifiable {}

private struct ProjectPrompts: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.isManagingProjects) {
                ManageProjectsView(model: model)
            }
            .sheet(isPresented: $model.showsTrash) {
                TrashView(model: model)
            }
            .confirmationDialog(
                "Move “\(model.projectPendingDeletion?.name ?? "")” to Trash?",
                isPresented: isPresent(model, \.projectPendingDeletion),
                presenting: model.projectPendingDeletion
            ) { project in
                Button("Move to Trash", role: .destructive) { model.deleteProject(project) }
            } message: { _ in
                Text("The project moves to Trash with its lanes, labels, modules, and tasks.")
            }
    }
}

private struct LanePrompts: ViewModifier {
    let model: AppModel
    @ViewState private var renamedLaneName = ""

    func body(content: Content) -> some View {
        content
            .alert("Rename Lane", isPresented: isPresent(model, \.laneBeingRenamed), presenting: model.laneBeingRenamed) { lane in
                TextField("Name", text: $renamedLaneName)
                Button("Rename") { model.renameLane(lane, to: renamedLaneName) }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: model.laneBeingRenamed?.id) {
                renamedLaneName = model.laneBeingRenamed?.name ?? ""
            }
            .confirmationDialog(
                "Delete the “\(model.lanePendingDeletion?.name ?? "")” lane?",
                isPresented: isPresent(model, \.lanePendingDeletion),
                presenting: model.lanePendingDeletion
            ) { lane in
                Button("Delete Lane", role: .destructive) { model.deleteLane(lane) }
            } message: { lane in
                Text("Its tasks move to “\(model.laneReceivingTasks(from: lane)?.name ?? "")”.")
            }
    }
}

private struct TaskAndErrorPrompts: ViewModifier {
    let model: AppModel

    private var deletionTitle: String {
        let tasks = model.taskPendingDeletion ?? []
        if tasks.count == 1, let task = tasks.first { return "Move “\(task.title)” to Trash?" }
        return "Move \(tasks.count) tasks to Trash?"
    }

    func body(content: Content) -> some View {
        content
            .alert(
                deletionTitle,
                isPresented: isPresent(model, \.taskPendingDeletion),
                presenting: model.taskPendingDeletion
            ) { tasks in
                Button("Move to Trash", role: .destructive) { model.deleteTasks(tasks) }
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("You can restore work items from Trash.")
            }
            .alert("Something Went Wrong", isPresented: isPresent(model, \.errorMessage), presenting: model.errorMessage) { _ in
                Button("OK") {}
            } message: { message in
                Text(message)
            }
    }
}
