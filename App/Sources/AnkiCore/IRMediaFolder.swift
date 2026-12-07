import Foundation

/// The collection's media folder, and where IR2 keeps its files there: each
/// document's two copies, the files Get Info adds to it, and Pilcrow's JSON
/// files. They all start with `_ir2_`, so they go where the documents go
/// (Copy PBIR Decks, Anki's media sync), and Anki's Check Media leaves them,
/// as it leaves every file whose name starts with an underscore.
///
/// A value of its own, so the app finds a file without opening the
/// collection, as the preview and a document's window do.
public struct IRMediaFolder: Sendable {
    public let url: URL

    public init(_ url: URL) {
        self.url = url
    }

    /// A document's file: `_ir2_<id>.html`, or the original's, `_ir2_<id>.orig.html`.
    public func documentURL(_ docID: String, original: Bool = false) -> URL {
        url.appending(path: "_ir2_\(docID)\(original ? ".orig" : "").html")
    }

    /// A file Get Info added to the document: `_ir2_<id>.pdf` or `_ir2_<id>.bib`.
    public func url(of attachment: IRAttachment, _ docID: String) -> URL {
        url.appending(path: "_ir2_\(docID).\(attachment.rawValue)")
    }

    /// A JSON file of Pilcrow's beside the documents (the dossiers, Get
    /// Info's info, the names of citations' entry types), named as theirs
    /// are; nil if there is none yet.
    func json<Value: Decodable>(_ name: String) throws -> Value? {
        let file = url.appending(path: name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: file))
    }

    /// Written with its keys in order, so the same content is the same file
    /// and a copy or media sync has nothing to send; and to a temporary file
    /// moved into place, as the documents are (IRStore.write).
    func writeJSON(_ name: String, _ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(value).write(to: url.appending(path: name), options: .atomic)
    }
}
