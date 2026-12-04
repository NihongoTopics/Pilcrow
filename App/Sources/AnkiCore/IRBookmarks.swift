import Foundation

/// The bookmarked cards: a card to deal with after studying (a mistake in it,
/// a reference its paragraph cites). A bookmark is Anki's Mark Note, the note
/// tag `marked` (pylib/anki/tags.py, MARKED_TAG), which Anki's reviewer adds
/// for "some action on the note at a later date", which its browser shows,
/// and which Anki's package export keeps with scheduling, as Copy PBIR Decks
/// exports (rslib/src/import_export/gather.rs). An IR2 note has one card,
/// except Enumeration, which has one per item: its cards are bookmarked together.
public struct IRBookmarks: Sendable {
    /// The bookmarked cards, in the order they were made.
    public let cards: [IRBrowserCard]
    private let ids: Set<Int64>
    /// The paragraphs ("docID anchor", as IRListParagraph.id) with a bookmarked
    /// card made from them: a cloze, Basic, True or False, Multiple Choice or Enumeration card.
    private let paragraphsWithCards: Set<String>

    public init(cards: [IRBrowserCard] = []) {
        self.cards = cards
        ids = Set(cards.map(\.id))
        paragraphsWithCards = Set(cards.filter { $0.card.kind != .paragraph }.map { "\($0.card.docID) \($0.card.paragraph)" })
    }

    public func contains(_ card: IRBrowserCard) -> Bool { ids.contains(card.id) }

    /// A paragraph card's bookmark, in Paragraphs and on a document's page.
    public func state(ofParagraph card: IRBrowserCard) -> IRBookmarkState {
        if ids.contains(card.id) { return .itself }
        return paragraphsWithCards.contains("\(card.card.docID) \(card.card.paragraph)") ? .madeCard : .none
    }
}

/// A paragraph card's bookmark: on the paragraph card itself, on a card made
/// from its paragraph only, or on none; in that order when sorted.
public enum IRBookmarkState: Int, Sendable, Comparable {
    case itself, madeCard, none

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

extension IRStore {
    /// Anki's tag for Mark Note.
    static let bookmarkTag = "marked"

    /// The bookmarked IR2 cards.
    public func bookmarks() throws -> IRBookmarks {
        IRBookmarks(cards: try browserCards(backend.cards(matching: "tag:\(Self.bookmarkTag) \(Self.notesSearch)")))
    }

    /// Whether the note's cards are bookmarked.
    public func isBookmarked(noteID: Int64) throws -> Bool {
        try backend.getNote(.with { $0.nid = noteID }).tags.contains { $0.caseInsensitiveCompare(Self.bookmarkTag) == .orderedSame }
    }

    /// Bookmarks the note's cards, or removes their bookmark, as Anki's Mark Note does.
    public func setBookmark(_ bookmarked: Bool, noteID: Int64) throws {
        let request = Anki_Tags_NoteIdsAndTagsRequest.with {
            $0.noteIds = [noteID]
            $0.tags = Self.bookmarkTag
        }
        _ = bookmarked ? try backend.addNoteTags(request) : try backend.removeNoteTags(request)
    }
}

extension IRList {
    /// The list's paragraph cards that have a bookmark, on themselves or on a
    /// card made from them, in the list's order; its cards, the bookmarked
    /// ones, as Today's paragraph cards stand for the cards in its queue. A
    /// bookmarked card whose paragraph card is gone has no paragraph card to list.
    public func bookmarked(_ bookmarks: IRBookmarks) -> IRList {
        var list = IRList(
            paragraphs: paragraphs.filter { bookmarks.state(ofParagraph: $0.card) != .none },
            cards: cards.filter(bookmarks.contains))
        list.takeCounts(of: self)
        list.decks = decks
        return list
    }
}
