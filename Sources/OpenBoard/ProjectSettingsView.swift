import OpenBoardCore
import SwiftUI

/// Project name and appearance, as a sheet over the main window.
struct ProjectSettingsView: View {
    let model: AppModel
    @ViewState private var draft: Project
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, project: Project) {
        self.model = model
        _draft = State(initialValue: project)
    }

    @ViewState private var showsTheme = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Edit Project").font(.headline)
                Spacer()
                Button("Edit Theme…", systemImage: "paintpalette") { showsTheme.toggle() }
                    .glassButton()
                    .appKitPopover(isPresented: $showsTheme, arrowEdge: .bottom) {
                        ThemeEditor(project: draft, preview: { edited in
                            draft.themeColors = edited.themeColors
                            draft.themeMode = edited.themeMode
                            draft.themeIntensity = edited.themeIntensity
                            draft.themeGrain = edited.themeGrain
                        })
                    }
            }

            HStack(alignment: .top, spacing: 12) {
                ProjectTile(icon: draft.icon, size: 40)
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Name", text: $draft.name)
                        .textFieldStyle(.plain)
                        .font(.title3.weight(.semibold))
                    TextField("Description", text: $draft.notes, prompt: Text("What this project is for"), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .lineLimit(2...4)
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            IconPicker(icon: $draft.icon, fullWidth: true)

            HStack(spacing: 12) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .glassButton()
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    if model.updateProject(draft) { dismiss() }
                }
                .glassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ProjectLabelsView: View {
    let model: AppModel
    let project: Project
    @ViewState private var newLabelName = ""
    @ViewState private var newLabelColor = "blue"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Labels") {
                    ForEach(model.labels(forProject: project.id), id: \.id) { label in
                        LabelRow(model: model, label: label)
                    }
                    HStack(spacing: 8) {
                        ColorDotMenu(selection: $newLabelColor)
                        TextField("New label", text: $newLabelName, prompt: Text("New label"))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .onSubmit(addLabel)
                        Button("Add", action: addLabel)
                            .disabled(newLabelName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
        }
        .frame(width: 460, height: 360)
    }

    private func addLabel() {
        guard !newLabelName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        guard model.createLabel(named: newLabelName, color: newLabelColor, in: project) != nil else { return }
        newLabelName = ""
    }
}

private struct LabelRow: View {
    let model: AppModel
    let label: TaskLabel
    @ViewState private var name: String
    @ViewState private var color: String
    @ViewState private var confirmsDeletion = false

    init(model: AppModel, label: TaskLabel) {
        self.model = model
        self.label = label
        _name = State(initialValue: label.name)
        _color = State(initialValue: label.color)
    }

    var body: some View {
        HStack(spacing: 8) {
            ColorDotMenu(selection: $color)
            TextField("Label", text: $name)
                .labelsHidden()
                .textFieldStyle(.plain)
                .onSubmit(save)
            if name.trimmingCharacters(in: .whitespacesAndNewlines) != label.name {
                Button("Save", action: save)
                    .glassButton()
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button(role: .destructive) {
                confirmsDeletion = true
            } label: {
                Image(systemName: "trash")
            }
            .glassButton(circle: true)
            .controlSize(.small)
            .help("Delete label")
        }
        .confirmationDialog("Delete “\(label.name)”?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Delete Label", role: .destructive) { model.deleteLabel(label) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the label from tasks that use it.")
        }
        .onChange(of: color) { save() }
    }

    private func save() {
        var edited = label
        edited.name = name
        edited.color = color
        model.updateLabel(edited)
    }
}

struct ColorSwatches: View {
    @Binding var selection: String
    var body: some View {
        HStack(spacing: 8) {
            ForEach(Palette.tokens, id: \.self) { token in
                Button {
                    selection = token
                } label: {
                    Circle()
                        .fill(Palette.color(token).gradient)
                        .frame(width: 20, height: 20)
                        .overlay {
                            if selection == token {
                                Circle().strokeBorder(.primary.opacity(0.8), lineWidth: 2).padding(-3)
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(token.capitalized)
                .accessibilityLabel(token.capitalized)
                .accessibilityAddTraits(selection == token ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// A color dot that opens the swatches in a popover. Menus on macOS drop custom shapes from their labels.
private struct ColorDotMenu: View {
    @Binding var selection: String
    @ViewState private var isPicking = false

    var body: some View {
        Button {
            isPicking = true
        } label: {
            Circle()
                .fill(Palette.color(selection).gradient)
                .frame(width: 14, height: 14)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Label color")
        .appKitPopover(isPresented: $isPicking, arrowEdge: .bottom) {
            ColorSwatches(selection: Binding(
                get: { selection },
                set: {
                    selection = $0
                    isPicking = false
                }
            ))
            .padding(12)
        }
    }
}
