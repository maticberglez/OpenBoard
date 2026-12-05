import OpenBoardCore
import SwiftUI

/// The New Project form, as a sidebar page after the last project (like Arc's "Create a Space"). The
/// tile and theme follow every change; nothing is saved until Create.
struct NewProjectPage: View {
    @Bindable var model: AppModel
    @ViewState private var isPickingIcon = false
    @FocusState private var isNameFocused: Bool

    private var draft: Project {
        model.projectDraft ?? model.emptyProjectDraft
    }

    var body: some View {
        let draft = draft
        ScrollView {
            VStack(spacing: 14) {
                ProjectTile(icon: draft.icon, size: 44)
                    .padding(.top, 18)
                    .animation(.snappy(duration: 0.2), value: draft.icon)
                VStack(spacing: 4) {
                    Text("New Project")
                        .font(.title3.weight(.semibold))
                    Text("Each project gets its own page and colors.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 6) {
                    Button {
                        isPickingIcon.toggle()
                    } label: {
                        ProjectGlyph(icon: draft.icon, size: 13)
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                            .liquidGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("Icon and color")
                    .appKitPopover(isPresented: $isPickingIcon, arrowEdge: .trailing) {
                        IconPicker(icon: field(\.icon, draft))
                    }
                    TextField("Project name", text: field(\.name, draft))
                        .glassField()
                        .focused($isNameFocused)
                        .onSubmit(create)
                }

                Button {
                    model.themeEditorProjectID = SpacePager.draftID
                } label: {
                    Label("Choose a Theme…", systemImage: "paintpalette")
                        .frame(maxWidth: .infinity)
                }
                .glassButton()
                .controlSize(.large)
                .appKitPopover(isPresented: isEditingTheme, arrowEdge: .trailing) {
                    ThemeEditor(model: model, project: draft)
                }

                VStack(spacing: 12) {
                    Button(action: create) {
                        Text("Create Project")
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton(prominent: true)
                    .controlSize(.large)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel", role: .cancel) { model.cancelNewProject() }
                        .glassButton()
                        .help("Cancel (Escape)")
                }
                .padding(.top, 10)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.never)
        .onExitCommand { model.cancelNewProject() }
        .task(id: model.projectDraft != nil) {
            guard model.projectDraft != nil else { return }
            // Focus once the page is in the window; setting it during the first layout can be lost.
            try? await Task.sleep(for: .milliseconds(80))
            isNameFocused = true
        }
    }

    /// A field of the draft. `shown` stands in while the form slides away after the draft is gone.
    private func field<Value>(_ keyPath: WritableKeyPath<Project, Value>, _ shown: Project) -> Binding<Value> {
        Binding(
            get: { (model.projectDraft ?? shown)[keyPath: keyPath] },
            set: { model.projectDraft?[keyPath: keyPath] = $0 }
        )
    }

    private var isEditingTheme: Binding<Bool> {
        Binding(
            get: { model.themeEditorProjectID == SpacePager.draftID },
            set: { if !$0 && model.themeEditorProjectID == SpacePager.draftID { model.themeEditorProjectID = nil } }
        )
    }

    private func create() {
        guard model.projectDraft != nil, !draft.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.createDraftProject()
    }
}

private extension View {
    /// A plain text field on a glass capsule, like the controls around it.
    func glassField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .liquidGlass(in: Capsule())
    }
}
