import OpenBoardCore
import SwiftUI

struct ListLayoutView: View {
    let model: AppModel
    @AppStorage(SettingKey.doneWindow) private var doneWindow: DoneWindow = .month
    @ViewState private var scrollPosition = ScrollPosition(edge: .top)
    @ViewState private var scrollGeometry: ScrollGeometry?

    private var drag: BoardDrag { model.listDrag }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // All lane frames stay available for targeting. Only their rows are lazy.
                    VStack(spacing: 10) {
                        ForEach(model.lanes, id: \.id) { lane in
                            section(lane, tasks: visibleTasks(in: lane))
                        }
                    }
                    .modifier(SyncedTaskMotion())
                    .padding(16)
                    .frame(minHeight: model.archiveRequest == nil ? scrollGeometry?.containerSize.height ?? 0 : 0,
                           alignment: .top)
                    if let project = model.selectedProject {
                        ArchivedTasksView(model: model, project: project, scrollProxy: proxy, titleFont: .body)
                            .padding(.horizontal, 16)
                    }
                }
            }
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in
                scrollGeometry = geometry
                drag.viewportLength = geometry.containerSize.height
            }
            .coordinateSpace(.named(Board.space))
            .overlay(alignment: .topLeading) {
                if let task = drag.pointer.task {
                    ListTaskRow(model: model, task: task)
                        .frame(width: drag.pointer.size.width, height: drag.pointer.size.height)
                        .shadow(color: .black.opacity(drag.pointer.isLifted ? 0.24 : 0), radius: 8, y: 4)
                        .offset(x: drag.pointer.origin.x, y: drag.pointer.origin.y)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
            }
            .onAppear { drag.scrollBy = scrollVertically(by:) }
            .onDisappear {
                drag.cancel(model: model)
                drag.scrollBy = nil
            }
            .onChange(of: model.destination) {
                drag.cancel(model: model)
                scrollPosition.scrollTo(edge: .top)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                drag.cancel(model: model)
            }
            .contentShape(Rectangle())
            .onTapGesture { model.clearTaskSelection() }
            .modifier(WorkItemKeyboard(model: model, grouped: false, groups: {
                [model.lanes.flatMap(visibleTasks(in:))]
            }, reveal: { proxy.scrollTo($0) }))
        }
    }

    private func visibleTasks(in lane: Lane) -> [TaskItem] {
        model.visibleTasks(in: lane, doneCutoff: doneWindow.cutoffMillis)
    }

    private func section(_ lane: Lane, tasks: [TaskItem]) -> some View {
        let dragging = model.dragging
        let slot = dragging?.target?.laneID == lane.id ? dragging?.target?.slot : nil
        let otherIDs = tasks.map(\.id).filter { $0 != dragging?.taskID }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusIcon(status: lane.status)
                Text(lane.name).font(.system(size: 13, weight: .semibold))
                Text("\(tasks.count)").font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button { model.beginNewTask(in: lane) } label: { Image(systemName: "plus") }
                    .glassButton(circle: true)
                    .controlSize(.small)
                    .help("Add a work item to \(lane.name)")
            }
            .padding(.horizontal, 4)

            LazyVStack(spacing: 0) {
                ForEach(tasks, id: \.id) { task in
                    if let slot, otherIDs.indices.contains(slot), task.id == otherIDs[slot] {
                        placeholder(in: lane)
                    }
                    row(task, dragging: dragging)
                }
                if slot == otherIDs.count { placeholder(in: lane) }
            }
            .frame(minHeight: 8)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
                drag.geometry.laneContents[lane.id] = $0
            }
        }
        .padding(8)
        .padding(.bottom, -4)
        .background {
            RoundedRectangle(cornerRadius: Board.laneCorner, style: .continuous)
                .fill(.quaternary.opacity(slot == nil ? 0.3 : 0.5))
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
            drag.geometry.lanes[lane.id] = $0
        }
        .onDisappear {
            drag.geometry.lanes[lane.id] = nil
            drag.geometry.laneContents[lane.id] = nil
        }
    }

    private func placeholder(in lane: Lane) -> some View {
        DropPlaceholder(height: model.dragging?.height, minimumHeight: 0)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
                drag.geometry.placeholders[lane.id] = $0
            }
            .padding(.bottom, 4)
    }

    private func row(_ task: TaskItem, dragging: DraggedTask?) -> some View {
        let isDragged = dragging?.taskID == task.id
        let collapsed = isDragged && dragging?.target != nil
        return ListTaskRow(model: model, task: task, isSelected: model.boardSelection.contains(task.id)) {
            ListDragGrip()
                .modifier(WorkItemDragGesture(model: model, task: task, drag: drag))
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Board.space)) } action: {
            if !collapsed { drag.geometry.cards[task.id] = $0 }
        }
        .opacity(isDragged ? 0 : 1)
        .overlay {
            if isDragged && !collapsed && dragging?.isLanding == false {
                DropPlaceholder(height: nil, isOrigin: true)
            }
        }
        .frame(height: collapsed ? 0 : nil, alignment: .top)
        .clipped()
        .onTapGesture {
            let extending = NSEvent.modifierFlags.contains(.shift)
            let order = extending ? model.lanes.flatMap { visibleTasks(in: $0).map(\.id) } : []
            model.selectTaskOnBoard(task, extending: extending, visibleOrder: order)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if !NSEvent.modifierFlags.contains(.shift) { model.selectedTaskID = task.id }
        })
        .contextMenu { TaskMenu(model: model, task: task) }
        .padding(.bottom, collapsed ? 0 : 4)
        .id(task.id)
        .transaction { transaction in
            if model.settlingTaskID == task.id { transaction.animation = nil }
        }
        .transition(SyncProfile.dedicated && dragging == nil ? SyncedTaskMotion.transition : .identity)
    }

    private func scrollVertically(by step: CGFloat) {
        guard let scrollGeometry else { return }
        let limit = max(scrollGeometry.contentSize.height - scrollGeometry.containerSize.height, 0)
        let y = (scrollGeometry.contentOffset.y + step).clamped(to: 0...limit)
        if y != scrollGeometry.contentOffset.y { scrollPosition.scrollTo(y: y) }
    }
}

private struct ListDragGrip: View {
    var body: some View {
        ZStack {
            Image(systemName: "ellipsis").offset(y: -2.5)
            Image(systemName: "ellipsis").offset(y: 2.5)
        }
        .font(.system(size: 10, weight: .semibold))
        .rotationEffect(.degrees(90))
        .foregroundStyle(.secondary)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
        .help("Drag to move task")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Drag to move task")
    }
}

private struct ListTaskRow<Grip: View>: View {
    let model: AppModel
    let task: TaskItem
    var isSelected = false
    @ViewBuilder var grip: () -> Grip
    @AppStorage(SettingKey.density) private var density: CardDensity = .comfortable

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous)
        HStack(spacing: 4) {
            grip()
            WorkItemRow(model: model, task: task, doubleClickRenames: false)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, density == .comfortable ? 4 : 2)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: shape)
        .overlay { TaskSelectionOutline(shape: shape, isSelected: isSelected) }
        .contentShape(shape)
    }
}

private extension ListTaskRow where Grip == ListDragGrip {
    init(model: AppModel, task: TaskItem) {
        self.init(model: model, task: task, grip: { ListDragGrip() })
    }
}
