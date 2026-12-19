import AnkiCore
import Foundation

// The Mac app's menu command types (PilcrowApp.swift, ReviewView.swift), which live in its
// SwiftUI files; the same code, for the Linux and Windows menus and windows.

@MainActor
struct BookmarkCommand {
    let review: ReviewModel?
    let browser: BrowserModel?
    /// In the browser, the cards or paragraph cards selected; or the ones a context menu is for.
    private let browserCards: [IRBrowserCard]

    init(review: ReviewModel?, browser: BrowserModel?) {
        (self.review, self.browser) = (review, browser)
        browserCards = review == nil ? browser?.selectedCardRows.map(\.card) ?? [] : []
    }

    init(browser: BrowserModel, cards: [IRBrowserCard]) {
        (review, self.browser, browserCards) = (nil, browser, cards)
    }
    var applies: Bool { review.map { $0.irCard != nil } ?? !browserCards.isEmpty }
    /// Whether the card has a bookmark; for several, whether all have one.
    var bookmarked: Bool {
        if let review { return review.bookmarked }
        return !browserCards.isEmpty && browserCards.allSatisfy { browser?.bookmarks.contains($0) == true }
    }
    var title: String {
        browserCards.count > 1
            ? (bookmarked ? "Remove Bookmarks" : "Bookmark Cards") : (bookmarked ? "Remove Bookmark" : "Bookmark Card")
    }
    /// The bookmark's symbol, filled while the card has one, as Books' toolbar button is.
    var symbol: String { bookmarked ? "bookmark.fill" : "bookmark" }

    func toggle() {
        if let review {
            Task { await review.toggleBookmark() }
        } else if let browser, !browserCards.isEmpty {
            let cards = browserCards
            Task { await browser.toggleBookmark(cards) }
        }
    }
}

/// File ▸ Open Document, for the study window's card's document while it is
/// the front window, else for one of the browser's documents: the one its
/// right pane shows, or the one a context menu is for.
@MainActor
struct DocumentCommand {
    let review: ReviewModel?
    let browser: BrowserModel?
    private let documentID: String?

    init(review: ReviewModel?, browser: BrowserModel?) {
        self.review = review
        self.browser = browser
        documentID = review == nil ? browser?.shownDocument?.id : nil
    }

    /// For a document of the browser's, as its context menu has them.
    init(browser: BrowserModel, documentID: String) {
        review = nil
        self.browser = browser
        self.documentID = documentID
    }

    func canOpen(_ target: ReviewModel.OpenTarget) -> Bool {
        review.map { $0.canOpen(target) } ?? (browser?.canOpen(target, documentID) == true)
    }

    func open(_ target: ReviewModel.OpenTarget, openURL: OpenURLAction, openWindow: OpenWindowAction) {
        if let review {
            Task { await review.open(target, openURL: openURL, openWindow: openWindow) }
        } else if let documentID {
            browser?.open(target, documentID, openURL: openURL, openWindow: openWindow)
        }
    }
}

/// File ▸ Open Document, in the menu bar and a document's context menu. A
/// submenu stays available when none of its items apply, so people can open
/// it and see what it holds (Human Interface Guidelines, Menus).
/// A context menu has only the items that apply, and no submenu if none does

/// The Format menu's items, which the study window's toolbar has too, with their symbols.
enum FormatItem: String, CaseIterable {
    static let allCases: [FormatItem] = [.bold, .italic, .underline, .highlight, .superscript, .subscript]

    case bold, italic, underline, highlight, superscript, `subscript`

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .subscript: "textformat.subscript"
        case .superscript: "textformat.superscript"
        }
    }

    var state: KeyPath<ReviewModel.FontState, Bool> {
        switch self {
        case .highlight: \.highlight
        case .bold: \.bold
        case .italic: \.italic
        case .underline: \.underline
        case .subscript: \.`subscript`
        case .superscript: \.superscript
        }
    }
}

/// Edit ▸ Extract, Merge Previous and Merge Next, in the menu's order, which
/// the study window's toolbar has too, with their symbols: arrows and the line
/// between two paragraphs. A merge takes this paragraph up or down across the
/// line; Extract parts it from what is before and after the selection.
enum ParagraphItem: String, CaseIterable {
    case extract, mergePrevious, mergeNext

    var title: String {
        switch self {
        case .extract: "Extract"
        case .mergePrevious: "Merge Previous"
        case .mergeNext: "Merge Next"
        }
    }

    var symbol: String {
        switch self {
        case .extract: "arrow.up.and.line.horizontal.and.arrow.down"
        case .mergePrevious: "arrow.up.to.line"
        case .mergeNext: "arrow.down.to.line"
        }
    }

    /// On the front, where the paragraph is edited; a merge, with a paragraph on that side.
    @MainActor func applies(_ review: ReviewModel?) -> Bool {
        switch self {
        case .extract: review?.onFront == true
        case .mergePrevious: review?.canMerge.previous == true
        case .mergeNext: review?.canMerge.next == true
        }
    }

    @MainActor func run(_ review: ReviewModel?) {
        switch self {
        case .extract: review?.command("extract")
        case .mergePrevious: review?.command("merge", "prev")
        case .mergeNext: review?.command("merge", "next")
        }
    }
}

/// A Format item: checked when the selection has it; choosing it adds or
/// removes it. On the front, where the paragraph is edited.

enum Answer: Int, CaseIterable, Identifiable {
    case notYet = 1, hard, good, easy, discard

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .notYet: "Not Yet"
        case .hard: "Hard"
        case .good: "Good"
        case .easy: "Easy"
        case .discard: "Discard"
        }
    }


    /// Anki's rating; none for Discard.
    var rating: Rating? { Rating(rawValue: rawValue) }
}

extension ReviewModel {
    func give(_ answer: Answer) async {
        if let rating = answer.rating { await self.answer(rating) } else { await discard() }
    }
}
