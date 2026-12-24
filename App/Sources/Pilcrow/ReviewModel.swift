import AnkiCore
import Foundation
import Observation
import SwiftUI

/// Studying one deck: which side of which card is showing, and the actions
/// the answer controls, keyboard and menus call.
@MainActor
@Observable
final class ReviewModel {
    enum Phase: Equatable {
        case loading
        case question
        case answer
        case finished
        case failed(String)

        var failed: Bool {
            if case .failed = self { true } else { false }
        }
    }

    /// What the card's page reports (irState), which the menus follow.
    struct PageState: Equatable {
        /// The paragraph commands apply: a paragraph card shown from its document.
        var commands = false
        /// Study ▸ Create's fields are open on a paragraph card's back.
        var creating = false
        var source = false
        /// A paragraph right before and after it, to merge with.
        var previous = false
        var next = false
        /// A place to go back or forward to, after a link within the document was followed.
        var back = false
        var forward = false
    }

    /// The Format menu's checkmarks: what the selection in the paragraph has.
    /// Also Create ▸ Cloze's: whether all of it is in clozes, which Cloze then removes.
    struct FontState: Equatable {
        var highlight = false, bold = false, italic = false, underline = false, `subscript` = false, superscript = false, cloze = false
    }

    /// The answer timer, as Anki's reviewer counts it (qt/aqt/data/web/js/reviewer-bottom.ts):
    /// whole seconds from when the card is shown, up to the preset's Maximum
    /// Answer Seconds, until the answer is shown if the preset stops it then.
    struct AnswerTimer: Equatable {
        let start: Date
        var stop: Date?
        let options: ReviewSession.TimerOptions

        func seconds(at date: Date) -> Int {
            min(options.maxSecs, max(0, Int((stop ?? date).timeIntervalSince(start))))
        }

        /// As Anki shows it: minutes and two-digit seconds.
        static func text(_ seconds: Int) -> String {
            "\(seconds / 60):" + String(format: "%02d", seconds % 60)
        }
    }

    /// The documents behind the File ▸ Open Document items.
    enum OpenTarget: CaseIterable {
        case source, original, current, pdf

        /// Its item in File ▸ Open Document.
        var title: String { copy?.title ?? "Source" }

        /// The copy of the document it opens in a window; none for the source, a web page.
        var copy: DocumentWindow.Copy? {
            switch self {
            case .source: nil
            case .original: .original
            case .current: .current
            case .pdf: .pdf
            }
        }
    }

    /// The deck studied: IR2, or for a list of cards, Anki's Custom Study
    /// Session made of them.
    private(set) var deckID: Int64
    /// What is studied: Anki's queue, a list of cards from the browser, or Collection's Review.
    let source: StudySource
    /// Settings ▸ General's Postpone Automatically, which Not Yet follows.
    var autoPostpone: IRAutoPostpone
    /// The page the card is drawn and edited in, which lives as long as studying does.
    let page = CardPage()

    private(set) var phase: Phase = .loading
    private(set) var card: ReviewCard?
    /// The card as IR2 sees it; nil for a card of another note type.
    private(set) var irCard: IRCard?
    /// Whether the caret is in something editable in the page (the paragraph,
    /// a field). Keys then type there, so the single-key shortcuts step aside.
    private(set) var editing = false
    private(set) var pageState = PageState()
    private(set) var font = FontState()
    /// The answer timer of the card on screen; nil while there is none, or its
    /// preset doesn't show it.
    private(set) var answerTimer: AnswerTimer?
    /// Whether the card shown is bookmarked (IRBookmarks).
    private(set) var bookmarked = false
    /// Whether the card's document has a PDF, for File ▸ Open Document ▸ PDF.
    private(set) var hasPDF = false
    /// View ▸ Source Text, which stays on from card to card (and, through
    /// CollectionModel, from session to session).
    private(set) var sourceText: Bool
    private(set) var display: CardDisplay?
    /// File ▸ Get Info for the card's document, as it is being edited; nil while the sheet is closed.
    var infoDraft: DocumentInfoDraft?
    /// What Get Info suggests, read with the document's info.
    private(set) var infoSuggestions = InfoValues()

    @ObservationIgnored private let session: ReviewSession
    @ObservationIgnored private let store: IRStore
    /// Tells the user of a save that failed (CollectionModel.reportStudyFailure).
    @ObservationIgnored private let report: (CollectionModel.AlertText) -> Void
    /// Tells the collection the cards have run out, for Infinite Review (CollectionModel.goOn).
    @ObservationIgnored private let finished: () -> Void
    @ObservationIgnored private var shownAt = Date.now
    @ObservationIgnored private var displayCount = 0
    /// Chosen per card, so both sides show the same True or False statement
    /// and Multiple Choice choices (irPick).
    @ObservationIgnored private var pick = 0
    @ObservationIgnored private var busy = false
    /// Saves run one after another, and the next card waits for them.
    @ObservationIgnored private var lastSave: Task<Void, Never>?
    /// Fields written for a card made from a paragraph, made into its note
    /// when the card is left (commitDraft).
    @ObservationIgnored private var draft: Draft?

    private struct Draft {
        let kind: IRCard.Kind
        let values: [String: String]
        let text: String
        let card: IRCard
    }

    init(
        session: ReviewSession, store: IRStore, deckID: Int64, source: StudySource,
        autoPostpone: IRAutoPostpone, sourceText: Bool, report: @escaping (CollectionModel.AlertText) -> Void,
        finished: @escaping () -> Void
    ) {
        self.session = session
        self.store = store
        self.report = report
        self.finished = finished
        self.deckID = deckID
        self.source = source
        self.autoPostpone = autoPostpone
        self.sourceText = sourceText
        page.onCommand = { [weak self] in self?.handle(command: $0) }
    }

    func start() async {
        do {
            switch source {
            case .queue: break
            case .cards(let list):
                deckID = try await inBackground { [session] in try session.customStudy(cardIDs: list.cardIDs) }
            case .collectionReview:
                deckID = try await inBackground { [session, store] in
                    try session.customStudy(cardIDs: store.collectionReviewCardIDs())
                }
            }
            await loadNextCard()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: - Studying

    /// Shows the back, after saving the paragraph if it was edited on the front.
    func showAnswer() async {
        guard phase == .question, let card, !busy else { return }
        busy = true
        defer { busy = false }
        await leavePage()
        show(card, answerSide: true)
        phase = .answer
        if answerTimer?.options.stopsOnAnswer == true { answerTimer?.stop = .now }
    }

    func answer(_ rating: Rating) async {
        guard phase == .answer, let card, !busy else { return }
        busy = true
        defer { busy = false }
        let taken = Int(Date.now.timeIntervalSince(shownAt) * 1000)
        await leavePage()
        // Postpone Automatically: Not Yet on a card of a document that met a condition before it.
        let rule = autoPostpone
        let docID = rating == .again && rule.isOn ? irCard?.docID : nil
        do {
            let postpones = try await inBackground { [session, store] in
                let met = try docID.map { rule.applies(to: try store.progress(of: $0)) } ?? false
                try session.answer(card, rating: rating, millisecondsTaken: taken)
                return met
            }
            // As in the add-on: the fields written on the card, then the cleanup of its document.
            await commitDraft()
            if let irCard { await tidy(irCard) }
            // Postponed and moved to the next Tier (IRStore.postponeToNextTier), without a word, as
            // it was set to be; if that fails, nothing says so either: the answer stays, and a
            // document not postponed still meets its condition, so the next Not Yet on it tries again.
            if postpones, let docID {
                try? await inBackground { [store] in try store.postponeToNextTier(docID: docID) }
            }
            await loadNextCard()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Deletes the card's note, as Anki's reviewer does (Delete Note), after
    /// the card is left as for a rating. Unlike Anki's reviewer, the time the
    /// card was shown goes in the review log first, so the statistics count it.
    /// As in the add-on, nothing else is removed then: what was made from a deleted
    /// paragraph goes in the cleanup after the document's next card is rated.
    func discard() async {
        guard phase == .answer, let card, !busy else { return }
        busy = true
        defer { busy = false }
        let taken = Int(Date.now.timeIntervalSince(shownAt) * 1000)
        await leavePage()
        await commitDraft()
        let store = store
        do {
            _ = try await inBackground { [session] in
                try session.logShownTime(card, millisecondsTaken: taken)
                return try store.removeNotes([card.card.noteID])
            }
            await loadNextCard()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Studying ends (the study window closes): the paragraph and fields
    /// written on the card are saved.
    func finish() async {
        await leavePage()
        await commitDraft()
    }

    // MARK: - IR2 commands

    /// The paragraph commands apply to the drawn paragraph: a paragraph card
    /// shown from its document, with Create's fields not open.
    private var paragraph: Bool { pageState.commands && !pageState.creating }
    private var rendered: Bool { paragraph && !pageState.source }
    /// Format, Extract and Merge work on the front, where the paragraph is edited.
    var onFront: Bool { rendered && phase == .question }
    /// Create works on the back.
    var onBack: Bool { rendered && phase == .answer }
    var canToggleSource: Bool { paragraph }
    var canMerge: (previous: Bool, next: Bool) { (onFront && pageState.previous, onFront && pageState.next) }

    /// A command for the card's page (irCommand): highlight, bold, extract, cloze, …
    func command(_ name: String, _ argument: String? = nil) {
        page.run("irCommand(\(name.jsonLiteral), \(argument?.jsonLiteral ?? "null"))")
    }

    func create(_ kind: IRCard.Kind?) { command(kind?.quizKey ?? "cloze") }

    /// Go ▸ Back and Forward (irGo), after a link within the document was followed.
    var canGo: (back: Bool, forward: Bool) { (pageState.back, pageState.forward) }
    func go(back: Bool) { page.run("irGo('\(back ? "back" : "forward")')") }

    func toggleSourceText() {
        sourceText.toggle()
        page.run("irCommand('source', \(sourceText))")
    }

    /// Change Tier: moves the cards of the shown card's document to that
    /// deck, as the add-on's Move Document does. The card stays on screen and
    /// can be rated; the document's other cards come from the new deck.
    func move(to deckID: Int64) async {
        guard let irCard, !busy else { return }
        do {
            _ = try await inBackground { [store] in try store.move(docID: irCard.docID, to: deckID) }
            // Notes made from it now go to the new deck too; if another card is shown by now, only if it
            // is the same document's.
            moved(irCard.docID, to: deckID)
        } catch {
            report(.init(title: "Couldn’t change the document’s Tier", message: error.localizedDescription))
        }
    }

    /// The browser's Change Tier moved the document's cards to that deck:
    /// if the card shown is the document's, notes made from it go there too.
    func moved(_ docID: String, to deckID: Int64) {
        if irCard?.docID == docID { irCard?.deckID = deckID }
    }

    /// Study ▸ Bookmark Card or Remove Bookmark: bookmarks the card shown, or
    /// removes its bookmark, with the other cards of its note (IRBookmarks).
    func toggleBookmark() async {
        guard let irCard else { return }
        let bookmark = !bookmarked
        do {
            try await inBackground { [store] in try store.setBookmark(bookmark, noteID: irCard.noteID) }
            // If another card is shown by now, only if it is the same note's.
            bookmarkChanged(noteID: irCard.noteID, to: bookmark)
        } catch {
            report(.init(
                title: bookmark ? "Couldn’t bookmark the card" : "Couldn’t remove the bookmark",
                message: error.localizedDescription))
        }
    }

    /// The browser bookmarked a note's cards, or removed their bookmark: the card shown may be one of them.
    func bookmarkChanged(noteID: Int64, to bookmark: Bool) {
        if irCard?.noteID == noteID { bookmarked = bookmark }
    }

    // MARK: - The document

    func canOpen(_ target: OpenTarget) -> Bool {
        guard let irCard else { return false }
        return target == .pdf ? hasPDF : store.canOpen(target, irCard.docID)
    }

    /// File ▸ Open Document, for the card's document, its window named for the document's title.
    func open(_ target: OpenTarget, openURL: OpenURLAction, openWindow: OpenWindowAction) async {
        guard let irCard else { return }
        let (store, docID) = (store, irCard.docID)
        let title = (try? await inBackground { try store.listedDocument(docID).title }) ?? ""
        store.open(target, docID, title: title, openURL: openURL, openWindow: openWindow)
    }

    /// File ▸ Get Info, for the card's document, as the browser's is for a
    /// document there (DocumentInfoSheet), with the authors, subjects,
    /// classifications and types of all the documents to suggest.
    func getInfo() async {
        guard let irCard else { return }
        let (store, docID) = (store, irCard.docID)
        guard let read = try? await inBackground({ (try store.listedDocument(docID), try store.documents()) })
        else { return }
        infoSuggestions = InfoValues(read.1)
        infoDraft = await DocumentInfoDraft.read(read.0, from: store)
    }

    /// Saves what Get Info has (DocumentInfoDraft.save); if it can't, an alert says why.
    func saveInfo(_ draft: DocumentInfoDraft) async {
        infoDraft = nil
        do {
            try await draft.save(to: store)
        } catch {
            report(.init(title: "Couldn’t save the document’s info", message: error.localizedDescription))
        }
        pdfChanged(documentID: draft.id)
    }

    /// Get Info added a PDF to a document or removed its PDF: it may be the card's document.
    func pdfChanged(documentID: String) {
        if irCard?.docID == documentID { hasPDF = store.has(.pdf, documentID) }
    }

    // MARK: - Messages from the page

    private struct PageMessage: Decodable {
        let cmd: String
        var on: Bool?
        // state
        var commands: Bool?, creating: Bool?, source: Bool?, prev: Bool?, next: Bool?, back: Bool?, forward: Bool?
        // font
        var highlight: Bool?, bold: Bool?, italic: Bool?, underline: Bool?, `subscript`: Bool?, superscript: Bool?, cloze: Bool?
        // save
        var op: String?, doc: String?, para: String?, merge: String?, change: IRChange?
        // draft
        var kind: String?, values: [String: String]?, text: String?
    }

    /// Messages from the card's page, in JSON (irPost in IRPage.script).
    func handle(command: String) {
        guard let message = try? JSONDecoder().decode(PageMessage.self, from: Data(command.utf8)) else { return }
        switch message.cmd {
        case "focus":
            editing = message.on ?? false
        case "state":
            pageState = PageState(
                commands: message.commands ?? false, creating: message.creating ?? false,
                source: message.source ?? false, previous: message.prev ?? false, next: message.next ?? false,
                back: message.back ?? false, forward: message.forward ?? false)
            if pageState.commands { sourceText = pageState.source }
        case "font":
            font = FontState(
                highlight: message.highlight ?? false, bold: message.bold ?? false, italic: message.italic ?? false,
                underline: message.underline ?? false, subscript: message.`subscript` ?? false, superscript: message.superscript ?? false,
                cloze: message.cloze ?? false)
        case "draft":
            guard let irCard, let kind = message.kind.flatMap(IRCard.Kind.init(quizKey:)), let values = message.values
            else { return }
            draft = Draft(kind: kind, values: values, text: message.text ?? "", card: irCard)
        case "save":
            guard let change = message.change, let docID = message.doc, let irCard else { return }
            save(change, of: docID, deckID: irCard.deckID, message)
        default:
            break
        }
    }

    /// Saves a change from the page, the add-on's way: into the file as it is
    /// now, only the paragraphs the change made (IRPage.rebase), so what else
    /// changed in the file since the page read it, such as its source, stays;
    /// Merge is made there, on the file. A file without the paragraph takes the
    /// page's copy whole, without a merge. After Cloze, Extract and Merge, which
    /// change the document and the notes, the card is shown again from the
    /// saved document. (The add-on empties Anki's undo list after them, so
    /// Anki's Undo can't bring back the notes without the document; Pilcrow
    /// has no Anki undo.)
    /// Removing clozes is saved as an edit is: the page already shows it.
    private func save(_ change: IRChange, of docID: String, deckID: Int64, _ message: PageMessage) {
        let previous = lastSave
        let (store, op) = (store, message.op ?? "save")
        lastSave = Task {
            await previous?.value
            do {
                var change = change
                let file = try await inBackground { try store.document(docID) }
                if let para = message.para,
                   let rebased = try await IRPage.rebase(file, change, para: para, merge: message.merge) {
                    change = rebased
                }
                _ = try await inBackground { [change] in try store.save(docID: docID, change: change, deckID: deckID) }
                guard op != "save", op != "uncloze", let card else { return }
                show(card, answerSide: phase == .answer)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Leaving a card

    /// Saves the paragraph if it was edited, and waits for every save.
    private func leavePage() async {
        if let json = try? await page.call("return irLeave();") as? String {
            handle(command: json)
        }
        await lastSave?.value
    }

    /// Makes the note from the fields written on a paragraph card's back
    /// (Create), as the add-on does when the card is left. Empty fields are
    /// saved as they are; with nothing written, nothing happens. If the note
    /// can't be made, an alert says why.
    private func commitDraft() async {
        guard let draft else { return }
        self.draft = nil
        let store = store
        do {
            _ = try await inBackground {
                try store.createQuiz(
                    kind: draft.kind, on: draft.card, values: draft.values, text: draft.text, deckID: draft.card.deckID)
            }
        } catch {
            // Enumeration makes a card of each item (the help's Make cards from a paragraph).
            let cards = draft.kind == .enumeration ? "cards" : "card"
            report(.init(title: "Couldn’t make the \(draft.kind.title) \(cards)", message: error.localizedDescription))
        }
    }

    /// After a card is rated, its document loses empty paragraphs, the notes
    /// of paragraphs that are gone, cloze notes without a cloze and cloze marks
    /// without a note (irTidy).
    private func tidy(_ irCard: IRCard) async {
        let store = store
        guard FileManager.default.fileExists(atPath: store.media.documentURL(irCard.docID).path) else { return }
        struct Result: Decodable {
            let remove: [Int64]
            let html: String?, texts: [String: String], plain: [String: String]
        }
        do {
            let (html, notes) = try await inBackground {
                (try store.document(irCard.docID), try store.tidyNotes(irCard.docID))
            }
            let notesJSON = String(decoding: try JSONEncoder().encode(notes), as: UTF8.self)
            guard let json = try await page.call("return irTidy(html, JSON.parse(notes));", ["html": html, "notes": notesJSON])
                as? String
            else { return }
            let result = try JSONDecoder().decode(Result.self, from: Data(json.utf8))
            try await inBackground {
                try store.removeNotes(result.remove)
                if let html = result.html {
                    try store.save(
                        docID: irCard.docID, change: IRChange(html: html, texts: result.texts, plain: result.plain),
                        deckID: irCard.deckID)
                }
            }
        } catch {
            // Left as it is; the next card of the document tries again.
        }
    }

    // MARK: - Showing cards

    /// The next card, or All Done when the cards have run out.
    private func loadNextCard() async {
        await lastSave?.value
        do {
            let deckID = deckID
            let next = try await inBackground { [session] in try session.nextCard(in: deckID) }
            editing = false
            pageState = PageState()
            font = FontState()
            guard let next else {
                card = nil
                irCard = nil
                bookmarked = false
                hasPDF = false
                answerTimer = nil
                phase = .finished
                finished()
                return
            }
            card = next
            let (nextIRCard, timerOptions, isBookmarked) = try await inBackground { [store, session] in
                (try store.card(for: next.card), try session.timerOptions(next.card),
                 try store.isBookmarked(noteID: next.card.noteID))
            }
            irCard = nextIRCard
            bookmarked = isBookmarked
            hasPDF = nextIRCard.map { store.has(.pdf, $0.docID) } ?? false
            pick = Int.random(in: 0..<1_000_000)
            show(next, answerSide: false)
            phase = .question
            shownAt = .now
            answerTimer = timerOptions.shows ? AnswerTimer(start: shownAt, options: timerOptions) : nil
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Shows the card from its document, read fresh each time.
    private func show(_ card: ReviewCard, answerSide: Bool) {
        displayCount += 1
        guard let irCard else {
            display = CardDisplay(
                id: displayCount, html: nil,
                card: #"{"doc": "", "kind": "other", "quiz": false, "anchor": "", "para": "", "ordinal": 0, "side": "q", "pick": 0, "source": false, "preview": true, "fields": {"Text": "<p>Pilcrow shows only the cards of IR2’s note types.</p>"}}"#)
            return
        }
        display = IRPage.display(
            id: displayCount, card: irCard, document: try? store.document(irCard.docID), answerSide: answerSide,
            pick: pick, sourceText: sourceText)
    }
}

/// File ▸ Open Document, for the study window's card and the browser's document.
extension IRStore {
    func canOpen(_ target: ReviewModel.OpenTarget, _ docID: String) -> Bool {
        guard let copy = target.copy else { return Self.webURL(source(docID)) != nil }
        return FileManager.default.fileExists(atPath: copy.file(of: docID, in: media).path)
    }

    /// Opens the source URL in the default web browser, or the untouched
    /// original, the current document or the PDF in a window of Pilcrow's
    /// own, named for the document (DocumentWindow).
    @MainActor
    func open(
        _ target: ReviewModel.OpenTarget, _ docID: String, title: String,
        openURL: OpenURLAction, openWindow: OpenWindowAction
    ) {
        if let copy = target.copy {
            if canOpen(target, docID) { openWindow.document(.init(docID, copy, title: title)) }
        } else if let url = Self.webURL(source(docID)) {
            openURL(url)
        }
    }

    private static func webURL(_ string: String) -> URL? {
        guard let url = URL(address: string), ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}
