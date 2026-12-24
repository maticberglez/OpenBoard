import SwiftUI

struct TaskEditor: View {
    @EnvironmentObject var board: MobileBoard
    let original: TaskItem?
    let lane: String
    @ViewState private var expected: TaskItem?
    @ViewState private var title = ""
    @ViewState private var images: [PendingTaskImage] = []
    @ViewState private var notes = ""
    @ViewState private var priority = Priority.noPriority
    @ViewState private var kind = TaskKind.task
    @ViewState private var due: String?
    @ViewState private var module: String?
    @ViewState private var labels: [String] = []
    @ViewState private var destination = ""
    @ViewState private var history: [TaskChange] = []
    @ViewState private var showingHistory = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if let item = expected {
                    Button(showingHistory ? "Details" : "History") { showingHistory.toggle() }
                    Tool("Pin", board.pins.contains { $0.itemId == item.id } ? "pin.fill" : "pin") { board.togglePin(item) }
                    Tool("Archive", "archivebox") {
                        if board.change({ _ = try $0.archiveTask(id: item.id) }) { board.panel = nil }
                    }
                }
                Spacer()
                Button(expected == nil ? "Create task" : "Save", action: save)
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if showingHistory {
                ForEach(history.indices, id: \.self) { i in
                    let event = history[i]
                    VStack(alignment: .leading) {
                        Text(event.field.capitalized).bold()
                        Text("\(event.oldValue) → \(event.newValue)")
                        Text(Date(timeIntervalSince1970: Double(event.at) / 1000).formatted()).font(.caption)
                    }.padding().tile()
                }
            } else {
                TextField("Task title", text: $title, axis: .vertical)
                    .textFieldStyle(.plain).font(.title2.bold()).padding().tile()
                properties
                Text("Labels").font(.headline)
                FlowLayout(spacing: 8) {
                    ForEach(board.labels, id: \.id) { label in
                        Button {
                            if labels.contains(label.id) { labels.removeAll { $0 == label.id } }
                            else { labels.append(label.id) }
                        } label: {
                            HStack(spacing: 4) {
                                if labels.contains(label.id) { Image(systemName: "checkmark") }
                                LabelChip(label: label)
                            }.padding(6).tile(8)
                        }
                    }
                }
                TaskNotes(notes: $notes, pending: $images, taskID: original?.id)
            }
        }.onAppear {
            expected = original
            destination = lane
            title = original?.title ?? ""
            notes = original?.notes ?? ""
            due = original?.dueDate
            if let original {
                history = board.read { try $0.taskHistory(taskId: original.id) } ?? []
                labels = original.labelIds
                module = original.moduleId
                priority = original.priority
                kind = original.kind
            } else {
                labels = board.options.label.map { [$0] } ?? []
                module = board.options.module
                priority = board.options.priority ?? .noPriority
                kind = board.options.kind ?? .task
            }
        }
    }

    private var properties: some View {
        VStack(spacing: 0) {
            Menu {
                ForEach(board.lanes, id: \.id) { lane in
                    Button(lane.name) { destination = lane.id }
                }
            } label: {
                property("Status") {
                    if let lane = board.lanes.first(where: { $0.id == destination }) {
                        StatusIcon(status: lane.status)
                        Text(lane.name)
                    }
                }
            }
            Divider()
            Menu {
                ForEach(Priority.all, id: \.self) { value in
                    Button(value.title) { priority = value }
                }
            } label: {
                property("Priority") { PriorityIcon(priority: priority); Text(priority.title) }
            }
            Divider()
            Menu {
                ForEach(board.types, id: \.id) { type in
                    Button(type.name) { kind = type.kind }
                }
            } label: {
                property("Type") {
                    if let type = board.types.first(where: { $0.kind == kind }) {
                        KindIcon(style: type.style)
                        Text(type.name)
                    }
                }
            }
            Divider()
            Menu {
                Button("No module") { module = nil }
                ForEach(board.modules, id: \.id) { value in
                    Button(value.name) { module = value.id }
                }
            } label: {
                property("Module") { Text(board.modules.first { $0.id == module }?.name ?? "No module") }
            }
            Divider()
            Toggle("Due date", isOn: Binding(get: { due != nil }, set: { due = $0 ? Day.today : nil })).toggleStyle(.switch).frame(minHeight: 44)
            if due != nil {
                DatePicker("Due", selection: Binding(get: { Day.date(from: due) ?? .now },
                                                     set: { due = Day.string(from: $0) }), displayedComponents: .date)
            }
        }.menuIndicator(.hidden).padding(.horizontal).tile()
    }

    private func property<V: View>(_ name: String, @ViewBuilder value: () -> V) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            value()
            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
        }.frame(minHeight: 44).contentShape(Rectangle())
    }

    private func save() {
        if expected == nil {
            expected = board.read { try $0.createTask(laneId: destination, title: title, atTop: true) }
        }
        guard let expected else { return }
        var task = expected
        task.title = title
        task.notes = notes
        task.laneId = destination
        task.labelIds = labels
        task.moduleId = module
        task.kind = kind
        task.priority = priority
        task.dueDate = due
        if board.change({ _ = try $0.saveTaskEdit(task: task, expected: expected, pendingImages: images, pruneAttachments: false) }) {
            board.options.lane = destination
            board.panel = nil
        } else if let space = board.project { board.select(space) }
    }
}
