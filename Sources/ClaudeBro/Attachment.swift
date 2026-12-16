import AppKit
import UniformTypeIdentifiers

/// Something the user pinned to the next message.
struct Attachment: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Sent inline as a base64 image content block.
        case image(data: Data, mediaType: String)
        /// Sent as an `@path` mention so Claude Code reads it with its own tools.
        case file(url: URL, isDirectory: Bool)
    }

    let id = UUID()
    var kind: Kind
    var name: String

    var isImage: Bool { if case .image = kind { return true }; return false }

    var thumbnail: NSImage? {
        switch kind {
        case let .image(data, _):
            return NSImage(data: data)
        case let .file(url, _):
            return NSWorkspace.shared.icon(forFile: url.path)
        }
    }

    static func == (a: Attachment, b: Attachment) -> Bool { a.id == b.id }

    // MARK: - Factories

    static func image(from data: Data, suggestedName: String? = nil) -> Attachment? {
        guard let mediaType = mediaType(for: data) else { return nil }
        let ext = mediaType.split(separator: "/").last.map(String.init) ?? "png"
        return Attachment(kind: .image(data: data, mediaType: mediaType),
                          name: suggestedName ?? "תמונה.\(ext)")
    }

    static func from(url: URL) -> Attachment? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return nil
        }

        if !isDirectory.boolValue,
           let type = UTType(filenameExtension: url.pathExtension),
           type.conforms(to: .image),
           let data = try? Data(contentsOf: url),
           let attachment = image(from: data, suggestedName: url.lastPathComponent) {
            return attachment
        }

        return Attachment(kind: .file(url: url, isDirectory: isDirectory.boolValue),
                          name: url.lastPathComponent)
    }

    /// Sniffs the container format so we send the right `media_type`.
    private static func mediaType(for data: Data) -> String? {
        let header = [UInt8](data.prefix(12))
        guard header.count >= 4 else { return nil }

        if header.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if header.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if header.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
        if header.count >= 12,
           Array(header[0..<4]) == [0x52, 0x49, 0x46, 0x46],
           Array(header[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return "image/webp" }

        // TIFF (common on the macOS pasteboard) — re-encode as PNG.
        return nil
    }

    /// Converts arbitrary pasteboard image data (often TIFF) into PNG.
    static func normalizedImage(from data: Data, name: String?) -> Attachment? {
        if let direct = image(from: data, suggestedName: name) { return direct }
        guard let rep = NSBitmapImageRep(data: data),
              let png = rep.representation(using: .png, properties: [:])
        else { return nil }
        return image(from: png, suggestedName: name)
    }
}

// MARK: - Pasteboard / drag intake

enum AttachmentIntake {
    static let dragTypes: [NSPasteboard.PasteboardType] = [.fileURL, .tiff, .png]

    static func attachments(from pasteboard: NSPasteboard) -> [Attachment] {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            return urls.compactMap(Attachment.from(url:))
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type),
               let attachment = Attachment.normalizedImage(from: data, name: nil) {
                return [attachment]
            }
        }
        return []
    }
}
