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
        let name = NSTextField(string: "")
        name.placeholderString = "Label name"
        name.setAccessibilityLabel("Label name")
        let colors = NSPopUpButton(frame: .zero, pullsDown: false)
        colors.setAccessibilityLabel("Label color")
        for token in Palette.tokens {
            colors.addItem(withTitle: token.capitalized)
            let color = NSColor(Palette.color(token))
            colors.item(at: colors.numberOfItems - 1)?.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                color.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
                return true
            }
        }
        colors.selectItem(at: 0)

        let fields = NSStackView(views: [name, colors])
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 10
        fields.frame = NSRect(x: 0, y: 0, width: 250, height: 60)
        name.widthAnchor.constraint(equalTo: fields.widthAnchor).isActive = true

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
            let color = Palette.tokens.indices.contains(colors.indexOfSelectedItem)
                ? Palette.tokens[colors.indexOfSelectedItem] : "gray"
            guard let label = model.createLabel(named: title, color: color, in: project)
            else { return }
            onCreate(label)
            return
        }
    }
}
