import SwiftUI
import QuickLook
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

private struct NoteExport: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf, .plainText]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct TaskNotes: View {
    @Environment(\.colorScheme) private var scheme
    @ViewState private var export: PendingTaskImage?
    @ViewState private var exporting = false
    @EnvironmentObject var board: MobileBoard
    @Binding var notes: String
    @Binding var pending: [PendingTaskImage]
    let taskID: String?
    @ObservedObject var session: NoteSession
    var readOnly = false
    @ViewState private var linking = false
    @ViewState private var url = "https://"
    #if os(iOS)
    @ViewState private var photos = false
    @ViewState private var photo: PhotosPickerItem?
    #endif
    @ViewState private var importing = false
    @ViewState private var previewURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Notes").font(.phoneBody.bold())
            #if os(macOS)
            if !readOnly && session.focused { tools }
            #endif
            ZStack(alignment: .topLeading) {
                #if os(macOS)
                NoteEditor(session: session, text: $notes, readOnly: readOnly)
                #else
                NoteEditor(session: session, text: $notes, tools: tools, readOnly: readOnly)
                #endif
                if !readOnly && notes.isEmpty && !session.focused {
                    Button { session.focus() } label: {
                        Text("Add notes…").foregroundStyle(.secondary).padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .contentShape(Rectangle())
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: readOnly ? .infinity : nil, alignment: .topLeading)
            .frame(height: readOnly ? nil : (session.focused ? 208 : 164))
            .tile()
            if !readOnly && session.focused, let query = session.slash {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(MarkdownBlockCommand.matching(query).filter { $0.id != "image" }) { command in
                            Button { session.block(command) } label: {
                                Label(command.title, systemImage: command.symbol).actionPill()
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: scheme, initial: true) { _, value in
            session.setAppearance(tint: SpaceTheme.accent(of: board.project), scheme: value)
        }
        .fileExporter(isPresented: $exporting, document: export.map { NoteExport($0.data) },
                      contentType: export?.mimeType == "application/pdf" ? .pdf : .plainText,
                      defaultFilename: export?.name) { result in
            export = nil
            if case .failure(let error) = result { board.error = error.userMessage }
        }
        .quickLookPreview($previewURL)
        .onChange(of: previewURL) { old, new in
            if let old, new == nil { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
        }
        .alert("Insert link", isPresented: $linking) {
            TextField("URL", text: $url)
            Button("Insert") { session.insertLink(url) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            session.saveFile = { [file = $export, showing = $exporting] value in
                file.wrappedValue = value
                showing.wrappedValue = true
            }
            session.openFile = { [preview = $previewURL, weak board = board] file in
                do {
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let name = (file.name as NSString).lastPathComponent
                    var url = directory.appendingPathComponent(["", "/", ".", ".."].contains(name) ? "Attachment" : name)
                    if url.pathExtension.isEmpty, let ext = UTType(mimeType: file.mimeType)?.preferredFilenameExtension {
                        url.appendPathExtension(ext)
                    }
                    try file.data.write(to: url, options: .atomic)
                    preview.wrappedValue = url
                } catch { board?.error = error.userMessage }
            }
            if let taskID {
                for file in board.read({ try $0.taskAttachments(taskId: taskID) }) ?? [] where notes.contains(file.id) {
                    if session.files[file.id] == nil, let data = board.read({ try $0.attachmentData(id: file.id) }) {
                        session.files[file.id] = PendingTaskImage(id: file.id, name: file.name, mimeType: file.mimeType, data: data)
                    }
                }
                session.refreshFiles()
            }
        }
        #if os(iOS)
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
        .fileImporter(isPresented: $importing, allowedContentTypes: [.jpeg, .png, .gif, .heic, .webP, .tiff, .pdf, .plainText]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
                guard let type = info.contentType, let mime = type.conforms(to: .plainText) ? "text/plain" : type.preferredMIMEType, (info.fileSize ?? 0) <= 10 * 1024 * 1024 else {
                    board.error = "Choose an image, PDF or text file up to 10 MB."
                    return
                }
                try attach(Data(contentsOf: url), name: url.lastPathComponent, mime: mime)
            } catch { board.error = error.userMessage }
        }
    }
    private func attach(_ data: Data, name: String, mime: String) {
        guard data.count <= 10 * 1024 * 1024 else { board.error = "Choose a file up to 10 MB."; return }
        let id = UUID().uuidString.lowercased()
        let file = PendingTaskImage(id: id, name: name, mimeType: mime, data: data)
        pending.append(file)
        session.attach(file)
    }

    private var tools: NoteTools {
        NoteTools(session: session, block: session.block, link: {
            url = "https://"
            linking = true
        }, attach: {
            session.rememberInsertion()
            importing = true
        }, photo: {
            #if os(iOS)
            session.rememberInsertion()
            photos = true
            #endif
        })
    }
}
