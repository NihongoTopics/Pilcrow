import AnkiCore
import SwiftUI

/// Study ▸ Bookmark Card, which the toolbars and a card's context menu have
/// too: it bookmarks the card, or, on a card that has one, Remove Bookmark
/// takes it away, a label that changes with the card as Books' Bookmark Page
/// and Remove Bookmark do (Menus, Toggled items: a changeable label), with
/// Books' and Preview's ⌘D. The card is the study window's while it is the
/// front window, else those selected in the browser, or those a context menu is for.
@MainActor
struct BookmarkCommand {
    let review: ReviewModel?
    let browser: BrowserModel?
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

/// The commands of File beside Change Tier, which change when documents are
/// read, in the menu's order: for the documents selected in the browser, or
/// the one its right pane shows, or those a context menu is for; not the study
/// window's. The menu bar dims those that don't apply; a context menu leaves them out.
enum ReadingItem: CaseIterable {
    /// Puts their new cards first, as Music's Play Next; for one document, a sheet that asks for the
    /// days; puts them last, after an alert; brings their buried cards back today (Anki's own word, as
    /// the cards' status is Buried); for completely new documents, read elsewhere, in Mail's words.
    case studyNext, setReminder, postpone, unbury, markAsRead

    func title(_ documents: [IRDocument]) -> String {
        switch self {
        case .studyNext: "Study Next"
        case .setReminder: "Set Reminder…"
        // As Finder's Compress names how many it takes.
        case .postpone: documents.count > 1 ? "Postpone Documents" : "Postpone Document"
        case .unbury: "Unbury Cards"
        case .markAsRead: "Mark as Read"
        }
    }

    @MainActor func applies(_ documents: [IRDocument], in browser: BrowserModel?) -> Bool {
        guard let browser else { return false }
        return switch self {
        case .studyNext: browser.canStudyNext(documents)
        case .setReminder: browser.canSetReminder(documents)
        case .postpone: browser.canPostpone(documents)
        case .unbury: browser.canUnbury(documents)
        case .markAsRead: browser.canMarkAsRead(documents)
        }
    }

    @MainActor func run(_ documents: [IRDocument], in browser: BrowserModel?) {
        Task {
            switch self {
            case .studyNext: await browser?.studyNext(documents)
            case .setReminder: await browser?.askForReminder(documents)
            case .postpone: browser?.documentsToPostpone = documents
            case .unbury: await browser?.unbury(documents)
            case .markAsRead: await browser?.markAsRead(documents)
            }
        }
    }
}

/// The Format menu's items, which the study window's toolbar has too, with their symbols.
enum FormatItem: String {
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
