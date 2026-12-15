import Foundation

/// A search in the browser: the paragraph cards of a list or a page whose Text has the query, as
/// Anki's search finds them (IRStore.paragraphNotes). Favorites keeps one as its query and the
/// list or page it was made in (IRFavorite.search), and searches again each time it is opened; so
/// does a Smart Dossier (IRDossier.search), for the documents those paragraph cards are in.
public struct IRSearch: Codable, Sendable, Hashable {
    public let query: String
    public let scope: Scope

    public init(query: String, scope: Scope) {
        self.query = query
        self.scope = scope
    }

    /// The list or page searched: a list at the top of the sidebar, or what a favorite is
    /// (a dossier, a document, an author or the like). Never Tiers or another search.
    public enum Scope: Codable, Sendable, Hashable {
        case today, recentlyStudied, bookmarks, reminders, collection
        case favorite(IRFavorite)
    }
}

extension IRStore {
    /// The search for the paragraph cards whose Text has each word of the text, in any order; with
    /// documents' IDs, those documents' alone, as Anki searches for several of them (search(forCardsOf:)),
    /// or every document's without. Each word is an unqualified term of its own, quoted, as Anki's
    /// search for several words finds them all, anywhere: its case ignored, `*` standing for any
    /// characters and `_` for one. Anki looks for it in the Text's HTML and, as Text is the sort field,
    /// in the Text without it; the other fields are left out (setUpNotetypes). So the search finds
    /// the HTML's words too. Written as Anki's browser shows a search once it is made
    /// (build_search_string), so Get Info shows it as Anki would.
    public func search(forText text: String, inDocuments docIDs: [String]? = nil) throws -> String {
        // Each term quoted: inside quotes, Anki's search takes a quote or a backslash only after a backslash.
        func quoted(_ term: String) -> String {
            "\"" + term.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\""
        }
        var search = quoted("note:\(Self.paragraphType)")
        // A word's colon, unless after a backslash, would make the part before it the name of a field.
        for word in text.split(whereSeparator: \.isWhitespace) { search += " " + quoted(String(word)).replacing(":", with: "\\:") }
        if let docIDs {
            let terms = docIDs.map { quoted("DocId:\($0)") }.joined(separator: " OR ")
            search += docIDs.count > 1 ? " (\(terms))" : " " + terms
        }
        return try backend.buildSearchString(.with { $0.parsableText = search }).val
    }

    /// The notes of the paragraph cards a search finds (search(forText:inDocuments:)), by their IDs.
    public func paragraphNotes(matching search: String) throws -> Set<Int64> {
        Set(try backend.noteIDs(matching: search))
    }
}

extension IRList {
    /// The list with only the paragraph cards of the notes, and their cards, in the order it has
    /// them; its counts stay those of its documents and paragraph cards.
    public func filtered(toNotes noteIDs: Set<Int64>) -> IRList {
        let kept = paragraphs.filter { noteIDs.contains($0.card.card.noteID) }
        let ids = Set(kept.map(\.id))
        var list = IRList(
            paragraphs: kept,
            cards: cards.filter { ids.contains(IRListParagraph.id($0.card.docID, $0.card.paragraph)) })
        (list.progress, list.decks, list.numbers) = (progress, decks, numbers)
        (list.lastStudied, list.documentLastStudied, list.leeches) = (lastStudied, documentLastStudied, leeches)
        (list.studiable, list.day) = (studiable, day)
        return list
    }
}
