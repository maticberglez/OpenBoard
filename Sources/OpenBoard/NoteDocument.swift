import AppKit
import UniformTypeIdentifiers

/// Keep document metadata in the layout cache, and read the bytes on demand.
struct NoteDocument {
    let id: String
    let name: String
    let size: String
    let type: UTType

    init(_ file: PendingTaskAttachment) {
        id = file.id
        type = file.mimeType == "application/pdf" ? .pdf : .plainText
        let leaf = (file.name as NSString).lastPathComponent
        let stem = (leaf as NSString).deletingPathExtension.components(separatedBy: .controlCharacters).joined()
        let ext = type == .pdf ? "pdf" : "txt"
        name = (stem.isEmpty || stem.hasPrefix(".") ? "Attachment" : String(stem.prefix(50))) + "." + ext
        size = ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file)
    }

    static let height: CGFloat = 56

    func draw(in rect: NSRect, tint: NSColor) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.08).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 0.6
        path.stroke()
        func icon(_ symbol: String, x: CGFloat, color: NSColor) {
            let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
                .applying(.init(paletteColors: [color]))
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            image.draw(in: NSRect(x: x - image.size.width / 2, y: rect.midY - image.size.height / 2,
                                  width: image.size.width, height: image.size.height))
        }
        icon(type == .pdf ? "doc.richtext" : "doc.text", x: rect.minX + 22, color: tint)
        icon("square.and.arrow.down", x: rect.maxX - 21, color: .secondaryLabelColor)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let width = max(0, rect.width - 84)
        (name as NSString).draw(in: NSRect(x: rect.minX + 43, y: rect.minY + 9, width: width, height: 19),
            withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        let detail = (type == .pdf ? "PDF" : "Plain text") + " · " + size
        (detail as NSString).draw(in: NSRect(x: rect.minX + 43, y: rect.minY + 30, width: width, height: 17),
            withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
    }

    func save(_ data: Data, in window: NSWindow) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) }
            catch { NSApp.presentError(error) }
        }
    }
}
