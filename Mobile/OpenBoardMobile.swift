import SwiftUI

@main
struct OpenBoardMobile: App {
    var body: some Scene {
        #if os(macOS)
        Window("OpenBoard · iPhone preview", id: "phone") {
            BoardScreen().frame(width: 393, height: 780)
        }
        .windowResizability(.contentSize)
        #else
        WindowGroup { BoardScreen() }
        #endif
    }
}

@MainActor
private final class Board: ObservableObject {
    @Published var projects: [Project] = []
    @Published var project: Project?
    @Published var lanes: [Lane] = []
    @Published var tasks: [TaskItem] = []
    @Published var error: String?
    private var store: ProjectStore?

    func load() {
        do {
            #if os(macOS)
            let directory = URL(fileURLWithPath: "/tmp/OpenBoard-mobile-preview-\(NSUserName())")
            #else
            let directory = URL.applicationSupportDirectory
            #endif
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let database = try ProjectStore.open(path: directory.appendingPathComponent("mobile.sqlite").path)
            store = database
            projects = try database.projects(includeArchived: false)
            if let first = projects.first {
                select(first)
            } else {
                addProject("Inbox")
            }
        } catch { self.error = error.localizedDescription }
    }

    func select(_ next: Project) {
        guard let store else { return }
        do {
            let columns = try store.lanes(projectId: next.id)
            let items = try store.tasks(projectId: next.id)
            project = next
            lanes = columns
            tasks = items
        } catch { self.error = error.localizedDescription }
    }

    func addProject(_ name: String) {
        guard let store else { return }
        do {
            let new = try store.createProject(name: name)
            projects.append(new)
            select(new)
        } catch { self.error = error.localizedDescription }
    }

    func change(_ operation: (ProjectStore) throws -> TaskItem) -> Bool {
        guard let store, let project else { return false }
        do {
            _ = try operation(store)
            select(project)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}

private struct BoardScreen: View {
    @StateObject private var board = Board()
    @ViewState private var title = ""
    @ViewState private var projectName = ""
    @ViewState private var creatingProject = false
    @ViewState private var editing: TaskItem?
    @ViewState private var editedTitle = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    ForEach(board.projects, id: \.id) { project in
                        Button(project.name) { board.select(project) }
                    }
                    Divider()
                    Button("New Project…") {
                        projectName = ""
                        creatingProject = true
                    }
                } label: {
                    HStack {
                        Text(board.project?.name ?? "OpenBoard").font(.largeTitle.bold()).lineLimit(1)
                        Image(systemName: "chevron.down.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                let done = board.tasks.filter { $0.status == .done }.count
                Text("\(done) of \(board.tasks.count) done").font(.caption).foregroundStyle(.secondary)
            }
            .padding()
            if let error = board.error {
                Text(error).foregroundStyle(.red).padding()
                Button("Reload") {
                    board.error = nil
                    board.load()
                }
            }
            if board.tasks.isEmpty {
                ContentUnavailableView("No tasks yet", systemImage: "checklist",
                                       description: Text("Add your first task below."))
            } else {
                List {
                    ForEach(board.lanes, id: \.id) { lane in
                        let items = board.tasks.filter { $0.laneId == lane.id }
                        if !items.isEmpty {
                            Section(lane.name) {
                                ForEach(items, id: \.id) { item in
                                    row(item)
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                TextField("Add a task", text: $title).textFieldStyle(.plain).onSubmit(add)
                Button(action: add) {
                    Image(systemName: "arrow.up.circle.fill").font(.title)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("Add task")
                .disabled(trimmed.isEmpty || board.lanes.isEmpty)
            }
            .font(.body).padding(.horizontal).padding(.vertical, 8)
        }
        .onAppear { board.load() }
        .alert("New Project", isPresented: $creatingProject) {
            TextField("Project name", text: $projectName)
            Button("Create") { board.addProject(projectName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Task", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
               presenting: editing) { task in
            TextField("Title", text: $editedTitle)
            Button("Save") {
                var updated = task
                updated.title = editedTitle
                _ = board.change { try $0.updateTask(task: updated) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        guard !trimmed.isEmpty, let lane = board.lanes.first(where: { $0.status == .todo }) ?? board.lanes.first else { return }
        if board.change({ try $0.createTask(laneId: lane.id, title: trimmed, atTop: true) }) {
            title = ""
        }
    }

    private func row(_ item: TaskItem) -> some View {
        HStack {
            Menu {
                ForEach(board.lanes, id: \.id) { lane in
                    Button(lane.name) {
                        _ = board.change { try $0.moveTask(id: item.id, laneId: lane.id, index: 0) }
                    }.disabled(lane.id == item.laneId)
                }
            } label: {
                Image(systemName: item.status == .done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain).menuIndicator(.hidden)
            .accessibilityLabel("Change status for \(item.title)")
            Button {
                editedTitle = item.title
                editing = item
            } label: {
                Text(item.title).strikethrough(item.status == .done)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}
