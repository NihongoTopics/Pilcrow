import Foundation

/// Documents gathered under a name, as a playlist gathers songs; a document
/// can be in any number of dossiers. It is the documents that are in a
/// dossier, not their cards, so dossiers are kept beside the documents, in a
/// file of the media folder, `_ir2_dossiers.json` (IRMediaFolder.json): they
/// go where the documents' files go, Copy PBIR Decks and Anki's media sync
/// included, and no document file or note is touched. A Smart Dossier is a
/// dossier with a search: its documents are those the search finds a
/// paragraph card in, whenever it is opened (BrowserModel).
public struct IRDossier: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public var name: String
    /// Its documents' IDs, in the order they were added; none for a Smart Dossier.
    public var documents: [String]
    /// A Smart Dossier's search. Its name is the one the search had then, for when the page searched is
    /// gone, and for a version of Pilcrow from before Smart Dossiers, which shows it as an empty dossier.
    public let search: IRSearch?

    public init(name: String, search: IRSearch? = nil) {
        id = UUID().uuidString
        self.name = name
        documents = []
        self.search = search
    }
}

extension IRStore {
    /// The file the dossiers are kept in.
    static let dossiersFile = "_ir2_dossiers.json"

    /// The dossiers, in the order the sidebar shows them: the order they were
    /// made, unless dragged into another; none if there are none yet.
    public func dossiers() throws -> [IRDossier] {
        try media.json(Self.dossiersFile) ?? []
    }

    public func save(_ dossiers: [IRDossier]) throws {
        try media.writeJSON(Self.dossiersFile, dossiers)
    }
}
