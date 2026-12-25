import SwiftUI

struct PanelView: View {
    @EnvironmentObject var board: MobileBoard
    let panel: Panel
    var back: (() -> Void)? = nil
    @ViewState private var management: Panel?
    @ViewState private var editingID: String?
    @ViewState private var moduleNotes = ""
    @ViewState private var sections: Set<String> = []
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

    var body: some View {
        switch panel {
        case .sidebar, .overview, .search:
            page
        default:
            if let management {
                PanelView(panel: management, back: { self.management = nil }).id(management.id)
            } else {
                sheet
            }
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
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
            }
        case .search: TaskSearch()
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
                    if let back, editingID == nil { Tool("Back", "chevron.left", action: back) }
                    Text(title).font(.phoneTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Tool(editingID == nil ? "Close" : "Cancel", "xmark") {
                        if editingID != nil { resetEditor() } else { board.panel = nil }
                    }
                }.padding(.horizontal, 16)
                scrollingContent
            }
        }
        .boardSurface()
        .font(.phoneBody)
        .onAppear {
            if case .settings = panel, input.isEmpty, let space = board.project {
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
        case .overview: "Overview"
        case .settings: "Space settings"
        case .newProject: "New space"
        case .task: "Task"
        case .create: "New task"
        case .types: editingID == nil ? "Task types" : "Edit task type"
        case .labels: editingID == nil ? "Labels" : "Edit label"
        case .modules: editingID == nil ? "Modules" : "Edit module"
        case .lanes: "Manage lanes"
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .task, .create: EmptyView()
        case .general:
            if board.previewPath != nil {
                Text("Sync").font(.phoneBody.bold())
                SyncSettings().padding(14).tile()
            }
            Text("Appearance").font(.phoneBody.bold())
            VStack(spacing: 0) {
                ForEach(["System", "Light", "Dark"], id: \.self) { mode in
                    if mode != "System" { Divider().padding(.leading, 50) }
                    Button { appearance = mode } label: {
                        HStack(spacing: 12) {
                            Image(systemName: mode == "System" ? "circle.lefthalf.filled" : mode == "Light" ? "sun.max" : "moon")
                                .frame(width: 24)
                            Text(mode)
                            Spacer()
                            if appearance == mode { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }.padding(.horizontal, 14).frame(minHeight: 52).contentShape(Rectangle())
                    }.accessibilityAddTraits(appearance == mode ? .isSelected : [])
                }
            }.tile()
            Text("Board").font(.phoneBody.bold()).padding(.top, 12)
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack").frame(width: 24)
                Text("Card details")
                Spacer()
                Toggle("Show task details on cards", isOn: $showDetails).labelsHidden().toggleStyle(.switch).tint(.green)
            }.padding(.horizontal, 14).frame(minHeight: 56).tile()
            NotificationSettings()
        case .sidebar: sidebar
        case .newProject, .settings: spaceForm
        case .overview: EmptyView()
        case .search: EmptyView()
        case .archive:
            if board.archived.isEmpty { ContentUnavailableView("No archived tasks", systemImage: "archivebox") }
            LazyVStack(spacing: board.options.list ? 0 : MobileBoard.cardGap) {
                ForEach(board.archived, id: \.id) { item in
                    TaskFace(item: item)
                        .overlay(alignment: .topTrailing) {
                            Button {
                                board.change({ _ = try $0.restoreTask(id: item.id) }, refresh: .animated)
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 16, weight: .semibold))
                                    .frame(width: 34, height: 34).phoneGlass(Circle())
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("Restore \(item.title)").help("Restore task")
                            .padding(3)
                        }
                }
            }
        case .types:
            if editingID == nil {
                managedRows(board.types, id: \.id) { type in
                    Button {
                        input = type.name
                        symbol = type.symbol
                        color = type.color
                        editingID = type.id
                    } label: { managedRow(type.style) }
                }
                Text("Add task type").font(.phoneBody.bold()).padding(.top, 10)
            }
            addField(editingID == nil ? "New type" : "Type name") { store, _ in
                _ = try store.saveTaskType(item: TaskType(id: editingID ?? "", name: input, symbol: symbol, color: color))
            }
            Text("Task types are shared across all spaces.").font(.subheadline).foregroundStyle(.secondary)
            colors
            iconPicker
        case .labels:
            if editingID == nil {
                managedRows(board.labels, id: \.id) { label in
                    Button {
                        input = label.name
                        color = label.color
                        editingID = label.id
                    } label: { managedRow(labelStyle(label)) }
                }
                Text("Add label").font(.phoneBody.bold()).padding(.top, 10)
            }
            addField(editingID == nil ? "New label" : "Label name") { store, space in
                if var label = board.labels.first(where: { $0.id == editingID }) {
                    label.name = input
                    label.color = color
                    _ = try store.updateLabel(label: label)
                } else if editingID == nil {
                    _ = try store.createLabel(projectId: space.id, name: input, color: color)
                }
            }
            colors
        case .modules:
            if editingID == nil {
                managedRows(board.modules, id: \.id) { module in
                    Button {
                        input = module.name
                        moduleNotes = module.description
                        editingID = module.id
                    } label: { managedRow(moduleStyle(module)) }
                }
                Text("Add module").font(.phoneBody.bold()).padding(.top, 10)
            }
            addField(editingID == nil ? "New module" : "Module name") { store, space in
                if var module = board.modules.first(where: { $0.id == editingID }) {
                    module.name = input
                    module.description = moduleNotes
                    _ = try store.updateModule(module: module)
                } else if editingID == nil {
                    _ = try store.createModule(projectId: space.id, name: input, description: moduleNotes)
                }
            }
            TextField("Description", text: $moduleNotes, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(2...6).padding(14).tile()
        case .lanes:
            managedRows(board.lanes, id: \.id, inset: 14) { lane in
                HStack {
                    Text(lane.name).fontWeight(.medium)
                    Spacer()
                    if lane.status != .backlog {
                        statusMenu(lane.status) { kind in
                            board.change { _ = try $0.setLaneStatus(id: lane.id, status: kind) }
                        }.fixedSize()
                    } else { Image(systemName: "lock").foregroundStyle(.secondary) }
                }.padding(.horizontal, 14).frame(minHeight: 54)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Add lane").font(.phoneBody.bold())
                HStack {
                    Text("Status")
                    Spacer()
                    statusMenu(status) { status = $0 }
                }
                addField("New lane") { store, space in
                    _ = try store.createLane(projectId: space.id, name: input, status: status)
                }
            }.padding(14).tile().padding(.top, 12)
        }
    }

    private func resetEditor() {
        editingID = nil
        input = ""
        color = "indigo"
        symbol = "checkmark.square"
        moduleNotes = ""
    }

    private func labelStyle(_ label: TaskLabel) -> TaskKindStyle {
        TaskKindStyle(title: label.name, symbol: "tag.fill", color: Palette.color(label.color))
    }

    private func moduleStyle(_ module: Module) -> TaskKindStyle {
        TaskKindStyle(title: module.name, symbol: "shippingbox", color: .primary)
    }

    private func managedRows<Item, Row: View>(_ items: [Item], id: KeyPath<Item, String>, inset: CGFloat = 52,
                                              @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: id) { item in
                if item[keyPath: id] != items.first?[keyPath: id] { Divider().padding(.leading, inset) }
                row(item)
            }
        }.tile()
    }

    private func managedRow(_ style: TaskKindStyle, selected: Bool = false) -> some View {
        HStack(spacing: 12) {
            KindIcon(style: style, size: 26).accessibilityHidden(true)
            Text(style.title).font(.phoneBody.weight(.medium)).lineLimit(1).minimumScaleFactor(0.9)
            Spacer(minLength: 0)
            Image(systemName: selected ? "checkmark" : "chevron.right").font(.subheadline).foregroundStyle(.secondary)
        }.padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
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
            filters("Modules", "shippingbox", count: board.modules.count) {
                ForEach(board.modules, id: \.id) { moduleRow($0) }
            }
            filters("Labels", "tag", count: board.labels.count) {
                ForEach(board.labels, id: \.id) { label in
                    Button { board.filter(by: \.labels, value: label.id) } label: {
                        managedRow(labelStyle(label), selected: board.options.labels.contains(label.id))
                    }
                }
            }
            filters("Task types", "checkmark.square", count: board.types.count) {
                ForEach(board.types, id: \.id) { type in
                    Button { board.filter(by: \.kinds, value: type.kind) } label: {
                        managedRow(type.style, selected: board.options.kinds.contains(type.kind))
                    }
                }
            }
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

    @ViewBuilder private func filters<Rows: View>(_ name: String, _ symbol: String, count: Int,
                                                 @ViewBuilder rows: () -> Rows) -> some View {
        if count > 0 {
            let open = sections.contains(name)
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    if open { sections.remove(name) } else { sections.insert(name) }
                }
            } label: {
                HStack {
                    Image(systemName: symbol).frame(width: 28)
                    Text(name)
                    Spacer()
                    Text(count, format: .number).font(.subheadline).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }.frame(minHeight: 46).contentShape(Rectangle())
            }
            if open { VStack(spacing: 0) { rows() }.tile() }
        }
    }

    private func caption(_ name: String) -> some View {
        Text(name).font(.phoneBody.bold()).foregroundStyle(.secondary).padding(.top, 14)
    }

    private var projectList: some View {
        ForEach(board.projects, id: \.id) { space in
            Button { withAnimation(.smooth(duration: 0.32)) { board.select(space) } } label: {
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
            board.filter(by: \.modules, value: module.id)
        } label: {
            managedRow(moduleStyle(module), selected: board.options.modules.contains(module.id))
        }.contextMenu {
            if board.pins.contains(where: { $0.itemId == module.id }) {
                Button("Unpin") { board.change { try $0.unpinItem(kind: .module, itemId: module.id) } }
            } else {
                Button("Pin") { board.change { _ = try $0.pinItem(kind: .module, itemId: module.id) } }
            }
        }
    }

    private func addField(_ name: String, action: @escaping (ProjectStore, Project) throws -> Void) -> some View {
        let empty = input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        func submit() {
            guard !empty, let project = board.project else { return }
            if board.change({ try action($0, project) }) {
                if editingID != nil { resetEditor() } else { input = ""; moduleNotes = "" }
            }
        }
        return HStack(spacing: 10) {
            if case .types = panel {
                KindIcon(style: TaskType(id: "", name: input, symbol: symbol, color: color).style, size: 26)
            } else if case .labels = panel {
                KindIcon(style: TaskKindStyle(title: name, symbol: "tag.fill", color: Palette.color(color)), size: 26)
            } else if case .modules = panel {
                KindIcon(style: TaskKindStyle(title: name, symbol: "shippingbox", color: .primary), size: 26)
            }
            TextField(name, text: $input).textFieldStyle(.plain).submitLabel(.done).onSubmit(submit)
            Button(action: submit) {
                Image(systemName: editingID == nil ? "plus" : "checkmark").font(.system(size: 17, weight: .semibold))
                    .frame(width: 34, height: 34).phoneGlass(Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.disabled(empty).accessibilityLabel(editingID == nil ? name : "Save")
        }.padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6).tile()
    }

    @ViewBuilder private var iconPicker: some View {
        Text("Icon").font(.phoneBody.bold())
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
            ForEach(board.read { $0.taskTypeSymbols() } ?? [], id: \.self) { name in
                Button { symbol = name } label: {
                    Image(systemName: name).font(.system(size: 20, weight: .medium))
                        .frame(width: 44, height: 44)
                        .background(Palette.color(color).opacity(name == symbol ? 0.19 : 0), in: RoundedRectangle(cornerRadius: 10))
                        .overlay { if name == symbol { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.color(color), lineWidth: 2) } }
                        .contentShape(Rectangle())
                }.accessibilityAddTraits(name == symbol ? .isSelected : [])
            }
        }.padding(8).tile()
    }

    private var colors: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 2) {
            ForEach(Palette.tokens, id: \.self) { token in
                Button { color = token } label: {
                    Circle().fill(Palette.color(token)).frame(width: 30, height: 30)
                        .overlay { if token == color { Circle().strokeBorder(.primary, lineWidth: 2).padding(-4) } }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(token).accessibilityAddTraits(token == color ? .isSelected : [])
            }
        }
    }

    private func manage(_ name: String, _ icon: String, _ panel: Panel) -> some View {
        Button { management = panel } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 26)
                Text(name)
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.secondary)
            }.frame(minHeight: 48).contentShape(Rectangle())
        }
    }

    private var spaceForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                TextField("Space name", text: $input, prompt: Text("Space name").foregroundStyle(.secondary))
                    .textFieldStyle(.plain).font(.phoneBody).padding(.horizontal, 14)
                    .frame(minHeight: 44).tile()
                Button(action: saveSpace) {
                    Text("Save").padding(.horizontal, 9).actionPill()
                }
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if case .settings = panel {
                VStack(spacing: 0) {
                    manage("Modules", "shippingbox", .modules)
                    Divider().padding(.leading, 38)
                    manage("Labels", "tag", .labels)
                    Divider().padding(.leading, 38)
                    manage("Task types", "checkmark.square", .types)
                }.padding(.horizontal, 14).tile()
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

private struct TaskSearch: View {
    @EnvironmentObject var board: MobileBoard
    @FocusState private var searching: Bool

    private func title(_ text: String, matching query: String) -> Text {
        var title = AttributedString(text)
        if !query.isEmpty, let match = title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            title[match].font = .phoneBody.bold()
        }
        return Text(title)
    }

    var body: some View {
        let query = board.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = query.isEmpty ? Array(board.tasks.sorted { $0.number > $1.number }.prefix(5)) : board.searchResults
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search all spaces", text: $board.searchQuery)
                    .textFieldStyle(.plain).focused($searching).submitLabel(.search)
                    .onAppear { searching = true }
                    .onSubmit { searching = false }
                if !board.searchQuery.isEmpty {
                    Button { board.searchQuery = ""; searching = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                    }.accessibilityLabel("Clear search")
                }
            }.padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 50).phoneGlass(Capsule(), interactive: false)
            ScrollView {
                if items.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView("Search all spaces", systemImage: "magnifyingglass",
                                               description: Text("Find tasks by title, notes, label or module."))
                    } else { ContentUnavailableView.search(text: query) }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(query.isEmpty ? "Recently added" : "Results")
                            .font(.phoneBody.bold()).padding(.top, 8)
                        LazyVStack(spacing: 0) {
                            ForEach(items, id: \.id) { item in
                                if let space = board.projects.first(where: { $0.id == item.projectId }) {
                                    if item.id != items.first?.id { Divider().padding(.leading, 46) }
                                    Button {
                                        searching = false
                                        board.select(space)
                                        board.panel = .task(item)
                                    } label: {
                                        HStack(spacing: 10) {
                                            StatusIcon(status: item.status).frame(width: 22)
                                            VStack(alignment: .leading, spacing: 6) {
                                                title(item.title, matching: query).multilineTextAlignment(.leading)
                                                HStack(spacing: 6) {
                                                    ProjectTile(icon: space.icon, size: 18)
                                                    Text(space.name).lineLimit(1)
                                                }.font(.subheadline).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 0)
                                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                                        }.padding(14).contentShape(Rectangle())
                                    }
                                }
                            }
                        }.tile()
                    }
                }
            }.scrollDismissesKeyboard(.interactively).id(query)
        }.padding(.horizontal, 16).padding(.top, 16)
        #if os(iOS)
        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
            if searching {
                Button { searching = false } label: {
                    Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 19, weight: .medium))
                        .frame(width: 50, height: 50).phoneGlass(Circle()).contentShape(Circle())
                }.accessibilityLabel("Hide keyboard")
                    .padding(.trailing, 16).padding(.bottom, 12)
            }
        }
        #endif
    }
}

private struct NotificationSettings: View {
    @EnvironmentObject var board: MobileBoard
    @AppStorage("firstDueReminder") private var first: DueReminderTiming = .off
    @AppStorage("secondDueReminder") private var second: DueReminderTiming = .off
    @AppStorage("dailyOverdueReminders") private var daily = false
    @AppStorage("overdueBadge") private var badge = false

    private func timing(_ title: String, symbol: String, _ selection: Binding<DueReminderTiming>) -> some View {
        Menu {
            Picker(title, selection: selection) {
                ForEach(DueReminderTiming.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(title).fixedSize()
                        Spacer(minLength: 8)
                        Text(selection.wrappedValue.title).foregroundStyle(.secondary).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                        Text(selection.wrappedValue.title).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading).padding(.vertical, 9)
            .frame(minHeight: 54).contentShape(Rectangle())
        }.menuIndicator(.hidden).accessibilityLabel(title).accessibilityValue(selection.wrappedValue.title)
    }

    private func reminderSwitch(_ title: String, symbol: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).tint(.green)
        }.padding(.vertical, 12)
    }

    var body: some View {
        Text("Notifications").font(.phoneBody.bold()).padding(.top, 12)
        VStack(spacing: 0) {
            timing("First reminder", symbol: "bell", $first)
            Divider().padding(.leading, 36)
            timing("Second reminder", symbol: "bell.badge", $second)
            Divider().padding(.leading, 36)
            reminderSwitch("Daily reminders", symbol: "repeat", detail: "For overdue tasks, starting the day after the due date.", isOn: $daily)
            Divider().padding(.leading, 36)
            reminderSwitch("App icon badge", symbol: "app.badge", detail: "Count overdue tasks across all active spaces.", isOn: $badge)
            #if os(iOS)
            if board.notificationsDenied {
                Button("Allow notifications in Settings") {
                    UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                }.frame(minHeight: 44)
            }
            #endif
        }
        .padding(.horizontal, 14).tile()
        .onChange(of: first) { board.refreshReminders(request: first != .off) }
        .onChange(of: second) { board.refreshReminders(request: second != .off) }
        .onChange(of: daily) { board.refreshReminders(request: daily) }
        .onChange(of: badge) { board.refreshReminders(request: badge) }
        Text("Reminders arrive at 9 AM local time.")
            .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
