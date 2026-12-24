import SwiftUI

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
        font(.system(size: 14, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.82).padding(.horizontal, 12).frame(minHeight: 40)
            .contentShape(Capsule()).phoneGlass(Capsule())
    }


}

struct DockBar: View {
    @EnvironmentObject var board: MobileBoard

    var body: some View {
        HStack(spacing: 8) {
            tab("Spaces", "square.stack.3d.up") { board.panel = .sidebar }
            tab("Overview", "square.grid.2x2") { board.panel = .overview }
            tab(board.options.list ? "List" : "Kanban",
                board.options.list ? "list.bullet" : "rectangle.split.3x1", selected: true) {
                board.options.list.toggle()
            }
            .accessibilityHint(board.options.list ? "Switch to Kanban" : "Switch to List")
            tab("Search", "magnifyingglass") { board.panel = .search }
        }
        .padding(7)
        .phoneGlass(Capsule(), interactive: false)
        .shadow(color: .black.opacity(0.1), radius: 9, y: 4)
        .padding(.horizontal, 18).padding(.vertical, 9)
        .animation(.easeOut(duration: 0.18), value: board.options.list)
    }

    private func tab(_ title: String, _ icon: String, selected: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(.primary.opacity(selected ? 0.12 : 0), in: Capsule())
            .contentShape(Capsule())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct LabelPill: View {
    let label: TaskLabel
    var selected = false
    var compact = false

    var body: some View {
        let color = Palette.color(label.color)
        HStack(spacing: 5) {
            if selected {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(color)
            } else {
                Circle().fill(color).frame(width: 8, height: 8)
            }
            Text(label.name).lineLimit(1)
        }
        .font(.system(size: compact ? 11 : 13, weight: .medium))
        .padding(.horizontal, compact ? 7 : 11).frame(height: compact ? 21 : 34)
        .background(color.opacity(selected ? 0.2 : 0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(selected ? 0.65 : 0.22)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Drag the grip to the destination or tap it to choose a lane.
struct LaneChooser: View {
    @EnvironmentObject var board: MobileBoard
    let item: TaskItem

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Move to").font(.headline)
                Spacer()
                Tool("Cancel", "xmark") { board.cancelMove() }
            }
            Text(item.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))], spacing: 8) {
                    ForEach(board.lanes, id: \.id) { lane in
                        let current = lane.id == item.laneId
                        let hovered = board.targetLane == lane.id && !current
                        Button { board.finishMove(to: lane) } label: {
                            HStack {
                                StatusIcon(status: lane.status)
                                Text(lane.name).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                Spacer(minLength: 0)
                                if current { Image(systemName: "checkmark") }
                            }
                            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 54)
                            .background(hovered ? Color.accentColor.opacity(0.25) : .primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(hovered ? Color.accentColor : .clear, lineWidth: 2))
                        }
                        .disabled(current)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("phone")) } action: {
                            board.targets[lane.id] = $0
                        }
                    }
                }
            }
            .frame(height: min(300, CGFloat((board.lanes.count + 1) / 2) * 62))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("phone")) } action: { board.dropBounds = $0 }
        }
        .padding(16).backgroundTheme(board.project).clipShape(RoundedRectangle(cornerRadius: 24))
        .phoneGlass(RoundedRectangle(cornerRadius: 24), interactive: false).padding(10)
    }
}

struct MoveGrip: View {
    @EnvironmentObject var board: MobileBoard
    let item: TaskItem
    @GestureState private var active = false

    var body: some View {
        Button { board.moving = item } label: {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                .frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Move \(item.title)").help("Drag or tap to move")
        .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("phone"))
            .updating($active) { _, state, _ in state = true }
            .onChanged { value in
                board.moving = item
                board.targetLane = board.target(at: value.location)?.id
            }
            .onEnded { value in
                if let lane = board.target(at: value.location) { board.finishMove(to: lane) }
                else { board.cancelMove() }
            })
        .onChange(of: active) { _, dragging in
            if !dragging && board.moving?.id == item.id { board.cancelMove() }
        }
    }
}
