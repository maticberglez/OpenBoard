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
    @ViewState private var matches: [TaskItem] = []
    @AppStorage("mobileAppearance") private var appearance = "System"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Tool("Close", "xmark") { board.panel = nil }
            }.padding(.horizontal, 16).padding(.top, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
        .backgroundTheme(board.project)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .padding(.horizontal, 7).padding(.bottom, 7).padding(.top, 36)
        .font(.system(size: 15))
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
        case .sidebar: board.project?.name ?? "Spaces"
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
        case .lanes: "Lanes"
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .task(let item): TaskEditor(original: item, lane: item.laneId)
        case .create(let lane): TaskEditor(original: nil, lane: lane.id)
        case .sidebar: sidebar
        case .newProject, .settings: spaceForm
        case .overview:
            if let notes = board.project?.notes, !notes.isEmpty { Text(.init(notes)) }
            let done = board.tasks.filter { $0.status == .done }.count
            Text("\(done) of \(board.tasks.count) tasks complete").font(.headline)
            ProgressView(value: Double(done), total: Double(max(1, board.tasks.count)))
            ForEach(board.lanes, id: \.id) { lane in
                Button {
                    board.resetFilters()
                    board.options.list = false
                    board.options.lane = lane.id
                    board.panel = nil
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
            TextField("Search all spaces", text: $input).textFieldStyle(.plain).padding().tile()
                .onChange(of: input) { _, value in
                    matches = board.read { try $0.searchTasks(query: value, limit: 50) } ?? []
                }
            ForEach(matches, id: \.id) { item in
                Button {
                    if let space = board.projects.first(where: { $0.id == item.projectId }) {
                        board.select(space)
                        board.panel = .task(item)
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.title)
                        Text(board.projects.first { $0.id == item.projectId }?.name ?? "").foregroundStyle(.secondary)
                    }.padding(10)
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
                    StatusIcon(status: lane.status)
                    Text(lane.name)
                    Spacer()
                    if lane.status != .backlog {
                        Menu(lane.status.title) {
                            ForEach(TaskStatus.boardKinds, id: \.self) { kind in
                                Button(kind.title, systemImage: kind.symbol) { board.change { _ = try $0.setLaneStatus(id: lane.id, status: kind) } }
                            }
                        }.fixedSize()
                    }
                }.padding(10).tile()
            }
            Picker("Status", selection: $status) {
                ForEach(TaskStatus.boardKinds, id: \.self) { Text($0.title).tag($0) }
            }
            addField("New lane") { store, space in
                _ = try store.createLane(projectId: space.id, name: input, status: status)
            }
        }
    }

    private func link(_ name: String, _ symbol: String, _ destination: Panel) -> some View {
        Button { board.panel = destination } label: {
            Label(name, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            link("Search", "magnifyingglass", .search)
            link("Overview", "square.grid.2x2", .overview)
            Button { board.resetFilters(); board.panel = nil } label: {
                Label("Board", systemImage: "square.3.layers.3d").frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            }
            link("Modules", "shippingbox", .modules)
            link("Labels", "tag", .labels)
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
            caption("Spaces")
            projectList
            link("New space", "plus", .newProject)
            caption("Modules")
            moduleList
            caption("Labels")
            labelList
            Divider().padding(.vertical, 10)
            link("Task types", "checkmark.square", .types)
            link("Space settings", "gearshape", .settings)
            link("Archived tasks", "archivebox", .archive)
            link("Trash", "trash", .trash)
            Transfer()
        }
    }

    private func caption(_ name: String) -> some View {
        Text(name).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 14)
    }

    private var projectList: some View {
        ForEach(board.projects, id: \.id) { space in
            Button { board.select(space); board.panel = nil } label: {
                HStack {
                    ProjectTile(icon: space.icon, size: 23)
                    Text(space.name)
                    Spacer()
                    if space.id == board.project?.id { Image(systemName: "checkmark") }
                }.padding(8).background(SpaceTheme.accent(of: space).opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func moduleRow(_ module: Module) -> some View {
        Button {
            board.resetFilters()
            board.options.module = module.id
            board.panel = nil
        } label: {
            Label(module.name, systemImage: "shippingbox").frame(minHeight: 36)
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
                board.panel = nil
            } label: {
                HStack {
                    Circle().fill(Palette.color(label.color)).frame(width: 9, height: 9)
                    Text(label.name)
                }.frame(minHeight: 36)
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
        FlowLayout(spacing: 6) {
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
            TextField("Project name", text: $input).textFieldStyle(.plain).padding().tile().padding(.trailing, 105)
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 36))]) {
                ForEach(ProjectIcons.all, id: \.self) { symbol in
                    Button { icon = symbol } label: {
                        ProjectTile(icon: symbol, size: 36)
                            .background(icon == symbol ? Palette.color(color).opacity(0.25) : .clear, in: Circle())
                    }.accessibilityLabel(symbol)
                }
            }
            Picker("Appearance", selection: $appearance) {
                ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
            }.pickerStyle(.menu)
        }.overlay(alignment: .topTrailing) {
            Button(action: saveSpace) { Text("Save").actionPill() }
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
            board.panel = nil
        }
    }
}
