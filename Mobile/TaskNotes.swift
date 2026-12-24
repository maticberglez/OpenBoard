import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

struct TaskNotes: View {
    @EnvironmentObject var board: MobileBoard
    @Binding var notes: String
    @Binding var pending: [PendingTaskImage]
    let taskID: String?
    @FocusState private var focused: Bool
    @ViewState private var selection: TextSelection?
    #if os(iOS)
    @ViewState private var sourcePicker = false
    @ViewState private var photos = false
    @ViewState private var photo: PhotosPickerItem?
    #endif
    @ViewState private var importing = false
    @ViewState private var preview = false
    @ViewState private var attachments: [TaskAttachment] = []

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Notes").font(.headline)
                Spacer()
                Button {
                    focused = false
                    preview.toggle()
                } label: { Text(preview ? "Edit" : "Preview").actionPill() }
            }
            if preview {
                NotePreview(notes: $notes)
            } else {
                #if os(macOS)
                tools
                #else
                if !focused { tools }
                #endif
                TextEditor(text: $notes, selection: $selection)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(8).frame(height: focused ? 205 : 110).tile()
                    .overlay(alignment: .topLeading) {
                        if notes.isEmpty {
                            Text("Add notes…").foregroundStyle(.secondary).padding(14).allowsHitTesting(false)
                        }
                    }
                    .onChange(of: notes) { old, new in
                        guard focused, new.utf16.count == old.utf16.count + 1,
                              new.filter({ $0 == "\n" }).count > old.filter({ $0 == "\n" }).count else { return }
                        let prefix = zip(old, new).prefix { $0 == $1 }.map { $0.0 }
                        let offset = String(prefix).utf16.count
                        var change = NoteEdit(text: new, range: NSRange(location: offset + 1, length: 0))
                        change.continueList()
                        if change.text != new { apply(change) }
                    }
                    #if os(iOS)
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            if focused { tools }
                        }
                    }
                    #endif
                if focused, let trigger = MarkdownBlockCommand.trigger(in: notes, selection: selected) {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(MarkdownBlockCommand.matching(trigger.query)) { command in
                                Button { edit { $0.block(command) } } label: {
                                    Label(command.title, systemImage: command.symbol).actionPill()
                                }
                            }
                        }
                    }
                }
            }
            ForEach(attachments, id: \.id) { attachment in
                DisclosureGroup(attachment.name) {
                    StoredImage(id: attachment.id)
                }
            }
            ForEach(pending, id: \.id) { image in
                if notes.contains("openboard-attachment://" + image.id) { thumbnail(image.data) }
            }
        }
        .onAppear {
            if let taskID { attachments = board.read { try $0.taskAttachments(taskId: taskID) } ?? [] }
        }
        #if os(iOS)
        .confirmationDialog("Attach image", isPresented: $sourcePicker) {
            Button("Photo Library") { photos = true }
            Button("Choose File") { importing = true }
        }
        .photosPicker(isPresented: $photos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                defer { photo = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.9)
                    else { board.error = "Unable to load this photo."; return }
                    attach(jpeg, name: "Photo.jpg", mime: "image/jpeg")
                } catch { board.error = error.userMessage }
            }
        }
        #endif
        .fileImporter(isPresented: $importing, allowedContentTypes: [.jpeg, .png, .gif]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
                guard let mime = info.contentType?.preferredMIMEType, (info.fileSize ?? 0) <= 10 * 1024 * 1024 else {
                    board.error = "Choose a PNG, JPEG or GIF up to 10 MB."
                    return
                }
                try attach(Data(contentsOf: url), name: url.lastPathComponent, mime: mime)
            } catch { board.error = error.userMessage }
        }
    }
    private func attach(_ data: Data, name: String, mime: String) {
        guard data.count <= 10 * 1024 * 1024 else { board.error = "Choose an image up to 10 MB."; return }
        let id = UUID().uuidString.lowercased()
        pending.append(PendingTaskImage(id: id, name: name, mimeType: mime, data: data))
        edit { $0.replace("\n![Image](openboard-attachment://\(id))\n") }
    }

    private func chooseImage() {
        #if os(iOS)
        sourcePicker = true
        #else
        importing = true
        #endif
    }

    private var selected: NSRange {
        if let selection, case .selection(let range) = selection.indices,
           range.upperBound <= notes.endIndex { return NSRange(range, in: notes) }
        return NSRange(location: notes.utf16.count, length: 0)
    }

    private var tools: some View {
        NoteTools(edit: edit, attach: chooseImage, done: {
            focused = false
            preview = true
        })
    }

    private func edit(_ operation: (inout NoteEdit) -> Void) {
        var change = NoteEdit(text: notes, range: selected)
        operation(&change)
        apply(change)
        focused = true
    }

    private func apply(_ change: NoteEdit) {
        notes = change.text
        if let range = Range(change.range, in: change.text) {
            selection = TextSelection(range: range)
        }
    }

}

private struct StoredImage: View {
    @EnvironmentObject var board: MobileBoard
    let id: String
    @ViewState private var data: Data?
    var body: some View {
        Group {
            if let data { thumbnail(data) }
            else { ProgressView() }
        }.task { data = board.read { try $0.attachmentData(id: id) } }
    }
}

@ViewBuilder private func thumbnail(_ data: Data) -> some View {
    #if os(macOS)
    if let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit() }
    #else
    if let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit() }
    #endif
}
