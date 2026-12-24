import SwiftUI

struct PanelView: View {
    @EnvironmentObject var board: MobileBoard
    let panel: Panel
    @ViewState private var input = ""
    @ViewState private var color = "indigo"
    @ViewState private var icon = "folder.fill"
    @ViewState private var symbol = "checkmark.square"
    @ViewState private var status = TaskStatus.doing
    @ViewState private var intensity = 75.0
    @ViewState private var grain = 10.0
    @ViewState private var gradient: [String] = []
    @AppStorage("mobileAppearance") private var appearance = "System"

    @AppStorage("showCardDetails") private var showDetails = true
    @FocusState private var searching: Bool

    var body: some View {
        switch panel {
        case .sidebar, .overview, .search:
            page
        default:
            sheet
        }
    }

    private var page: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(.title2.bold())
                Spacer()
                if case .overview = panel, let space = board.project {
                    ProjectTile(icon: space.icon, size: 24)
                    Text(space.name).lineLimit(1).foregroundStyle(.secondary)
                }
            }.frame(minHeight: 44).padding(.horizontal, 16).padding(.top, 6)
            scrollingContent
        }
    }

    private var scrollingContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                content
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }.scrollDismissesKeyboard(.interactively)
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            Capsule().fill(.secondary.opacity(0.4)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity).frame(height: 22).contentShape(Rectangle())
                .gesture(DragGesture().onEnded { if $0.translation.height > 30 { board.panel = nil } })
            #else
            Color.clear.frame(height: 20)
            #endif
            switch panel {
            case .task(let item): TaskEditor(original: item, lane: item.laneId)
            case .create(let lane): TaskEditor(original: nil, lane: lane.id, defaults: board.options)
            default:
                HStack {
                    Text(title).font(.title2.bold())
                    Spacer()
                    Tool("Close", "xmark") { board.panel = nil }
                }.padding(.horizontal, 16)
                scrollingContent
            }
        }
        .backgroundTheme(board.project)
        .font(.phoneBody)
        .onAppear {
            if case .settings = panel, let space = board.project {
                input = space.name
                icon = space.icon
                color = space.color
                intensity = Double(space.themeIntensity)
                grain = Double(space.themeGrain)
                gradient = space.themeColors
            }
        }
    }

    private var title: String {
        switch panel {
        case .sidebar: "Spaces"
        case .general: "General settings"
        case .search: "Search"
        case .archive: "Archived tasks"
        case .trash: "Trash"
        case .overview: "Overview"
        case .settings: "Space settings"
        case .newProject: "New space"
        case .task: "Task"
        case .create: "New task"
        case .types: "Task types"
        case .labels: "Labels"
        case .modules: "Modules"
        case .lanes: "Manage lanes"
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .task, .create: EmptyView()
        case .general:
            VStack(spacing: 16) {
                Picker("Appearance", selection: $appearance) {
                    ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
                }.pickerStyle(.menu)
                Divider()
                Toggle("Show task details on cards", isOn: $showDetails).toggleStyle(.switch)
            }.padding().tile()
        case .sidebar: sidebar
        case .newProject, .settings: spaceForm
        case .overview:
            if let notes = board.project?.notes, !notes.isEmpty { Text(.init(notes)) }
            let done = board.tasks.filter { $0.status == .done }.count
            Text("\(done) of \(board.tasks.count) tasks complete").font(.phoneBody.bold())
            ProgressView(value: Double(done), total: Double(max(1, board.tasks.count)))
            ForEach(board.lanes, id: \.id) { lane in
                Button {
                    board.resetFilters()
                    board.options.list = false
                    board.options.lane = lane.id
                    board.showBoard()
                } label: {
                    HStack {
                        StatusIcon(status: lane.status)
                        Text(lane.name)
                        Spacer()
                        Text("\(board.tasks.filter { $0.laneId == lane.id }.count)")
                    }.padding().tile()
                }
            }
        case .search:
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search all spaces", text: $board.searchQuery)
                    .textFieldStyle(.plain).focused($searching).submitLabel(.search)
                    .onAppear { searching = true }
                if !board.searchQuery.isEmpty {
                    Button { board.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 12).frame(minHeight: 48).tile()
            if !board.searchQuery.isEmpty && board.searchResults.isEmpty {
                ContentUnavailableView.search(text: board.searchQuery)
            }
            ForEach(board.searchResults, id: \.id) { item in
                Button {
                    if let space = board.projects.first(where: { $0.id == item.projectId }) {
                        searching = false
                        board.select(space)
                        board.panel = .task(item)
                    }
                } label: {
                    HStack(spacing: 12) {
                        StatusIcon(status: item.status)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).multilineTextAlignment(.leading)
                            Text(board.projects.first { $0.id == item.projectId }?.name ?? "")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.padding(.vertical, 8).contentShape(Rectangle())
                }
            }
        case .archive:
            if board.archived.isEmpty { ContentUnavailableView("No archived tasks", systemImage: "archivebox") }
            ForEach(board.archived, id: \.id) { item in
                HStack {
                    Text(item.title)
                    Spacer()
                    Button("Restore", systemImage: "arrow.uturn.backward") { board.change { _ = try $0.restoreTask(id: item.id) } }
                }.padding().tile()
            }
        case .trash:
            if board.trash.isEmpty { ContentUnavailableView("Trash is empty", systemImage: "trash") }
            ForEach(board.trash, id: \.id) { item in
                HStack {
                    Text(item.title)
                    Spacer()
                    Button("Restore", systemImage: "arrow.uturn.backward") { board.change { try $0.restoreFromTrash(kind: item.kind, id: item.id) } }
                }.padding().tile()
            }
        case .types:
            ForEach(board.types, id: \.id) { type in
                HStack { KindIcon(style: type.style); Text(type.name) }.padding(6)
            }
            colors
            Picker("Icon", selection: $symbol) {
                ForEach(board.read { $0.taskTypeSymbols() } ?? [], id: \.self) { name in
                    Label(name, systemImage: name).tag(name)
                }
            }
            addField("New type") { store, _ in
                _ = try store.saveTaskType(item: TaskType(id: "", name: input, symbol: symbol, color: color))
            }
        case .labels:
            labelList
            colors
            addField("New label") { store, space in
                _ = try store.createLabel(projectId: space.id, name: input, color: color)
            }
        case .modules:
            moduleList
            addField("New module") { store, space in
                _ = try store.createModule(projectId: space.id, name: input, description: "")
            }
        case .lanes:
            ForEach(board.lanes, id: \.id) { lane in
                HStack {
                    Text(lane.name).fontWeight(.medium)
                    Spacer()
                    if lane.status != .backlog {
                        statusMenu(lane.status) { kind in
                            board.change { _ = try $0.setLaneStatus(id: lane.id, status: kind) }
                        }.fixedSize()
                    } else { Image(systemName: "lock").foregroundStyle(.secondary) }
                }.padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 60).tile()
            }
            caption("Add lane")
            HStack {
                Text("Status")
                Spacer()
                statusMenu(status) { status = $0 }
            }
            addField("New lane") { store, space in
                _ = try store.createLane(projectId: space.id, name: input, status: status)
            }
        }
    }

    private func statusMenu(_ current: TaskStatus, apply: @escaping (TaskStatus) -> Void) -> some View {
        Menu {
            ForEach(TaskStatus.boardKinds, id: \.self) { kind in
                Button(kind.title, systemImage: kind.symbol) { apply(kind) }
            }
        } label: {
            HStack(spacing: 6) {
                StatusIcon(status: current)
                Text(current.title)
                Image(systemName: "chevron.down").font(.caption.bold())
            }.actionPill()
        }.menuIndicator(.hidden)
    }

    private func link(_ name: String, _ symbol: String, _ destination: Panel) -> some View {
        Button { board.panel = destination } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 28).foregroundStyle(Color.primary)
                Text(name).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.secondary)
            }.frame(minHeight: 46).contentShape(Rectangle())
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            projectList
            link("New space", "plus", .newProject)
            Divider()
            link("General settings", "gearshape", .general)
            caption(board.project?.name ?? "Space")
            link("Space settings", "slider.horizontal.3", .settings)
            link("Modules", "shippingbox", .modules)
            link("Labels", "tag", .labels)
            link("Task types", "checkmark.square", .types)
            link("Trash", "trash", .trash)
            if !board.pins.isEmpty {
                caption("Pinned")
                ForEach(board.pins, id: \.id) { pin in
                    if let task = board.tasks.first(where: { $0.id == pin.itemId }) {
                        link(task.title, "checkmark.square", .task(task))
                    } else if let module = board.modules.first(where: { $0.id == pin.itemId }) {
                        moduleRow(module)
                    }
                }
            }
        }
    }

    private func caption(_ name: String) -> some View {
        Text(name).font(.phoneBody.bold()).foregroundStyle(.secondary).padding(.top, 14)
    }

    private var projectList: some View {
        ForEach(board.projects, id: \.id) { space in
            Button { board.select(space); board.showBoard() } label: {
                HStack {
                    ProjectTile(icon: space.icon, size: 30)
                    Text(space.name)
                    Spacer()
                    if space.id == board.project?.id { Image(systemName: "checkmark") }
                }
                .padding(14)
                .background {
                    let theme = SpaceTheme(space)
                    let selected = space.id == board.project?.id
                    RoundedRectangle(cornerRadius: 14)
                        .fill(LinearGradient(colors: theme.stops, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .opacity(selected ? 0.48 : 0.27)
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(selected ? 0.24 : 0.07)))
                }
            }
        }
    }

    private func moduleRow(_ module: Module) -> some View {
        Button {
            board.resetFilters()
            board.options.module = module.id
            board.showBoard()
        } label: {
            Label(module.name, systemImage: "shippingbox").frame(minHeight: 44)
        }.contextMenu {
            if board.pins.contains(where: { $0.itemId == module.id }) {
                Button("Unpin") { board.change { try $0.unpinItem(kind: .module, itemId: module.id) } }
            } else {
                Button("Pin") { board.change { _ = try $0.pinItem(kind: .module, itemId: module.id) } }
            }
        }
    }

    private var moduleList: some View {
        ForEach(board.modules, id: \.id) { moduleRow($0) }
    }

    private var labelList: some View {
        ForEach(board.labels, id: \.id) { label in
            Button {
                board.resetFilters()
                board.options.label = label.id
                board.showBoard()
            } label: {
                HStack {
                    LabelPill(label: label)
                }.frame(minHeight: 44)
            }
        }
    }

    private func addField(_ name: String, action: @escaping (ProjectStore, Project) throws -> Void) -> some View {
        HStack {
            TextField(name, text: $input).textFieldStyle(.plain)
            Tool(name, "plus") {
                if let project = board.project, board.change({ try action($0, project) }) { input = "" }
            }
        }.padding(.horizontal).tile()
    }

    private var colors: some View {
        FlowLayout(spacing: 9) {
            ForEach(Palette.tokens, id: \.self) { token in
                Button { color = token } label: {
                    Circle().fill(Palette.color(token)).frame(width: 32, height: 32)
                        .overlay { if token == color { Image(systemName: "checkmark").foregroundStyle(.white) } }
                }.accessibilityLabel(token)
            }
        }
    }

    private var spaceForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                TextField("Project name", text: $input).textFieldStyle(.plain).padding().tile()
                Button(action: saveSpace) { Text("Save").actionPill() }
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            colors.onChange(of: color) { _, _ in
                if color != board.project?.color { gradient = [] }
            }
            HStack {
                Text("Intensity")
                Slider(value: $intensity, in: 0...100)
            }
            HStack {
                Text("Grain")
                Slider(value: $grain, in: 0...100)
            }
            ThemeBackground(theme: SpaceTheme(colors: gradient.isEmpty ? [Palette.color(color)] : gradient.compactMap { HSB(hex: $0)?.color },
                                              mode: .auto, intensity: intensity / 100, grain: grain / 100), progress: 0)
                .frame(height: 52).clipShape(RoundedRectangle(cornerRadius: 10))
            Text("Icon").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                ForEach(ProjectIcons.all, id: \.self) { symbol in
                    Button { icon = symbol } label: {
                        ProjectTile(icon: symbol, size: 32).frame(width: 44, height: 44)
                            .background(icon == symbol ? Palette.color(color).opacity(0.25) : .clear, in: Circle())
                    }.accessibilityLabel(symbol)
                }
            }
        }
    }

    private func saveSpace() {
        let result: Project?
        if case .newProject = panel {
            let draft = NewProject(name: input, key: "", icon: icon, color: color, themeColors: gradient,
                                   themeMode: .auto, themeIntensity: Int64(intensity), themeGrain: Int64(grain))
            result = board.read { try $0.createProjectFrom(draft: draft) }
        } else if var project = board.project {
            project.name = input
            project.icon = icon
            project.themeColors = gradient
            project.color = color
            project.themeIntensity = Int64(intensity)
            project.themeGrain = Int64(grain)
            result = board.read { try $0.updateProject(project: project) }
        } else { return }
        if let result {
            board.select(result)
            board.showBoard()
        }
    }
}
