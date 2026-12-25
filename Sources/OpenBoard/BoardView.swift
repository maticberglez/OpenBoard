import OpenBoardCore
import SwiftUI

struct BoardView: View {
    let model: AppModel
    @AppStorage(SettingKey.showBacklogColumn) private var showsBacklog = true
    @AppStorage(SettingKey.doneWindow) private var doneWindow: DoneWindow = .month
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var scrollPosition = ScrollPosition(edge: .leading)
    @ViewState private var scrollGeometry: ScrollGeometry?
    @ViewState private var viewportWidth: CGFloat = 0

    private var drag: BoardDrag {
        model.boardDrag
    }

    private var columns: [Lane] {
        showsBacklog ? model.lanes : model.boardLanes
    }

    private var archiveLaneID: String? {
        columns.last(where: { $0.status == .done })?.id ?? columns.last?.id
    }

    /// Lanes shrink a little (to `Board.minLaneWidth`) before the board scrolls sideways.
    private var laneWidth: CGFloat {
        let count = CGFloat(max(1, columns.count))
        let room = viewportWidth - 32 - Board.laneSpacing * count - AddLaneColumn.collapsedWidth
        return (room / count).clamped(to: Board.minLaneWidth...Board.laneWidth)
    }

    var body: some View {
        ScrollViewReader { proxy in
            board
                .task(id: model.archiveRequest) {
                    guard model.archiveRequest != nil, let archiveLaneID else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
                        proxy.scrollTo(archiveLaneID)
                    }
                }
                .modifier(WorkItemKeyboard(model: model, grouped: true, groups: {
                    columns.map { model.visibleTasks(in: $0, doneCutoff: doneWindow.cutoffMillis) }
                }, reveal: { proxy.scrollTo($0) }))
        }
    }

    private var board: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Board.laneSpacing) {
                ForEach(columns, id: \.id) { lane in
                    LaneColumn(model: model, lane: lane, drag: drag, showsArchive: lane.id == archiveLaneID)
                        .id(lane.id)
                }
                if columns.isEmpty, let project = model.selectedProject {
                    ScrollViewReader { proxy in
                        ScrollView {
                            if model.archiveRequest?.projectID != project.id {
                                Color.clear.containerRelativeFrame(.vertical)
                            }
                            ArchivedTasksView(model: model, project: project, scrollProxy: proxy,
                                              titleFont: Board.taskTitleFont)
                        }
                        .scrollIndicators(.never)
                    }
                    .frame(width: laneWidth)
                }
                AddLaneColumn(model: model)
            }
            .environment(\.laneWidth, laneWidth)
            .padding(16)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .scrollIndicators(.never)
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in scrollGeometry = geometry }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            drag.viewportLength = $0
            viewportWidth = $0
        }
        .coordinateSpace(.named(Board.space))
        .overlay(alignment: .bottom) {
            if let geometry = scrollGeometry, geometry.contentSize.width > geometry.containerSize.width + 1 {
                BoardScrollIndicator(geometry: geometry)
            }
        }
        .overlay(alignment: .topLeading) { LiftedCard(model: model, pointer: drag.pointer) }
        .onAppear { drag.scrollBy = scrollHorizontally(by:) }
        .onDisappear { drag.cancel(model: model) }
        .onChange(of: model.destination) {
            drag.cancel(model: model)
            scrollPosition.scrollTo(edge: .leading)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            drag.cancel(model: model)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.clearTaskSelection() }
    }

    private func scrollHorizontally(by step: CGFloat) {
        guard let scrollGeometry else { return }
        let limit = max(scrollGeometry.contentSize.width - scrollGeometry.containerSize.width, 0)
        let x = min(max(scrollGeometry.contentOffset.x + step, 0), limit)
        if x != scrollGeometry.contentOffset.x { scrollPosition.scrollTo(x: x) }
    }
}

/// A quiet two-point track replaces the full-size horizontal scroller while keeping the board's
/// current position visible at a glance.
private struct BoardScrollIndicator: View {
    let geometry: ScrollGeometry

    var body: some View {
        GeometryReader { proxy in
            let content = geometry.contentSize.width
            let viewport = geometry.containerSize.width
            let width = min(proxy.size.width, max(24, proxy.size.width * viewport / max(content, 1)))
            let range = max(content - viewport, 1)
            let progress = geometry.contentOffset.x.clamped(to: 0...range) / range
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.12))
                Capsule().fill(.secondary.opacity(0.58))
                    .frame(width: width)
                    .offset(x: (proxy.size.width - width) * progress)
            }
        }
        .frame(height: 2)
        .padding(.horizontal, 16)
        .padding(.bottom, 5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct LaneColumn: View {
    let model: AppModel
    let lane: Lane
    let drag: BoardDrag
    let showsArchive: Bool
    @AppStorage(SettingKey.doneWindow) private var doneWindow: DoneWindow = .month
    @AppStorage(SettingKey.newTaskPosition) private var newTaskPosition: NewTaskPosition = .bottom
    @AppStorage(SettingKey.density) private var density: CardDensity = .comfortable
    @ViewState private var viewportHeight: CGFloat = 0
    @Namespace private var placeholderSpace
    @Environment(\.laneWidth) private var laneWidth

    /// Where the dragged card would land, counted among the lane's other cards. `nil` when no drag is over this lane.
    private var dropSlot: Int? {
        guard let target = model.dragging?.target, target.laneID == lane.id else { return nil }
        return target.slot
    }

    private var tasks: [TaskItem] {
        model.visibleTasks(in: lane, doneCutoff: doneWindow.cutoffMillis)
    }

    /// The lane's cards without the one being dragged: the cards a drop slot is counted among.
    private var others: [TaskItem] {
        tasks.filter { $0.id != model.dragging?.taskID }
    }

    private var hiddenDoneCount: Int {
        guard lane.status == .done else { return 0 }
        return model.tasks(in: lane).filter(model.matchesFilters).count - tasks.count
    }

    private var isAdding: Bool {
        model.addingTaskInLaneID == lane.id
    }

    private var archiveIsExpanded: Bool {
        showsArchive && model.archiveRequest?.projectID == lane.projectId
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LaneHeader(model: model, lane: lane, count: tasks.count)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        content
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
                                drag.geometry.laneContents[lane.id] = $0
                            }
                            .padding(.horizontal, 8)
                            .padding(.bottom, 4)
                            .frame(minHeight: archiveIsExpanded ? 0 : viewportHeight, alignment: .top)
                        if showsArchive, let project = model.selectedProject {
                            ArchivedTasksView(model: model, project: project, scrollProxy: proxy,
                                              titleFont: Board.taskTitleFont)
                                .padding(.horizontal, 8)
                        }
                    }
                }
                .scrollIndicators(.never)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
            }
        }
        .frame(width: laneWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: Board.laneCorner, style: .continuous)
                .fill(.quaternary.opacity(dropSlot == nil ? 0.3 : 0.5))
        )
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
            drag.geometry.lanes[lane.id] = $0
        }
        .onDisappear {
            drag.geometry.lanes[lane.id] = nil
            drag.geometry.laneContents[lane.id] = nil
        }
    }

    /// Each item carries its own gap below it instead of using stack spacing, so a dragged card that
    /// collapses to nothing leaves no gap. Stack spacing would keep one, and the cards under it would
    /// jump by that gap when the card lands.
    private var content: some View {
        // Lazy: a lane builds only the cards in view, so switching projects doesn't build every card
        // at once. (Drag math uses a card's measured height, or a typical one for cards not built.)
        LazyVStack(spacing: 0) {
            if isAdding && newTaskPosition == .top {
                spaced(NewTaskField(model: model, lane: lane))
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            ForEach(tasks, id: \.id) { task in
                if let dropSlot, others.firstIndex(where: { $0.id == task.id }) == dropSlot {
                    spaced(placeholder)
                }
                let isCollapsed = dropSlot != nil && model.dragging?.taskID == task.id
                BoardCard(model: model, task: task, drag: drag, isCollapsed: isCollapsed)
                    .padding(.bottom, isCollapsed ? 0 : density.spacing)
                    .id(task.id)
                    .transition(SyncProfile.dedicated && model.dragging == nil ? SyncedTaskMotion.transition : .identity)
            }
            if let dropSlot, dropSlot >= others.count {
                spaced(placeholder)
            }
            if isAdding && newTaskPosition == .bottom {
                spaced(NewTaskField(model: model, lane: lane))
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if tasks.isEmpty && !isAdding && dropSlot == nil {
                spaced(emptyHint)
            }
            if !isAdding {
                spaced(newTaskButton)
            }
            if hiddenDoneCount > 0 {
                Text("\(hiddenDoneCount) older hidden · \(doneWindow.title.lowercased()) shown")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
        .modifier(SyncedTaskMotion())
        .animation(.smooth(duration: 0.22), value: isAdding)
    }

    private func spaced(_ item: some View) -> some View {
        item.padding(.bottom, density.spacing)
    }

    private var emptyHint: some View {
        Text(model.hasActiveFilters ? "No matching tasks" : "Drop tasks here")
            .font(.body)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(
                RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous)
                    .strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
    }

    private var newTaskButton: some View {
        Button {
            model.addingTaskInLaneID = lane.id
        } label: {
            Label("New task", systemImage: "plus")
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private var placeholder: some View {
        DropPlaceholder(height: model.dragging?.height)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
                drag.geometry.placeholders[lane.id] = $0
            }
            .matchedGeometryEffect(id: "placeholder", in: placeholderSpace)
    }
}

/// A card that can be dragged. While it is dragged, its spot shows as a dashed outline; while the drag
/// is over its own lane, the spot closes, because the landing placeholder takes over.
private struct BoardCard: View {
    let model: AppModel
    let task: TaskItem
    let drag: BoardDrag
    let isCollapsed: Bool

    @AppStorage(SettingKey.doneWindow) private var doneWindow: DoneWindow = .month
    @AppStorage(SettingKey.showBacklogColumn) private var showsBacklog = true

    private func select() {
        let extending = NSEvent.modifierFlags.contains(.shift)
        let lanes = showsBacklog ? model.lanes : model.boardLanes
        let order = extending ? lanes.flatMap { model.visibleTasks(in: $0, doneCutoff: doneWindow.cutoffMillis).map(\.id) } : []
        model.selectTaskOnBoard(task, extending: extending, visibleOrder: order)
    }

    private var isDragged: Bool {
        model.dragging?.taskID == task.id
    }

    var body: some View {
        TaskCard(
            task: task,
            kindStyle: model.kindStyle(task.kind),
            labels: model.labels(of: task),
            module: model.module(of: task),
            isSelected: model.selectedTaskID == task.id || model.boardSelection.contains(task.id),
            isRenaming: model.renamingTaskID == task.id,
            onRename: { title in
                if let title { model.renameTask(task, to: title) } else { model.renamingTaskID = nil }
            }
        )
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
            drag.geometry.cards[task.id] = $0
        }
        .opacity(isDragged ? 0 : 1)
        .overlay {
            if isDragged && !isCollapsed && model.dragging?.isLanding == false {
                DropPlaceholder(height: nil, isOrigin: true)
            }
        }
        .frame(height: isCollapsed ? 0 : nil, alignment: .top)
        .clipped()
        .onTapGesture(perform: select)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard !NSEvent.modifierFlags.contains(.shift) else { return }
            model.selectedTaskID = task.id
        })
        .modifier(WorkItemDragGesture(model: model, task: task, drag: drag))
        .contextMenu { TaskMenu(model: model, task: task) }
        .transaction { transaction in
            // The dropped card takes the lifted card's place at once; only the cards around it animate.
            if model.settlingTaskID == task.id { transaction.animation = nil }
        }
        .transition(.identity)
    }
}

/// Dashed outline where a dragged card will land (`isOrigin` false) or where it came from.
struct DropPlaceholder: View {
    let height: CGFloat?
    var isOrigin = false
    var minimumHeight: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous)
            .fill(isOrigin ? AnyShapeStyle(.clear) : AnyShapeStyle(.tint.opacity(0.08)))
            .strokeBorder(
                isOrigin ? AnyShapeStyle(.secondary.opacity(0.6)) : AnyShapeStyle(.tint.opacity(0.7)),
                style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
            )
            .frame(height: isOrigin ? nil : max(height ?? 64, minimumHeight))
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
    }

    static func height(for cardHeight: CGFloat?) -> CGFloat {
        max(cardHeight ?? 64, 44)
    }
}

private struct LaneHeader: View {
    let model: AppModel
    let lane: Lane
    let count: Int
    @ViewState private var showsOptions = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            StatusIcon(status: lane.status)
            Text(lane.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 18)
                .background(Capsule().fill(.quaternary.opacity(0.8)))
            Spacer(minLength: 4)
            Group {
                Button {
                    model.addingTaskInLaneID = lane.id
                } label: {
                    Image(systemName: "plus").font(.body)
                }
                .glassButton(circle: true)
                .controlSize(.regular)
                .help("Add a task to \(lane.name)")
                Button {
                    showsOptions.toggle()
                } label: {
                    Image(systemName: "ellipsis")
                }
                .glassButton(circle: true)
                .controlSize(.regular)
                .font(.body)
                .accessibilityLabel("Lane options")
                .help("Lane options")
                .appKitPopover(isPresented: $showsOptions, arrowEdge: .bottom, animates: !reduceMotion) {
                    VStack(alignment: .leading, spacing: 6) {
                        LaneMenu(model: model, lane: lane, inPopover: true, dismiss: { showsOptions = false })
                    }
                    .labelStyle(BoardFilterLabelStyle())
                    .font(.body)
                    .padding(12)
                    .frame(width: 220)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(.secondary)
        }
        .contextMenu { LaneMenu(model: model, lane: lane) }
    }
}

struct LaneMenu: View {
    let model: AppModel
    let lane: Lane
    var inPopover = false
    var dismiss: () -> Void = {}

    var body: some View {
        action("Rename…", symbol: "pencil") { model.laneBeingRenamed = lane }
        if lane.status != .backlog {
            if inPopover {
                FilterSection(title: "Counts As", symbol: "circle.lefthalf.filled", animatesLayout: false) {
                    ForEach(TaskStatus.boardKinds, id: \.self) { status in
                        Button { setStatus(status) } label: {
                            HStack {
                                Label(status.title, systemImage: status.symbol)
                                if lane.status == status { Image(systemName: "checkmark") }
                            }
                            .frame(minHeight: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(lane.status == status ? .isSelected : [])
                    }
                }
            } else {
                Menu("Counts As") {
                    Picker("Counts As", selection: Binding(get: { lane.status }, set: { setStatus($0) })) {
                        ForEach(TaskStatus.boardKinds, id: \.self) { status in
                            Label(status.title, systemImage: status.symbol).tag(status)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            if !inPopover { Divider() }
            action("Move Left", symbol: "arrow.left") { model.move(lane, by: -1) }
                .disabled(!model.canMove(lane, by: -1))
            action("Move Right", symbol: "arrow.right") { model.move(lane, by: 1) }
                .disabled(!model.canMove(lane, by: 1))
            Divider()
            action("Delete Lane…", symbol: "trash", role: .destructive) { model.lanePendingDeletion = lane }
        }
    }

    @ViewBuilder
    private func action(_ title: String, symbol: String, role: ButtonRole? = nil, perform: @escaping () -> Void) -> some View {
        if inPopover {
            Button(role: role) {
                dismiss()
                perform()
            } label: {
                Label(title, systemImage: symbol)
                    .foregroundStyle(role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Button(title, role: role, action: perform)
        }
    }

    private func setStatus(_ status: TaskStatus) {
        dismiss()
        model.setStatus(status, of: lane)
    }
}

/// A round + after the last lane; it opens into a name field.
private struct AddLaneColumn: View {
    let model: AppModel
    @ViewState private var isEditing = false
    @ViewState private var name = ""
    @FocusState private var isFocused: Bool
    @Environment(\.laneWidth) private var laneWidth

    static let collapsedWidth: CGFloat = 36

    var body: some View {
        if isEditing {
            TextField("Lane name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .focused($isFocused)
                .task(id: isEditing) {
                    guard isEditing else { return }
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled, isEditing else { return }
                    isFocused = true
                }
                .onSubmit {
                    model.createLane(named: name)
                    close()
                }
                .onExitCommand { close() }
                .onChange(of: isFocused) { if !isFocused { close() } }
                .padding(.horizontal, 12)
                .frame(width: laneWidth, height: 44, alignment: .leading)
                .liquidGlass(in: RoundedRectangle(cornerRadius: Board.laneCorner, style: .continuous))
        } else {
            Button {
                isEditing = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: Self.collapsedWidth, height: Self.collapsedWidth)
                    .contentShape(Circle())
                    .liquidGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .focusEffectDisabled()
            .help("Add Lane")
            .accessibilityLabel("Add Lane")
            .padding(.top, 4)
        }
    }

    private func close() {
        name = ""
        isEditing = false
    }
}

private struct LaneWidthKey: EnvironmentKey {
    static let defaultValue = Board.laneWidth
}

extension EnvironmentValues {
    /// The width every lane uses right now, so the board fits the window when it can.
    var laneWidth: CGFloat {
        get { self[LaneWidthKey.self] }
        set { self[LaneWidthKey.self] = newValue }
    }
}

/// Shared board keyboard behavior. Kanban arrows follow columns, while List follows row order.
struct WorkItemKeyboard: ViewModifier {
    let model: AppModel
    let grouped: Bool
    let groups: () -> [[TaskItem]]
    let reveal: (String) -> Void
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onChange(of: model.boardSelection) { _, selection in
                if !selection.isEmpty { isFocused = true }
            }
            .onKeyPress(.escape) {
                guard model.renamingTaskID == nil, !model.boardSelection.isEmpty else { return .ignored }
                model.clearTaskSelection()
                return .handled
            }
            .onKeyPress(.return) {
                guard model.renamingTaskID == nil, model.boardSelection.count == 1,
                      let id = model.boardSelection.first else { return .ignored }
                model.selectedTaskID = id
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) {
                move($0.key)
            }
            .onDeleteCommand {
                if model.renamingTaskID == nil { model.requestDeleteSelection() }
            }
    }

    private func move(_ key: KeyEquivalent) -> KeyPress.Result {
        guard model.renamingTaskID == nil, !model.boardSelection.isEmpty,
              let id = model.boardSelectionAnchor else { return .ignored }
        let columns = groups().filter { !$0.isEmpty }
        guard let column = columns.firstIndex(where: { $0.contains { $0.id == id } }),
              let row = columns[column].firstIndex(where: { $0.id == id }) else { return .ignored }
        let next: TaskItem
        switch key {
        case .upArrow, .downArrow:
            let index = row + (key == .upArrow ? -1 : 1)
            guard columns[column].indices.contains(index) else { return .handled }
            next = columns[column][index]
        case .leftArrow, .rightArrow:
            guard grouped else { return .ignored }
            let index = column + (key == .leftArrow ? -1 : 1)
            guard columns.indices.contains(index) else { return .handled }
            next = columns[index][min(row, columns[index].count - 1)]
        default:
            return .ignored
        }
        model.selectTaskOnBoard(next, extending: false, visibleOrder: [])
        reveal(next.id)
        return .handled
    }
}
