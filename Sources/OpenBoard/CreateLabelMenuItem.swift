import AppKit
import OpenBoardCore
import SwiftUI

/// The same label-only dialog from a task, its draft, or the board filters.
struct CreateLabelMenuItem: View {
    let model: AppModel
    let project: Project
    var beforePresent: (() -> Void)? = nil
    var onCreate: (TaskLabel) -> Void = { _ in }

    var body: some View {
        Button {
            if let beforePresent {
                beforePresent()
                DispatchQueue.main.async { Self.present(model: model, project: project, onCreate: onCreate) }
            } else {
                Self.present(model: model, project: project, onCreate: onCreate)
            }
        } label: {
            Label("New Label…", systemImage: "plus")
        }
    }

    static func present(model: AppModel, project: Project, onCreate: @escaping (TaskLabel) -> Void = { _ in }) {
        guard var parent = NSApp.mainWindow ?? NSApp.keyWindow else { return }
        while let child = parent.attachedSheet { parent = child }

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 174),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "New Label"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        let dialog = NewLabelDialog(projectName: project.name, create: { [weak panel, weak parent] name, color in
            guard let panel, let parent else { return }
            let label = model.createLabel(named: name, color: color, in: project)
            parent.endSheet(panel)
            if let label { onCreate(label) }
        }, cancel: { [weak panel, weak parent] in
            if let panel, let parent { parent.endSheet(panel) }
        })
        panel.contentViewController = NSHostingController(
            rootView: dialog.projectTint(SpaceTheme.accent(of: project))
                .modifier(Themed()).defaultAppStorage(Launch.defaults)
        )
        parent.beginSheet(panel)
    }
}

private struct NewLabelDialog: View {
    @ViewState private var name = ""
    @ViewState private var color = Palette.tokens[0]
    @FocusState private var nameFocused: Bool
    let projectName: String
    let create: (String, String) -> Void
    let cancel: () -> Void

    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Label").font(.headline)
            Text("Add a label to \(projectName).").foregroundStyle(.secondary)
            TextField("Label name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity)
                .focused($nameFocused)
                .onSubmit(submit)
            ColorSwatches(selection: $color)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Label color")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .glassButton()
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: submit)
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 340)
        .ignoresSafeArea()
        .onAppear { nameFocused = true }
        .onExitCommand(perform: cancel)
    }

    private func submit() {
        if !title.isEmpty { create(title, color) }
    }
}
