import SwiftUI

@main
struct OpenBoardMobile: App {
    var body: some Scene {
        #if os(macOS)
        Window("OpenBoard · iPhone preview", id: "phone") {
            Phone().frame(width: 393, height: 800)
        }
        .windowResizability(.contentSize)
        #else
        WindowGroup { Phone() }
        #endif
    }
}

struct Phone: View {
    @StateObject private var board = MobileBoard()
    @AppStorage("mobileAppearance") private var appearance = "System"
    @Environment(\.colorScheme) private var system

    var body: some View {
        surface
            .environmentObject(board)
            .environment(\.colorScheme, board.previewScheme ?? (appearance == "System" ? system : appearance == "Dark" ? .dark : .light))
            .onAppear {
                board.load()
                #if os(macOS)
                if ProcessInfo.processInfo.environment["MOBILE_CHECK"] == "1" { snapshot(board) }
                #endif
            }
    }

    private var surface: some View {
        ZStack {
            ThemeBackground(theme: SpaceTheme(board.project), progress: 0).ignoresSafeArea()
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Header()
                    Divider()
                    Lanes().id(board.project?.id)
                }
                .backgroundTheme(board.project)
                .clipShape(RoundedRectangle(cornerRadius: 19))
                .padding([.top, .horizontal], 7)
                Spaces()
            }
            .disabled(board.panel != nil)
            if let panel = board.panel {
                Color.black.opacity(0.23).ignoresSafeArea().onTapGesture {
                    switch panel {
                    case .task, .create, .settings, .newProject: break
                    default: board.panel = nil
                    }
                }
                PanelView(panel: panel).id(panel.id)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: board.panel?.id)
        .buttonStyle(.plain)
        .alert("OpenBoard", isPresented: Binding(get: { board.error != nil }, set: { if !$0 { board.error = nil } })) {
            Button("OK") { board.error = nil }
        } message: { Text(board.error ?? "") }
    }
}

private struct PageSurface: ViewModifier {
    let project: Project?
    @Environment(\.colorScheme) var scheme

    func body(content: Content) -> some View {
        content.background {
            Color(white: scheme == .dark ? 0.115 : 0.995)
            ThemeBackground(theme: SpaceTheme(project), progress: 0, isWash: true)
        }
    }

}

extension View {
    func backgroundTheme(_ project: Project?) -> some View {
        modifier(PageSurface(project: project))
    }

    func tile(_ radius: CGFloat = 12) -> some View {
        background(.background.opacity(0.86), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.05)))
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
            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                .frame(width: 42, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(name).help(name)
    }
}

struct Spaces: View {
    @EnvironmentObject var board: MobileBoard
    var body: some View {
        HStack(spacing: 0) {
            Tool("Spaces", "list.bullet") { board.panel = .sidebar }
            ScrollViewReader { reader in
                GeometryReader { geo in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(board.projects, id: \.id) { project in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.22)) { board.select(project) }
                                } label: {
                                    Group {
                                        if board.project?.id == project.id {
                                            ProjectGlyph(icon: project.icon.isEmpty ? "folder" : project.icon, size: 18)
                                        } else {
                                            Circle().fill(.primary.opacity(0.35)).frame(width: 7, height: 7)
                                        }
                                    }.frame(width: 40, height: 48).contentShape(Rectangle())
                                }.help(project.name).accessibilityLabel(project.name).id(project.id)
                            }
                        }.frame(minWidth: geo.size.width)
                    }.scrollIndicators(.hidden)
                }.frame(height: 48)
                .onChange(of: board.project?.id, initial: true) { _, id in
                    if let id { reader.scrollTo(id, anchor: .center) }
                }
            }
            Tool("New space", "plus") { board.panel = .newProject }
        }
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 28).onEnded { value in
            guard let index = board.projects.firstIndex(where: { $0.id == board.project?.id }) else { return }
            let next = index + (value.translation.width < 0 ? 1 : -1)
            if board.projects.indices.contains(next) { withAnimation { board.select(board.projects[next]) } }
        })
    }
}

struct Header: View {
    @EnvironmentObject var board: MobileBoard
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { board.panel = .sidebar } label: {
                    HStack(spacing: 8) {
                        ProjectTile(icon: board.project?.icon ?? "", size: 27)
                        Text(board.project?.name ?? "OpenBoard").font(.system(size: 19, weight: .bold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                    }.frame(height: 44)
                }
                Spacer()
                Tool("Search", "magnifyingglass") { board.panel = .search }
                Tool("New task", "plus") { board.newTask() }
                    .background(.primary.opacity(0.07), in: Circle().inset(by: 4))
            }
            HStack(spacing: 0) {
                Menu {
                    Button("Kanban") { board.options.list = false }
                    Button("List") { board.options.list = true }
                    Divider()
                    Button("Manage lanes") { board.panel = .lanes }
                    Button("Archived tasks") { board.panel = .archive }
                } label: {
                    Label(board.options.list ? "List" : "Kanban", systemImage: board.options.list ? "list.bullet" : "rectangle.split.3x1")
                        .frame(height: 40)
                }
                Spacer()
                Menu {
                    Picker("Sort", selection: $board.options.sort) {
                        ForEach(TaskSort.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down").frame(height: 40)
                        .foregroundStyle(board.options.sort == .manual ? Color.primary : Color.accentColor)
                }
                Spacer().frame(width: 20)
                Menu {
                    Toggle("Hide completed", isOn: $board.options.hideDone)
                    Picker("Priority", selection: $board.options.priority) {
                        Text("All priorities").tag(Priority?.none)
                        ForEach(Priority.all, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }.pickerStyle(.menu)
                    Picker("Due date", selection: $board.options.due) {
                        ForEach(DueFilter.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu)
                    Picker("Type", selection: $board.options.kind) {
                        Text("All types").tag(TaskKind?.none)
                        ForEach(board.types, id: \.id) { Text($0.name).tag(Optional($0.kind)) }
                    }.pickerStyle(.menu)
                    Picker("Label", selection: $board.options.label) {
                        Text("All labels").tag(String?.none)
                        ForEach(board.labels, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                    }.pickerStyle(.menu)
                    Picker("Module", selection: $board.options.module) {
                        Text("All modules").tag(String?.none)
                        ForEach(board.modules, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                    }.pickerStyle(.menu)
                    Button("Reset filters") { board.resetFilters() }
                } label: {
                    Label("Filter", systemImage: board.options.filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                        .frame(height: 40)
                }
            }.font(.system(size: 14, weight: .medium)).menuIndicator(.hidden)
            if board.options.filtered {
                Button("Clear filters · \(board.tasks.filter(board.options.matches).count) tasks") { board.resetFilters() }
                    .font(.subheadline).padding(.bottom, 8)
            }
        }.padding(.horizontal, 16).padding(.top, 6)
    }
}

struct Lanes: View {
    @EnvironmentObject var board: MobileBoard
    var body: some View {
        GeometryReader { geo in
            if board.options.list {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(board.visibleLanes, id: \.id) { lane in
                            VStack(spacing: 0) {
                                heading(lane)
                                cards(lane)
                            }.tile()
                        }
                        archive
                    }.padding(12)
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(board.visibleLanes, id: \.id) { lane in
                            VStack(spacing: 0) {
                                heading(lane)
                                ScrollView {
                                    LazyVStack(spacing: 9) {
                                        cards(lane)
                                        Button { board.newTask(lane) } label: {
                                            Label("New task", systemImage: "plus")
                                                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                        }.foregroundStyle(.secondary)
                                        if lane.status == .done { archive }
                                    }.padding(.horizontal, 9).padding(.bottom, 12)
                                }
                            }
                            .frame(width: min(340, geo.size.width * 0.835), height: max(0, geo.size.height - 24))
                            .background(.primary.opacity(0.048), in: RoundedRectangle(cornerRadius: 15))
                            .dropDestination(for: String.self) { ids, _ in
                                guard let id = ids.first else { return false }
                                return board.move(id, to: lane)
                            }
                            .id(lane.id)
                        }
                    }.scrollTargetLayout()
                }
                .contentMargins(.all, 12, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $board.options.lane, anchor: .leading)
                .scrollIndicators(.hidden)
            }
        }
    }

    private var archive: some View {
        Button("Archived tasks (\(board.archived.count))") { board.panel = .archive }.padding()
    }

    private func heading(_ lane: Lane) -> some View {
        HStack(spacing: 7) {
            StatusIcon(status: lane.status)
            Text(lane.name).fontWeight(.semibold).lineLimit(1)
            Text("\(board.cards(lane).count)").font(.caption.bold()).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3).background(.primary.opacity(0.08), in: Capsule())
            Spacer()
            Tool("Add to \(lane.name)", "plus") { board.newTask(lane) }
            Menu {
                Button("New task") { board.newTask(lane) }
                Button("Manage lanes") { board.panel = .lanes }
            } label: { Image(systemName: "ellipsis").frame(width: 30, height: 44) }.menuIndicator(.hidden)
        }.font(.system(size: 15)).padding(.leading, 14).padding(.trailing, 9).frame(height: 51)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            return board.move(id, to: lane)
        }
    }

    private func cards(_ lane: Lane) -> some View {
        ForEach(board.cards(lane), id: \.id) { item in
            MobileCard(item: item)
                .draggable(item.id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first else { return false }
                    return board.move(id, to: lane, before: item.id)
                }
        }
    }
}

struct MobileCard: View {
    @EnvironmentObject var board: MobileBoard
    @Environment(\.colorScheme) var scheme
    let item: TaskItem

    var body: some View {
        Button { board.panel = .task(item) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    if let type = board.types.first(where: { $0.kind == item.kind }) {
                        KindIcon(style: type.style, size: 19)
                    }
                    Text(item.title).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(item.status == .done ? .secondary : .primary)
                        .multilineTextAlignment(.leading).lineLimit(4)
                    Spacer(minLength: 0)
                    if board.pins.contains(where: { $0.itemId == item.id }) {
                        Image(systemName: "pin.fill").foregroundStyle(.secondary).font(.caption)
                    }
                }
                if item.priority != .noPriority || !item.labelIds.isEmpty || item.moduleId != nil || item.dueDate != nil {
                    FlowLayout(spacing: 5) {
                        if item.priority != .noPriority { Chip { PriorityIcon(priority: item.priority) } }
                        ForEach(board.labels.filter { item.labelIds.contains($0.id) }, id: \.id) { LabelChip(label: $0) }
                        if let module = board.modules.first(where: { $0.id == item.moduleId }) {
                            Chip { Image(systemName: "shippingbox"); Text(module.name) }.foregroundStyle(.secondary)
                        }
                        if let due = item.dueDate { DueChip(dueDate: due, isDone: item.status == .done) }
                    }
                }
            }.padding(12).contentShape(Rectangle())
        }
        .background {
            if board.options.list { Divider().frame(maxHeight: .infinity, alignment: .top) }
            else { RoundedRectangle(cornerRadius: 10).fill(Color(white: scheme == .dark ? 0.235 : 1)) }
        }
        .contextMenu {
            Menu("Move to") {
                ForEach(board.lanes, id: \.id) { lane in
                    Button(lane.name) { _ = board.move(item.id, to: lane) }
                }
            }
            Menu("Priority") {
                ForEach(Priority.all, id: \.self) { priority in
                    Button(priority.title) {
                        var updated = item
                        updated.priority = priority
                        board.change { _ = try $0.updateTask(task: updated) }
                    }
                }
            }
            Button(board.pins.contains { $0.itemId == item.id } ? "Unpin" : "Pin") { board.togglePin(item) }
            Button("Archive") { board.change { _ = try $0.archiveTask(id: item.id) } }
            Button("Move to Trash", role: .destructive) { board.change { try $0.moveToTrash(kind: .task, id: item.id) } }
        }
    }
}
