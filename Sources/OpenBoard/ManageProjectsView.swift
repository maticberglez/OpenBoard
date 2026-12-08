import OpenBoardCore
import SwiftUI

/// Every project in one list: drag to change the sidebar order, archive, restore, or delete. Archived
/// projects leave the sidebar and wait here.
struct ManageProjectsView: View {
    let model: AppModel
    @ViewState private var all: [Project] = []
    @ViewState private var editedProject: EditedProject?
    @ViewState private var pendingDeletion: Project?
    @Environment(\.dismiss) private var dismiss

    private var active: [Project] {
        all.filter { !$0.archived }
    }

    private var archived: [Project] {
        all.filter(\.archived)
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                Section("In the sidebar") {
                    if active.isEmpty {
                        Text("No projects.").foregroundStyle(.secondary)
                    }
                    ForEach(active, id: \.id) { project in
                        row(project) {
                            Button("Archive") { change { model.archiveProject(project) } }
                                .glassButton()
                        }
                    }
                    .onMove { from, to in
                        guard let index = from.first else { return }
                        let moved = active[index]
                        change { model.moveProject(moved.id, to: to > index ? to - 1 : to) }
                    }
                }
                Section("Archived") {
                    if archived.isEmpty {
                        Text("Archived projects show here.").foregroundStyle(.secondary)
                    }
                    ForEach(archived, id: \.id) { project in
                        row(project) {
                            Button("Restore") { change { model.restoreProject(project) } }
                                .glassButton()
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))

            HStack {
                Button("Trash…", systemImage: "trash") { model.showsTrash = true }
                    .glassButton()
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 460, height: 440)
        .onAppear { all = model.allProjects() }
        .sheet(item: $editedProject, onDismiss: { all = model.allProjects() }) { edited in
            ProjectSettingsView(model: model, project: edited.project)
        }
        .confirmationDialog(
            "Move “\(pendingDeletion?.name ?? "")” to Trash?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { project in
            Button("Move to Trash", role: .destructive) { change { model.deleteProject(project) } }
        } message: { _ in
            Text("The project moves to Trash with its lanes, labels, modules, and tasks.")
        }
        .onChange(of: model.projects.map(\.id)) { all = model.allProjects() }
    }

    private func row(_ project: Project, @ViewBuilder actions: () -> some View) -> some View {
        HStack(spacing: 10) {
            ProjectTile(icon: project.icon, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name)
            }
            Spacer()
            Button { editedProject = EditedProject(project: project) } label: {
                Image(systemName: "square.and.pencil")
            }
            .glassButton(circle: true)
            .controlSize(.small)
            .help("Edit Project…")
            .accessibilityLabel("Edit \(project.name)")
            actions()
                .controlSize(.small)
            Button {
                pendingDeletion = project
            } label: {
                Image(systemName: "trash")
            }
            .glassButton(circle: true)
            .controlSize(.small)
            .help("Move to Trash…")
        }
        .padding(.vertical, 2)
    }

    private func change(_ action: () -> Void) {
        action()
        all = model.allProjects()
    }
}
