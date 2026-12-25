import OpenBoardCore
import SwiftUI

enum TrashRetention: String, CaseIterable {
    case twoWeeks, month, never

    var days: Int? {
        switch self {
        case .twoWeeks: 14
        case .month: 30
        case .never: nil
        }
    }

    var title: String {
        if let days { return "After \(days) days" }
        return "Never"
    }
}

extension AppModel {
    func purgeExpiredTrash() {
        let retention = defaults.choice(SettingKey.trashRetention, default: TrashRetention.never)
        guard let days = retention.days else { return }
        let cutoff = Int64(Date().timeIntervalSince1970 * 1000) - Int64(days) * 86_400_000
        if attempt({ try store.purgeTrash(before: cutoff) }) == true {
            trashRevision += 1
        }
    }

    func trashItems() -> [TrashItem] {
        attempt { try store.trashedItems() } ?? []
    }

    func restoreTrashItem(_ item: TrashItem) {
        attempt { try store.restoreFromTrash(kind: item.kind, id: item.id) }
        withTransaction(\.animateTaskChanges, item.kind == .task) { reload() }
        trashRevision += 1
    }

    func deleteTrashItem(_ item: TrashItem) {
        attempt { try store.deleteFromTrash(kind: item.kind, id: item.id) }
        trashRevision += 1
    }
}

struct TrashView: View {
    let model: AppModel
    @ViewState private var items: [TrashItem] = []
    @ViewState private var pendingDeletion: TrashItem?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Trash", systemImage: "trash")
                    .font(.headline)
                Spacer()
            }
            .padding(16)
            Divider()
            if items.isEmpty {
                ContentUnavailableView("Trash Is Empty", systemImage: "trash",
                                       description: Text("Deleted tasks and projects will appear here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items, id: \.id) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.kind == .project ? "folder" : "checkmark.square")
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).lineLimit(1)
                            Text(item.projectName ?? "Project")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Date(timeIntervalSince1970: Double(item.trashedAt) / 1000), format: .dateTime.month(.abbreviated).day())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Restore") { model.restoreTrashItem(item) }
                            .glassButton()
                        Button(role: .destructive) { pendingDeletion = item } label: {
                            Image(systemName: "trash")
                        }
                        .glassButton(circle: true)
                        .accessibilityLabel("Delete permanently")
                        .help("Delete Permanently…")
                    }
                    .controlSize(.small)
                    .padding(.vertical, 3)
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .glassButton()
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
        }
        .frame(width: 540, height: 420)
        .onAppear { items = model.trashItems() }
        .onChange(of: model.trashRevision) { items = model.trashItems() }
        .alert(
            "Permanently delete “\(pendingDeletion?.title ?? "")”?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { item in
            Button("Delete Permanently", role: .destructive) { model.deleteTrashItem(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.kind == .project
                 ? "This permanently deletes the project and all its work items."
                 : "This permanently deletes the task and its attachments.")
        }
    }
}
