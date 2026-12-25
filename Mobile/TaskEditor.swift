import SwiftUI

struct TaskEditor: View {
    @EnvironmentObject var board: MobileBoard
    let original: TaskItem?
    @ViewState private var reading: Bool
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var titleFocused: Bool
    @StateObject private var session = NoteSession()

    init(original: TaskItem?, lane: String, defaults: BoardOptions = BoardOptions()) {
        self.original = original
        _reading = ViewState(initialValue: original != nil)
        _expected = ViewState(initialValue: original)
        _destination = ViewState(initialValue: lane)
        _title = ViewState(initialValue: original?.title ?? "")
        _notes = ViewState(initialValue: original?.notes ?? "")
        _due = ViewState(initialValue: original?.dueDate)
        _labels = ViewState(initialValue: original?.labelIds ?? Array(defaults.labels.prefix(1)))
        _module = ViewState(initialValue: original?.moduleId ?? defaults.modules.first)
        _priority = ViewState(initialValue: original?.priority ?? defaults.priority ?? .noPriority)
        _kind = ViewState(initialValue: original?.kind ?? defaults.kinds.first ?? .task)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Tool(reading ? "Close" : "Cancel", "xmark") { board.panel = nil }
                Spacer(minLength: 0)
                if let item = expected {
                    Tool(showingHistory ? "Details" : "History", showingHistory ? "doc.text" : "clock.arrow.circlepath") {
                        titleFocused = false
                        session.finish()
                        if !showingHistory {
                            history = board.read { try $0.taskHistory(taskId: item.id) } ?? []
                        }
                        showingHistory.toggle()
                    }
                    if !reading {
                        Tool("Pin", board.pins.contains { $0.itemId == item.id } ? "pin.fill" : "pin") { board.togglePin(item) }
                        Tool("Archive", "archivebox") {
                            if board.change({ _ = try $0.archiveTask(id: item.id) }, refresh: .afterDismissal) { board.panel = nil }
                        }
                    }
                }
                if reading {
                    Button {
                        showingHistory = false
                        reading = false
                    } label: {
                        Label("Edit", systemImage: "pencil").padding(.horizontal, 6).actionPill()
                    }
                } else {
                    Button(action: save) { Text(expected == nil ? "Create task" : "Save").actionPill() }
                        .foregroundStyle(Color.primary)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(.horizontal, 12).padding(.bottom, 6)
            GeometryReader { viewport in
                ScrollView {
                    fields.padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 16)
                        .frame(minHeight: reading && !showingHistory ? viewport.size.height : nil,
                               alignment: .topLeading)
                }.id(showingHistory).id(reading).scrollDismissesKeyboard(.interactively)
            }
        }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if titleFocused {
                    Spacer()
                    Button { titleFocused = false } label: {
                        Text("Done").font(.body.weight(.medium))
                            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                    }.padding(.trailing, 8)
                }
            }
        }
        #endif
    }

    private var titleInput: some View {
        #if os(macOS)
        Text(title.isEmpty ? "Task title" : title)
            .foregroundStyle(.secondary).opacity(title.isEmpty ? 1 : 0)
            // AppKit wraps slightly earlier than the SwiftUI text used to size its editor.
            .padding(.trailing, 22)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .overlay {
                TextEditor(text: $title).scrollContentBackground(.hidden).padding(.horizontal, -5)
            }
        #else
        TextField("Task title", text: $title, axis: .vertical)
            .lineLimit(1...5).textFieldStyle(.plain)
        #endif
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showingHistory {
                TaskHistory(changes: history)
            } else if reading, let item = expected {
                details(item)
            } else {
                titleInput
                    .font(.phoneTitle).padding().tile()
                    .focused($titleFocused).submitLabel(.next)
                    .onSubmit { session.focus() }
                    .onChange(of: title) { old, new in
                        if titleFocused && new == old + "\n" {
                            title = old
                            session.focus()
                        }
                    }
                TaskNotes(notes: $notes, pending: $images, taskID: original?.id, session: session)
                properties
                if !board.labels.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Labels").font(.phoneBody.bold())
                        FlowLayout(spacing: 0) {
                            ForEach(board.labels, id: \.id) { label in
                                Button {
                                    if labels.contains(label.id) { labels.removeAll { $0 == label.id } }
                                    else { labels.append(label.id) }
                                } label: {
                                    LabelPill(label: label, selected: labels.contains(label.id))
                                }
                                .accessibilityAddTraits(labels.contains(label.id) ? .isSelected : [])
                                .padding(.horizontal, 3)
                            }
                        }.padding(.horizontal, -3)
                    }
                }
            }
        }
    }

    private func details(_ item: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                Text(item.title).font(.phoneTitle).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if board.pins.contains(where: { $0.itemId == item.id }) {
                    Image(systemName: "pin.fill").foregroundStyle(.secondary).padding(.top, 5)
                        .accessibilityLabel("Pinned")
                }
            }
            FlowLayout(spacing: 8) {
                if let lane = board.lanes.first(where: { $0.id == item.laneId }) {
                    PhoneChip(detail: true) { StatusIcon(status: lane.status); Text(lane.name) }
                        .accessibilityHint("Status")
                }
                if let type = board.types.first(where: { $0.kind == item.kind }) {
                    PhoneChip(detail: true) { KindIcon(style: type.style, size: 22); Text(type.name) }
                        .accessibilityHint("Type")
                }
                if item.priority != .noPriority {
                    PhoneChip(detail: true, priority: true) { PriorityIcon(priority: item.priority); Text(item.priority.title) }
                        .accessibilityHint("Priority")
                }
                if let due = item.dueDate {
                    PhoneChip(detail: true) { Image(systemName: "calendar"); Text(Day.label(for: due)) }
                        .foregroundStyle(item.status != .done && Day.isOverdue(due) ? Color.red : Color.primary)
                        .accessibilityHint("Due date")
                }
                if let module = board.modules.first(where: { $0.id == item.moduleId }) {
                    PhoneChip(detail: true) { Image(systemName: "shippingbox"); Text(module.name) }
                        .accessibilityHint("Module")
                }
                ForEach(board.labels.filter { item.labelIds.contains($0.id) }, id: \.id) { LabelPill(label: $0, detail: true) }
            }
            if !item.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                TaskNotes(notes: .constant(item.notes), pending: .constant([]), taskID: item.id,
                          session: session, readOnly: true)
            }
            VStack(alignment: .leading, spacing: 3) {
                timestamp("Created", item.createdAt)
                if let updated = history.first?.at, updated > item.createdAt + 1000 { timestamp("Updated", updated) }
                if let completed = item.completedAt { timestamp("Completed", completed) }
            }.font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { history = board.read { try $0.taskHistory(taskId: item.id) } ?? [] }
    }

    private func timestamp(_ label: String, _ milliseconds: Int64) -> some View {
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        return Text("\(label) \(date.formatted(date: .abbreviated, time: .shortened))")
    }

    private var properties: some View {
        VStack(spacing: 14) {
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
                    KindIcon(style: type.style, size: 24)
                    Text(type.name)
                }
            } choices: {
                ForEach(board.types, id: \.id) { type in
                    choice(type.name, selected: type.kind == kind) {
                        KindIcon(style: type.style, size: 24)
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
                ViewThatFits(in: .horizontal) {
                    Label("Due date", systemImage: "calendar").fixedSize()
                    Image(systemName: "calendar").accessibilityLabel("Due date")
                }.foregroundStyle(.secondary)
                Spacer()
                if due != nil {
                    HStack(spacing: 6) {
                        DatePicker("Due date", selection: Binding(get: { Day.date(from: due) ?? .now },
                            set: { due = Day.string(from: $0) }), displayedComponents: .date)
                            .datePickerStyle(.compact).labelsHidden().fixedSize().layoutPriority(1)
                        Button { due = nil } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("Clear due date")
                    }.transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
                } else {
                    Button("Add date") { due = Day.today }.foregroundStyle(Color.primary)
                        .frame(minHeight: 44)
                }
            }.padding(.leading, 16).padding(.trailing, due == nil ? 16 : 6).frame(minHeight: 54).phoneGlass(Capsule(), interactive: false)
            .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: due != nil)
        }.animation(.snappy, value: expanded)
    }

    private func property<Value: View, Choices: View>(_ name: String, @ViewBuilder value: () -> Value,
                                                       @ViewBuilder choices: () -> Choices) -> some View {
        let open = expanded == name
        return VStack(spacing: 0) {
            Button { titleFocused = false; session.finish(); expanded = open ? nil : name } label: {
                HStack {
                    Text(name).foregroundStyle(.secondary).layoutPriority(1)
                    Spacer()
                    HStack(spacing: 8) { value() }.font(.phoneBody).lineLimit(2).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }.frame(minHeight: 50).contentShape(Rectangle())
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
                Text(name).font(.phoneBody)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.primary) }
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
        if board.change({ _ = try $0.saveTaskEdit(task: task, expected: expected, pendingImages: images, pruneAttachments: false) },
                        refresh: original == nil ? .afterDismissal : .regular) {
            board.options.lane = destination
            guard original != nil, let saved = board.tasks.first(where: { $0.id == task.id }) else {
                board.panel = nil
                return
            }
            session.finish()
            titleFocused = false
            self.expected = saved
            images.removeAll()
            expanded = nil
            showingHistory = false
            reading = true
        } else if let space = board.project { board.select(space) }
    }
}

private struct TaskHistory: View {
    let changes: [TaskChange]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text("Task history").font(.phoneTitle).accessibilityAddTraits(.isHeader)
                .padding(.bottom, 8)
            if changes.isEmpty {
                ContentUnavailableView("No changes yet", systemImage: "clock.arrow.circlepath")
            }
            ForEach(changes.indices, id: \.self) { index in
                if index > 0 { Divider().padding(.leading, 32) }
                HistoryEntry(change: changes[index])
            }
        }
    }
}

private struct HistoryEntry: View {
    let change: TaskChange
    @ViewState private var expanded = false

    private var symbol: String {
        switch change.field {
        case "created": "plus.circle"
        case "title": "textformat"
        case "notes": "text.alignleft"
        case "status": "circle.dashed"
        case "type": "square.grid.2x2"
        case "priority": "cellularbars"
        case "due date": "calendar"
        case "module": "shippingbox"
        case "labels": "tag"
        case "archived": "archivebox"
        case "restored": "arrow.uturn.backward"
        case "attachment": "paperclip"
        default: "pencil"
        }
    }

    var body: some View {
        let date = Date(timeIntervalSince1970: Double(change.at) / 1000)
        let old = display(change.oldValue)
        let new = display(change.newValue)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 22, height: 22).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(change.field.capitalized).font(.phoneBody.weight(.semibold)).fixedSize()
                        Spacer(minLength: 8)
                        Text(date.formatted(date: .numeric, time: .shortened)).font(.caption)
                            .foregroundStyle(.secondary).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.field.capitalized).font(.phoneBody.weight(.semibold))
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if change.field == "created" {
                    if !new.isEmpty { Text("In \(new)").foregroundStyle(.secondary) }
                } else if !old.isEmpty || !new.isEmpty {
                    if !old.isEmpty {
                        Text(old).foregroundStyle(.secondary).strikethrough(change.field != "notes")
                            .lineLimit(expanded ? nil : 3)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !old.isEmpty { Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(.secondary) }
                        Text(new.isEmpty ? "Removed" : new).italic(new.isEmpty).lineLimit(expanded ? nil : 3)
                    }
                    if [old, new].contains(where: { $0.count > 70 || $0.contains("\n") }) {
                        Button(expanded ? "Show less" : "Show more") { expanded.toggle() }
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 14)
    }

    private func display(_ value: String) -> String {
        if change.field == "due date", let date = Day.date(from: value) {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        guard change.field == "notes", !value.isEmpty else { return value }
        let note = RichNote.render(value)
        var text = ""
        note.enumerateAttribute(RichNote.source, in: NSRange(location: 0, length: note.length)) { source, range, _ in
            let part = (note.string as NSString).substring(with: range)
            if let marker = source as? String, part == "\u{FFFC}" {
                text += marker == "---" ? "—" : marker.contains("[ ]") ? "☐ " : "☑ "
            } else if let marker = source as? String, marker.hasPrefix("!["), let end = marker.range(of: "](") {
                text += String(marker[..<end.lowerBound].dropFirst(2))
            } else {
                text += part == "•" ? "• " : part
            }
        }
        return text.replacingOccurrences(of: "\u{200B}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
