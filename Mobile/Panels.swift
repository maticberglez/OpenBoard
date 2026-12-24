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

    @ViewBuilder private var page: some View {
        switch panel {
        case .overview:
            SpaceOverview().id(board.project?.id)
        case .sidebar:
            VStack(spacing: 0) {
                scrollingContent
                Divider()
                link("General settings", "gearshape", .general)
                    .padding(.horizontal, 16).padding(.top, 4)
            }
        default: scrollingContent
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
        .boardSurface()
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
        case .overview: EmptyView()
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
                    let selected = space.id == board.project?.id
                    let shape = RoundedRectangle(cornerRadius: 10)
                    shape.fill(selected ? SpaceTheme.selectionTint(space) : SpaceTheme.accent(of: space).opacity(0.14))
                        .overlay(shape.strokeBorder(selected ? SpaceTheme.accent(of: space).opacity(0.65) : .clear))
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
            let hue = gradient.compactMap { HSB(hex: $0)?.color }.first ?? Palette.color(color)
            SpaceBackdrop(theme: SpaceTheme(colors: [hue], mode: .auto, intensity: intensity / 100, grain: grain / 100))
                .frame(height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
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

private struct SpaceOverview: View {
    @EnvironmentObject var board: MobileBoard

    var body: some View {
        let total = board.tasks.count
        let done = board.tasks.filter { $0.status == .done }.count
        let counts = Dictionary(grouping: board.tasks, by: \.laneId).mapValues(\.count)
        let notes = board.project?.notes.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    SpaceSwitcher(prominent: true)
                    if !notes.isEmpty {
                        SpaceDescription(notes: notes)
                            .padding(.horizontal, 4).padding(.bottom, 10)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 12)

                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Task progress").font(.phoneBody.bold())
                            Spacer()
                            if total > 0 {
                                Text(Double(done) / Double(total), format: .percent.precision(.fractionLength(0)))
                                    .font(.title2.bold()).monospacedDigit()
                            }
                        }
                        if total > 0 {
                            GeometryReader { proxy in
                                Capsule().fill(.primary.opacity(0.1))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(SpaceTheme.accent(of: board.project))
                                            .frame(width: proxy.size.width * CGFloat(done) / CGFloat(total))
                                    }
                            }.frame(height: 8).accessibilityHidden(true)
                            Text("\(done) of \(total) tasks complete").foregroundStyle(.secondary)
                        } else {
                            Text("No tasks yet").foregroundStyle(.secondary)
                        }
                    }.padding(16).laneSurface()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Lanes").font(.phoneBody.bold())
                        VStack(spacing: 0) {
                            ForEach(board.lanes, id: \.id) { lane in
                                if lane.id != board.lanes.first?.id { Divider().padding(.leading, 50) }
                                Button {
                                    board.resetFilters()
                                    board.options.list = false
                                    board.options.lane = lane.id
                                    board.showBoard()
                                } label: {
                                    HStack(spacing: 12) {
                                        StatusIcon(status: lane.status).frame(width: 22)
                                        Text(lane.name).multilineTextAlignment(.leading)
                                        Spacer()
                                        Text("\(counts[lane.id, default: 0])").monospacedDigit().foregroundStyle(.secondary)
                                        Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
                                }
                            }
                        }.laneSurface()
                    }
                }.padding(.horizontal, 12).padding(.bottom, 16)
            }
            .containerRelativeFrame(.horizontal)
        }
        .scrollIndicators(.never)
    }
}

private struct SpaceDescription: View {
    let notes: String
    @ViewState private var expanded = false
    @ViewState private var fullHeight: CGFloat = 0
    @ViewState private var collapsedHeight: CGFloat = 0

    var body: some View {
        let text = (try? AttributedString(markdown: notes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(notes)
        let description = Text(text).font(.phoneBody).lineSpacing(3).foregroundStyle(.primary.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .leading, spacing: 0) {
            description.lineLimit(expanded ? nil : 3)
                .background {
                    description.lineLimit(3).fixedSize(horizontal: false, vertical: true).hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapsedHeight = $0 }
                    description.fixedSize(horizontal: false, vertical: true).hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
            if collapsedHeight > 0 && fullHeight > collapsedHeight + 1 {
                Button {
                    withAnimation(.smooth(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Label(expanded ? "Show less" : "Show more", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.phoneBody.weight(.medium)).frame(minHeight: 44)
                }
            }
        }
    }
}
