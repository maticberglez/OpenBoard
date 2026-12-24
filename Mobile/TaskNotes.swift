import SwiftUI
import UniformTypeIdentifiers

struct TaskNotes: View {
    @EnvironmentObject var board: MobileBoard
    @Binding var notes: String
    @Binding var pending: [PendingTaskImage]
    let taskID: String?
    @ViewState private var importing = false
    @ViewState private var preview = false
    @ViewState private var attachments: [TaskAttachment] = []

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Notes").font(.headline)
                Spacer()
                Button(preview ? "Edit" : "Preview") { preview.toggle() }
                Tool("Attach image", "photo") { importing = true }
            }
            if preview {
                let lines = notes.components(separatedBy: "\n")
                ForEach(lines.indices, id: \.self) { i in
                    let line = lines[i]
                    if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") {
                        Button {
                            var updated = lines
                            updated[i] = (line.hasPrefix("- [x] ") ? "- [ ] " : "- [x] ") + line.dropFirst(6)
                            notes = updated.joined(separator: "\n")
                        } label: {
                            Label(String(line.dropFirst(6)), systemImage: line.hasPrefix("- [x] ") ? "checkmark.square" : "square")
                        }
                    } else if line.hasPrefix("# ") {
                        Text(line.dropFirst(2)).font(.title2.bold())
                    } else if !line.hasPrefix("![") || !line.contains("openboard-attachment://") {
                        Text((try? AttributedString(markdown: line)) ?? AttributedString(line))
                    }
                }
            } else {
                TextField("Add notes…", text: $notes, axis: .vertical)
                    .lineLimit(4...).textFieldStyle(.plain).padding().tile()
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
                let id = UUID().uuidString.lowercased()
                let image = try PendingTaskImage(id: id, name: url.lastPathComponent, mimeType: mime, data: Data(contentsOf: url))
                pending.append(image)
                notes += "\n![Image](openboard-attachment://\(id))\n"
            } catch { board.error = error.userMessage }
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
