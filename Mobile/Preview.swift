#if os(macOS)
import SwiftUI

@MainActor
func snapshot(_ board: MobileBoard) {
    Task {
        let window = NSApp.windows.first { $0.isVisible }!
        let view = window.contentView!
        await checkLaneReturn(board, in: view)
        if ProcessInfo.processInfo.environment["MOBILE_LANE_ONLY"] == "1" { NSApp.terminate(nil); return }
        for dark in [false, true] {
            board.previewScheme = dark ? .dark : .light
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for mode in ["kanban", "list", "spaces", "task", "editing", "move"] {
                board.options.list = mode == "list"
                if mode == "editing" {
                    guard let editor = findEditor(view) else { preconditionFailure("Missing live note editor") }
                    precondition(editor.string.contains("Launch with confidence"))
                    precondition(!editor.string.contains("<"))
                    window.makeFirstResponder(editor)
                    editor.scrollToVisible(editor.bounds)
                } else {
                    board.panel = mode == "spaces" ? .sidebar : nil
                }
                if mode == "task", var example = board.tasks.first {
                    example.notes = "<strong>Launch</strong> with <span style=\"color: green\">confidence</span>\n- [ ] Review <em>copy</em>\n- [x] Check links"
                    board.panel = .task(example)
                }
                if mode == "move" { board.moving = board.tasks.first }
                try? await Task.sleep(for: .milliseconds(650))
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let path = "/tmp/mobile-\(mode)-\(dark ? "dark" : "light").png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
                if mode == "move" {
                    let lane = board.lanes.first { $0.status == .done }!
                    let rect = board.targets[lane.id]!
                    precondition(board.target(at: CGPoint(x: rect.midX, y: rect.midY))?.id == lane.id)
                    precondition(board.target(at: .zero) == nil)
                    board.cancelMove()
                }
            }
        }
        checkNoteTools()
        checkRichEditor()
        board.panel = nil
        let first = board.project!
        let lane = board.lanes.first { $0.status == .todo }!
        let done = board.lanes.first { $0.status == .done }!
        let original = board.read { try $0.createTask(laneId: lane.id, title: "Check mobile", atTop: true) }!
        var edit = original
        edit.priority = .urgent
        edit.labelIds = [board.labels.first!.id]
        edit.moduleId = board.modules.first!.id
        edit.notes = "Verify metadata"
        edit.dueDate = Day.today
        precondition(board.change { _ = try $0.saveTaskEdit(task: edit, expected: original, pendingImages: [], pruneAttachments: false) })
        board.options.priority = .urgent
        board.options.sort = .priority
        precondition(board.cards(lane).contains { $0.id == edit.id && $0.labelIds == edit.labelIds })
        board.select(board.projects[1])
        precondition(board.options.priority == nil)
        board.select(first)
        precondition(board.options.priority == .urgent && board.options.sort == .priority)
        board.moving = edit
        board.finishMove(to: done)
        precondition(board.moving == nil && board.options.lane == done.id)
        precondition(board.cards(done).contains { $0.id == edit.id })
        precondition(board.change { _ = try $0.archiveTask(id: edit.id) })
        precondition(board.archived.contains { $0.id == edit.id })
        precondition(board.change { _ = try $0.restoreTask(id: edit.id) })
        precondition(board.tasks.contains { $0.id == edit.id })
        print("Mobile board checks passed")
        NSApp.terminate(nil)
    }
}

// Check the rendered scroll offset as well as saved state. Either can reset independently.
@MainActor
private func checkLaneReturn(_ board: MobileBoard, in view: NSView) async {
    func offset(_ root: NSView) -> CGFloat? {
        if let scroll = root as? NSScrollView, let document = scroll.documentView,
           document.bounds.width > scroll.bounds.width * 2 {
            return scroll.contentView.bounds.minX
        }
        for child in root.subviews {
            if let x = offset(child) { return x }
        }
        return nil
    }
    var initial = board.options
    initial.lane = initial.lane ?? board.visibleLanes.first?.id
    let lane = board.visibleLanes.first { $0.status == .doing }!
    try? await Task.sleep(for: .milliseconds(350))
    board.options.lane = lane.id
    try? await Task.sleep(for: .milliseconds(500))
    guard let before = offset(view), before > 100 else { preconditionFailure("Could not reach In Progress: \(String(describing: offset(view)))") }
    board.options.list.toggle()
    try? await Task.sleep(for: .milliseconds(500))
    precondition(board.options.list && board.options.lane == lane.id, "List discarded the selected lane")
    board.options.list.toggle()
    try? await Task.sleep(for: .milliseconds(500))
    guard let after = offset(view), abs(after - before) < 1, board.options.lane == lane.id else {
        preconditionFailure("Kanban reset: \(before) -> \(String(describing: offset(view))), saved \(String(describing: board.options.lane))")
    }
    print("Kanban → List → Kanban retained \(lane.name) at \(after)")
    board.options = initial
    try? await Task.sleep(for: .milliseconds(350))
}

@MainActor
private func findEditor(_ view: NSView) -> NSTextView? {
    if let editor = view as? NSTextView, editor.delegate is NoteSession { return editor }
    for child in view.subviews {
        if let editor = findEditor(child) { return editor }
    }
    return nil
}

private func checkNoteTools() {
    var edit = NoteEdit(text: "🌱 Test", range: NSRange(location: 3, length: 4))
    edit.block(MarkdownBlockCommand.all.first { $0.id == "check" }!)
    precondition(edit.text == "- [ ] 🌱 Test")
    edit.replace("\n")
    edit.continueList()
    precondition(edit.text.hasSuffix("\n- [ ] "))
    edit.replace("\n")
    edit.continueList()
    precondition(edit.text == "- [ ] 🌱 Test\n")
    edit.replace("/h2")
    edit.block(MarkdownBlockCommand.all.first { $0.id == "h2" }!)
    precondition(edit.text.hasSuffix("\n## "))
}

@MainActor
private func checkRichEditor() {
    let source = "# Plans\n- [ ] <strong>Test</strong> <span style=\"color: red\">today</span>\n![Image](openboard-attachment://1)"
    let display = RichNote.render(source)
    precondition(!display.string.contains("<") && !display.string.contains("#") && !display.string.contains("://"))
    precondition(RichNote.encode(display) == source)
    let session = NoteSession()
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 200))
    session.view = editor
    editor.delegate = session
    session.display("🌱 Hello")
    editor.setSelectedRange(NSRange(location: 3, length: 5))
    session.toggle("<strong>")
    precondition(editor.string == "🌱 Hello")
    precondition(RichNote.encode(editor.attributedString()) == "🌱 <strong>Hello</strong>")
    editor.setSelectedRange(NSRange(location: 8, length: 0))
    session.toggle("<em>")
    editor.insertText("!", replacementRange: editor.selectedRange())
    precondition(editor.string == "🌱 Hello!")
    precondition(RichNote.encode(editor.attributedString()).contains("<em>!</em>"))
    let saved = RichNote.encode(editor.attributedString())
    let reopened = RichNote.render(saved)
    precondition(reopened.string == editor.string)
    precondition((reopened.attribute(RichNote.tags, at: 8, effectiveRange: nil) as? [String])?.contains("<em>") == true)
    session.display("- [ ] Item")
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    editor.insertText("!", replacementRange: editor.selectedRange())
    precondition(RichNote.encode(editor.attributedString()) == "- [ ] Item!")
    print("Live formatting, native typing, checklist and attachment checks passed")
}
#endif
