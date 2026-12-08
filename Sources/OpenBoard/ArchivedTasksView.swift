import OpenBoardCore
import SwiftUI

struct ArchivedTasksView: View {
    let model: AppModel
    let project: Project
    let scrollProxy: ScrollViewProxy
    let titleFont: Font

    private static let pageSize = 10
    @ViewState private var tasks: [TaskItem]?
    @ViewState private var visibleCount = Self.pageSize
    @ViewState private var pendingDeletion: TaskItem?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExpanded: Bool { model.archiveRequest?.projectID == project.id }
    private var headingID: String { "archive-\(project.id)" }
    private var animation: Animation? { reduceMotion ? nil : .smooth(duration: 0.3) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if isExpanded {
                    withAnimation(animation) { model.archiveRequest = nil }
                } else {
                    withAnimation(animation) { model.showArchive(in: project) }
                }
            } label: {
                Label(isExpanded ? "Hide Archive" : "View Archive", systemImage: "archivebox")
            }
            .glassButton()
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .center)
            .scrollTransition(.interactive, axis: .vertical) { content, phase in
                content.opacity(phase.isIdentity ? 1 : 0)
            }
            .id(headingID)

            if isExpanded, let tasks {
                archiveRows(tasks)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: model.archiveRequest) {
            guard isExpanded else {
                tasks = nil
                visibleCount = Self.pageSize
                return
            }
            withAnimation(animation) { reload() }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(animation) { scrollProxy.scrollTo(headingID, anchor: .top) }
        }
        .onChange(of: model.tasks) { if isExpanded { reload() } }
        .onChange(of: visibleCount) { previousCount, count in
            guard count > previousCount, let tasks, tasks.indices.contains(previousCount) else { return }
            withAnimation(animation) { scrollProxy.scrollTo(tasks[previousCount].id, anchor: .top) }
        }
        .confirmationDialog(
            "Move “\(pendingDeletion?.title ?? "")” to Trash?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { task in
            Button("Move to Trash", role: .destructive) {
                withAnimation(animation) {
                    model.deleteTask(task)
                    reload()
                }
            }
        } message: { _ in
            Text("You can restore this task from Trash.")
        }
    }

    private func archiveRows(_ tasks: [TaskItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            if tasks.isEmpty {
                Text("Nothing archived")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
            ForEach(tasks.prefix(visibleCount), id: \.id) { task in
                row(task).id(task.id)
            }
            if tasks.count > visibleCount {
                Button("Show More") {
                    withAnimation(animation) { visibleCount += Self.pageSize }
                }
                .glassButton()
                .controlSize(.small)
            }
        }
    }

    private func row(_ task: TaskItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: Board.cardCorner)
        return HStack(spacing: 8) {
            Button {
                model.openArchivedTask(task)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "archivebox")
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.title)
                            .font(titleFont)
                            .lineLimit(3)
                        if let archivedAt = task.archivedAt {
                            let date = Date(timeIntervalSince1970: Double(archivedAt) / 1000)
                            Text(date, format: .relative(presentation: .named))
                                .font(.caption)
                        }
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open archived task")

            Button {
                withAnimation(animation) {
                    model.restoreTask(task)
                    reload()
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .glassButton(circle: true)
            .controlSize(.small)
            .accessibilityLabel("Restore task")
            .help("Restore task")

            Button {
                pendingDeletion = task
            } label: {
                Image(systemName: "trash")
            }
            .glassButton(circle: true)
            .controlSize(.small)
            .accessibilityLabel("Move to Trash")
            .help("Move to Trash…")
        }
        .padding(8)
        .background(.secondary.opacity(0.06), in: shape)
        .overlay {
            shape.strokeBorder(.secondary.opacity(0.38), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .allowsHitTesting(false)
        }
    }

    private func reload() {
        tasks = model.archivedTasks(forProject: project.id)
    }
}
