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
    @StateObject private var session = NoteSession()
    @ViewState private var linking = false
    @ViewState private var url = "https://"
    #if os(iOS)
    @ViewState private var sourcePicker = false
    @ViewState private var photos = false
    @ViewState private var photo: PhotosPickerItem?
    #endif
    @ViewState private var importing = false
    @ViewState private var attachments: [TaskAttachment] = []

    var body: some View {
        VStack(alignment: .leading) {
            Text("Notes").font(.headline)
            #if os(macOS)
            if session.focused { tools }
            NoteEditor(session: session, text: $notes)
                .frame(height: session.focused ? 195 : 135).tile()
            #else
            NoteEditor(session: session, text: $notes, tools: tools)
                .frame(height: session.focused ? 195 : 135).tile()
            #endif
            if session.focused, let query = session.slash {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(MarkdownBlockCommand.matching(query)) { command in
                            Button { block(command) } label: {
                                Label(command.title, systemImage: command.symbol).actionPill()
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
        .alert("Insert link", isPresented: $linking) {
            TextField("URL", text: $url)
            Button("Insert") { session.insertLink(url) }
            Button("Cancel", role: .cancel) {}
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
        session.insert("\n![Image](openboard-attachment://\(id))\n")
    }

    private func chooseImage() {
        #if os(iOS)
        sourcePicker = true
        #else
        importing = true
        #endif
    }

    private func block(_ command: MarkdownBlockCommand) {
        if command.id == "image" { chooseImage() }
        else { session.block(command) }
    }

    private var tools: some View {
        NoteTools(toggle: session.toggle, block: block, link: {
            url = "https://"
            linking = true
        }, attach: chooseImage, done: session.finish)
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
