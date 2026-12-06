import AppKit
import OpenBoardCore
import SwiftUI

/// The same label-only dialog from a task, its draft, or the board filters.
struct CreateLabelMenuItem: View {
    let model: AppModel
    let project: Project
    var onCreate: (TaskLabel) -> Void = { _ in }

    var body: some View {
        Button {
            Self.present(model: model, project: project, onCreate: onCreate)
        } label: {
            Label("New Label…", systemImage: "plus")
        }
    }

    static func present(model: AppModel, project: Project, onCreate: (TaskLabel) -> Void = { _ in }) {
        let width: CGFloat = 284
        let name = NSTextField(string: "")
        name.placeholderString = "Label name"
        name.setAccessibilityLabel("Label name")
        var color = Palette.tokens[0]
        let colors = NSHostingView(rootView: NewLabelColors { color = $0 })
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 62))
        name.frame = NSRect(x: 0, y: 38, width: width, height: 24)
        name.autoresizingMask = [.width]
        colors.frame = NSRect(x: 0, y: 0, width: width, height: 28)
        colors.autoresizingMask = [.width]
        fields.addSubview(name)
        fields.addSubview(colors)

        let alert = NSAlert()
        alert.messageText = "New Label"
        alert.informativeText = "Add a label to \(project.name)."
        alert.accessoryView = fields
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name

        while alert.runModal() == .alertFirstButtonReturn {
            let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                alert.informativeText = "Enter a name for the label."
                continue
            }
            guard let label = model.createLabel(named: title, color: color, in: project)
            else { return }
            onCreate(label)
            return
        }
    }
}

private struct NewLabelColors: View {
    @ViewState private var selection = Palette.tokens[0]
    let onSelect: (String) -> Void

    var body: some View {
        ColorSwatches(selection: Binding(
            get: { selection },
            set: { selection = $0; onSelect($0) }
        ))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Label color")
    }
}
