import Foundation

/// Documents gathered under a name, as a playlist gathers songs; a document
/// can be in any number of dossiers. It is the documents that are in a
/// dossier, not their cards, so dossiers are kept beside the documents, in a
/// file of the media folder, `_ir2_dossiers.json` (IRMediaFolder.json): they
/// go where the documents' files go, Copy PBIR Decks and Anki's media sync
/// included, and no document file or note is touched.
public struct IRDossier: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public var name: String
    /// Its documents' IDs, in the order they were added.
    public var documents: [String]

    public init(name: String) {
        id = UUID().uuidString
        self.name = name
        documents = []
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
