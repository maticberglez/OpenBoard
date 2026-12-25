#if os(macOS)
import SwiftUI

@MainActor
func snapshot(_ board: MobileBoard) {
    Task {
        checkRichEditor()
        let window = NSApp.windows.first { $0.isVisible }!
        let view = window.contentView!
        await checkLaneReturn(board, in: view)
        if ProcessInfo.processInfo.environment["MOBILE_LANE_ONLY"] == "1" { NSApp.terminate(nil); return }
        for dark in [false, true] {
            board.previewScheme = dark ? .dark : .light
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            @MainActor func capture(_ mode: String) throws {
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let prefix = ProcessInfo.processInfo.environment["MOBILE_NARROW"] == "1" ? "narrow-" : ""
                let path = "/tmp/mobile-\(prefix)\(mode)-\(dark ? "dark" : "light").png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            }
            @MainActor func mouse(_ kind: NSEvent.EventType, at point: CGPoint) {
                // Global coordinates include the window title bar.
                let location = CGPoint(x: point.x, y: window.frame.height - point.y)
                let event = NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                NSApp.postEvent(event, atStart: false)
            }
            @MainActor func editTask() async {
                let edit = CGPoint(x: view.bounds.width - 50, y: window.frame.height - window.contentLayoutRect.maxY + 44)
                mouse(.leftMouseDown, at: edit)
                mouse(.leftMouseUp, at: edit)
                try? await Task.sleep(for: .milliseconds(350))
                if findEditor(view)?.isEditable != true { try? capture("failed-edit") }
                precondition(findEditor(view)?.isEditable == true, "Edit did not open the editor")
            }
            @MainActor func tap(_ x: CGFloat, _ y: CGFloat) async {
                let point = CGPoint(x: x, y: window.frame.height - window.contentLayoutRect.maxY + y)
                mouse(.leftMouseDown, at: point)
                try? await Task.sleep(for: .milliseconds(90))
                mouse(.leftMouseUp, at: point)
                try? await Task.sleep(for: .milliseconds(300))
            }
            // Mount the board after the preview window has its final size.
            board.tab = .spaces
            try? await Task.sleep(for: .milliseconds(350))
            let initialSpace = board.project!
            let initialLabels = board.labels
            for mode in ["filtered", "kanban", "list", "alternate", "task", "editing", "code", "blocks", "labels", "create", "spaces", "overview", "recent", "search", "modules", "manage-labels", "types", "lanes", "space-settings", "new-space", "archive", "general", "move"] {
                if ProcessInfo.processInfo.environment["MOBILE_DRAG_ONLY"] == "1", mode == "alternate" { break }
                if mode == "filtered", let item = board.tasks.first(where: { !$0.labelIds.isEmpty }) {
                    if let index = board.labels.firstIndex(where: { $0.id == item.labelIds[0] }) {
                        board.labels[index].name = "QA group B"
                    }
                    board.filter(by: \.labels, value: item.labelIds[0])
                    board.filter(by: \.kinds, value: item.kind)
                }
                if mode == "alternate" { board.select(board.projects[1]) }
                if mode == "task" { board.select(initialSpace) }
                board.options.list = mode == "list"
                if mode == "labels" {
                    guard let editor = findEditor(view), let scroll = editor.enclosingScrollView?.enclosingScrollView,
                          let document = scroll.documentView else { preconditionFailure("Missing task scroll view") }
                    document.scrollToVisible(CGRect(x: 0, y: document.bounds.maxY - 1, width: 1, height: 1))
                } else if mode == "editing" {
                    guard let reader = findEditor(view), !reader.isEditable else { preconditionFailure("Expected read-only notes") }
                    let check = (reader.string as NSString).range(of: "\u{FFFC}").location
                    precondition(check != NSNotFound && !(reader.delegate as! NoteSession).check(at: check))
                    await editTask()
                    guard let editor = findEditor(view) else { preconditionFailure("Missing live note editor") }
                    precondition(editor.string.contains("Launch with confidence"))
                    precondition(!editor.string.contains("<"))
                    window.makeFirstResponder(editor)
                    let session = editor.delegate as! NoteSession
                    session.finish()
                    session.focus()
                    precondition(editor.window?.firstResponder === editor)
                    editor.scrollToVisible(editor.bounds)
                    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
                } else {
                    board.panel = nil
                    board.tab = MainTab(rawValue: mode) ?? .board
                    if mode == "recent" { board.tab = .search; board.searchQuery = "" }
                    if mode == "search" { board.searchQuery = "task" }
                }
                if mode == "modules" { board.panel = .modules }
                if mode == "manage-labels" { board.panel = .labels }
                if mode == "types" { board.panel = .types }
                if mode == "space-settings" { board.panel = .settings }
                if mode == "new-space" { board.panel = .newProject }
                if mode == "lanes" { board.panel = .lanes }
                if mode == "archive" {
                    let pinned = Set(board.pins.map(\.itemId))
                    let examples = board.tasks.filter { !pinned.contains($0.id) && !$0.labelIds.isEmpty }.prefix(3)
                    precondition(board.change { store in
                        for item in examples { _ = try store.archiveTask(id: item.id) }
                    })
                    board.panel = .archive
                }
                if mode == "general" { board.panel = .general }
                if mode == "create" { board.newTask() }
                if mode == "task", var example = board.tasks.first {
                    example.dueDate = Day.today
                    example.moduleId = board.modules.first?.id
                    example.notes = "<strong>Launch</strong> with <span style=\"color: green\">confidence</span>\n- [ ] Review <em>copy</em>\n    - [x] Check links\n    - [ ] Review images"
                    board.panel = .task(example)
                }
                if mode == "task" {
                    try? await Task.sleep(for: .milliseconds(155))
                    try capture("opening")
                }
                if mode == "code", var example = board.tasks.last {
                    example.labelIds = board.labels.prefix(2).map(\.id)
                    example.notes = "## Example\n```swift\nlet name = \"OpenBoard\"\nprint(name)\n```\n- [ ] Test"
                    board.panel = .task(example)
                }
                if mode == "blocks", var example = board.tasks.first {
                    example.notes = "> A quotation that wraps across lines\n---\nUse <code>inline code</code> here.\n- [x] Finished"
                    board.panel = .task(example)
                }
                if mode == "move" { board.choosingLane = true; board.moving = board.tasks.first }
                try? await Task.sleep(for: .milliseconds(650))
                if mode == "code" || mode == "blocks" { await editTask() }
                if mode == "create" { precondition(findEditor(view)?.isEditable == true) }
                if mode == "code" {
                    guard let editor = findEditor(view) else { preconditionFailure("Missing code editor") }
                    precondition(editor.string.contains("print(name)"))
                }
                try capture(mode)
                if mode == "filtered" {
                    let kind = board.options.kinds
                    precondition(!board.options.labels.isEmpty && !kind.isEmpty)
                    await tap(130, 130)
                    precondition(board.options.labels.isEmpty && board.options.kinds == kind)
                    board.options.list = true
                    try? await Task.sleep(for: .milliseconds(500))
                    try capture("filtered-list")
                    // Return to Spaces before setting up the independent Backlog drag check.
                    board.activate(.spaces)
                    board.resetFilters()
                    board.labels = initialLabels
                    board.options.lane = board.lanes.first { $0.status == .backlog }?.id
                    try? await Task.sleep(for: .milliseconds(350))
                }
                if ["modules", "manage-labels", "types"].contains(mode) {
                    let before = board.options
                    await tap(90, 110)
                    try capture(mode + "-edit")
                    precondition(board.panel != nil && board.options == before)
                    await tap(view.bounds.width - 44, 110)
                    precondition(board.panel != nil && board.options == before && board.error == nil)
                }
                if mode == "space-settings" {
                    await tap(90, 200)
                    try capture("space-management")
                }
                if mode == "task", case .task(let item) = board.panel,
                   let saved = board.tasks.first(where: { $0.id == item.id }) {
                    // Exercise the real history records in the disposable preview store.
                    var changed = item
                    changed.priority = .urgent
                    precondition(board.change { _ = try $0.updateTask(task: changed) })
                    let history = CGPoint(x: view.bounds.width - 132, y: window.frame.height - window.contentLayoutRect.maxY + 44)
                    mouse(.leftMouseDown, at: history)
                    mouse(.leftMouseUp, at: history)
                    try? await Task.sleep(for: .milliseconds(350))
                    precondition(findEditor(view) == nil)
                    try capture("history")
                    mouse(.leftMouseDown, at: history)
                    mouse(.leftMouseUp, at: history)
                    try? await Task.sleep(for: .milliseconds(350))
                    precondition(findEditor(view)?.isEditable == false)
                    precondition(board.change { _ = try $0.updateTask(task: saved) })
                }
                if mode == "archive" {
                    precondition(!board.archived.isEmpty)
                    board.options.list = true
                    try? await Task.sleep(for: .milliseconds(400))
                    try capture("archive-list")
                    precondition(board.change { store in
                        for item in board.archived { _ = try store.restoreTask(id: item.id) }
                    })
                    precondition(board.archived.isEmpty)
                }
                if mode == "overview" {
                    var example = initialSpace
                    example.notes = "Keep the iPhone app and the Mac board in sync. Review the release checklist, test new builds on both devices, and collect feedback from the team before sending the next update.\n\nCheck all open issues before release."
                    board.project = example
                    try? await Task.sleep(for: .milliseconds(500))
                    try capture("overview-long")
                    example.notes = "   "
                    board.project = example
                    try? await Task.sleep(for: .milliseconds(400))
                    try capture("overview-empty")
                    board.project = initialSpace
                }
                if mode == "kanban" || mode == "list" {
                    let lane = board.lanes.first { $0.status == .backlog }!
                    let rows = board.cards(lane).filter { row in !board.pins.contains { $0.itemId == row.id } }
                    for _ in 0..<20 where board.cardFrames[rows[0].id] == nil {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    guard let source = board.cardFrames[rows[0].id], let target = board.cardFrames[rows[1].id] else {
                        preconditionFailure("Missing visible frames: \(board.cardFrames.count) recorded, \(dark)")
                    }
                    // Grab near the top so this fixed-slot test stays out of the
                    // auto-scroll band on short screens, even with a pinned first row.
                    let start = CGPoint(x: source.midX, y: source.minY + 12)
                    let end = CGPoint(x: start.x, y: start.y + target.midY - source.midY + 5
                                      - (mode == "kanban" ? source.height * 0.25 : 0))
                    if mode == "kanban" {
                        let crossing = start.y + target.midY - source.maxY
                        @MainActor func drag(to y: CGFloat) {
                            board.track(rows[0], from: start, to: CGPoint(x: start.x, y: y))
                        }
                        drag(to: crossing - 2)
                        precondition(board.drop == nil)
                        drag(to: crossing + 2)
                        precondition(board.shift(for: rows[1]) == -(source.height + MobileBoard.cardGap))
                        try? await Task.sleep(for: .milliseconds(95))
                        precondition(abs(source.minY + board.slotOffset(source, board.drop)
                                         - (target.maxY - source.height)) < 0.5)
                        try capture("crossing")
                        drag(to: crossing - 2)
                        precondition(board.drop == nil)
                        board.cancelMove()
                    }
                    mouse(.leftMouseDown, at: start)
                    mouse(.leftMouseDragged, at: CGPoint(x: start.x, y: start.y + 12))
                    mouse(.leftMouseDragged, at: end)
                    try? await Task.sleep(for: .milliseconds(450))
                    precondition(board.shift(for: rows[1]) == -(source.height + (board.options.list ? 0 : MobileBoard.cardGap)),
                                 "Unexpected gap: moving \(board.moving?.title ?? "none") \(String(describing: board.drop)) source \(source) target \(target) frames \(board.cardFrames.count)")
                    precondition(board.cardFrames[rows[1].id] == target,
                                 "Unexpected scroll at \(end), picker \(board.dropBounds), target \(target) -> \(String(describing: board.cardFrames[rows[1].id]))")
                    precondition(board.presentingTargets && !board.targets.isEmpty)
                    try capture(mode == "kanban" ? "reorder" : "list-reorder")
                    if mode == "kanban", let todo = board.lanes.first(where: { $0.status == .todo }),
                       let frame = board.targets[todo.id] {
                        mouse(.leftMouseDragged, at: CGPoint(x: frame.midX, y: frame.midY))
                        try? await Task.sleep(for: .milliseconds(350))
                        precondition(board.targetLane == todo.id && board.nearLanes,
                                     "Expected \(todo.id) at \(frame), got \(String(describing: board.targetLane)) point \(String(describing: board.drag.point)) bounds \(board.dropBounds) targets \(board.targets)")
                        precondition(board.hoverDestination == todo.name)
                        try capture("hover")
                        if let current = board.targets[lane.id] {
                            mouse(.leftMouseDragged, at: CGPoint(x: current.midX, y: current.midY))
                            try? await Task.sleep(for: .milliseconds(260))
                            precondition(board.targetLane == lane.id && board.hoverDestination == nil)
                            try capture("current-lane")
                        }
                        mouse(.leftMouseDragged, at: end)
                        try? await Task.sleep(for: .milliseconds(350))
                    }
                    mouse(.leftMouseUp, at: end)
                    try? await Task.sleep(for: .milliseconds(450))
                    precondition(board.panel == nil && board.moving == nil)
                    let reordered = board.cards(lane)
                    precondition(reordered.firstIndex(where: { $0.id == rows[1].id })! < reordered.firstIndex(where: { $0.id == rows[0].id })!)
                    precondition(board.move(rows[0].id, to: lane, before: rows[1].id))
                    try? await Task.sleep(for: .milliseconds(300))
                    mouse(.leftMouseDown, at: start)
                    mouse(.leftMouseUp, at: start)
                    try? await Task.sleep(for: .milliseconds(350))
                    guard case .task(let opened) = board.panel else { preconditionFailure("Tap failed to open details") }
                    precondition(opened == rows[0] && findEditor(view)?.isEditable != true)
                    try capture(mode + "-details")
                    if mode == "kanban" {
                        var minimal = opened
                        minimal.priority = .noPriority
                        minimal.moduleId = nil
                        minimal.dueDate = nil
                        minimal.labelIds = []
                        minimal.notes = ""
                        board.panel = nil
                        try? await Task.sleep(for: .milliseconds(350))
                        board.panel = .task(minimal)
                        try? await Task.sleep(for: .milliseconds(450))
                        try capture("minimal")
                    }
                    board.panel = nil
                    try? await Task.sleep(for: .milliseconds(350))
                }
                if mode == "list" {
                    // Show two neighboring lanes together even in the short preview.
                    let all = board.tasks
                    let visible = board.visibleLanes
                    let sample = visible.prefix(2).compactMap { lane in
                        board.cards(lane).first { row in !board.pins.contains { $0.itemId == row.id } }
                    }
                    precondition(sample.count == 2)
                    board.tasks = sample
                    try? await Task.sleep(for: .milliseconds(500))
                    let source = board.cardFrames[sample[1].id]!
                    let destination = board.cardFrames[sample[0].id]!
                    let start = CGPoint(x: source.midX, y: source.midY)
                    let end = CGPoint(x: destination.midX, y: destination.midY - 12)
                    board.track(sample[1], from: start, to: end)
                    try? await Task.sleep(for: .milliseconds(400))
                    precondition(board.drop?.listLane == visible[0].id)
                    precondition(board.shift(for: sample[0]) == source.height)
                    try capture("cross-lane")
                    board.cancelMove()
                    board.tasks = all
                    try? await Task.sleep(for: .milliseconds(250))
                }
                if mode == "move" {
                    let lane = board.lanes.first { $0.status == .done }!
                    let rect = board.targets[lane.id]!
                    precondition(board.target(at: CGPoint(x: rect.midX, y: rect.midY))?.id == lane.id)
                    precondition(board.target(at: .zero) == nil)
                    let item = board.moving!
                    let origin = board.lanes.first { $0.id == item.laneId }!
                    board.choosingLane = false
                    let point = CGPoint(x: rect.midX, y: rect.midY)
                    board.track(item, from: .zero, to: point)
                    precondition(board.targetLane == lane.id)
                    board.release(at: point, reduceMotion: false)
                    precondition(board.cards(lane).contains { $0.id == item.id })
                    precondition(board.move(item.id, to: origin))
                    board.options.lane = origin.id
                    let saved = board.tasks.first { $0.id == item.id }!
                    board.panel = .task(saved)
                    try? await Task.sleep(for: .milliseconds(450))
                    await editTask()
                    await tap(view.bounds.width - 40, 44)
                    precondition(board.panel != nil && findEditor(view)?.isEditable != true && board.error == nil)
                    try capture("after-save")
                    board.panel = nil
                }
            }
        }
        if ProcessInfo.processInfo.environment["MOBILE_DRAG_ONLY"] == "1" { NSApp.terminate(nil); return }
        board.options.list = false
        for tab in [MainTab.spaces, .overview, .search, .board] {
            board.activate(tab)
            precondition(board.tab == tab && board.panel == nil && !board.options.list)
        }
        board.activate(.board)
        precondition(board.options.list)
        board.activate(.search)
        board.activate(.board)
        precondition(board.options.list && board.searchQuery == "task" && !board.searchResults.isEmpty)
        board.activate(.board)
        checkNoteTools()
        board.panel = nil
        let first = board.project!
        let backlog = board.lanes.first { $0.status == .backlog }!
        let unpinned = board.cards(backlog).filter { task in !board.pins.contains { $0.itemId == task.id } }
        let last = unpinned.last!
        board.togglePin(last)
        precondition(board.cards(backlog).firstIndex(of: last)! < board.cards(backlog).firstIndex(of: unpinned.first!)!)
        board.togglePin(last)
        let source = unpinned.first!
        board.cardFrames = [
            source.id: CGRect(x: 0, y: 0, width: 300, height: 72),
            last.id: CGRect(x: 0, y: 80, width: 300, height: 100)
        ]
        let bottom = CGPoint(x: 60, y: 130)
        let above = CGPoint(x: 60, y: 65)
        board.track(last, from: bottom, to: above)
        precondition(board.shift(for: source) == 108)
        board.track(last, from: bottom, to: CGPoint(x: 60, y: -30))
        precondition(board.drop == MobileBoard.Drop(id: source.id, after: false))
        board.track(last, from: bottom, to: bottom)
        precondition(board.drop == nil && board.shift(for: source) == 0)
        board.cancelMove()
        let point = CGPoint(x: 60, y: 170)
        board.track(source, from: CGPoint(x: 60, y: 36), to: point)
        precondition(!board.choosingLane && board.shift(for: last) == -80)
        precondition(board.cardTarget(at: point) == MobileBoard.Drop(id: last.id, after: true))
        board.release(at: point, reduceMotion: false)
        try? await Task.sleep(for: .milliseconds(450))
        precondition(!board.landing && board.moving == nil)
        precondition(board.cards(backlog).last?.id == unpinned.first?.id)
        let lane = board.lanes.first { $0.status == .todo }!
        let done = board.lanes.first { $0.status == .done }!
        let original = board.read { try $0.createTask(laneId: lane.id, title: "Check mobile", atTop: true) }!
        board.activate(.search)
        board.searchQuery = "Check mobile"
        precondition(board.searchResults.contains { $0.id == original.id })
        board.panel = .task(original)
        var edit = original
        edit.title = "Renamed preview item"
        edit.priority = .urgent
        edit.labelIds = [board.labels.first!.id]
        edit.moduleId = board.modules.first!.id
        let file = PendingTaskImage(id: UUID().uuidString.lowercased(), name: "Notes.txt",
                                    mimeType: "text/plain", data: Data("OpenBoard preview".utf8))
        edit.notes = "![Notes.txt](openboard-attachment://\(file.id))\n" + String(repeating: "Verify metadata\n", count: 18)
        edit.dueDate = Day.today
        precondition(board.change { _ = try $0.saveTaskEdit(task: edit, expected: original, pendingImages: [file], pruneAttachments: false) })
        board.panel = nil
        precondition(board.tab == .search && board.searchQuery == "Check mobile")
        precondition(!board.searchResults.contains { $0.id == original.id })
        board.showBoard()
        try? await Task.sleep(for: .milliseconds(400))
        board.panel = .task(board.tasks.first { $0.id == edit.id }!)
        try? await Task.sleep(for: .milliseconds(500))
        guard let reader = findEditor(view), let notes = reader.delegate as? NoteSession else {
            preconditionFailure("Missing saved notes")
        }
        precondition(!reader.isEditable && reader.enclosingScrollView!.bounds.height > 300)
        var openedFile = false
        notes.openFile = { openedFile = $0.name == file.name && $0.data == file.data }
        precondition(notes.activate(at: 0) && openedFile)
        var exported = false
        notes.saveFile = { exported = $0.name == file.name && $0.data == file.data }
        precondition(notes.activate(at: 0, save: true) && exported)
        board.panel = nil
        board.options.priority = .urgent
        board.options.sort = .priority
        precondition(board.cards(lane).contains { $0.id == edit.id && $0.labelIds == edit.labelIds })
        board.activate(.spaces)
        board.select(board.projects[1])
        precondition(board.tab == .spaces && board.project?.id == board.projects[1].id)
        precondition(board.options.priority == nil)
        board.select(first)
        board.showBoard()
        precondition(board.options.priority == .urgent && board.options.sort == .priority)
        board.moving = edit
        board.finishMove(to: done)
        precondition(board.moving == nil && board.options.lane == done.id)
        precondition(board.cards(done).contains { $0.id == edit.id })
        let beforeArchive = board.tasks.first { $0.id == edit.id }!
        precondition(board.change { _ = try $0.archiveTask(id: edit.id) })
        let archived = board.archived.first { $0.id == edit.id }!
        precondition(archived.kind == beforeArchive.kind && archived.priority == beforeArchive.priority
                     && archived.title == beforeArchive.title && archived.labelIds == beforeArchive.labelIds
                     && archived.dueDate == beforeArchive.dueDate && archived.moduleId == beforeArchive.moduleId
                     && archived.laneId == beforeArchive.laneId && archived.notes == beforeArchive.notes)
        precondition(board.change { _ = try $0.restoreTask(id: edit.id) })
        precondition(board.tasks.contains(beforeArchive))
        board.filter(by: \.modules, value: edit.moduleId!)
        board.filter(by: \.kinds, value: edit.kind)
        board.filter(by: \.labels, value: edit.labelIds[0])
        board.filter(by: \.priorities, value: .low)
        precondition(board.options.priorities == [.urgent, .low])
        board.reloadPreview()
        precondition(Set(board.options.priorities) == [.low, .urgent])
        board.filter(by: \.priorities, value: .low)
        let single = board.options
        precondition(single.matches(beforeArchive) && single.priority == .urgent)
        let secondModule = board.modules.first { $0.id != edit.moduleId }!.id
        let secondKind = board.types.first { $0.kind != edit.kind }!.kind
        let secondLabel = board.labels.first { !edit.labelIds.contains($0.id) }!.id
        var alternate = beforeArchive
        alternate.moduleId = secondModule
        alternate.kind = secondKind
        alternate.labelIds = [secondLabel]
        board.filter(by: \.modules, value: secondModule)
        board.filter(by: \.kinds, value: secondKind)
        precondition(!board.options.matches(alternate))
        board.filter(by: \.labels, value: secondLabel)
        let multiple = board.options
        precondition(multiple.matches(beforeArchive) && multiple.matches(alternate))
        board.select(board.projects[1])
        precondition(!board.options.filtered)
        board.select(first)
        precondition(board.options == multiple)
        board.filter(by: \.labels, value: secondLabel)
        precondition(!board.options.matches(alternate) && board.options.labels == single.labels)
        board.filter(by: \.kinds, value: secondKind)
        board.filter(by: \.modules, value: secondModule)
        precondition(board.options == single)
        board.filter(by: \.labels, value: edit.labelIds[0])
        precondition(board.options.labels.isEmpty && board.options.modules == [edit.moduleId!])
        precondition(board.options.kinds == [edit.kind] && board.options.priority == .urgent)
        board.options = BoardOptions(list: true)
        let other = board.cards(lane).first { row in !board.pins.contains { $0.itemId == row.id } }!
        board.listFrames = [lane.id: CGRect(x: 0, y: 0, width: 300, height: 130),
                            done.id: CGRect(x: 0, y: 140, width: 300, height: 138)]
        board.cardFrames = [other.id: CGRect(x: 0, y: 58, width: 300, height: 72),
                            beforeArchive.id: CGRect(x: 0, y: 198, width: 300, height: 80)]
        let start = CGPoint(x: 80, y: 238)
        let slot = CGPoint(x: 80, y: 70)
        board.track(beforeArchive, from: start, to: slot)
        precondition(board.drop?.listLane == lane.id && board.shift(for: other) == 80)
        precondition(board.listAdjustment(lane).growth == 80 && board.listAdjustment(done).growth == -80)
        board.release(at: slot, reduceMotion: false)
        try? await Task.sleep(for: .milliseconds(450))
        precondition(board.cards(lane).contains { $0.id == edit.id })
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
    board.activate(.board)
    try? await Task.sleep(for: .milliseconds(500))
    precondition(board.options.list && board.options.lane == lane.id, "List discarded the selected lane")
    board.activate(.board)
    try? await Task.sleep(for: .milliseconds(500))
    guard let after = offset(view), abs(after - before) < 1, board.options.lane == lane.id else {
        preconditionFailure("Kanban reset: \(before) -> \(String(describing: offset(view))), saved \(String(describing: board.options.lane))")
    }
    print("Kanban → List → Kanban retained \(lane.name) at \(after)")
    // Make only this lane long, without writing any sample or user data.
    let original = board.tasks
    board.tasks += (0..<30).map { index in
        var item = original[0]
        item.id = "scroll-test-\(index)"
        item.laneId = lane.id
        return item
    }
    try? await Task.sleep(for: .milliseconds(500))
    func longLane(_ root: NSView) -> NSScrollView? {
        if let scroll = root as? NSScrollView, let document = scroll.documentView,
           document.bounds.height > 1500, scroll.bounds.height > 100 {
            return scroll
        }
        for child in root.subviews {
            if let lane = longLane(child) { return lane }
        }
        return nil
    }
    guard let scroll = longLane(view), let document = scroll.documentView else {
        preconditionFailure("Long lane did not create a vertical scroll range")
    }
    let item = board.cards(lane).first { $0.id.hasPrefix("scroll-test-") }!
    let source = board.cardFrames[item.id]!
    let start = CGPoint(x: source.midX, y: source.midY)
    board.track(item, from: start, to: start)
    try? await Task.sleep(for: .milliseconds(350))
    let edge = CGPoint(x: start.x, y: board.dropBounds.minY - 15)
    board.track(item, from: start, to: edge)
    try? await Task.sleep(for: .milliseconds(850))
    let down = scroll.contentView.bounds.minY
    print("Stationary drag scrolled", down, "points")
    precondition(down > 110 && board.liftFrame == source && board.drop != nil,
                 "Holding near the bottom must scroll under the lifted card")
    board.track(item, from: start, to: CGPoint(x: start.x, y: board.dropBounds.midY))
    try? await Task.sleep(for: .milliseconds(250))
    precondition(abs(scroll.contentView.bounds.minY - down) < 20, "Lane picker must stop scrolling")
    board.track(item, from: start, to: CGPoint(x: start.x, y: 80))
    try? await Task.sleep(for: .milliseconds(650))
    precondition(scroll.contentView.bounds.minY < down - 60, "Top edge failed to scroll back")
    board.cancelMove()
    try? await Task.sleep(for: .milliseconds(300))
    document.scrollToVisible(CGRect(x: 0, y: document.bounds.maxY - 1, width: 1, height: 1))
    try? await Task.sleep(for: .milliseconds(500))
    precondition(scroll.contentView.bounds.minY > scroll.bounds.height && board.options.lane == lane.id,
                 "Vertical scrolling failed or changed lanes")
    print("Long lane scrolled to", scroll.contentView.bounds.minY)
    board.tasks = original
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
    for format in NoteInlineFormat.allCases {
        let pair = format.delimiters
        session.display("Hello")
        editor.setSelectedRange(NSRange(location: 0, length: 5))
        session.toggle(pair.open)
        let encoded = RichNote.encode(editor.attributedString())
        precondition(encoded == pair.open + "Hello" + pair.close)
        precondition(RichNote.render(encoded).string == "Hello")
    }
    for color in NoteTextColor.allCases {
        let sample = color.openingTag + "Hello" + NoteTextColor.closingTag
        precondition(RichNote.encode(RichNote.render(sample)) == sample)
    }
    for command in MarkdownBlockCommand.all where command.id != "image" {
        session.display("/" + command.id)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        session.block(command)
        let encoded = RichNote.encode(editor.attributedString())
        precondition(encoded.hasPrefix(command.insertion), "Failed command \(command.id)")
        if command.id == "code" {
            precondition(session.coding)
            editor.insertText("a", replacementRange: editor.selectedRange())
            precondition(editor.attributedString().attribute(RichNote.codeBlock, at: 2, effectiveRange: nil) != nil)
            editor.insertText(" **literal**\n- [ ] <em>test</em>", replacementRange: editor.selectedRange())
            let saved = RichNote.encode(editor.attributedString())
            precondition(saved == "```\na **literal**\n- [ ] <em>test</em>\n```\n", saved)
            precondition(RichNote.render(saved).string == editor.string)
            session.block(command)
            precondition(!session.coding)
            editor.insertText("After", replacementRange: editor.selectedRange())
            precondition(RichNote.encode(editor.attributedString()) == saved + "After")
        }
    }
    let literal = "<code>**literal** [link](url)</code>"
    precondition(RichNote.encode(RichNote.render(literal)) == literal)
    session.display("- [ ] Item")
    session.check(at: 0)
    precondition(RichNote.encode(editor.attributedString()) == "- [x] Item")
    session.display("Link")
    editor.setSelectedRange(NSRange(location: 0, length: 4))
    session.insertLink("https://example.com")
    precondition(RichNote.encode(editor.attributedString()) == "[Link](https://example.com)")
    for prefix in ["- [ ] ", "- ", "1. "] {
        let original = prefix + "Item"
        session.display(original)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        session.indent(out: false)
        precondition(RichNote.encode(editor.attributedString()) == "    " + original)
        session.indent(out: true)
        precondition(RichNote.encode(editor.attributedString()) == original)
    }
    session.display("    - [ ] Child")
    precondition(session.check(at: 0))
    precondition(RichNote.encode(editor.attributedString()) == "    - [x] Child")
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    editor.insertText("\n", replacementRange: editor.selectedRange())
    precondition(RichNote.encode(editor.attributedString()) == "    - [x] Child\n    - [ ] ")
    let strike = NSAttributedString.Key.strikethroughStyle
    precondition(editor.attributedString().attribute(strike, at: 1, effectiveRange: nil) != nil)
    session.check(at: 0)
    precondition(editor.attributedString().attribute(strike, at: 1, effectiveRange: nil) == nil)
    session.display("1. One\n2. Two\n3. Child\n4. Three")
    editor.setSelectedRange(NSRange(location: (editor.string as NSString).range(of: "Child").location, length: 0))
    session.indent(out: false)
    let nested = RichNote.encode(editor.attributedString())
    precondition(nested == "1. One\n2. Two\n    1. Child\n3. Three", nested)
    session.indent(out: true)
    precondition(RichNote.encode(editor.attributedString()) == "1. One\n2. Two\n3. Child\n4. Three")
    session.display("> Quoted")
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    editor.insertText("\n", replacementRange: editor.selectedRange())
    precondition(RichNote.encode(editor.attributedString()) == "> Quoted\n")
    session.display("before after")
    editor.setSelectedRange(NSRange(location: 6, length: 0))
    session.rememberInsertion()
    editor.setSelectedRange(NSRange(location: 12, length: 0))
    let file = PendingTaskImage(id: "123", name: "Notes.txt", mimeType: "text/plain", data: Data("Hi".utf8))
    session.attach(file)
    precondition(RichNote.encode(editor.attributedString()) == "before![Notes.txt](openboard-attachment://123) after")
    precondition(editor.attributedString().attribute(.attachment, at: 6, effectiveRange: nil) != nil)
    var opened = false
    session.openFile = { opened = $0.id == file.id }
    precondition(session.activate(at: 6) && opened)
    let rule = RichNote.render("---")
    precondition(rule.length == 1 && rule.attribute(.attachment, at: 0, effectiveRange: nil) != nil)
    precondition(!RichNote.render("```\nhello\n```").string.contains("❯"))
    precondition(DueReminderTiming.allCases.compactMap(\.daysBefore) == [0, 1, 2, 7])
    let alert = MobileBoard.reminderComponents(due: "2027-01-01", daysBefore: 1, calendar: .current)!.date!
    let overdue = MobileBoard.reminderComponents(due: "2028-02-28", daysBefore: -1, calendar: .current)!.date!
    precondition(Day.string(from: overdue) == "2028-02-29")
    precondition(Day.string(from: alert) == "2026-12-31" && Calendar.current.component(.hour, from: alert) == 9)
    print("Live formatting, native typing, checklist and attachment checks passed")
}
#endif
