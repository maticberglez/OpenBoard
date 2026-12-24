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
    @ViewState private var expanded: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let item = expected {
                    Button { showingHistory.toggle() } label: { Text(showingHistory ? "Details" : "History").actionPill() }
                    Tool("Pin", board.pins.contains { $0.itemId == item.id } ? "pin.fill" : "pin") { board.togglePin(item) }
                    Tool("Archive", "archivebox") {
                        if board.change({ _ = try $0.archiveTask(id: item.id) }) { board.panel = nil }
                    }
                }
                Spacer()
                Button(action: save) { Text(expected == nil ? "Create task" : "Save").actionPill() }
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
                if !board.labels.isEmpty { Text("Labels").font(.headline) }
                FlowLayout(spacing: 6) {
                    ForEach(board.labels, id: \.id) { label in
                        Button {
                            if labels.contains(label.id) { labels.removeAll { $0 == label.id } }
                            else { labels.append(label.id) }
                        } label: {
                            LabelPill(label: label, selected: labels.contains(label.id))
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
        VStack(spacing: 12) {
            property("Status") {
                if let lane = board.lanes.first(where: { $0.id == destination }) {
                    StatusIcon(status: lane.status)
                    Text(lane.name)
                }
            } choices: {
                ForEach(board.lanes, id: \.id) { lane in
                    choice(lane.name, selected: lane.id == destination) {
                        StatusIcon(status: lane.status)
                    } apply: { destination = lane.id }
                }
            }
            property("Priority") {
                PriorityIcon(priority: priority)
                Text(priority.title)
            } choices: {
                ForEach(Priority.all, id: \.self) { value in
                    choice(value.title, selected: value == priority) {
                        PriorityIcon(priority: value)
                    } apply: { priority = value }
                }
            }
            property("Type") {
                if let type = board.types.first(where: { $0.kind == kind }) {
                    KindIcon(style: type.style)
                    Text(type.name)
                }
            } choices: {
                ForEach(board.types, id: \.id) { type in
                    choice(type.name, selected: type.kind == kind) {
                        KindIcon(style: type.style)
                    } apply: { kind = type.kind }
                }
            }
            property("Module") {
                Image(systemName: "shippingbox")
                Text(board.modules.first { $0.id == module }?.name ?? "No module")
            } choices: {
                choice("No module", selected: module == nil) {
                    Image(systemName: "minus.circle")
                } apply: { module = nil }
                ForEach(board.modules, id: \.id) { value in
                    choice(value.name, selected: module == value.id) {
                        Image(systemName: "shippingbox")
                    } apply: { module = value.id }
                }
            }
            HStack {
                Label("Due date", systemImage: "calendar").foregroundStyle(.secondary)
                Spacer()
                Toggle("Due date", isOn: Binding(get: { due != nil }, set: { due = $0 ? Day.today : nil }))
                    .labelsHidden().toggleStyle(.switch)
            }.padding(.horizontal, 16).frame(minHeight: 44).phoneGlass(Capsule(), interactive: false)
            if due != nil {
                DatePicker("Due date", selection: Binding(get: { Day.date(from: due) ?? .now },
                                                     set: { due = Day.string(from: $0) }), displayedComponents: .date)
                    .datePickerStyle(.compact).labelsHidden().padding(.bottom, 10)
            }
        }.animation(.easeInOut(duration: 0.18), value: expanded)
    }

    private func property<Value: View, Choices: View>(_ name: String, @ViewBuilder value: () -> Value,
                                                       @ViewBuilder choices: () -> Choices) -> some View {
        let open = expanded == name
        return VStack(spacing: 0) {
            Button { expanded = open ? nil : name } label: {
                HStack {
                    Text(name).foregroundStyle(.secondary)
                    Spacer()
                    value()
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            if open {
                Divider()
                choices()
            }
        }
        .padding(.horizontal, 16)
        .phoneGlass(RoundedRectangle(cornerRadius: 22), interactive: false)
    }

    private func choice<Icon: View>(_ name: String, selected: Bool, @ViewBuilder icon: () -> Icon,
                                    apply: @escaping () -> Void) -> some View {
        Button {
            apply()
            expanded = nil
        } label: {
            HStack(spacing: 12) {
                icon().frame(width: 24)
                Text(name)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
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
