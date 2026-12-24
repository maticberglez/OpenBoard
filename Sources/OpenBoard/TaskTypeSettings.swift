#if !MOBILE
import OpenBoardCore
#endif
import SwiftUI

extension TaskType {
    var kind: TaskKind {
        switch id {
        case "task": .task
        case "bug": .bug
        case "feature": .feature
        case "improvement": .improvement
        default: .custom(id: id)
        }
    }

    var style: TaskKindStyle {
        TaskKindStyle(title: name, symbol: symbol, color: HSB(hex: color)?.color ?? Palette.color(color))
    }
}

#if !MOBILE
struct TaskTypeSettings: View {
    let model: AppModel

    var body: some View {
        TaskTypeManager(model: model, initialSelection: nil)
    }
}

private struct TaskTypeManager: View {
    let model: AppModel
    let close: (() -> Void)?
    let onCreate: (TaskType) -> Void
    @ViewState private var selectedID: String?
    @ViewState private var editing: TaskTypeEdit?
    @ViewState private var removing: TaskType?

    init(model: AppModel, initialSelection: String?, close: (() -> Void)? = nil,
         onCreate: @escaping (TaskType) -> Void = { _ in }) {
        self.model = model
        self.close = close
        self.onCreate = onCreate
        _selectedID = State(initialValue: initialSelection ?? model.taskTypes.first?.id)
    }

    private var selected: TaskType? {
        model.taskTypes.first { $0.id == selectedID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if close != nil {
                Text("Manage Task Types")
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 18)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(model.taskTypes, id: \.id) { type in
                            typeRow(type)
                                .id(type.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                }
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    let types = model.taskTypes
                    guard let index = types.firstIndex(where: { $0.id == selectedID }) else { return .ignored }
                    let next = index + (press.key == .upArrow ? -1 : 1)
                    if types.indices.contains(next) {
                        selectedID = types[next].id
                        scroll.scrollTo(types[next].id)
                    }
                    return .handled
                }
            }
            .accessibilityLabel("Task types")
            HStack(spacing: 8) {
                Button { editing = .init() } label: { Label("Add", systemImage: "plus") }
                    .glassButton()
                Button {
                    if let selected { editing = .init(selected) }
                } label: { Label("Edit", systemImage: "pencil") }
                    .glassButton()
                    .disabled(selected?.id.hasPrefix("custom:") != true)
                Button(role: .destructive) {
                    removing = selected
                } label: { Label("Remove", systemImage: "trash") }
                    .glassButton()
                    .disabled(selected == nil || model.taskTypes.count <= 1)
                Spacer()
                if let close {
                    Button("Done", action: close)
                        .glassButton(prominent: true)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.vertical, 18)
        .onChange(of: model.taskTypes, initial: true) { _, types in
            if !types.contains(where: { $0.id == selectedID }) { selectedID = types.first?.id }
        }
        .modifier(TaskTypeDialogs(model: model, editing: $editing, removing: $removing, onCreate: {
            selectedID = $0.id
            onCreate($0)
        }))
    }

    private func typeRow(_ type: TaskType) -> some View {
        let isSelected = selectedID == type.id
        return Button {
            selectedID = type.id
        } label: {
            HStack(spacing: 8) {
                KindIcon(style: type.style, size: 20)
                Text(type.name)
                    .font(.system(size: 15))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.gray.opacity(0.23) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct TaskTypeMenu: View {
    let model: AppModel
    @Binding var selection: TaskKind
    @ViewState private var managesTypes = false

    var body: some View {
        let style = model.kindStyle(selection)
        BoardChoiceMenu(title: style.title, symbol: style.symbol, selection: $selection,
                        options: model.taskKinds.map { kind in
                            let style = model.kindStyle(kind)
                            return (kind, style.title, style.symbol)
                        },
                        icon: { AnyView(KindIcon(style: model.kindStyle($0))) },
                        footer: { dismiss in
                            AnyView(Button {
                                dismiss()
                                DispatchQueue.main.async { managesTypes = true }
                            } label: {
                                Label("Manage Task Types…", systemImage: "slider.horizontal.3")
                            }.glassButton())
                        })
            .accessibilityLabel("Task type")
            .accessibilityValue(style.title)
            .sheet(isPresented: $managesTypes) {
                TaskTypeManager(model: model, initialSelection: model.taskTypes.first { $0.kind == selection }?.id,
                                close: { managesTypes = false }) { selection = $0.kind }
                    .frame(width: 440, height: 360)
            }
            .onChange(of: model.taskKinds, initial: true) { _, available in
                if !available.contains(selection) { selection = model.defaultTaskKind }
            }
    }
}

private struct TaskTypeEdit: Identifiable {
    let type: TaskType
    var id: String { type.id }

    init(_ type: TaskType = TaskType(id: "", name: "", symbol: "tag", color: "blue")) {
        self.type = type
    }
}

private struct TaskTypeDialogs: ViewModifier {
    let model: AppModel
    @Binding var editing: TaskTypeEdit?
    @Binding var removing: TaskType?
    var onCreate: (TaskType) -> Void = { _ in }

    func body(content: Content) -> some View {
        content
            .sheet(item: $editing) { request in
                TaskTypeEditor(model: model, draft: request.type) { saved in
                    if request.type.id.isEmpty, let saved { onCreate(saved) }
                    editing = nil
                }
            }
            .alert("Remove task type?", isPresented: Binding(
                get: { removing != nil },
                set: { if !$0 { removing = nil } }
            ), presenting: removing) { type in
                Button("Remove", role: .destructive) { model.deleteTaskType(type) }
                Button("Cancel", role: .cancel) {}
            } message: { type in
                if let replacement = model.taskTypes.first(where: { $0.id != type.id }) {
                    Text("Tasks using “\(type.name)” will change to “\(replacement.name)”.")
                }
            }
    }
}

private struct TaskTypeEditor: View {
    let model: AppModel
    @ViewState var draft: TaskType
    let finish: (TaskType?) -> Void
    @ViewState private var validationMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.id.isEmpty ? "New Task Type" : "Edit Task Type").font(.title2.weight(.semibold))
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Name", text: $draft.name)
                    Text("Color").font(.headline)
                    ColorSwatches(selection: $draft.color)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Task type color")
                    Text("Icon").font(.headline)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
                        ForEach(model.store.taskTypeSymbols(), id: \.self) { symbol in
                            Button { draft.symbol = symbol } label: {
                                Image(systemName: symbol)
                            }
                            .glassButton(prominent: draft.symbol == symbol, circle: true)
                            .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " "))
                            .accessibilityAddTraits(draft.symbol == symbol ? .isSelected : [])
                        }
                    }
                }
                VStack(spacing: 10) {
                    Text("Preview").font(.caption).foregroundStyle(.secondary)
                    KindIcon(style: draft.style, size: 44)
                    Text(draft.name.isEmpty ? "Task type" : draft.name)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .frame(width: 112)
                .padding(.vertical, 16)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            }
            if let validationMessage {
                Text(validationMessage).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { finish(nil) }
                    .glassButton()
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 500)
    }

    private func save() {
        if let saved = model.saveTaskType(draft) {
            finish(saved)
        } else {
            validationMessage = model.errorMessage
            model.errorMessage = nil
        }
    }
}
#endif
