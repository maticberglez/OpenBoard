import AppKit
import OpenBoardCore
import SwiftUI

/// Where lanes, cards, and landing placeholders sit, in the board's coordinate space. Read while a card
/// is dragged and never observed, because it changes on every scroll.
final class BoardGeometry {
    var lanes: [String: CGRect] = [:]
    var laneContents: [String: CGRect] = [:]
    var cards: [String: CGRect] = [:]
    var placeholders: [String: CGRect] = [:]
}

/// The lifted card under the mouse. Kept apart from the model so a mouse move redraws only this card.
@Observable
final class DragPointer {
    var task: TaskItem?
    var size: CGSize = .zero
    var grabOffset: CGSize = .zero
    var location: CGPoint = .zero
    var isLifted = false
    /// Where the card glides after the mouse comes up: its landing slot, or back home.
    var landing: CGPoint?

    var origin: CGPoint {
        landing ?? CGPoint(x: location.x - grabOffset.width, y: location.y - grabOffset.height)
    }
}

/// Drags cards with a plain gesture instead of system drag and drop. The card stays a live view the
/// whole way, so on release it glides into the placeholder and hands over to the real card in the
/// same frame. System drag and drop drops its drag image the moment the mouse comes up, and the card
/// then reappears somewhere else, which reads as a jump.
final class BoardDrag {
    let pointer = DragPointer()
    let geometry = BoardGeometry()
    let axis: Axis
    var viewportLength: CGFloat = 0
    var scrollBy: ((CGFloat) -> Void)?
    private var autoScroll: Task<Void, Never>?
    private var mouseMonitor: Any?

    /// A plain curve, not a spring: it ends exactly on time, so the real card takes over without a wait.
    private static let landingMotion = Animation.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.17)
    private static let edgeZone: CGFloat = 64
    private static let maxScrollStep: CGFloat = 22

    init(axis: Axis = .horizontal) {
        self.axis = axis
    }

    var isActive: Bool {
        pointer.task != nil
    }

    func update(_ task: TaskItem, location: CGPoint, start: CGPoint, model: AppModel) {
        if pointer.task == nil {
            guard pointer.landing == nil else { return }
            begin(task, at: start, model: model)
            if pointer.task != nil { trackMouse(from: location, model: model) }
        }
        guard pointer.task?.id == task.id, pointer.landing == nil else { return }
        pointer.location = location
        retarget(model: model)
    }

    func end(_ task: TaskItem, at location: CGPoint? = nil, model: AppModel) {
        guard pointer.task?.id == task.id, pointer.landing == nil else { return }
        if let location {
            pointer.location = location
            retarget(model: model)
        }
        guard let dragging = model.dragging else { return }
        stopTrackingMouse()
        autoScroll?.cancel()
        if let target = dragging.target, let lane = model.lanes.first(where: { $0.id == target.laneID }) {
            let landing = geometry.placeholders[lane.id]?.origin ?? estimatedSlotOrigin(of: target, model: model)
            land(task.id, in: lane, at: target.slot, model: model)
            glide(to: landing) { [self] in finishLanding(task.id, model: model) }
        } else {
            withAnimation(Board.motion) {
                model.dragging?.target = nil
                model.dragging?.isLanding = true
            }
            glide(to: geometry.cards[task.id]?.origin ?? pointer.origin) { [self] in finishLanding(task.id, model: model) }
        }
    }

    /// The gesture was cut short (the window lost focus, the card went away): put the card back.
    func abandon(_ task: TaskItem, model: AppModel) {
        guard pointer.task?.id == task.id, pointer.landing == nil else { return }
        // A lazy lane can remove the source card before mouse-up. Keep tracking that drag.
        if mouseMonitor != nil, NSEvent.pressedMouseButtons & 1 != 0 { return }
        model.dragging?.target = nil
        end(task, model: model)
    }

    private func trackMouse(from point: CGPoint, model: AppModel) {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDragged, let window = event.window else { return }
        let origin = window.convertPoint(toScreen: event.locationInWindow)
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self, weak model] event in
            guard let self, let model, let task = self.pointer.task, self.pointer.landing == nil else { return event }
            let cursor = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            let location = CGPoint(x: point.x + cursor.x - origin.x, y: point.y + origin.y - cursor.y)
            if event.type == .leftMouseUp {
                self.end(task, at: location, model: model)
                return event
            }
            self.pointer.location = location
            self.retarget(model: model)
            return event
        }
    }

    private func stopTrackingMouse() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
    }

    func cancel(model: AppModel) {
        guard pointer.task != nil else { return }
        model.endDrag()
        reset()
    }

    private func begin(_ task: TaskItem, at start: CGPoint, model: AppModel) {
        guard let frame = geometry.cards[task.id] else { return }
        geometry.placeholders = [:]
        pointer.task = task
        pointer.size = frame.size
        pointer.grabOffset = CGSize(width: start.x - frame.minX, height: start.y - frame.minY)
        pointer.isLifted = false
        model.clearTaskSelection()
        withAnimation(Board.motion) {
            model.dragging = DraggedTask(taskID: task.id, height: frame.height)
        }
        Task { [pointer] in
            withAnimation(.smooth(duration: 0.16)) { pointer.isLifted = true }
        }
        NSCursor.closedHand.push()
        startAutoScroll(model: model)
    }

    private func retarget(model: AppModel) {
        guard let dragging = model.dragging else { return }
        let target = target(at: pointer.location, dragging: dragging, model: model)
        if target != dragging.target {
            withAnimation(Board.motion) { model.dragging?.target = target }
        }
    }

    private func target(at location: CGPoint, dragging: DraggedTask, model: AppModel) -> DropTarget? {
        let reach = Board.laneSpacing / 2
        let candidates = model.lanes.compactMap { lane -> (Lane, CGRect)? in
            guard let frame = geometry.lanes[lane.id],
                  frame.insetBy(dx: axis == .horizontal ? -reach : 0, dy: 0).contains(location) else { return nil }
            return (lane, frame)
        }
        guard let (lane, frame) = candidates.min(by: { abs($0.1.midX - location.x) < abs($1.1.midX - location.x) })
        else { return nil }
        let content = geometry.laneContents[lane.id] ?? frame

        let others = otherCards(in: lane, without: dragging.taskID, model: model)
        let currentSlot = dragging.target?.laneID == lane.id ? dragging.target?.slot : nil
        let spacing = itemSpacing(model)
        let placeholderHeight = axis == .vertical ? dragging.height : DropPlaceholder.height(for: dragging.height)
        let y = location.y - content.minY
        var top: CGFloat = 0
        // Measured against the layout on screen, placeholder included, or the slot would flip back and forth.
        for (index, task) in others.enumerated() {
            if index == currentSlot { top += placeholderHeight + spacing }
            let height = height(of: task)
            if y < top + height / 2 { return DropTarget(laneID: lane.id, slot: index) }
            top += height + spacing
        }
        return DropTarget(laneID: lane.id, slot: others.count)
    }

    private func estimatedSlotOrigin(of target: DropTarget, model: AppModel) -> CGPoint {
        guard let lane = model.lanes.first(where: { $0.id == target.laneID }),
              let content = geometry.laneContents[lane.id]
        else { return pointer.origin }
        let spacing = itemSpacing(model)
        let above = otherCards(in: lane, without: pointer.task?.id, model: model).prefix(target.slot)
        let offset = above.reduce(0) { $0 + height(of: $1) + spacing }
        return CGPoint(x: content.minX, y: content.minY + offset)
    }

    private func glide(to point: CGPoint, then finish: @escaping () -> Void) {
        withAnimation(Self.landingMotion, completionCriteria: .removed) {
            pointer.landing = point
            pointer.isLifted = false
        } completion: {
            finish()
        }
    }

    /// Moves the task at once, while the lifted card is still gliding, so the lanes reflow together with
    /// the glide instead of after it. The real card sits invisible in its slot until the glide ends.
    private func land(_ taskID: String, in lane: Lane, at slot: Int, model: AppModel) {
        let others = otherCards(in: lane, without: taskID, model: model)
        model.settle(taskID)
        withAnimation(Board.motion) {
            model.dragging?.target = nil
            model.dragging?.isLanding = true
            model.moveTaskForDrop(taskID, to: lane, relativeTo: others.indices.contains(slot) ? others[slot].id : nil)
        }
    }

    /// The real card takes the lifted card's place without animating.
    private func finishLanding(_ taskID: String, model: AppModel) {
        guard pointer.task?.id == taskID else { return }
        model.settle(taskID)
        model.endDrag()
        reset()
    }

    private func reset() {
        stopTrackingMouse()
        autoScroll?.cancel()
        pointer.task = nil
        pointer.landing = nil
        pointer.isLifted = false
        NSCursor.pop()
    }

    private func startAutoScroll(model: AppModel) {
        autoScroll?.cancel()
        autoScroll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, pointer.task != nil, pointer.landing == nil else { continue }
                let step = scrollStep(at: axis == .horizontal ? pointer.location.x : pointer.location.y)
                guard step != 0 else { continue }
                scrollBy?(step)
                retarget(model: model)
            }
        }
    }

    private func scrollStep(at position: CGFloat) -> CGFloat {
        let zone = Self.edgeZone
        let depth: CGFloat
        if position < zone {
            depth = -(zone - position) / zone
        } else if position > viewportLength - zone {
            depth = (position - (viewportLength - zone)) / zone
        } else {
            return 0
        }
        return max(-1, min(1, depth)) * Self.maxScrollStep
    }

    private func otherCards(in lane: Lane, without taskID: String?, model: AppModel) -> [TaskItem] {
        let cutoff = model.defaults.choice(SettingKey.doneWindow, default: DoneWindow.month).cutoffMillis
        return model.visibleTasks(in: lane, doneCutoff: cutoff).filter { $0.id != taskID }
    }

    private func itemSpacing(_ model: AppModel) -> CGFloat {
        axis == .vertical ? 4 : model.defaults.choice(SettingKey.density, default: CardDensity.comfortable).spacing
    }

    private func height(of task: TaskItem) -> CGFloat {
        geometry.cards[task.id]?.height ?? (axis == .vertical ? 32 : 64)
    }
}

struct WorkItemDragGesture: ViewModifier {
    let model: AppModel
    let task: TaskItem
    let drag: BoardDrag
    @GestureState private var isPressed = false

    func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Board.space))
                    .updating($isPressed) { _, pressed, _ in pressed = true }
                    .onChanged { drag.update(task, location: $0.location, start: $0.startLocation, model: model) }
                    .onEnded { drag.end(task, at: $0.location, model: model) }
            )
            .onChange(of: isPressed) {
                guard !isPressed else { return }
                Task {
                    await Task.yield()
                    drag.abandon(task, model: model)
                }
            }
    }
}

/// The card that follows the mouse, lifted a little, and settles flat as it lands.
struct LiftedCard: View {
    let model: AppModel
    let pointer: DragPointer

    var body: some View {
        if let task = pointer.task {
            TaskCard(
                task: task,
                kindStyle: model.kindStyle(task.kind),
                labels: model.labels(of: task),
                module: model.module(of: task),
                isSelected: false
            )
            .frame(width: pointer.size.width)
            .shadow(color: .black.opacity(pointer.isLifted ? 0.2 : 0), radius: pointer.isLifted ? 16 : 0,
                    y: pointer.isLifted ? 10 : 0)
            .scaleEffect(pointer.isLifted ? 1.03 : 1)
            .rotationEffect(.degrees(pointer.isLifted ? 1.2 : 0))
            .offset(x: pointer.origin.x, y: pointer.origin.y)
            .allowsHitTesting(false)
            .transition(.identity)
        }
    }
}
