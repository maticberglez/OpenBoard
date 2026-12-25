import SwiftUI

@main
struct OpenBoardMobile: App {
    var body: some Scene {
        #if os(macOS)
        Window("OpenBoard · iPhone preview", id: "phone") {
            let narrow = ProcessInfo.processInfo.environment["MOBILE_NARROW"] == "1"
            Phone().frame(width: narrow ? 320 : 393, height: narrow ? 650 : 800)
        }
        .windowResizability(.contentSize)
        #else
        WindowGroup { PairedPhone() }
        #endif
    }
}

struct Phone: View {
    @StateObject private var board = MobileBoard()
    @AppStorage("mobileAppearance") private var appearance = "System"
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var system

    var body: some View {
        surface
            .defaultAppStorage(board.defaults)
            .environmentObject(board)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let path = board.previewPath, let profile = SyncProfile.preview {
                    SyncBadge(profile: profile, path: path, publisher: false,
                              defaults: board.defaults, spaces: { board.projects.map(\.id) },
                              active: phase == .active, ready: {
                                  if case .general = board.panel { return true }
                                  return board.panel == nil && board.moving == nil
                              },
                              received: {
                                  withTransaction(\.animateTaskChanges, board.project != nil && board.moving == nil) {
                                      board.reloadPreview()
                                  }
                              })
                }
            }
            .tint(.primary)
            .environment(\.colorScheme, board.previewScheme ?? (appearance == "System" ? system : appearance == "Dark" ? .dark : .light))
            .onChange(of: phase) { _, value in
                if value == .active { board.refreshReminders() }
            }
            .onAppear {
                board.load()
                board.refreshReminders()
                #if os(macOS)
                if ProcessInfo.processInfo.environment["MOBILE_CHECK"] == "1" { snapshot(board) }
                #endif
            }
    }

    @ViewBuilder private func page(_ tab: MainTab) -> some View {
        switch tab {
        case .board:
            VStack(spacing: 0) {
                Header()
                Lanes().id(board.project?.id)
                    .padding(.bottom, 10)
                    .animation(.smooth, value: board.options.list)
                    .animation(Board.motion, value: board.pins.map(\.id))
            }
        case .spaces: PanelView(panel: .sidebar)
        case .overview: PanelView(panel: .overview)
        case .search: PanelView(panel: .search)
        }
    }

    #if os(iOS)
    private func spacePage(_ tab: MainTab) -> some View {
        page(tab)
            .background { SpaceBackdrop(theme: SpaceTheme(board.project)).ignoresSafeArea() }
            .boardSurface()
    }
    #endif

    private var surface: some View {
        ZStack {
            #if os(iOS)
            TabView(selection: Binding(get: { board.tab }, set: board.activate)) {
                Tab("Spaces", systemImage: "square.stack.3d.up", value: MainTab.spaces) {
                    page(.spaces).boardSurface()
                }
                Tab("Overview", systemImage: "square.grid.2x2", value: MainTab.overview) {
                    spacePage(.overview)
                }
                Tab(board.options.list ? "List" : "Kanban",
                    systemImage: board.options.list ? "list.bullet" : "rectangle.split.3x1", value: MainTab.board) {
                    spacePage(.board)
                }
                Tab("Search", systemImage: "magnifyingglass", value: MainTab.search, role: .search) {
                    page(.search).boardSurface()
                }
            }
            .tabViewStyle(.tabBarOnly)
            #else
            VStack(spacing: 0) {
                page(board.tab)
                DockBar()
            }
            .background {
                if board.tab == .board || board.tab == .overview {
                    SpaceBackdrop(theme: SpaceTheme(board.project)).ignoresSafeArea()
                }
            }
            .boardSurface()
            .disabled(board.panel != nil)
            #endif
            if let moving = board.moving, !board.choosingLane, !board.nearLanes,
               let source = board.liftFrame, !source.isEmpty {
                LiftedTask(item: moving, drag: board.drag, source: source)
                    .transition(.identity)
                    .allowsHitTesting(false)
            }
            if let moving = board.moving, board.presentingTargets {
                if board.choosingLane {
                    Color.black.opacity(0.23).ignoresSafeArea().onTapGesture { board.cancelMove() }
                }
                LaneChooser(item: moving).frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                if board.nearLanes, let destination = board.hoverDestination {
                    DragPreview(drag: board.drag, top: board.dropBounds.minY, destination: destination)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            #if os(macOS)
            if let panel = board.panel {
                PanelView(panel: panel).id(panel.id)
                    .onDisappear(perform: board.panelDismissed)
                    .transition(.move(edge: .bottom))
            }
            #endif
        }
        .animation(.smooth(duration: 0.18), value: board.presentingTargets)
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in board.refreshReminders() }
        .sensoryFeedback(.impact(weight: .light), trigger: board.moving?.id)
        .sensoryFeedback(.selection, trigger: board.targetLane) { _, lane in lane != nil }
        .sensoryFeedback(.selection, trigger: board.drop) { _, drop in drop != nil }
        #endif
        #if os(iOS)
        .sheet(item: $board.panel, onDismiss: board.panelDismissed) { panel in
            PanelView(panel: panel)
                .presentationDragIndicator(.visible)
                .presentationBackground(.clear)
                .tint(.primary)
                .buttonStyle(PhonePress())
                .environmentObject(board)
        }
        #else
        .animation(.smooth(duration: 0.32), value: board.panel?.id)
        #endif
        .font(.phoneBody)
        .buttonStyle(PhonePress())
        .alert("OpenBoard", isPresented: Binding(get: { board.error != nil }, set: { if !$0 { board.error = nil } })) {
            Button("OK") { board.error = nil }
        } message: { Text(board.error ?? "") }
    }
}

extension View {
    func boardSurface() -> some View {
        modifier(BoardSurface())
    }

    func tile(_ radius: CGFloat = 12) -> some View {
        background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.05)).allowsHitTesting(false))
    }
}

private struct BoardSurface: ViewModifier {
    @Environment(\.colorScheme) var scheme
    func body(content: Content) -> some View {
        content.background(Color(white: scheme == .dark ? 0.118 : 0.965).ignoresSafeArea())
    }
}

struct SpaceBackdrop: View {
    let theme: SpaceTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Keep the Mac sidebar texture, using only the primary hue around the lanes.
        let single = SpaceTheme(colors: [theme.stops[0]], mode: .auto,
                                intensity: theme.intensity, grain: theme.grain)
        ZStack {
            ThemeBackground(theme: single, progress: 0)
                .id(single.stops.first)
                .transition(.opacity)
        }
        .opacity(min(theme.intensity * 1.2, scheme == .dark ? 0.9 : 0.74))
        .animation(reduceMotion ? nil : .smooth(duration: 0.42), value: single)
    }
}

private struct LaneSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.background(Color(white: scheme == .dark ? 0.145 : 0.94), in: RoundedRectangle(cornerRadius: 12))
    }
}

extension View {
    func laneSurface() -> some View { modifier(LaneSurface()) }
}

extension SpaceTheme {
    static func selectionTint(_ project: Project?) -> Color {
        accent(of: project).opacity(0.18 + 0.22 * SpaceTheme(project).intensity)
    }
}

struct SpaceSwitcher: View {
    @EnvironmentObject var board: MobileBoard
    var prominent = false
    var body: some View {
        Menu {
            ForEach(board.projects, id: \.id) { space in
                Button { board.select(space) } label: {
                    if space.id == board.project?.id {
                        Label(space.name, systemImage: "checkmark")
                    } else if ProjectIcons.isEmoji(space.icon) {
                        Text("\(space.icon)  \(space.name)")
                    } else {
                        Label(space.name, systemImage: space.icon.isEmpty ? "folder" : space.icon)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                ProjectTile(icon: board.project?.icon ?? "", size: 30)
                Text(board.project?.name ?? "OpenBoard")
                    .font(.phoneTitle)
                    .multilineTextAlignment(.leading).lineLimit(prominent ? 2 : 1)
                Image(systemName: "chevron.down").font(.subheadline.bold()).foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.menuIndicator(.hidden).accessibilityHint("Switch space")
    }
}

struct Tool: View {
    let name: String
    let icon: String
    let action: () -> Void

    init(_ name: String, _ icon: String, action: @escaping () -> Void) {
        self.name = name
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium))
                .frame(width: 42, height: 42).phoneGlass(Circle()).background(.background, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(name).help(name)
    }
}

struct Header: View {
    @EnvironmentObject var board: MobileBoard
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SpaceSwitcher()
                Spacer(minLength: 4)
                Tool("New task", "plus") { board.newTask() }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height),
                      let index = board.projects.firstIndex(where: { $0.id == board.project?.id }) else { return }
                let next = index + (value.translation.width < 0 ? 1 : -1)
                if board.projects.indices.contains(next) { withAnimation { board.select(board.projects[next]) } }
            })
            HStack(spacing: 10) {
                Button { board.panel = .lanes } label: {
                    Label("Lanes", systemImage: "rectangle.split.3x1").actionPill()
                }
                Spacer(minLength: 0)
                Menu {
                    Picker("Sort", selection: $board.options.sort) {
                        ForEach(TaskSort.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down").actionPill()
                        .background(.primary.opacity(board.options.sort == .manual ? 0 : 0.12), in: Capsule())
                }
                Menu {
                    Toggle("Hide completed", isOn: $board.options.hideDone)
                    Menu("Priority", systemImage: "cellularbars") {
                        Button("All priorities") { board.options.priorities = [] }
                        ForEach(Priority.all, id: \.self) { priority in
                            filterToggle(priority.title, priority.symbol, \.priorities, priority)
                        }
                    }
                    Picker("Due date", selection: $board.options.due) {
                        ForEach(DueFilter.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }.pickerStyle(.menu)
                    Menu("Type", systemImage: "checkmark.square") {
                        Button("All types") { board.options.kinds = [] }
                        ForEach(board.types, id: \.id) { type in
                            filterToggle(type.name, type.symbol, \.kinds, type.kind)
                        }
                    }
                    Menu("Label", systemImage: "tag") {
                        Button("All labels") { board.options.labels = [] }
                        ForEach(board.labels, id: \.id) { label in
                            filterToggle(label.name, "tag", \.labels, label.id)
                        }
                    }
                    Menu("Module", systemImage: "shippingbox") {
                        Button("All modules") { board.options.modules = [] }
                        ForEach(board.modules, id: \.id) { module in
                            filterToggle(module.name, "shippingbox", \.modules, module.id)
                        }
                    }
                    Button("Reset filters", systemImage: "arrow.counterclockwise") { board.resetFilters() }
                } label: {
                    Label("Filter", systemImage: board.options.filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                        .actionPill()
                }
            }.font(.system(size: 14, weight: .medium)).menuIndicator(.hidden).padding(.horizontal, 12)
            if board.options.filtered {
                ActiveFilters().padding(.top, 5)
            }
        }.padding(.bottom, 10)
    }

    private func filterToggle<Value: Equatable>(_ name: String, _ symbol: String,
                                               _ key: WritableKeyPath<BoardOptions, [Value]>, _ value: Value) -> some View {
        Toggle(isOn: Binding(
            get: { board.options[keyPath: key].contains(value) },
            set: { selected in
                if selected != board.options[keyPath: key].contains(value) {
                    board.filter(by: key, value: value)
                }
            }
        )) {
            Label(name, systemImage: symbol)
        }
        #if os(iOS)
        .menuActionDismissBehavior(.disabled)
        #endif
    }
}

private struct ActiveFilters: View {
    @EnvironmentObject var board: MobileBoard

    var body: some View {
        let options = board.options
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(options.modules, id: \.self) { id in
                    chip("Module", board.modules.first { $0.id == id }?.name ?? "Module", "shippingbox") {
                        board.filter(by: \.modules, value: id)
                    }
                }
                ForEach(options.labels, id: \.self) { id in
                    chip("Label", board.labels.first { $0.id == id }?.name ?? "Label", "tag") {
                        board.filter(by: \.labels, value: id)
                    }
                }
                ForEach(options.kinds, id: \.self) { kind in
                    let type = board.types.first { $0.kind == kind }
                    chip("Type", type?.name ?? "Task type", type?.symbol ?? "checkmark.square") {
                        board.filter(by: \.kinds, value: kind)
                    }
                }
                ForEach(options.priorities, id: \.self) { priority in
                    chip("Priority", priority.title, priority.symbol) { board.filter(by: \.priorities, value: priority) }
                }
                if options.due != .any {
                    chip("Due date", options.due.title, options.due.symbol) { board.options.due = .any }
                }
                if options.hideDone {
                    chip("Status", "Hide completed", "eye.slash") { board.options.hideDone = false }
                }
                let count = board.tasks.filter(options.matches).count
                Text(count == 1 ? "1 task" : "\(count) tasks")
                    .font(.subheadline).foregroundStyle(.secondary)
            }.padding(.horizontal, 12)
        }.scrollIndicators(.hidden)
    }

    private func chip(_ category: String, _ name: String, _ icon: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                Text(category).foregroundStyle(.secondary)
                Text(name)
                Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 12).frame(minHeight: 34)
            .phoneGlass(Capsule()).background(.background, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Remove \(category) filter, \(name)")
    }
}

private struct CardFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, current in current }
    }
}

// Keep transient layout changes local when List replaces the horizontal scroll view.
private struct KanbanPosition: ViewModifier {
    @EnvironmentObject var board: MobileBoard
    @ViewState private var position = ScrollPosition(idType: String.self)

    func body(content: Content) -> some View {
        let lanes = board.visibleLanes
        let selected = lanes.first { $0.id == board.options.lane }?.id ?? lanes.first?.id
        content
            .scrollPosition($position, anchor: .leading)
            .onChange(of: selected, initial: true) { _, lane in
                guard let lane, position.viewID(type: String.self) != lane else { return }
                position.scrollTo(id: lane, anchor: .leading)
            }
            .onChange(of: position.viewID(type: String.self)) { _, lane in
                guard position.isPositionedByUser, !board.options.list,
                      let lane, lane != board.options.lane,
                      board.visibleLanes.contains(where: { $0.id == lane }) else { return }
                board.options.lane = lane
            }
    }
}

// Keep the recognizer mounted as its card scrolls offscreen. The lifted
// overlay stays in window coordinates while the insertion slots move below it.
private struct DragScroll: ViewModifier {
    @EnvironmentObject private var board: MobileBoard
    let lane: String?
    @ViewState private var position = ScrollPosition(edge: .top)
    @ViewState private var bounds = CGRect.zero
    @ViewState private var metrics = Metrics()

    private final class Metrics {
        var offset: CGFloat = 0
        var limit: CGFloat = 0
    }

    func body(content: Content) -> some View {
        let moving = board.moving
        let active = moving != nil && !board.choosingLane && (lane == nil || moving?.laneId == lane)
        content
            .scrollPosition($position)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bounds = $0 }
            .onScrollGeometryChange(for: CGPoint.self) { geometry in
                CGPoint(x: geometry.contentOffset.y + geometry.contentInsets.top,
                        y: geometry.contentSize.height + geometry.contentInsets.top
                           + geometry.contentInsets.bottom - geometry.containerSize.height)
            } action: { _, value in
                metrics.offset = value.x
                metrics.limit = max(0, value.y)
            }
            .task(id: active ? moving?.id : nil) {
                guard active else { return }
                var last = ProcessInfo.processInfo.systemUptime
                var offset = metrics.offset
                var hasMoved = false
                while !Task.isCancelled, board.presentingTargets, let point = board.drag.point {
                    let now = ProcessInfo.processInfo.systemUptime
                    let seconds = min(0.05, now - last)
                    last = now
                    hasMoved = hasMoved || abs(point.y - board.drag.start.y) > 5
                    if hasMoved, !board.nearLanes, point.x >= bounds.minX, point.x <= bounds.maxX {
                        let bottom = board.dropBounds.isEmpty ? bounds.maxY : min(bounds.maxY, board.dropBounds.minY - 10)
                        let top = bounds.minY
                        let band = max(1, min(68, (bottom - top) / 3))
                        let down = max(0, 1 - (bottom - point.y) / band)
                        let up = max(0, 1 - (point.y - top) / band)
                        let speed = max(-1, min(1, down - up)) * 580
                        let next = min(metrics.limit, max(0, offset + speed * seconds))
                        if next != offset {
                            offset = next
                            position.scrollTo(y: next)
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
    }
}

struct Lanes: View {
    @EnvironmentObject var board: MobileBoard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geo in
            if board.options.list {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(board.visibleLanes, id: \.id) { lane in
                            listLane(lane)
                        }
                        archive
                    }.padding(.horizontal, 6).padding(.bottom, 8)
                }.modifier(DragScroll(lane: nil))
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(board.visibleLanes, id: \.id) { lane in
                            VStack(spacing: 0) {
                                heading(lane)
                                ScrollView {
                                    VStack(spacing: MobileBoard.cardGap) {
                                        cards(lane)
                                        if lane.status == .done { archive }
                                    }.padding(.horizontal, 8).padding(.bottom, 12)
                                }.modifier(DragScroll(lane: lane.id))
                            }
                            .frame(width: min(460, geo.size.width * 0.91), height: geo.size.height)
                            .laneSurface()
                            .dropDestination(for: String.self) { ids, _ in
                                guard let id = ids.first else { return false }
                                return board.move(id, to: lane)
                            }
                            .id(lane.id)
                        }
                    }.scrollTargetLayout()
                }
                .contentMargins(.horizontal, 6, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .modifier(KanbanPosition())
                .scrollIndicators(.hidden, axes: .horizontal)
            }
        }
        .modifier(TaskCardMotion())
        .onPreferenceChange(CardFrames.self) {
            board.cardFrames = $0
            board.updateHover()
        }
    }

    private func listLane(_ lane: Lane) -> some View {
        let adjustment = board.listAdjustment(lane)
        let active = board.drop?.listLane == lane.id && board.moving?.laneId != lane.id
        let motion = reduceMotion || board.moving == nil ? nil : Board.motion
        return VStack(spacing: 0) {
            heading(lane).offset(y: adjustment.offset)
                .animation(motion, value: adjustment.offset)
            cards(lane)
        }
        .background {
            Color.clear.laneSurface()
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(active ? 0.32 : 0), lineWidth: 2))
                .padding(.bottom, -adjustment.growth)
                .offset(y: adjustment.offset)
                .animation(motion, value: board.drop)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { board.listFrames[lane.id] = $0 }
        .onDisappear { board.listFrames[lane.id] = nil }
    }

    private var archive: some View {
        Button { board.panel = .archive } label: {
            HStack(spacing: 10) {
                Image(systemName: "archivebox")
                Text("Archived tasks").font(.phoneBody.weight(.medium))
                Spacer(minLength: 4)
                Text(board.archived.count, format: .number).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.secondary).padding(.horizontal, 12).frame(minHeight: 48)
            .contentShape(Rectangle())
        }.padding(.vertical, 4)
    }

    private func heading(_ lane: Lane) -> some View {
        HStack(spacing: 7) {
            StatusIcon(status: lane.status)
            Text(lane.name).fontWeight(.semibold).lineLimit(1)
            Text("\(board.cards(lane).count)").font(.subheadline.bold()).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3).background(.primary.opacity(0.08), in: Capsule())
            Spacer()
            Tool("Add to \(lane.name)", "plus") { board.newTask(lane) }
        }.font(.phoneBody).padding(.leading, 14).padding(.trailing, 9).frame(minHeight: 58)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            return board.move(id, to: lane)
        }
    }

    private func cards(_ lane: Lane) -> some View {
        ForEach(board.cards(lane), id: \.id) { item in
            MobileCard(item: item, lane: lane)
                .zIndex(board.moving?.id == item.id ? 1 : 0)
                // A reveal mask at the original row clips displaced neighbours on iOS.
                .transition(.scale(scale: 0.95, anchor: .top).combined(with: .opacity))
        }
    }
}

struct TaskFace: View {
    @EnvironmentObject var board: MobileBoard
    @AppStorage("showCardDetails") private var showDetails = true
    let item: TaskItem
    var lifted = false

    var body: some View {
        if board.options.list && !lifted {
            face.overlay(alignment: .top) { Divider() }
        } else {
            face.phoneGlass(RoundedRectangle(cornerRadius: 8, style: .continuous), interactive: false)
        }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 8) {
                if let type = board.types.first(where: { $0.kind == item.kind }) {
                    KindIcon(style: type.style, size: 23)
                }
                Text(item.title).font(.phoneBody.weight(.medium))
                    .foregroundStyle(item.status == .done ? .secondary : .primary)
                    .multilineTextAlignment(.leading).lineLimit(4)
                Spacer(minLength: 0)
                if board.pins.contains(where: { $0.itemId == item.id }) {
                    Image(systemName: "pin.fill").foregroundStyle(.secondary).font(.subheadline)
                }
            }
            if showDetails && (item.priority != .noPriority || !item.labelIds.isEmpty || item.moduleId != nil || item.dueDate != nil) {
                FlowLayout(spacing: 8) {
                    if item.priority != .noPriority { PhoneChip(priority: true) { PriorityIcon(priority: item.priority).scaleEffect(1.2) } }
                    ForEach(board.labels.filter { item.labelIds.contains($0.id) }, id: \.id) { LabelPill(label: $0) }
                    if let module = board.modules.first(where: { $0.id == item.moduleId }) {
                        PhoneChip { Image(systemName: "shippingbox"); Text(module.name) }.foregroundStyle(.secondary)
                    }
                    if let due = item.dueDate {
                        PhoneChip { Image(systemName: "calendar"); Text(Day.label(for: due)) }
                            .foregroundStyle(item.status != .done && Day.isOverdue(due) ? Color.red : Color.secondary)
                    }
                }
            }
        }.padding(14).padding(.trailing, 38).contentShape(Rectangle())
    }
}

struct MobileCard: View {
    @EnvironmentObject var board: MobileBoard
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let item: TaskItem
    let lane: Lane

    var body: some View {
        let shift = board.shift(for: item)
        let lifted = board.moving?.id == item.id && board.drag.point != nil
        TaskFace(item: item)
        .opacity(lifted ? 0 : 1)
        .animation(nil, value: lifted)
        .contentShape(Rectangle())
        .modifier(CardDrag(item: item))
        .accessibilityHint("Hold and drag to reorder")
        .overlay(alignment: .topTrailing) {
            MoveGrip(item: item)
                .opacity(lifted ? 0.02 : 1)
                .animation(nil, value: lifted)
                #if os(iOS)
                .contextMenu { actions }
                #endif
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            return board.move(id, to: lane, before: item.id)
        }
        .background {
            if lifted, !board.nearLanes, let source = board.cardFrames[item.id] {
                let slot = RoundedRectangle(cornerRadius: 8, style: .continuous)
                slot.fill(.primary.opacity(0.045))
                    .overlay(slot.strokeBorder(.secondary.opacity(0.75),
                                               style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .offset(y: board.slotOffset(source, board.drop))
                    .animation(reduceMotion ? nil : Board.motion, value: board.drop)
                    .allowsHitTesting(false)
            }
        }
        .offset(y: shift)
        .animation(reduceMotion || board.moving == nil ? nil : Board.motion, value: shift)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: CardFrames.self, value: [item.id: proxy.frame(in: .global)])
            }
        }
        #if os(macOS)
        .contextMenu { actions }
        #endif
    }

    @ViewBuilder private var actions: some View {
        Menu("Move to", systemImage: "arrow.right.square") {
            ForEach(board.lanes, id: \.id) { lane in
                Button(lane.name, systemImage: lane.status.symbol) { _ = board.move(item.id, to: lane) }
            }
        }
        Menu("Priority", systemImage: "cellularbars") {
            ForEach(Priority.all, id: \.self) { priority in
                Button(priority.title, systemImage: priority.symbol) {
                    var updated = item
                    updated.priority = priority
                    board.change { _ = try $0.updateTask(task: updated) }
                }
            }
        }
        Button(board.pins.contains { $0.itemId == item.id } ? "Unpin" : "Pin", systemImage: "pin") { board.togglePin(item) }
        Button("Archive", systemImage: "archivebox") { board.change({ _ = try $0.archiveTask(id: item.id) }, refresh: .animated) }
        Button("Move to Trash", systemImage: "trash", role: .destructive) { board.change({ try $0.moveToTrash(kind: .task, id: item.id) }, refresh: .animated) }
    }
}

#if os(iOS)
import AVFoundation
import VisionKit

private struct PairedPhone: View {
    @ViewState private var connected = SyncProfile.dedicated || SyncProfile.paired
    @ViewState private var scanning = false
    @ViewState private var connecting = false
    @ViewState private var message: String?

    var body: some View {
        if connected {
            Phone()
        } else {
            VStack(spacing: 20) {
                Image(systemName: "macbook.and.iphone").font(.system(size: 48, weight: .medium))
                Text("Connect to OpenBoard").font(.title2.bold())
                Text("On your Mac, open OpenBoard → Settings → General → Pair iPhone.")
                    .foregroundStyle(.secondary)
                if connecting {
                    ProgressView("Downloading your encrypted boards…")
                } else {
                    Button("Scan QR code", systemImage: "qrcode.viewfinder") {
                        Task {
                            message = nil
                            guard await AVCaptureDevice.requestAccess(for: .video) else {
                                message = "Allow camera access for OpenBoard in iPhone Settings, then try again."
                                return
                            }
                            guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
                                message = "Camera scanning is unavailable. Close other camera apps and try again."
                                return
                            }
                            scanning = true
                        }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            }
            .padding(32).multilineTextAlignment(.center)
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    PairScanner { value in
                        scanning = false
                        guard let value else { message = "Unable to start the camera. Try again."; return }
                        connecting = true
                        Task {
                            defer { connecting = false }
                            do {
                                try await SyncProfile.connect(value)
                                connected = true
                            } catch {
                                message = "Couldn’t connect. Check your internet connection and scan the code from your Mac again."
                            }
                        }
                    }
                    .navigationTitle("Scan QR code").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Cancel") { scanning = false } }
                }
            }
        }
    }
}

private struct PairScanner: UIViewControllerRepresentable {
    let finish: (String?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                               recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        let coordinator = context.coordinator
        guard !coordinator.started else { return }
        coordinator.started = true
        Task { @MainActor in
            do { try scanner.startScanning() }
            catch { coordinator.finish(nil) }
        }
    }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
        scanner.delegate = nil
    }
    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var started = false
        let finish: (String?) -> Void
        init(_ finish: @escaping (String?) -> Void) { self.finish = finish }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in items {
                guard let payload = barcode.payloadStringValue, payload.hasPrefix("OB2:") else { continue }
                scanner.delegate = nil
                scanner.stopScanning()
                finish(payload)
                return
            }
        }
    }
}
#endif
