import Foundation

/// What the browser's sidebar has a row for in Favorites: a dossier, a
/// document, or an author, subject, classification, website or type, as
/// Mail's Favorites has rows for mailboxes from its other sections. They are
/// kept as the dossiers are, in a file of the media folder,
/// `_ir2_favorites.json` (IRMediaFolder.json), as they name what is in the
/// collection: they go where the collection goes, Copy PBIR Decks and Anki's
/// media sync included.
public enum IRFavorite: Codable, Sendable, Hashable {
    case dossier(String)
    case document(String)
    case info(IRInfoField, String)
}

extension IRStore {
    /// The file the favorites are kept in.
    static let favoritesFile = "_ir2_favorites.json"

    /// The favorites, in the order the sidebar shows them: the order they were
    /// added, unless dragged into another; none if there are none yet.
    public func favorites() throws -> [IRFavorite] {
        try media.json(Self.favoritesFile) ?? []
    }

    public func save(_ favorites: [IRFavorite]) throws {
        try media.writeJSON(Self.favoritesFile, favorites)
    }
}
