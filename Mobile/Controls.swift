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
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 5, content: content).lineLimit(1).frame(maxWidth: 182)
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 9).frame(minHeight: 28)
            .overlay(Capsule().strokeBorder(.primary.opacity(0.16)))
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = Palette.color(label.color)
        let active = selected != false
        let editing = selected != nil
        HStack(spacing: 5) {
            Circle()
                .fill(active ? color : .clear)
                .overlay(Circle().strokeBorder(active ? color : Color.secondary, lineWidth: 1.4))
                .frame(width: editing ? 12 : 8, height: editing ? 12 : 8)
                .accessibilityHidden(true)
            Text(label.name).lineLimit(1).frame(maxWidth: editing ? 208 : 174, alignment: .leading)
        }
        .font(.system(size: editing ? 15 : 14, weight: .medium))
        .padding(.horizontal, 9).frame(minHeight: 30)
        .background(active ? color.opacity(0.19) : Color.primary.opacity(0.045), in: Capsule())
        .overlay(Capsule().strokeBorder(active ? color.opacity(0.55) : Color.primary.opacity(0.16)))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
        .frame(minWidth: 44, minHeight: editing ? 44 : 30).contentShape(Rectangle())
    }
}

// Drag the grip to the destination or tap it to choose a lane.
struct LaneChooser: View {
    @EnvironmentObject var board: MobileBoard
    let item: TaskItem

    var body: some View {
        let dragging = board.drag.point != nil
        let columns = dragging ? min(5, max(1, board.lanes.count)) : 2
        let rows = (board.lanes.count + columns - 1) / columns
        VStack(spacing: 10) {
            if !dragging {
                HStack {
                    Text("Move to").font(.phoneBody.bold())
                    Spacer()
                    Tool("Cancel", "xmark") { board.cancelMove() }
                }
                Text(item.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: columns), spacing: 6) {
                    ForEach(board.lanes, id: \.id) { lane in
                        let current = lane.id == item.laneId
                        let hovered = board.targetLane == lane.id && !current
                        Button { board.finishMove(to: lane) } label: {
                            let layout = dragging ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 8))
                            layout {
                                StatusIcon(status: lane.status)
                                Text(lane.name).font(.system(size: dragging ? 12 : 16, weight: .medium))
                                    .lineLimit(2).minimumScaleFactor(0.8)
                                if !dragging {
                                    Spacer(minLength: 0)
                                    if current { Image(systemName: "checkmark") }
                                }
                            }
                            .padding(.horizontal, dragging ? 2 : 10).frame(maxWidth: .infinity, minHeight: dragging ? 62 : 54)
                            .background(hovered ? Color.primary.opacity(0.25) : .primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hovered ? Color.primary : .clear, lineWidth: 2))
                        }
                        .animation(.snappy(duration: 0.2), value: hovered)
                        .disabled(current)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("phone")) } action: {
                            board.targets[lane.id] = $0
                        }
                    }
                }
            }
            .frame(height: min(300, CGFloat(rows) * (dragging ? 68 : 60) - 6))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("phone")) } action: { board.dropBounds = $0 }
        }
        .padding(dragging ? 8 : 16).boardSurface().clipShape(RoundedRectangle(cornerRadius: 24))
        .phoneGlass(RoundedRectangle(cornerRadius: 24), interactive: false).padding(10)
    }
}

struct MoveGrip: View {
    @EnvironmentObject var board: MobileBoard
    let item: TaskItem
    var body: some View {
        Button { board.choosingLane = true; board.moving = item } label: {
            Image(systemName: "line.3.horizontal").font(.system(size: 20)).foregroundStyle(.secondary)
                .frame(width: 44, height: 48).contentShape(Rectangle())
        }
        .accessibilityLabel("Move \(item.title)").help("Drag or tap to move")
        .modifier(CardDrag(item: item, handle: true))
    }
}

struct CardDrag: ViewModifier {
    let item: TaskItem
    var handle = false
    @EnvironmentObject private var board: MobileBoard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var active = false

    func body(content: Content) -> some View {
        let drag = DragGesture(minimumDistance: 4, coordinateSpace: .named("phone"))
        Group {
            #if os(iOS)
            if !handle {
                // A quick swipe stays with the lane's scroll view.
                content.highPriorityGesture(
                    LongPressGesture(minimumDuration: 0.22, maximumDistance: 9)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("phone")))
                        .updating($active) { value, state, _ in
                            if case .second(true, _) = value { state = true }
                        }
                        .onChanged { value in
                            if case .second(true, let movement?) = value { track(movement) }
                        }
                        .onEnded { value in
                            if case .second(true, let movement?) = value { release(movement) }
                        })
            } else {
                content.highPriorityGesture(immediate(drag))
            }
            #else
            content.highPriorityGesture(immediate(drag))
            #endif
        }
        .onChange(of: active) { _, dragging in
            if !dragging && !board.landing && board.moving?.id == item.id { board.cancelMove() }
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
    let item: TaskItem
    @ObservedObject var drag: DragLocation
    let top: CGFloat

    var body: some View {
        GeometryReader { geo in
            if let point = drag.point {
                let width = min(210, geo.size.width * 0.58)
                Text(item.title).font(.subheadline.bold()).lineLimit(1)
                    .padding(.horizontal, 12).frame(width: width, height: 40)
                    .phoneGlass(Capsule(), interactive: false).background(.background, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .position(x: min(max(point.x, width / 2 + 8), geo.size.width - width / 2 - 8),
                              y: min(point.y - 42, top - 40))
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
    let item: TaskItem
    @ObservedObject var drag: DragLocation
    var body: some View {
        if let point = drag.point {
            TaskFace(item: item)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background, in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "line.3.horizontal").font(.system(size: 20))
                        .frame(width: 44, height: 48)
                }
                .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
                .scaleEffect(1 - min(0.24, max(0, point.y - drag.start.y) / 850))
                .offset(y: point.y - drag.start.y)
                .allowsHitTesting(false)
        }
    }
}
