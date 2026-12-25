import SwiftUI

extension Font {
    static var phoneTitle: Font { .system(.title, weight: .bold) }

    static var phoneBody: Font {
        #if os(iOS)
        .body
        #else
        .system(size: 17)
        #endif
    }
}

struct PhonePress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(.snappy(duration: 0.22), value: configuration.isPressed)
    }
}

struct PhoneChip<Content: View>: View {
    var detail = false
    var priority = false
    var labelColor: Color?
    var editing = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: detail ? 7 : 5, content: content)
            .lineLimit(1).frame(maxWidth: detail ? 238 : 182)
            .font(.system(size: detail ? 16 : 14, weight: .medium))
            .padding(.horizontal, detail ? 12 : 9).frame(height: detail ? 36 : 28)
            .background {
                if priority {
                    let shape = RoundedRectangle(cornerRadius: detail ? 8 : 6, style: .continuous)
                    shape.fill(.primary.opacity(detail ? 0 : 0.06))
                        .overlay(shape.strokeBorder(.primary.opacity(0.16)))
                } else {
                    Capsule().fill(labelColor?.opacity(0.19) ?? Color.primary.opacity(editing ? 0.045 : 0))
                        .overlay(Capsule().strokeBorder(labelColor?.opacity(0.55) ?? Color.primary.opacity(0.16)))
                }
            }
    }
}

extension View {
    @ViewBuilder
    func phoneGlass<S: Shape>(_ shape: S, interactive: Bool = true) -> some View {
        #if os(macOS)
        if ProcessInfo.processInfo.environment["MOBILE_CHECK"] == "1" {
            // AppKit bitmap capture omits system glass.
            background(.background.opacity(0.82), in: shape)
                .overlay(shape.stroke(.primary.opacity(0.09)))
        } else {
            liquidGlass(in: shape, interactive: interactive)
        }
        #else
        liquidGlass(in: shape, interactive: interactive)
        #endif
    }

    func actionPill() -> some View {
        font(.system(size: 16, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.82).padding(.horizontal, 10).frame(minHeight: 44)
            .contentShape(Capsule()).phoneGlass(Capsule()).background(.background, in: Capsule())
    }


}

#if os(macOS)
// The Mac preview has no iPhone tab bar. The device uses a native TabView.
struct DockBar: View {
    @EnvironmentObject var board: MobileBoard

    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                tab(.spaces, "Spaces", "square.stack.3d.up")
                tab(.overview, "Overview", "square.grid.2x2")
                tab(.board, board.options.list ? "List" : "Kanban",
                    board.options.list ? "list.bullet" : "rectangle.split.3x1")
                    .accessibilityHint(board.tab == .board ? (board.options.list ? "Switch to Kanban" : "Switch to List") : "Show board")
            }
            .padding(6)
            .phoneGlass(Capsule(), interactive: false)
            tab(.search, "Search", "magnifyingglass")
                .frame(width: 50).padding(6)
                .phoneGlass(Circle())
        }
        .padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 4)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: board.tab)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: board.options.list)
    }

    private func tab(_ destination: MainTab, _ title: String, _ icon: String) -> some View {
        let selected = board.tab == destination
        return Button { board.activate(destination) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 22, weight: .medium))
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if selected {
                    Capsule().fill(.primary.opacity(0.12)).matchedGeometryEffect(id: "selection", in: selection)
                }
            }
            .contentShape(Capsule())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#endif

struct LabelPill: View {
    let label: TaskLabel
    // Board labels always show their color. Only the editor offers selection.
    var selected: Bool?
    var detail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = Palette.color(label.color)
        let active = selected != false
        let editing = selected != nil
        PhoneChip(detail: detail || editing, labelColor: active ? color : nil, editing: editing) {
            TaskLabelDot(color: active ? color : .secondary.opacity(0.65))
            Text(label.name)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
        .frame(minWidth: editing ? 44 : nil, minHeight: editing ? 48 : nil).contentShape(Rectangle())
    }
}

// Drag the grip to the destination or tap it to choose a lane.
struct LaneChooser: View {
    @EnvironmentObject var board: MobileBoard
    let item: TaskItem

    var body: some View {
        let dragging = !board.choosingLane
        let columns = min(5, max(1, board.lanes.count))
        let rows = (board.lanes.count + columns - 1) / columns
        VStack(spacing: 10) {
            if !dragging {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.phoneBody.weight(.semibold))
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Text("Move to").font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Tool("Cancel", "xmark") { board.cancelMove() }
                }.padding(.leading, 6)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: columns), spacing: 6) {
                    ForEach(board.lanes, id: \.id) { lane in
                        let current = lane.id == item.laneId
                        let hovered = board.targetLane == lane.id && !current
                        Button { board.finishMove(to: lane) } label: {
                            VStack(spacing: 4) {
                                StatusIcon(status: lane.status)
                                Text(lane.name).font(.system(size: columns > 4 ? 12 : 13, weight: hovered ? .bold : .medium))
                                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.78)
                            }
                            .padding(.horizontal, 2).frame(maxWidth: .infinity).frame(height: 62)
                            .contentShape(Rectangle())
                            .background(hovered ? Color.primary.opacity(0.25) : .primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hovered ? Color.primary : .clear, lineWidth: 2))
                        }
                        .animation(.snappy(duration: 0.2), value: hovered)
                        .disabled(current)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            board.targets[lane.id] = $0
                            board.updateHover()
                        }
                    }
                }
            }
            .frame(height: min(300, CGFloat(rows) * 68 - 6))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                board.dropBounds = $0
                board.updateHover()
            }
        }
        .padding(10).boardSurface().clipShape(RoundedRectangle(cornerRadius: 24))
        .phoneGlass(RoundedRectangle(cornerRadius: 24), interactive: false).padding(10)
    }
}

struct MoveGrip: View {
    let item: TaskItem
    var body: some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 20)).foregroundStyle(.secondary)
            .frame(width: 44, height: 48).contentShape(Rectangle())
            .modifier(CardDrag(item: item, handle: true))
            .accessibilityLabel("Move \(item.title)").help("Drag or tap to move")
    }
}

#if os(iOS)
// A single touch surface owns both gestures. Moving before the hold gives
// the enclosing scroll view the pan. A recognized hold rules out a tap.
private struct CardTouch: UIViewRepresentable {
    let board: MobileBoard
    let item: TaskItem
    let reduceMotion: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.3
        hold.allowableMovement = 8
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.require(toFail: hold)
        view.addGestureRecognizer(hold)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.card = self
    }

    @MainActor final class Coordinator: NSObject {
        var card: CardTouch
        init(_ card: CardTouch) { self.card = card }

        @objc func tap() {
            if card.board.moving == nil { card.board.panel = .task(card.item) }
        }

        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            let board = card.board
            let item = card.item
            let point = gesture.location(in: nil)
            switch gesture.state {
            case .began:
                guard board.moving == nil else { return }
                board.track(item, from: point, to: point)
            case .changed where board.moving?.id == item.id:
                board.track(item, from: board.drag.start, to: point)
            case .ended where board.moving?.id == item.id:
                board.release(at: point, reduceMotion: card.reduceMotion)
            case .cancelled, .failed:
                if board.moving?.id == item.id && !board.landing { board.cancelMove() }
            default: break
            }
        }
    }
}
#endif

struct CardDrag: ViewModifier {
    let item: TaskItem
    var handle = false
    @EnvironmentObject private var board: MobileBoard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var active = false

    func body(content: Content) -> some View {
        let drag = DragGesture(minimumDistance: 4, coordinateSpace: .global)
        let button = Button(action: open) { content }
        Group {
            #if os(iOS)
            if !handle {
                content
                    .overlay { CardTouch(board: board, item: item, reduceMotion: reduceMotion) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open() }
            } else {
                button.highPriorityGesture(immediate(drag))
            }
            #else
            button.highPriorityGesture(immediate(drag))
            #endif
        }
        .onChange(of: active) { _, dragging in
            if !dragging && !board.landing && board.moving?.id == item.id { board.cancelMove() }
        }
    }

    private func open() {
        guard board.moving == nil else { return }
        if handle {
            board.choosingLane = true
            board.moving = item
        } else {
            board.panel = .task(item)
        }
    }

    private func immediate(_ drag: DragGesture) -> some Gesture {
        drag.updating($active) { _, state, _ in state = true }
            .onChanged(track).onEnded(release)
    }

    private func track(_ value: DragGesture.Value) {
        board.track(item, from: value.startLocation, to: value.location)
    }

    private func release(_ value: DragGesture.Value) {
        board.release(at: value.location, reduceMotion: reduceMotion)
    }
}

// Keep the drop targets visible under the finger.
struct DragPreview: View {
    @ObservedObject var drag: DragLocation
    let top: CGFloat
    let destination: String

    var body: some View {
        GeometryReader { geo in
            if let point = drag.point {
                let width = min(210, geo.size.width * 0.58)
                let origin = geo.frame(in: .global).origin
                Text("Move to " + destination)
                    .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.14), value: destination)
                    .padding(.horizontal, 12).frame(width: width, height: 40)
                    .phoneGlass(Capsule(), interactive: false).background(.background, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .position(x: min(max(point.x - origin.x, width / 2 + 8), geo.size.width - width / 2 - 8),
                              y: min(point.y - 42, top - 40) - origin.y)
            }
        }
    }
}

// Only the lifted row needs to redraw at finger speed.
final class DragLocation: ObservableObject {
    var start = CGPoint.zero
    @Published var point: CGPoint?
}

struct LiftedTask: View {
    @EnvironmentObject private var board: MobileBoard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: TaskItem
    @ObservedObject var drag: DragLocation
    let source: CGRect

    var body: some View {
        GeometryReader { geo in
            if let point = drag.point {
                let origin = geo.frame(in: .global).origin
                let anchor = UnitPoint(x: (drag.start.x - source.minX) / source.width,
                                       y: (drag.start.y - source.minY) / source.height)
                let tilted = !reduceMotion && !board.landing
                let travel = max(0, point.y - drag.start.y)
                TaskFace(item: item, lifted: true)
                    .frame(width: source.width, height: source.height)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "line.3.horizontal").font(.system(size: 20))
                            .frame(width: 44, height: 48)
                    }
                    .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
                    .rotationEffect(.degrees(tilted ? 1.2 : 0), anchor: anchor)
                    .scaleEffect(tilted ? 1.012 - min(0.42, travel / 650) : 1, anchor: anchor)
                    // Keep translation outside the lift animation so the grab point tracks the finger.
                    .transition(.scale(scale: 0.97, anchor: anchor).animation(reduceMotion ? nil : .spring(duration: 0.18)))
                    .position(x: source.midX - origin.x + point.x - drag.start.x,
                              y: source.midY - origin.y + point.y - drag.start.y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
