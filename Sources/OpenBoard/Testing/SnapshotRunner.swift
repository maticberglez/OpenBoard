#if TEST_TOOLS
// Only in builds with test tools (./build.sh); shipped builds (--dmg) leave it out.
import AppKit
import OpenBoardCore

/// With `APP_SNAPSHOT=<folder>`, photographs every page in light and dark mode, then quits.
enum SnapshotRunner {
    static func runIfRequested(model: AppModel) async {
        guard let folder = ProcessInfo.processInfo.environment["APP_SNAPSHOT"] else { return }
        guard let store = ProcessInfo.processInfo.environment["APP_STORE"], Launch.isTemporary(store) else {
            log("SNAPSHOT refused: set APP_STORE to a path in /tmp")
            exit(1)
        }
        TaskPresentationChecks.run(model: model)
        let output = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        NSApp.activate()
        try? await Task.sleep(for: .milliseconds(800))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else {
            log("SNAPSHOT no window")
            exit(1)
        }
        window.setContentSize(NSSize(width: 1500, height: 900))
        // Liquid Glass doesn't show in a cached window image, so the shots use solid cards.
        model.defaults.set(CardStyle.solid.rawValue, forKey: SettingKey.cardStyle)
        window.makeKeyAndOrderFront(nil)

        try? await Task.sleep(for: .milliseconds(300))
        logLights(window, "at launch")
        if ProcessInfo.processInfo.environment["APP_SNAPSHOT_REMINDERS"] == "1" {
            model.defaults.set(DueReminderTiming.oneDay.rawValue, forKey: SettingKey.firstDueReminder)
            model.defaults.set(DueReminderTiming.dueDate.rawValue, forKey: SettingKey.secondDueReminder)
            await captureSettings(model: model, window: window, output: output, tabs: [.notifications])
            exit(0)
        }
        if ProcessInfo.processInfo.environment["APP_SNAPSHOT_TASK_TYPES"] == "1" {
            guard let project = model.projects.first else { preconditionFailure("Missing sample project") }
            model.destination = .project(project.id)
            let type = TaskType(id: "", name: "Research", symbol: "book", color: "#9E49DC")
            precondition(model.saveTaskType(type) != nil)
            guard var task = firstInProgressTask(in: model),
                  let created = model.taskTypes.first(where: { $0.name == type.name })
            else { preconditionFailure("Missing sample task or custom type") }
            task.kind = .custom(id: created.id)
            precondition(model.save(task))
            for (mode, appearance) in modes {
                setAppearance(appearance, model: model)
                try? await Task.sleep(for: .milliseconds(500))
                capture(window, to: output.appending(path: "custom-type-board-\(mode).png"))
            }
            await captureSettings(model: model, window: window, output: output, tabs: [.taskTypes])
            log("SNAPSHOT task type checks passed")
            exit(0)
        }
        if ProcessInfo.processInfo.environment["APP_SNAPSHOT_EDITOR_ONLY"] == "1" {
            await checkReturnCreates(model: model, window: window)
            await captureLivePreview(model: model, window: window, output: output)
            await checkOpenInSheet(model: model, window: window, output: output)
            log("SNAPSHOT editor checks passed")
            exit(0)
        }

        var pages = [SnapshotPage(name: "home", destination: .home)]
        if let project = model.projects.first {
            let destination = Destination.project(project.id)
            pages += [
                SnapshotPage(name: "overview", destination: destination, tab: .overview),
                SnapshotPage(name: "kanban", destination: destination),
                SnapshotPage(name: "kanban-inspector", destination: destination, selectsTask: true),
                SnapshotPage(name: "kanban-dragging", destination: destination, dragsTask: true),
                SnapshotPage(name: "kanban-filtered", destination: destination, priorities: [.urgent, .high]),
                SnapshotPage(name: "list", destination: destination, layout: .list),
                SnapshotPage(name: "labels", destination: destination, tab: .labels),
                SnapshotPage(name: "modules", destination: destination, tab: .modules),
                SnapshotPage(name: "search", destination: destination, searches: true),
            ]
        }

        for page in pages {
            for (mode, appearance) in modes {
                setAppearance(appearance, model: model)
                model.defaults.set(page.layout.rawValue, forKey: SettingKey.workLayout)
                model.destination = page.destination
                model.projectTab = page.tab
                model.priorityFilter = page.priorities
                model.isSearching = page.searches
                model.selectedTaskID = page.selectsTask ? firstInProgressTask(in: model)?.id : nil
                model.dragging = page.dragsTask ? sampleDrag(in: model) : nil
                try? await Task.sleep(for: .milliseconds(800))
                capture(window, to: output.appending(path: "\(page.name)-\(mode).png"))
            }
        }
        // Switching light and dark makes AppKit lay out the title bar again; the lights must stay put.
        logLights(window, "after light and dark")
        model.clearFilters()
        model.isSearching = false
        model.dragging = nil
        await captureSwipe(model: model, window: window, output: output)
        await checkNewProject(model: model, window: window, output: output)
        await checkSearch(model: model, window: window, output: output)
        model.defaults.set(WorkLayout.kanban.rawValue, forKey: SettingKey.workLayout)
        await checkDrops(model: model, window: window, output: output)
        await checkShortcuts(model: model, window: window)
        await checkProjectMenu(model: model, window: window, output: output)
        await checkOneAtATime(model: model, window: window)
        await checkProjectList(model: model, window: window, output: output)
        await checkReturnCreates(model: model, window: window)
        await captureLivePreview(model: model, window: window, output: output)
        await checkOpenInSheet(model: model, window: window, output: output)

        if let project = model.projects.first {
            model.destination = .project(project.id)
            model.projectTab = .workItems
            await captureSheets(model: model, window: window, output: output) {
                model.beginNewTask()
            } dismiss: {
                model.taskDraft = nil
            } name: { "new-work-item-\($0)" }
            await captureSheets(model: model, window: window, output: output) {
                model.projectBeingEdited = project
            } dismiss: {
                model.projectBeingEdited = nil
            } name: { "project-settings-\($0)" }
        }

        if let task = model.tasks.first {
            model.deleteTask(task)
            await captureSheets(model: model, window: window, output: output) {
                model.showsTrash = true
            } dismiss: {
                model.showsTrash = false
            } name: { "trash-\($0)" }
            if let item = model.trashItems().first(where: { $0.id == task.id }) {
                model.restoreTrashItem(item)
            }
        }

        await captureSettings(model: model, window: window, output: output, tabs: SettingsTab.allCases)
        log("SNAPSHOT done \(output.path)")
        exit(0)
    }

    private static func captureSettings(model: AppModel, window: NSWindow, output: URL, tabs: [SettingsTab]) async {
        let settingsItem = NSApp.mainMenu?.items.first?.submenu?.items.first { $0.keyEquivalent == "," }
        if let settingsItem, let action = settingsItem.action {
            NSApp.sendAction(action, to: settingsItem.target, from: settingsItem)
        }
        try? await Task.sleep(for: .milliseconds(900))
        if let settings = NSApp.windows.first(where: { $0 !== window && $0.isVisible && $0.canBecomeKey }) {
            for (mode, appearance) in modes {
                setAppearance(appearance, model: model)
                for tab in tabs {
                    model.defaults.set(tab.rawValue, forKey: SettingKey.settingsTab)
                    try? await Task.sleep(for: .milliseconds(600))
                    capture(settings, to: output.appending(path: "settings-\(tab.rawValue)-\(mode).png"))
                }
            }
        } else {
            log("SNAPSHOT no settings window")
        }
    }

    /// Follow the same path as Settings so SwiftUI and AppKit change appearance together.
    private static func setAppearance(_ appearance: NSAppearance.Name, model: AppModel) {
        model.defaults.set(appearance == .darkAqua ? AppAppearance.dark.rawValue : AppAppearance.light.rawValue,
                           forKey: SettingKey.appearance)
    }

    /// ⌘P opens the list of all projects; typing filters it and Return slides to the match. Logs
    /// `PROJECTLIST` lines and saves `project-list-light/dark.png`.
    private static func checkProjectList(model: AppModel, window: NSWindow, output: URL) async {
        guard let last = model.projects.last else { return }
        press("p", [.command])
        try? await Task.sleep(for: .milliseconds(900))
        let popover = NSApp.windows.first { "\(type(of: $0))".contains("Popover") && $0.isVisible }
        log("PROJECTLIST ⌘P -> open \(model.isShowingProjectList), popover on screen \(popover != nil)")
        if let popover {
            for (mode, appearance) in modes {
                setAppearance(appearance, model: model)
                try? await Task.sleep(for: .milliseconds(400))
                capture(popover, to: output.appending(path: "project-list-\(mode).png"))
            }
            setAppearance(.aqua, model: model)
            if let editor = popover.firstResponder as? NSTextView {
                editor.insertText(last.name, replacementRange: editor.selectedRange())
                try? await Task.sleep(for: .milliseconds(300))
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            }
        }
        try? await Task.sleep(for: .milliseconds(1000))
        log("PROJECTLIST typed '\(last.name)', Return -> list open \(model.isShowingProjectList), sidebar on \(model.spaceProject?.name ?? "-")")
        model.isShowingProjectList = false
        if let first = model.projects.first { model.pager.show(first.id, model: model) }
        try? await Task.sleep(for: .milliseconds(800))
    }

    /// Opening one thing over the window closes the other: ⌘K and ⌘N swap, and a sheet gives way to
    /// another sheet. Logs `MODAL` lines with what's open, in the model and on screen.
    private static func checkOneAtATime(model: AppModel, window: NSWindow) async {
        if let project = model.projects.first {
            model.destination = .project(project.id)
            model.projectTab = .workItems
        }
        func state(_ step: String) {
            let open = [
                model.isSearching ? "search" : nil,
                model.taskDraft != nil ? "new work item" : nil,
                model.isManagingProjects ? "manage projects" : nil,
            ].compactMap(\.self)
            // The sheets differ in width (New work item is 640 points), which tells which one is up.
            let sheet = window.attachedSheet.map { "\(Int($0.frame.width)) wide" } ?? "none"
            log("MODAL \(step) -> open \(open), sheet on screen: \(sheet)")
        }
        let steps: [(String, String, NSEvent.ModifierFlags)] = [
            ("⌘K", "k", [.command]),
            ("then ⌘N", "n", [.command]),
            ("then ⌘K", "k", [.command]),
            ("then ⌥⌘P", "p", [.command, .option]),
            ("then ⌘N", "n", [.command]),
            ("then ⌥⌘P", "p", [.command, .option]),
        ]
        for (step, key, modifiers) in steps {
            press(key, modifiers)
            try? await Task.sleep(for: .milliseconds(900))
            state(step)
        }
        model.isManagingProjects = false
        model.taskDraft = nil
        model.isSearching = false
        try? await Task.sleep(for: .milliseconds(600))
    }

    /// The task panel's notes with the caret on one line: that line shows its Markdown, the others
    /// show formatted. Logs a `MARKDOWN` line and saves `notes-editing-light/dark.png`.
    private static func captureLivePreview(model: AppModel, window: NSWindow, output: URL) async {
        guard let project = model.projects.first,
              let task = model.tasks(forProject: project.id).first(where: { $0.notes.contains("Pick a photo") })
        else { return }
        model.destination = .project(project.id)
        model.projectTab = .workItems
        model.selectedTaskID = task.id
        try? await Task.sleep(for: .milliseconds(900))
        func views<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { views(of: type, in: $0) }
        }
        func editors(in view: NSView) -> [MarkdownTextView] {
            views(of: MarkdownTextView.self, in: view)
        }
        // The panel's notes: the editor holding the task's notes.
        guard let content = window.attachedSheet?.contentView ?? window.contentView,
              let notes = editors(in: content).first(where: { $0.string == task.notes }) ?? editors(in: content).first
        else {
            log("MARKDOWN no notes editor")
            return
        }
        let editorWindow = notes.window ?? window
        editorWindow.makeFirstResponder(notes)
        let line = (notes.string as NSString).range(of: "Pick a photo")
        notes.setSelectedRange(NSRange(location: NSMaxRange(line), length: 0))
        try? await Task.sleep(for: .milliseconds(400))
        let hidden = notes.textStorage.map { storage in
            (0..<storage.length).filter { storage.attribute(.markdownHidden, at: $0, effectiveRange: nil) != nil }.count
        } ?? 0
        log("MARKDOWN caret on 'Pick a photo' -> focused \(notes.isFocused), \((notes.string as NSString).length) characters, hidden elsewhere \(hidden), editors \(editors(in: content).count)")
        // Block menu parsing must not intercept URLs, selections, or ordinary inline slashes.
        precondition(MarkdownBlockCommand.trigger(in: "/h2", selection: NSRange(location: 3, length: 0))?.query == "h2")
        precondition(MarkdownBlockCommand.trigger(in: "  /bullet", selection: NSRange(location: 9, length: 0))?.range == NSRange(location: 2, length: 7))
        precondition(MarkdownBlockCommand.trigger(in: "https://example.com", selection: NSRange(location: 19, length: 0)) == nil)
        precondition(MarkdownBlockCommand.trigger(in: "hello /h1", selection: NSRange(location: 9, length: 0))?.range == NSRange(location: 6, length: 3))
        precondition(MarkdownBlockCommand.trigger(in: "/h1", selection: NSRange(location: 0, length: 3)) == nil)
        precondition(MarkdownBlockCommand.matching("h2").map(\.id) == ["h2"])
        precondition(MarkdownBlockCommand.matching("ordered list").contains { $0.id == "number" })
        precondition(MarkdownBlockCommand.matching("link").isEmpty)
        for command in MarkdownBlockCommand.all {
            if let range = command.selection { precondition(NSMaxRange(range) <= (command.insertion as NSString).length) }
        }
        log("MARKDOWN slash commands: trigger, filtering, insertion selections passed")
        // ```java``` on one line reads as inline code: backticks hidden, the word in code type.
        let sample = NSTextStorage(string: "```java```")
        MarkdownStyler.style(sample, active: nil)
        let hiddenTicks = (0..<sample.length).filter { sample.attribute(.markdownHidden, at: $0, effectiveRange: nil) != nil }.count
        let wordFont = sample.attribute(.font, at: 3, effectiveRange: nil) as? NSFont
        log("MARKDOWN ```java``` -> hidden backticks \(hiddenTicks), word in code type \(wordFont?.isFixedPitch == true)")
        let formatted = NSTextStorage(string: #"<u>under</u> <sub>down</sub> <span style="color: green">ink</span>"#)
        MarkdownStyler.style(formatted, active: nil)
        let formattedText = formatted.string as NSString
        let under = formattedText.range(of: "under").location
        let down = formattedText.range(of: "down").location
        let ink = formattedText.range(of: "ink").location
        precondition(formatted.attribute(.markdownHidden, at: 0, effectiveRange: nil) != nil)
        precondition(formatted.attribute(.underlineStyle, at: under, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
        precondition(formatted.attribute(.baselineOffset, at: down, effectiveRange: nil) as? Int == -3)
        precondition(formatted.attribute(.foregroundColor, at: ink, effectiveRange: nil) as? NSColor == .systemGreen)
        let emphasis = NSTextStorage(string: "pre<em>view</em>post __legacy__ ***combined***")
        MarkdownStyler.style(emphasis, active: nil)
        let emphasisText = emphasis.string as NSString
        let italicFont = emphasis.attribute(.font, at: emphasisText.range(of: "view").location, effectiveRange: nil) as? NSFont
        let legacyFont = emphasis.attribute(.font, at: emphasisText.range(of: "legacy").location, effectiveRange: nil) as? NSFont
        let combinedFont = emphasis.attribute(.font, at: emphasisText.range(of: "combined").location, effectiveRange: nil) as? NSFont
        precondition(italicFont?.fontDescriptor.symbolicTraits.contains(.italic) == true)
        precondition(legacyFont?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        precondition(legacyFont?.fontDescriptor.symbolicTraits.contains(.italic) == false)
        precondition(combinedFont?.fontDescriptor.symbolicTraits.contains([.bold, .italic]) == true)
        let nested = NSTextStorage(string: "this is a <em>t<em>es</em>t</em>")
        MarkdownStyler.style(nested, active: nil)
        let nestedText = nested.string as NSString
        let closing = nestedText.range(of: "</em>", options: .backwards)
        precondition(nested.attribute(.markdownHidden, at: closing.location, effectiveRange: nil) != nil)
        precondition(nested.attribute(.foregroundColor, at: closing.location, effectiveRange: nil) as? NSColor == .clear)
        for (mode, appearance) in modes {
            setAppearance(appearance, model: model)
            try? await Task.sleep(for: .milliseconds(500))
            capture(editorWindow, to: output.appending(path: "notes-editing-\(mode).png"))
        }
        setAppearance(.aqua, model: model)
        // A separate editor exercises the popup without changing the saved task fixture.
        let slashStorage = NSTextStorage()
        let slashLayout = NSLayoutManager()
        let slashContainer = NSTextContainer(size: NSSize(width: 320, height: 1000))
        slashStorage.addLayoutManager(slashLayout)
        slashLayout.addTextContainer(slashContainer)
        let slashView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 180), textContainer: slashContainer)
        let menus = NoteMenuPresentation()
        slashView.menuPresentation = menus
        let slashCoordinator = MarkdownEditor.Coordinator(MarkdownEditor(text: .constant("")))
        slashView.coordinator = slashCoordinator
        slashView.delegate = slashCoordinator
        slashLayout.delegate = slashCoordinator
        slashCoordinator.view = slashView
        content.addSubview(slashView)
        editorWindow.makeFirstResponder(slashView)
        slashView.isRichText = false
        let shortcuts: [(key: String, code: UInt16, trait: NSFontDescriptor.SymbolicTraits, partial: String)] = [
            ("b", 11, .bold, "ori**ginal**"),
            ("i", 34, .italic, "ori<em>ginal</em>"),
        ]
        for shortcut in shortcuts {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                               timestamp: 0, windowNumber: editorWindow.windowNumber, context: nil,
                                               characters: shortcut.key, charactersIgnoringModifiers: shortcut.key,
                                               isARepeat: false, keyCode: shortcut.code)
            else { preconditionFailure("Missing Markdown shortcut event") }
            for line in ["original", shortcut.partial] {
                let below = "\nincl. VAT: 89.99€"
                slashView.string = line + below
                slashCoordinator.restyle()
                slashView.setSelectedRange(NSRange(location: 0, length: line.utf16.count))
                precondition(slashView.performKeyEquivalent(with: event))
                let selection = slashView.selectedRange()
                let selected = (slashView.string as NSString).substring(with: selection)
                precondition(selected == "original", "Unexpected formatting selection: \(selected)")
                precondition(slashView.string.hasSuffix(below))
                slashView.textStorage?.enumerateAttribute(.font, in: selection) { value, _, _ in
                    precondition((value as? NSFont)?.fontDescriptor.symbolicTraits.contains(shortcut.trait) == true)
                }
                if shortcut.key == "b", line == shortcut.partial {
                    for (mode, appearance) in modes {
                        setAppearance(appearance, model: model)
                        try? await Task.sleep(for: .milliseconds(350))
                        capture(editorWindow, to: output.appending(path: "notes-bold-selection-\(mode).png"))
                    }
                    setAppearance(.aqua, model: model)
                }
                precondition(slashView.performKeyEquivalent(with: event))
                precondition(slashView.string == "original" + below)
                precondition(slashView.selectedRange() == NSRange(location: 0, length: 8))
            }
        }
        slashView.string = "***original***"
        slashCoordinator.restyle()
        slashView.setSelectedRange(NSRange(location: 4, length: 3))
        let bold = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                    timestamp: 0, windowNumber: editorWindow.windowNumber, context: nil,
                                    characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11)!
        precondition(slashView.performKeyEquivalent(with: bold))
        let partialSelection = slashView.selectedRange()
        precondition((slashView.string as NSString).substring(with: partialSelection) == "rig")
        let expectedTraits: [(String, NSFontDescriptor.SymbolicTraits)] = [
            ("rig", .italic), ("inal", [.bold, .italic]),
        ]
        for (text, expected) in expectedTraits {
            let location = (slashView.string as NSString).range(of: text).location
            let font = slashView.textStorage?.attribute(.font, at: location, effectiveRange: nil) as? NSFont
            precondition(font?.fontDescriptor.symbolicTraits.intersection([.bold, .italic]) == expected)
        }
        log("MARKDOWN bold and italic toggle mixed selections and keep the same word selected")
        slashView.string = "/h2"
        slashView.setSelectedRange(NSRange(location: 3, length: 0))
        slashCoordinator.restyle()
        slashView.updateBlockMenu()
        let menuOpened = slashView.blockMenuShownForTesting
        precondition(menus.item?.kind == .blocks)
        guard let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editorWindow.windowNumber,
                                           context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
        else { preconditionFailure("Missing Return event for Markdown commands") }
        slashView.keyDown(with: enter)
        log("MARKDOWN slash menu opened \(menuOpened), /h2 + Return inserted heading \(slashView.string == "## ")")
        precondition(menuOpened && slashView.string == "## ")
        slashView.string = "/checkbox"
        slashView.setSelectedRange(NSRange(location: slashView.string.utf16.count, length: 0))
        slashCoordinator.restyle()
        slashView.updateBlockMenu()
        slashView.keyDown(with: enter)
        precondition(slashView.string == "- [ ] ")
        let nextToCircle = NSRange(location: 5, length: 0)
        let caret = slashCoordinator.textView(slashView, willChangeSelectionFromCharacterRange: slashView.selectedRange(),
                                              toCharacterRange: nextToCircle)
        precondition(caret.location == 6)
        slashView.setSelectedRange(caret)
        let textClipboard = NSPasteboard.withUniqueName()
        textClipboard.clearContents()
        precondition(textClipboard.setString("update images for the size chart", forType: .string))
        precondition(slashView.readSelection(from: textClipboard, type: .string))
        textClipboard.releaseGlobally()
        precondition(slashView.string == "- [ ] update images for the size chart")
        for marker in ["- [ ] ", "- [ ]", "- [x]"] {
            slashView.string = marker + "update images for the size chart"
            slashCoordinator.restyle()
            precondition(slashStorage.attribute(.markdownChecklist, at: 0, effectiveRange: nil) as? Bool == marker.contains("x"))
            for index in 1..<5 {
                precondition(slashStorage.attribute(.markdownHidden, at: index, effectiveRange: nil) != nil)
            }
        }
        log("MARKDOWN /checkbox keeps its circle after adjacent paste, including saved items without a space")
        slashView.string = "> "
        slashView.setSelectedRange(NSRange(location: 2, length: 0))
        slashView.deleteBackward(nil)
        precondition(slashView.string.isEmpty)
        slashView.string = "Before\n---\nAfter"
        slashCoordinator.restyle()
        slashView.insertText("x", replacementRange: NSRange(location: 8, length: 1))
        precondition(slashView.string == "Before\n---\nAfter")
        slashView.setSelectedRange(NSRange(location: 11, length: 0))
        slashView.deleteBackward(nil)
        precondition(slashView.string == "Before\nAfter")
        slashView.string = "<em>x</em>"
        slashCoordinator.restyle()
        slashView.setSelectedRange(NSRange(location: 5, length: 0))
        slashView.deleteBackward(nil)
        precondition(slashView.string.isEmpty)
        editorWindow.makeFirstResponder(nil)
        slashView.undoManager?.removeAllActions(withTarget: slashView)
        slashView.removeFromSuperview()
        let image = NSImage(size: NSSize(width: 320, height: 160), flipped: false) { rect in
            NSColor.controlAccentColor.setFill()
            NSBezierPath(rect: rect).fill()
            return true
        }
        guard let data = image.tiffRepresentation,
              let attachment = model.addTaskAttachment(data: data, name: "Preview.tiff", mimeType: "image/tiff", taskID: task.id)
        else { preconditionFailure("Could not save sample attachment") }
        let noteData = Data("Sample text".utf8)
        guard let document = model.addTaskAttachment(data: noteData, name: "Notes.txt", mimeType: "text/plain", taskID: task.id)
        else { preconditionFailure("Could not save sample text") }
        var imageTask = task
        let reference = "![Notes.txt](openboard-attachment://\(document.id))"
        imageTask.notes = "\(reference)\nRead \(reference) here.\n---\nSection text\n\n![Preview](openboard-attachment://\(attachment.id))\n\n" + task.notes
        precondition(model.save(imageTask))
        try? await Task.sleep(for: .milliseconds(500))
        func imagePreviewWindow() -> NSWindow? {
            editorWindow.childWindows?.first { $0.contentView is ImageZoomOverlay }
        }
        for editing in [false, true] {
            if editing {
                setAppearance(.darkAqua, model: model)
                model.openInSheet(imageTask)
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let editor = editors(in: content).first(where: { $0.string == imageTask.notes && $0.isEditable == editing })
            else { preconditionFailure("Image editor missing from task sheet") }
            editor.displayIfNeeded()
            precondition(editor.imagePreviewCountForTesting == 1)
            let inline = (editor.string as NSString).range(of: "Read ![Notes.txt")
            let link = editor.textStorage?.attribute(.markdownLink, at: NSMaxRange(inline) - 1, effectiveRange: nil) as? String
            precondition(link == "openboard-attachment://\(document.id)")
            await editor.checkDocumentForTesting(noteData)
            precondition(editor.insertionPointColor == NSColor(SpaceTheme.accent(of: project)))
            capture(editorWindow, to: output.appending(path: editing ? "notes-divider-edit-dark.png" : "notes-divider-preview-light.png"))
            editor.doubleClickImageForTesting()
            try? await Task.sleep(for: .milliseconds(400))
            guard let previewWindow = imagePreviewWindow(), let preview = previewWindow.contentView as? ImageZoomOverlay else {
                preconditionFailure("Double click did not open the window-sized preview")
            }
            precondition(previewWindow.frame == window.frame)
            capture(previewWindow, to: output.appending(path: "notes-image-\(editing ? "edit" : "read").png"))
            preview.checkMagnificationForTesting()
            try? await Task.sleep(for: .milliseconds(280))
            precondition(imagePreviewWindow() == nil)
            if editing {
                let clipboard = NSPasteboard.withUniqueName()
                defer { clipboard.releaseGlobally() }
                clipboard.clearContents()
                let pdf = NSTextField(labelWithString: "Sample").dataWithPDF(inside: NSRect(x: 0, y: 0, width: 120, height: 40))
                let url = output.appending(path: "Sample.pdf")
                try? pdf.write(to: url)
                defer { try? FileManager.default.removeItem(at: url) }
                precondition(clipboard.writeObjects([url as NSURL]))
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                precondition(editor.pasteAttachmentForTesting(from: clipboard))
                precondition(editor.string.contains("![Sample.pdf](openboard-attachment://"))
                clipboard.clearContents()
                precondition(clipboard.setData(data, forType: .tiff))
                editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
                precondition(editor.pasteAttachmentForTesting(from: clipboard), "Clipboard image was refused")
                precondition(editor.string.contains("![Pasted image](openboard-attachment://"), "Clipboard image missing from notes")
                guard let title = views(of: PlainTextField.Field.self, in: content).first,
                      let submit = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: editorWindow.windowNumber, context: nil,
                                                    characters: "\r", charactersIgnoringModifiers: "\r",
                                                    isARepeat: false, keyCode: 36)
                else { preconditionFailure("Missing edit title field") }
                editorWindow.makeFirstResponder(title)
                editorWindow.sendEvent(submit)
                try? await Task.sleep(for: .milliseconds(500))
                guard let saved = try? model.store.taskAttachments(taskId: task.id),
                      let pasted = saved.first(where: { $0.name.hasPrefix("Pasted image.") }) else {
                    preconditionFailure("Clipboard image failed to persist")
                }
                precondition(model.attachmentData(id: pasted.id) == data)
                guard let file = saved.first(where: { $0.mimeType == "application/pdf" }) else {
                    preconditionFailure("PDF failed to persist")
                }
                precondition(model.attachmentData(id: file.id) == pdf)
                log("MARKDOWN text preview, PDF and clipboard image persistence passed")
            }
        }
        model.taskDraft = nil
        precondition(model.save(task))
        try? await Task.sleep(for: .milliseconds(350))
        log("MARKDOWN image double-click and magnification passed in read-only and edit")
        model.openInSheet(task)
        try? await Task.sleep(for: .milliseconds(500))
        guard let toolbarEditor = editors(in: content).first(where: { $0.isEditable }) else {
            preconditionFailure("Missing editor for formatting toolbar checks")
        }
        await checkInlineToolbar(toolbarEditor, window: editorWindow, output: output)
        model.taskDraft = nil
        precondition(model.save(task))
        setAppearance(.aqua, model: model)
        try? await Task.sleep(for: .milliseconds(350))
        if let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: editorWindow.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ) { editors(in: content).first?.keyDown(with: escape) }
        try? await Task.sleep(for: .milliseconds(400))
        let closed = model.selectedTaskID == nil && window.attachedSheet == nil
        log("MARKDOWN Escape closes task editor \(closed)")
        precondition(closed)
    }

    private static func checkInlineToolbar(_ editor: MarkdownTextView, window: NSWindow, output: URL) async {
        let word = "Remaining: 14.37€"
        let next = "\n\nThey will contact me via email."
        let bold = "<strong>\(word)</strong>"
        let green = NoteTextColor.green.openingTag
        let fixture = bold + next

        func select(_ text: String, includesOpeningMarker: Bool = true) async {
            window.makeFirstResponder(editor)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try? await Task.sleep(for: .milliseconds(200))
            let range = (text as NSString).range(of: word)
            editor.setSelectedRange(includesOpeningMarker ? NSRange(location: 0, length: NSMaxRange(range)) : range)
            try? await Task.sleep(for: .milliseconds(200))
        }

        func click(_ offset: CGFloat) async {
            guard let frame = editor.menuPresentation?.item?.frame, let content = window.contentView else {
                preconditionFailure("The formatting toolbar is missing")
            }
            let point = content.convert(NSPoint(x: frame.minX + offset, y: frame.midY), to: nil)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(200))
        }

        func selectedAttributes() -> [NSAttributedString.Key: Any] {
            let range = editor.selectedRange()
            let selected = (editor.string as NSString).substring(with: range)
            precondition(selected == word, "Formatting moved the selection to \(selected)")
            precondition(editor.string.hasSuffix(next))
            let attributes = editor.textStorage!.attributes(at: range.location, effectiveRange: nil)
            let font = attributes[.font] as? NSFont
            precondition(font?.fontDescriptor.symbolicTraits.contains(.bold) == true, "Existing bold was lost")
            return attributes
        }

        for (index, ink) in NoteTextColor.allCases.enumerated() {
            await select(fixture)
            await click(279)
            await click(82.5 + CGFloat(index) * 31)
            precondition(selectedAttributes()[.foregroundColor] as? NSColor == ink.color, "Could not apply \(ink.title)")
            if ink == .green { capture(window, to: output.appending(path: "notes-color-selection-dark.png")) }
        }
        await select(green + bold + NoteTextColor.closingTag + next)
        await click(279)
        await click(51.5)
        precondition(selectedAttributes()[.foregroundColor] as? NSColor == .labelColor)
        precondition(editor.string == fixture)
        await select("<strong>\(green)Before \(word) after</span></strong>" + next, includesOpeningMarker: false)
        await click(279)
        await click(82.5)
        precondition(selectedAttributes()[.foregroundColor] as? NSColor == .systemRed)
        for side in ["Before", "after"] {
            let index = (editor.string as NSString).range(of: side).location
            precondition(editor.textStorage?.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor == .systemGreen)
        }

        let formats: [(NSAttributedString.Key, Int)] = [
            (.underlineStyle, 1), (.strikethroughStyle, 1), (.markdownInlineCode, 1), (.baselineOffset, -3), (.baselineOffset, 4),
        ]
        for (index, format) in formats.enumerated() {
            await select(fixture)
            let button = 83.5 + CGFloat(index) * 31
            await click(button)
            precondition(selectedAttributes()[format.0] as? Int == format.1, "Could not apply \(format.0.rawValue)")
            if format.0 == .markdownInlineCode {
                await click(21.5)
                let selection = editor.selectedRange()
                let font = editor.textStorage?.attribute(.font, at: selection.location, effectiveRange: nil) as? NSFont
                precondition((editor.string as NSString).substring(with: selection) == word)
                precondition(font?.isFixedPitch == true && font?.fontDescriptor.symbolicTraits.contains(.bold) == false)
                await click(21.5)
                _ = selectedAttributes()
            }
            await click(button)
            _ = selectedAttributes()
            precondition(editor.string == fixture, "Could not remove \(format.0.rawValue)")
        }

        await select(fixture)
        await click(248)
        guard let input = window.firstResponder as? NSTextView, input.isFieldEditor
        else { preconditionFailure("Missing link URL field") }
        input.insertText("https://example.com", replacementRange: input.selectedRange())
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try? await Task.sleep(for: .milliseconds(200))
        precondition(selectedAttributes()[.markdownLink] as? String == "https://example.com")

        log("MARKDOWN toolbar colors, other inline styles, and link preserve a bold selection")
    }

    /// Opens a work item in the large sheet, adds to its title, and saves with Return. Logs an `EDIT`
    /// line and saves `edit-work-item-light/dark.png`.
    private static func checkOpenInSheet(model: AppModel, window: NSWindow, output: URL) async {
        guard let project = model.projects.first,
              let task = model.tasks(forProject: project.id).first(where: { $0.notes.contains("Pick a photo") })
        else { return }
        model.destination = .project(project.id)
        model.projectTab = .workItems
        let previousLayout = model.defaults.choice(SettingKey.workLayout, default: WorkLayout.kanban)
        func editFromTaskMenu() {
            guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == "Task" })?.submenu else {
                preconditionFailure("Missing Task menu")
            }
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            // AppKit sometimes routes a synthetic shortcut to Export. Check the key equivalent and
            // invoke the exact menu item here. Physical shortcut dispatch is checked in the UI.
            guard let item = menu.items.first(where: { $0.title == "Edit Task…" }),
                  item.keyEquivalent == "e", item.keyEquivalentModifierMask == .command,
                  item.isEnabled, let action = item.action
            else { preconditionFailure("Missing enabled Edit Task command with ⌘E") }
            precondition(NSApp.sendAction(action, to: item.target, from: item))
        }
        func checkTransition(_ name: String) async {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(130))
            guard let sheet = window.attachedSheet, let content = sheet.contentView else {
                preconditionFailure("Missing task sheet during \(name)")
            }
            func editors(in view: NSView) -> [MarkdownTextView] {
                (view as? MarkdownTextView).map { [$0] } ?? view.subviews.flatMap(editors(in:))
            }
            let mounted = Set(editors(in: content).map(\.isEditable))
            precondition(mounted == [true, false], "Both modes must remain mounted during \(name)")
            capture(sheet, to: output.appending(path: "task-transition-\(name).png"))
        }
        func checkExpandedSize(_ mode: String) async {
            guard let sheet = window.attachedSheet else { preconditionFailure("Missing task sheet") }
            let standard = sheet.frame.size
            let parent = window.frame.size
            let target = CGSize(width: floor(parent.width * 0.9), height: floor(parent.height * 0.9))
            let trailing: CGFloat = mode == "preview" ? 84 : 48
            let point = NSPoint(x: sheet.frame.width - trailing, y: sheet.frame.height - 48)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: sheet.windowNumber, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 1)
                else { preconditionFailure("Could not click the task resize button") }
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(130))
            precondition(model.isTaskSheetExpanded, "The \(mode) expand button did not respond")
            let midway = sheet.frame.size
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let growing = target.width > standard.width + 2 ? (standard.width, midway.width, target.width)
                    : (standard.height, midway.height, target.height)
                precondition(growing.0 < growing.1 && growing.1 < growing.2, "Task sheet did not resize smoothly: \(growing)")
            }
            try? await Task.sleep(for: .milliseconds(400))
            let settled = sheet.frame.size
            precondition(abs(settled.width - target.width) <= 1 && abs(settled.height - target.height) <= 1,
                         "Task sheet ended at \(settled), expected \(target)")
            precondition(window.attachedSheet === sheet)
            let appearance = sheet.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            capture(sheet, to: output.appending(path: "task-expanded-\(mode)-\(appearance == .darkAqua ? "dark" : "light").png"))
            log("TASKSIZE \(mode) standard \(standard), midway \(midway), expanded \(settled)")
        }
        for (layout, appearance) in [(WorkLayout.kanban, NSAppearance.Name.aqua), (.list, .darkAqua)] {
            model.defaults.set(layout.rawValue, forKey: SettingKey.workLayout)
            setAppearance(appearance, model: model)
            model.selectTaskOnBoard(task, extending: false, visibleOrder: [])
            try? await Task.sleep(for: .milliseconds(500))
            editFromTaskMenu()
            try? await Task.sleep(for: .milliseconds(600))
            guard model.taskDraft?.editingTaskID == task.id, model.selectedTaskID == nil,
                  let editor = window.attachedSheet
            else { preconditionFailure("⌘E did not open the editor directly from \(layout.rawValue)") }
            capture(editor, to: output.appending(path: "edit-from-\(layout.rawValue)-\(appearance == .aqua ? "light" : "dark").png"))
            if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: editor.windowNumber, context: nil,
                                             characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                             isARepeat: false, keyCode: 53) {
                editor.sendEvent(escape)
            }
            try? await Task.sleep(for: .milliseconds(500))
            precondition(model.taskDraft == nil && model.boardSelection == [task.id])
            log("EDIT ⌘E opened directly from \(layout.rawValue) and Escape returned to the selection")
        }
        model.defaults.set(previousLayout.rawValue, forKey: SettingKey.workLayout)
        setAppearance(.aqua, model: model)
        model.clearTaskSelection()
        model.selectedTaskID = task.id
        try? await Task.sleep(for: .milliseconds(500))
        let standardSize = window.attachedSheet?.frame.size
        await checkExpandedSize("preview")
        press("u", [.command, .option], keyCode: 32)
        try? await Task.sleep(for: .milliseconds(500))
        precondition(window.attachedSheet?.frame.size == standardSize)
        editFromTaskMenu()
        await checkTransition("into-edit")
        try? await Task.sleep(for: .milliseconds(500))
        precondition(model.taskDraft?.editingTaskID == task.id)
        guard var sheet = window.attachedSheet else {
            log("EDIT no sheet")
            return
        }
        for (mode, appearance) in modes {
            setAppearance(appearance, model: model)
            try? await Task.sleep(for: .milliseconds(500))
            capture(sheet, to: output.appending(path: "edit-work-item-\(mode).png"))
        }
        await checkExpandedSize("edit")
        setAppearance(.aqua, model: model)
        func key(_ characters: String, code: UInt16 = 0) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: sheet.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
                ) { sheet.sendEvent(event) }
            }
        }
        key("\u{1b}", code: 53)
        await checkTransition("into-read")
        try? await Task.sleep(for: .milliseconds(500))
        let returnedToTask = model.taskDraft == nil && model.selectedTaskID == task.id && window.attachedSheet === sheet
        log("EDIT Escape returns to task preview \(returnedToTask)")
        precondition(returnedToTask)
        // The text field has gone away, so the preview must handle Escape without a focused control.
        sheet.makeFirstResponder(nil)
        guard let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: sheet.windowNumber, context: nil,
                                           characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                           isARepeat: false, keyCode: 53)
        else { preconditionFailure("Missing Escape event for the read-only preview") }
        NSApp.postEvent(escape, atStart: false)
        try? await Task.sleep(for: .milliseconds(500))
        precondition(model.selectedTaskID == nil && window.attachedSheet == nil)
        log("EDIT second Escape closes the preview and returns to the board")
        model.selectedTaskID = task.id
        try? await Task.sleep(for: .milliseconds(500))
        guard let reopened = window.attachedSheet else { preconditionFailure("Could not reopen the task preview") }
        precondition(reopened.frame.size == standardSize && !model.isTaskSheetExpanded)
        sheet = reopened
        editFromTaskMenu()
        try? await Task.sleep(for: .milliseconds(500))

        // The title is focused with its text selected: move to the end, then type.
        key(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125)
        for character in " now" { key(String(character)) }
        try? await Task.sleep(for: .milliseconds(900))
        precondition(model.taskDraft?.editingTaskID == task.id)
        precondition(model.tasks.first { $0.id == task.id }?.title == task.title + " now")
        log("EDIT autosaved the title with the editor still open")
        key("\r", code: 36)
        try? await Task.sleep(for: .milliseconds(900))
        let saved = model.tasks.first { $0.id == task.id }?.title ?? ""
        log("EDIT ⌘E, typed, Return -> title '\(saved)', sheet open \(window.attachedSheet != nil)")
        precondition(saved == task.title + " now" && model.taskDraft == nil && model.selectedTaskID == task.id && window.attachedSheet === sheet)
        model.selectedTaskID = nil
        try? await Task.sleep(for: .milliseconds(400))
    }

    /// Types a title into the New work item sheet and presses Return: the work item is created and
    /// the sheet closes. Logs a `CREATE` line.
    private static func checkReturnCreates(model: AppModel, window: NSWindow) async {
        if let task = model.tasks.first, let lane = model.lanes(forProject: task.projectId).first {
            model.selectTaskOnBoard(task, extending: false, visibleOrder: [])
            model.addingTaskInLaneID = lane.id
            precondition(model.boardSelection.isEmpty && model.boardSelectionAnchor == nil)
            model.selectTaskOnBoard(task, extending: false, visibleOrder: [])
        }
        model.beginNewTask()
        precondition(model.boardSelection.isEmpty && model.boardSelectionAnchor == nil && model.addingTaskInLaneID == nil)
        try? await Task.sleep(for: .milliseconds(900))
        guard let firstSheet = window.attachedSheet else {
            log("CREATE no sheet")
            return
        }
        let controls = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
        precondition(controls.allSatisfy { window.standardWindowButton($0)?.isHidden == true })
        let title = "Typed in the sheet"
        func key(_ sheet: NSWindow, _ characters: String, code: UInt16 = 0) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: sheet.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
                ) { sheet.sendEvent(event) }
            }
        }
        let titleFocused = (firstSheet.firstResponder as? NSTextView)?.isFieldEditor == true
        log("CREATE title auto-focused \(titleFocused)")
        precondition(titleFocused)
        key(firstSheet, "\u{1b}", code: 53)
        try? await Task.sleep(for: .milliseconds(150))
        let dismissed = window.attachedSheet == nil && model.taskDraft == nil
        log("CREATE Escape closes new item \(dismissed)")
        precondition(dismissed)
        if model.isSidebarVisible {
            precondition(controls.allSatisfy { window.standardWindowButton($0)?.isHidden == false })
        }

        model.beginNewTask()
        try? await Task.sleep(for: .milliseconds(900))
        guard let sheet = window.attachedSheet else { preconditionFailure("New item sheet did not reopen") }
        let focusedAfterReopen = (sheet.firstResponder as? NSTextView)?.isFieldEditor == true
        precondition(focusedAfterReopen)
        for character in title { key(sheet, String(character)) }
        key(sheet, "\r", code: 36)
        try? await Task.sleep(for: .milliseconds(900))
        let created = model.tasks.contains { $0.title == title }
        log("CREATE Return in the title -> created \(created), sheet open \(window.attachedSheet != nil)")
        if let task = model.tasks.first(where: { $0.title == title }) {
            model.taskPendingDeletion = nil
            model.deleteTask(task)
        }
        model.taskDraft = nil
        try? await Task.sleep(for: .milliseconds(400))
    }

    /// Opens ⌘K the way the menu does, logs what holds the keyboard, then searches a few queries.
    private static func checkSearch(model: AppModel, window: NSWindow, output: URL) async {
        setAppearance(.aqua, model: model)
        model.destination = .home
        try? await Task.sleep(for: .milliseconds(400))
        press("k", [.command])
        try? await Task.sleep(for: .milliseconds(600))
        log("SEARCH open: \(model.isSearching), first responder: \(window.firstResponder.map { "\(type(of: $0))" } ?? "none")")
        for (index, query) in ["about", "READ-3", "page about", "movers", "sprint", "launch content"].enumerated() {
            model.searchQuery = query
            try? await Task.sleep(for: .milliseconds(400))
            let found = model.searchAll(query)
            log("SEARCH '\(query)': projects \(found.projects.map(\.name)), tasks \(found.tasks.map { "\(model.identifier(of: $0)) \($0.title)" }), modules \(found.modules.map(\.name))")
            capture(window, to: output.appending(path: "search-\(index)-light.png"))
        }
        setAppearance(.darkAqua, model: model)
        model.searchQuery = "page"
        try? await Task.sleep(for: .milliseconds(500))
        capture(window, to: output.appending(path: "search-results-dark.png"))
        setAppearance(.aqua, model: model)
        model.isSearching = false
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Presses the navigation shortcuts through the main menu and logs what each one changed.
    private static func checkShortcuts(model: AppModel, window: NSWindow) async {
        guard model.projects.count > 2 else { return }
        model.destination = .project(model.projects[0].id)
        try? await Task.sleep(for: .milliseconds(500))
        let right = String(UnicodeScalar(UInt16(NSRightArrowFunctionKey)).map(Character.init) ?? " ")
        let left = String(UnicodeScalar(UInt16(NSLeftArrowFunctionKey)).map(Character.init) ?? " ")
        let name = { model.spaceProject?.name ?? "-" }
        press(right, [.command, .option], keyCode: 124)
        try? await Task.sleep(for: .milliseconds(800))
        log("SHORTCUT next project -> \(name())")
        press(left, [.command, .option], keyCode: 123)
        try? await Task.sleep(for: .milliseconds(800))
        log("SHORTCUT previous project -> \(name())")
        press("3", [.control])
        try? await Task.sleep(for: .milliseconds(800))
        log("SHORTCUT ⌃3 -> \(name())")
        press("n", [.command])
        try? await Task.sleep(for: .milliseconds(500))
        log("SHORTCUT new work item -> sheet \(model.taskDraft != nil)")
        model.taskDraft = nil
        try? await Task.sleep(for: .milliseconds(500))
        let before = sidebarWidth(model)
        press("s", [.command])
        try? await Task.sleep(for: .milliseconds(800))
        logLights(window, "sidebar hidden")
        log("SHORTCUT toggle sidebar -> sidebar width \(before) -> \(sidebarWidth(model))")
        press("s", [.command])
        try? await Task.sleep(for: .milliseconds(800))
        logLights(window, "sidebar restored")
        log("SHORTCUT toggle sidebar again -> \(sidebarWidth(model))")
        model.destination = .home
        try? await Task.sleep(for: .milliseconds(500))
        model.destination = .project(model.projects[0].id)
        model.projectTab = .workItems
        try? await Task.sleep(for: .milliseconds(500))
        press("1", [.command])
        try? await Task.sleep(for: .milliseconds(400))
        log("SHORTCUT ⌘1 after Home -> \(model.projectTab)")
        model.selectedTaskID = model.tasks.first { $0.status == .todo }?.id
        try? await Task.sleep(for: .milliseconds(400))
        press("]", [.command])
        try? await Task.sleep(for: .milliseconds(400))
        log("SHORTCUT ⌘] with a task selected -> \(model.selectedTask.map { "\($0.status)" } ?? "-")")
        model.selectedTaskID = nil
    }

    /// Rename in place, the icon popover, and Manage Projects with an archived project, through the
    /// Project menu's shortcuts.
    private static func checkProjectMenu(model: AppModel, window: NSWindow, output: URL) async {
        guard model.projects.count > 2 else { return }
        setAppearance(.aqua, model: model)
        let first = model.projects[0]
        model.destination = .project(first.id)
        try? await Task.sleep(for: .milliseconds(600))
        press("r", [.control, .command])
        try? await Task.sleep(for: .milliseconds(500))
        log("PROJECTMENU ⌃⌘R -> renaming \(model.renamingProjectID == first.id)")
        capture(window, to: output.appending(path: "project-rename-light.png"))
        model.renamingProjectID = nil
        try? await Task.sleep(for: .milliseconds(300))
        press("i", [.control, .command])
        try? await Task.sleep(for: .milliseconds(700))
        log("PROJECTMENU ⌃⌘I -> icon popover \(model.iconEditorProjectID == first.id)")
        if let popover = NSApp.windows.first(where: { "\(type(of: $0))".contains("Popover") && $0.isVisible }) {
            capture(popover, to: output.appending(path: "project-icon-light.png"))
        }
        model.iconEditorProjectID = nil
        try? await Task.sleep(for: .milliseconds(400))

        let archived = model.projects[2]
        model.archiveProject(archived)
        try? await Task.sleep(for: .milliseconds(300))
        press("p", [.option, .command])
        try? await Task.sleep(for: .milliseconds(900))
        log("PROJECTMENU ⌥⌘P -> manage \(model.isManagingProjects), sidebar \(model.projects.map(\.name)), archived \(model.allProjects().filter(\.archived).map(\.name))")
        if let sheet = window.attachedSheet {
            capture(sheet, to: output.appending(path: "manage-projects-light.png"))
        } else {
            log("SNAPSHOT no manage projects sheet")
        }
        model.restoreProject(archived)
        try? await Task.sleep(for: .milliseconds(300))
        log("PROJECTMENU restore -> sidebar \(model.projects.map(\.name))")
        model.isManagingProjects = false
        try? await Task.sleep(for: .milliseconds(500))
        model.destination = .project(first.id)
        model.projectTab = .workItems
        log("PINS \(first.name) -> \(model.pinnedItems(forProject: first.id).map { "\($0.pin.kind)" })")
        model.defaults.set("modules", forKey: SettingKey.foldedSidebarSections)
        for (mode, appearance) in modes {
            setAppearance(appearance, model: model)
            try? await Task.sleep(for: .milliseconds(600))
            capture(window, to: output.appending(path: "sidebar-pins-dots-\(mode).png"))
        }
        model.defaults.set("", forKey: SettingKey.foldedSidebarSections)
        setAppearance(.aqua, model: model)
        await checkArcLayout(model: model, window: window, output: output)
        await checkAgentEdits(model: model)
        if let json = model.exportProjectJSON(first) {
            log("PROJECTMENU export one project -> \(json.components(separatedBy: "\"key\": ").count - 1) project key(s), \(json.count) bytes")
        }
    }

    /// Commands in ⌘K, renaming a task on its card, emoji icons, glass cards, the sidebar on the right,
    /// and the hidden sidebar peeking in.
    private static func checkArcLayout(model: AppModel, window: NSWindow, output: URL) async {
        guard let first = model.projects.first else { return }
        model.destination = .project(first.id)
        model.projectTab = .workItems
        try? await Task.sleep(for: .milliseconds(500))
        guard let task = model.tasks.first(where: { $0.status == .todo }) else { return }

        model.selectedTaskID = task.id
        model.isSearching = true
        model.searchQuery = "move in prog"
        try? await Task.sleep(for: .milliseconds(500))
        let found = PaletteCommand.available(in: model).filter { $0.matches(["move", "in", "prog"]) }
        log("COMMAND 'move in prog' -> \(found.map(\.title))")
        capture(window, to: output.appending(path: "command-bar-light.png"))
        model.isSearching = false
        found.first?.run(model)
        try? await Task.sleep(for: .milliseconds(400))
        log("COMMAND ran -> \(model.identifier(of: task)) now \(model.selectedTask.map { "\($0.status)" } ?? "-")")
        if let moved = model.selectedTask, let back = model.lanes.first(where: { $0.id == task.laneId }) {
            model.moveTask(moved.id, to: back, at: 0)
        }

        model.selectedTaskID = nil
        model.clickTitle(of: task)
        model.clickTitle(of: task)
        try? await Task.sleep(for: .milliseconds(500))
        log("RENAME click twice -> renaming \(model.renamingTaskID == task.id)")
        capture(window, to: output.appending(path: "task-rename-light.png"))
        model.renameTask(task, to: task.title + " (renamed)")
        try? await Task.sleep(for: .milliseconds(300))
        log("RENAME saved -> \(model.tasks.first { $0.id == task.id }?.title ?? "-")")
        log("HISTORY \(model.identifier(of: task)) -> \(model.history(of: task).map { "\($0.field): \($0.oldValue) -> \($0.newValue)" })")
        model.selectedTaskID = task.id
        try? await Task.sleep(for: .milliseconds(500))
        capture(window, to: output.appending(path: "task-panel-light.png"))
        model.renameTask(model.tasks.first { $0.id == task.id } ?? task, to: task.title)
        model.selectedTaskID = nil

        var emoji = first
        emoji.icon = "🚀"
        model.updateProject(emoji)
        model.defaults.set(CardStyle.glass.rawValue, forKey: SettingKey.cardStyle)
        for (mode, appearance) in modes {
            setAppearance(appearance, model: model)
            try? await Task.sleep(for: .milliseconds(600))
            capture(window, to: output.appending(path: "glass-cards-\(mode).png"))
        }
        model.defaults.set(CardStyle.solid.rawValue, forKey: SettingKey.cardStyle)
        model.updateProject(first)
        setAppearance(.aqua, model: model)
        model.isSidebarVisible = false
        try? await Task.sleep(for: .milliseconds(500))
        capture(window, to: output.appending(path: "sidebar-hidden-light.png"))
        model.isSidebarVisible = true
        try? await Task.sleep(for: .milliseconds(400))
    }

    /// Runs the bundled `openboard` command against this store, the way an agent would, and checks
    /// that the app shows the new task without being told.
    private static func checkAgentEdits(model: AppModel) async {
        guard let project = model.projects.first else { return }
        model.destination = .project(project.id)
        model.projectTab = .workItems
        try? await Task.sleep(for: .milliseconds(400))
        let cli = Bundle.main.bundleURL.appending(path: "Contents/Helpers/openboard")
        let process = Process()
        process.executableURL = cli
        process.arguments = ["--store", model.storePath, "add", project.key, "Added by an agent", "--status", "doing"]
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            log("AGENT could not run \(cli.path): \(error.localizedDescription)")
            return
        }
        try? await Task.sleep(for: .milliseconds(1800))
        let shown = model.tasks.first { $0.title == "Added by an agent" }
        log("AGENT cli exit \(process.terminationStatus) -> app shows it: \(shown.map { "\(model.identifier(of: $0)) \($0.status)" } ?? "no")")
        guard let shown else { return }

        var fixture = shown
        fixture.notes = "Archived notes stay readable.\n\n- [ ] Read-only checklist"
        precondition(model.save(fixture))

        // Archive it, reveal it inline, then restore it.
        model.selectedTaskID = shown.id
        try? await Task.sleep(for: .milliseconds(300))
        if let task = model.selectedTask { model.archiveTask(task) }
        try? await Task.sleep(for: .milliseconds(500))
        guard let archived = model.archivedTasks(forProject: project.id).first(where: { $0.id == shown.id }) else {
            preconditionFailure("Missing archived test task")
        }
        log("ARCHIVE menu -> off the board \(!model.tasks.contains { $0.id == shown.id }), in archive true")
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["APP_SNAPSHOT"] ?? "/tmp")
            for layout in [WorkLayout.list, .kanban] {
                model.defaults.set(layout.rawValue, forKey: SettingKey.workLayout)
                for (mode, appearance) in modes.reversed() {
                    setAppearance(appearance, model: model)
                    model.showArchive(in: project)
                    try? await Task.sleep(for: .milliseconds(800))
                    precondition(window.attachedSheet == nil, "The archive should open inline")
                    capture(window, to: output.appending(path: "archived-items-\(layout.rawValue)-\(mode).png"))
                    if layout == .kanban {
                        model.openArchivedTask(archived)
                        model.reloadTasks()
                        try? await Task.sleep(for: .milliseconds(700))
                        guard let sheet = window.attachedSheet,
                              let notes = StressRunner.editors(in: sheet.contentView).first
                        else { preconditionFailure("Missing archived task preview or notes") }
                        precondition(notes.string.contains("Archived notes stay readable."))
                        precondition(!notes.isEditable && notes.onChecklistToggle == nil)
                        precondition(model.selectedTask == nil && model.previewedTask?.id == shown.id)
                        capture(sheet, to: output.appending(path: "archived-task-preview-\(mode).png"))
                        model.selectedTaskID = nil
                        try? await Task.sleep(for: .milliseconds(400))
                        precondition(model.archiveRequest?.projectID == project.id)
                        precondition(model.archivedTasks(forProject: project.id).contains { $0.id == shown.id })
                    }
                }
            }
        }
        log("ARCHIVE read-only notes open without restoring the task")
        model.archiveRequest = nil
        try? await Task.sleep(for: .milliseconds(400))
        model.restoreTask(shown)
        log("ARCHIVE restore -> back on the board \(model.tasks.contains { $0.id == shown.id })")
        model.deleteTask(shown)
    }

    /// Width of the sidebar, or 0 when it is hidden.
    private static func sidebarWidth(_ model: AppModel) -> Int {
        return model.isSidebarVisible ? Int(model.defaults.double(forKey: SettingKey.sidebarWidth)) : 0
    }

    /// Sends a key press through the main menu, as the keyboard would.
    static func press(_ key: String, _ modifiers: NSEvent.ModifierFlags, keyCode: UInt16 = 0) {
        // A real Shift key press carries the shifted character ("A" for ⇧⌘A).
        let typed = modifiers.contains(.shift) ? key.uppercased() : key
        // The app may not be frontmost while another app has focus; the visible main window still takes the key.
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let event = NSEvent.keyEvent(
                  with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                  windowNumber: window.windowNumber, context: nil, characters: typed, charactersIgnoringModifiers: typed,
                  isARepeat: false, keyCode: keyCode
              )
        else { return }
        // AppKit updates menus before matching a real key press; SwiftUI refreshes its items then.
        func update(_ menu: NSMenu) {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            for item in menu.items { if let submenu = item.submenu { update(submenu) } }
        }
        NSApp.mainMenu.map(update)
        let handled = NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
        log("KEY \(modifiers.contains(.control) ? "⌃" : "")\(modifiers.contains(.option) ? "⌥" : "")\(modifiers.contains(.shift) ? "⇧" : "")\(modifiers.contains(.command) ? "⌘" : "")\(key): handled \(handled)")
    }

    /// Holds the sidebar halfway between the first two projects, so the shot shows both pages and the
    /// blended theme, then the second project after the slide settles.
    /// The "+" prompt past the last project, Return activation, then the form, theme, Cancel, and Create.
    private static func checkNewProject(model: AppModel, window: NSWindow, output: URL) async {
        guard let last = model.projects.last else { return }
        let pager = model.pager
        for (mode, appearance) in modes {
            setAppearance(appearance, model: model)
            model.destination = .project(last.id)
            try? await Task.sleep(for: .milliseconds(500))
            pager.pose(neighbor: SpacePager.draftID, side: 1, offset: -pager.width * 0.55)
            try? await Task.sleep(for: .milliseconds(400))
            capture(window, to: output.appending(path: "new-project-swipe-\(mode).png"))
            pager.pose(neighbor: nil, side: 1, offset: 0)
            pager.show(SpacePager.draftID, model: model)
            try? await Task.sleep(for: .milliseconds(500))
            let promptReady = model.projectDraft == nil && pager.currentID(model: model) == SpacePager.draftID
            log("NEWPROJECT \(mode) plus prompt -> visible \(promptReady), draft \(model.projectDraft != nil)")
            capture(window, to: output.appending(path: "new-project-prompt-\(mode).png"))
            if let enter = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36
            ) {
                window.sendEvent(enter)
            }
            try? await Task.sleep(for: .milliseconds(250))
            log("NEWPROJECT \(mode) Return activates plus -> form \(model.projectDraft != nil)")
            guard model.projectDraft != nil else { return }
            try? await Task.sleep(for: .milliseconds(800))
            model.projectDraft?.name = "Garden Plans"
            model.projectDraft?.icon = "leaf"
            model.projectDraft?.color = "green"
            try? await Task.sleep(for: .milliseconds(300))
            capture(window, to: output.appending(path: "new-project-\(mode).png"))
            model.themeEditorProjectID = SpacePager.draftID
            try? await Task.sleep(for: .milliseconds(600))
            if var draft = model.projectDraft {
                draft.themeColors = ["#3FA34D", "#C9D84B"]
                draft.themeGrain = 30
                model.previewTheme(draft)
            }
            try? await Task.sleep(for: .milliseconds(500))
            capture(window, to: output.appending(path: "new-project-theme-\(mode).png"))
            model.themeEditorProjectID = nil
            try? await Task.sleep(for: .milliseconds(300))
            log("NEWPROJECT \(mode) key \(model.draftKey), page \(pager.currentID(model: model) ?? "-")")
            model.cancelNewProject()
            try? await Task.sleep(for: .milliseconds(900))
            log("NEWPROJECT \(mode) cancel -> draft \(model.projectDraft != nil), page \(model.spaceProject?.name ?? "-")")
        }
        setAppearance(.aqua, model: model)
        let before = model.projects.count
        model.beginNewProject()
        try? await Task.sleep(for: .milliseconds(800))
        model.projectDraft?.name = "Garden Plans"
        model.draftKeyEdited = true
        model.projectDraft?.key = "GRD"
        model.projectDraft?.themeColors = ["#3FA34D"]
        model.createDraftProject()
        try? await Task.sleep(for: .milliseconds(600))
        let made = model.spaceProject
        log("NEWPROJECT create -> projects \(before) -> \(model.projects.count), open \(made?.name ?? "-") \(made?.key ?? "-") \(made?.themeColors ?? []), draft \(model.projectDraft != nil)")
        capture(window, to: output.appending(path: "new-project-created-light.png"))
        if let made { model.deleteProject(made) }
        try? await Task.sleep(for: .milliseconds(400))
    }

    private static func captureSwipe(model: AppModel, window: NSWindow, output: URL) async {
        guard model.projects.count > 1 else { return }
        let pager = model.pager
        for (mode, appearance) in modes {
            setAppearance(appearance, model: model)
            model.destination = .project(model.projects[0].id)
            model.projectTab = .workItems
            try? await Task.sleep(for: .milliseconds(500))
            pager.pose(neighbor: model.projects[1].id, side: 1, offset: -pager.width * 0.5)
            try? await Task.sleep(for: .milliseconds(400))
            capture(window, to: output.appending(path: "swipe-halfway-\(mode).png"))
            pager.pose(neighbor: nil, side: 1, offset: 0)
            pager.show(model.projects[1].id, model: model)
            try? await Task.sleep(for: .milliseconds(110))
            capture(window, to: output.appending(path: "swipe-sliding-\(mode).png"))
            try? await Task.sleep(for: .milliseconds(800))
            capture(window, to: output.appending(path: "swipe-settled-\(mode).png"))
            if let project = model.spaceProject {
                model.editTheme(of: project)
                try? await Task.sleep(for: .milliseconds(900))
                capture(window, to: output.appending(path: "theme-editor-window-\(mode).png"))
                if let popover = NSApp.windows.first(where: { "\(type(of: $0))".contains("Popover") && $0.isVisible }) {
                    capture(popover, to: output.appending(path: "theme-editor-\(mode).png"))
                } else {
                    log("SNAPSHOT no theme editor popover")
                }
                model.themeEditorProjectID = nil
                try? await Task.sleep(for: .milliseconds(400))
            }
            if model.projects.count > 2 {
                pager.show(model.projects[2].id, model: model)
                try? await Task.sleep(for: .milliseconds(900))
                capture(window, to: output.appending(path: "swipe-third-\(mode).png"))
            }
        }
    }

    /// Drives drags through the board's drag controller and logs how far each landed card ends up from
    /// where the lifted card settled. More than a point shows as a jump on release.
    private static func checkDrops(model: AppModel, window: NSWindow, output: URL) async {
        guard let project = model.projects.first else { return }
        setAppearance(.aqua, model: model)
        model.destination = .project(project.id)
        model.projectTab = .workItems
        try? await Task.sleep(for: .milliseconds(800))
        guard let todo = model.lanes.first(where: { $0.status == .todo }),
              let doing = model.lanes.first(where: { $0.status == .doing })
        else { return }
        await checkDrop("across", from: todo, at: 0, to: doing, slot: 1, model: model, window: window, output: output)
        await checkDrop("within", from: todo, at: 0, to: todo, slot: 2, model: model, window: window, output: output)
        await checkDrop("cancel", from: todo, at: 1, to: nil, slot: 0, model: model, window: window, output: output)
        model.defaults.set(WorkLayout.list.rawValue, forKey: SettingKey.workLayout)
        try? await Task.sleep(for: .milliseconds(500))
        await checkDrop("list-across", from: todo, at: 0, to: doing, slot: 1,
                        model: model, window: window, output: output, inList: true)
        await checkDrop("list-within", from: doing, at: 0, to: doing, slot: 1,
                        model: model, window: window, output: output, inList: true)
        model.defaults.set(WorkLayout.kanban.rawValue, forKey: SettingKey.workLayout)
        try? await Task.sleep(for: .milliseconds(300))
    }

    private static func checkDrop(
        _ name: String, from source: Lane, at index: Int, to lane: Lane?, slot: Int,
        model: AppModel, window: NSWindow, output: URL, inList: Bool = false
    ) async {
        let drag = inList ? model.listDrag : model.boardDrag
        let cards = model.visibleTasks(in: source)
        guard cards.indices.contains(index), let start = drag.geometry.cards[cards[index].id] else {
            precondition(!inList, "List drag source was not laid out")
            log("DROP \(name): no card")
            return
        }
        let task = cards[index]
        let grab = CGPoint(x: start.midX, y: start.midY)
        func destination() -> CGPoint {
            guard let lane, let laneFrame = drag.geometry.lanes[lane.id] else {
                return CGPoint(x: grab.x, y: window.frame.height + 200)
            }
            let others = model.visibleTasks(in: lane).filter { $0.id != task.id }
            let y = others.indices.contains(slot)
                ? (drag.geometry.cards[others[slot].id]?.minY ?? laneFrame.midY) + 4
                : laneFrame.maxY - 40
            return CGPoint(x: laneFrame.midX, y: y)
        }
        for step in 1...12 {
            let end = destination()
            let t = CGFloat(step) / 12
            let point = CGPoint(x: grab.x + (end.x - grab.x) * t, y: grab.y + (end.y - grab.y) * t)
            drag.update(task, location: point, start: grab, model: model)
            try? await Task.sleep(for: .milliseconds(40))
        }
        try? await Task.sleep(for: .milliseconds(400))
        drag.update(task, location: destination(), start: grab, model: model)
        try? await Task.sleep(for: .milliseconds(100))
        if inList { precondition(model.dragging?.target == lane.map { DropTarget(laneID: $0.id, slot: slot) }) }
        capture(window, to: output.appending(path: "drop-\(name)-1-held.png"))
        drag.end(task, model: model)
        let landing = drag.pointer.landing
        try? await Task.sleep(for: .milliseconds(90))
        capture(window, to: output.appending(path: "drop-\(name)-2-gliding.png"))
        try? await Task.sleep(for: .milliseconds(700))
        capture(window, to: output.appending(path: "drop-\(name)-3-landed.png"))
        let landed = drag.geometry.cards[task.id]?.origin
        let gap = landing.flatMap { landing in landed.map { hypot($0.x - landing.x, $0.y - landing.y) } }
        let landedLane = model.tasks.first { $0.id == task.id }.flatMap { moved in model.lanes.first { $0.id == moved.laneId } }
        if inList, let lane {
            precondition(model.tasks(in: lane).firstIndex { $0.id == task.id } == slot && model.dragging == nil)
            precondition(gap.map { $0 < 1 } == true)
        }
        log("DROP \(name): glide ended at \(landing.map { "\($0)" } ?? "-"), card at \(landed.map { "\($0)" } ?? "-"), "
            + "gap \(gap.map { String(format: "%.2f", $0) } ?? "-") pt, lane \(landedLane?.name ?? "-"), still dragging: \(model.dragging != nil)")
    }

    private static let modes: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]

    private struct SnapshotPage {
        let name: String
        let destination: Destination
        var tab: ProjectTab = .workItems
        var layout: WorkLayout = .kanban
        var selectsTask = false
        var dragsTask = false
        var searches = false
        var priorities: Set<Priority> = []
    }

    private static func captureSheets(
        model: AppModel,
        window: NSWindow,
        output: URL,
        present: () -> Void,
        dismiss: () -> Void,
        name: (String) -> String
    ) async {
        for (mode, appearance) in modes {
            setAppearance(appearance, model: model)
            present()
            try? await Task.sleep(for: .milliseconds(900))
            if let sheet = window.attachedSheet {
                capture(sheet, to: output.appending(path: "\(name(mode)).png"))
            }
            dismiss()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// A to-do card lifted over the first in-progress lane, so the shot shows both outlines.
    private static func sampleDrag(in model: AppModel) -> DraggedTask? {
        guard let lane = model.lanes.first(where: { $0.status == .doing }),
              let task = model.tasks.first(where: { $0.status == .todo && $0.projectId == lane.projectId })
        else { return nil }
        return DraggedTask(taskID: task.id, height: 96, target: DropTarget(laneID: lane.id, slot: 1))
    }

    private static func firstInProgressTask(in model: AppModel) -> TaskItem? {
        model.tasks.first { $0.status == .doing } ?? model.tasks.first
    }

    private static func capture(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        do {
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
            log("SNAPSHOT \(url.path)")
        } catch {
            log("SNAPSHOT failed \(url.path): \(error.localizedDescription)")
        }
    }

    /// Logs `WINDOW` with where the traffic lights sit: the close button's center from the window's
    /// top left, and the sidebar button's center, which should share its line.
    static func logLights(_ window: NSWindow, _ step: String) {
        guard let close = window.standardWindowButton(.closeButton), let superview = close.superview else { return }
        let frame = superview.convert(close.frame, to: nil)
        let height = window.frame.height
        if !window.styleMask.contains(.fullScreen) {
            for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(kind), let parent = button.superview else { continue }
                let frame = parent.convert(button.frame, to: nil)
                let expectedX = TrafficLights.center.x + TrafficLights.spacing * Double(index)
                precondition(abs(frame.midX - expectedX) < 1 && abs(height - frame.midY - TrafficLights.center.y) < 1,
                       "Window button \(kind) misplaced after \(step): \(frame)")
                log("WINDOW \(step) button \(index): center \(Int(frame.midX)),\(Int(height - frame.midY)) hidden \(button.isHidden)")
            }
        }
        var chain: [String] = []
        var view: NSView? = close
        while let current = view { chain.append("\(type(of: current)) \(Int(current.frame.minY)),\(Int(current.frame.height))\(current.isFlipped ? "f" : "")"); view = current.superview }
        log("WINDOW chain \(chain.joined(separator: " < "))")
        log("WINDOW \(step): close button center x \(Int(frame.midX)) y \(Int(height - frame.midY)) from the top left, hidden \(close.isHidden), toolbar \(window.toolbar != nil) style \(window.toolbarStyle.rawValue) restorable \(window.isRestorable)")
    }

    private static func log(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }
}
#endif
