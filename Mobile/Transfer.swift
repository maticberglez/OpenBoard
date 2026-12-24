import SwiftUI
import UniformTypeIdentifiers

private struct BoardFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(_ json: String) { data = Data(json.utf8) }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct Transfer: View {
    @EnvironmentObject var board: MobileBoard
    @ViewState private var importing = false
    @ViewState private var exporting = false
    @ViewState private var document: BoardFile?
    @ViewState private var pending: String?

    var body: some View {
        HStack {
            Button("Import JSON") { importing = true }
            Spacer()
            Button("Export JSON") {
                if let json = board.read({ try $0.exportJson() }) {
                    document = BoardFile(json)
                    exporting = true
                }
            }
        }
        .padding(.vertical, 12)
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "OpenBoard") { result in
            if case .failure(let error) = result { board.error = error.userMessage }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                pending = try String(contentsOf: url, encoding: .utf8)
            } catch { board.error = error.userMessage }
        }
        .confirmationDialog("Merge this export? Matching IDs will overwrite local items.",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { json in
            Button("Merge", role: .destructive) {
                if board.read({ try $0.importJson(json: json, mode: .merge) }) != nil {
                    board.load()
                }
            }
        }
    }
}
