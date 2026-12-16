import AnkiCore
import Foundation
import Observation

/// What a page of the browser lists: a sidebar row's cards or documents, Tiers, a document's cards, an
/// author's documents, or what a search of any of them finds. Each page has its own (BrowserModel.lists),
/// with its rows and what is selected in it, so a page stays as it was left, scrolled where it was, while
/// another is open over it. It changes only once what it lists has been read, so nothing changes under
/// the sidebar while it handles the click or key.
@MainActor
@Observable
final class BrowserList {
    typealias SidebarItem = BrowserModel.SidebarItem
    typealias ListView = BrowserModel.ListView
    typealias TitleRow = BrowserModel.TitleRow
    typealias InfoRow = BrowserModel.InfoRow
    typealias CardRow = BrowserModel.CardRow
    typealias CardRows = BrowserModel.CardRows

    private unowned let browser: BrowserModel

    init(_ browser: BrowserModel) {
        self.browser = browser
    }

    /// Where it is, and what it lists there.
    private(set) var position = BrowserModel.ListPosition()
    var item: SidebarItem? { position.item }
    /// The page, or its search: what its title names, Study studies, and Add to Favorites adds.
    var page: SidebarItem? { position.page }
    private(set) var list: IRList?
    /// Its documents, in their own order.
    private var titles: [IRDocument] = []
    /// Tiers, in place of a list: each Tier's documents, Tier 1's first.
    private(set) var tiers: IRTiers?
    private var tierDocuments: [[IRDocument]] = []
    /// When the Tiers' new cards come, study day by study day (IRTiers.schedule).
    private(set) var tierSchedule: IRTierSchedule?

    /// The rows of its documents, its cards and its paragraph cards, and Tiers' (each Tier's), in the
    /// order their columns sort them (sortRows), else in its own; and its authors and the like, sorted as
    /// theirs is, else in alphabetical order.
    private(set) var titleRows: [TitleRow] = []
    private(set) var infoRows: [InfoRow] = []
    private var rows: [ListView: CardRows] = [:]
    private(set) var tierRows: [[TitleRow]] = []
    /// The rows of the list shown as Cards or as Paragraphs; none in another view.
    var cardRows: CardRows { rows[view] ?? CardRows() }
    /// Another list's cards, or a new sort of them, makes a new table (BrowserView), its rows read
    /// afresh: told of all the rows moved or put in, a table builds a view for each row, one list's
    /// thousands in all, and the app hangs (from Today to Collection, sorted alike).
    private(set) var tableID = 0
    /// The cards' rows being made again, off the main actor (makeCardRows).
    private var cardSorting: Task<Void, Never>?

    /// Whether it is searched and has no paragraph card the search finds.
    var findsNothing: Bool { !position.query.isEmpty && list?.paragraphs.isEmpty == true }

    // MARK: - What it lists

    /// Shows what was read for `position`, with its cards' rows. Another search of the same page keeps
    /// what is selected where it still is, as typing in Music's search field keeps the song selected;
    /// another page, or another view, as a saved search's once its query is deleted, starts with nothing
    /// selected.
    func show(_ read: BrowserModel.ListRead, rows: [ListView: CardRows], at position: BrowserModel.ListPosition) {
        if self.position != position {
            if position.isPlace(of: self.position), browser.view(of: position.page) == view {
                severalTitleIDs.formIntersection(read.titles.map(\.id))
            } else {
                severalTitleIDs = []
                cardSelection = []
                documentID = nil
                infoName = nil
            }
            tableID += 1
        }
        (list, titles, tiers) = (read.list, read.titles, read.tiers)
        self.position = position
        groupTiers()
        sortRows()
        show(rows)
    }

    /// Takes the percentages, the numbers and the dates of another reading of its documents' cards.
    func takeCounts(of read: IRList) {
        list?.takeCounts(of: read)
        sortRows()
        makeCardRows()
    }

    /// Tiers' documents, each Tier's in its order, and when their new cards come.
    private func groupTiers() {
        let byID = Dictionary(browser.documents.map { ($0.id, $0) }) { first, _ in first }
        tierDocuments = tiers?.documents.map { ids in ids.compactMap { byID[$0] } } ?? []
        scheduleTiers()
    }

    /// When the Tiers' new cards come: today's queue's today, as Today last
    /// read it, and the others at each Tier's new cards a day.
    func scheduleTiers() {
        tierSchedule = tiers?.schedule(today: browser.queuedNewCards, limits: browser.dailyNewCards)
    }

    /// A document moved to another Tier (File ▸ Change Tier) is in it at once, if this is Tiers.
    func move(_ documentID: String, toTier tier: Int, deck: Int64) {
        guard tiers != nil else { return }
        tiers?.move(documentID, toTier: tier, deck: deck)
        groupTiers()
        sortRows()
    }

    // MARK: - Its view and its sorts

    /// How it is shown. Changing it leaves the document the right pane shows, as Xcode's
    /// navigators leave its editor, and chooses it in the new view: its row as Documents, its first
    /// author (or its subject, and so on) as Authors, nothing as Cards or as Paragraphs. A document without the
    /// field has no row to choose, and stays shown with none chosen. Several
    /// documents selected are rows of the view left, so they are one again: the one shown last. So are
    /// the cards selected, which go: one leaves its document shown, several the one shown last. The
    /// row chosen is brought into sight (rowToReveal), as Finder shows the selected file in its new view.
    var view: ListView {
        get { browser.view(of: page) }
        set {
            guard let page, newValue != view else { return }
            let shown = document
            cardSelection = []
            browser.listViews[page.viewKey] = newValue
            infoName = newValue.field.flatMap { shown?.values(of: $0).first }
            severalTitleIDs = []
            documentID = shown?.id
            sortRows()
            switch newValue {
            case .cards, .paragraphs: break
            case .documents: reveal(shown?.id)
            default: reveal(infoSelection)
            }
        }
    }

    /// The sort of its documents.
    var titleSort: [KeyPathComparator<TitleRow>] {
        get { item.map { browser.titleSorts[$0.storageKey] ?? TitleRow.defaultSort(of: $0) } ?? [] }
        set { if let item { browser.titleSorts[item.storageKey] = newValue } }
    }
    /// The sort of its authors, subjects, classifications, websites or types.
    var infoSort: [KeyPathComparator<InfoRow>] {
        get { item.flatMap { browser.infoSorts[$0.storageKey] } ?? [] }
        set { if let item { browser.infoSorts[item.storageKey] = newValue } }
    }
    /// The sort of its cards as Cards or as Paragraphs.
    var cardSort: [KeyPathComparator<CardRow>] {
        get { item.map { browser.cardSort(of: $0, as: view) } ?? [] }
        set { if let item { browser.cardSorts[BrowserModel.cardSortKey(item, view)] = newValue } }
    }

    /// Sorts the rows of its documents and the Tiers, keeping their own order among rows that sort
    /// alike (a stable sort), and lists the authors and the like.
    func sortRows() {
        let titleSort = titleSort
        titleRows = titles.map {
            TitleRow(document: $0, progress: list?.progress[$0.id], lastStudied: list?.documentLastStudied[$0.id])
        }.stablySorted(using: titleSort)
        infoRows = view.field.map { field in
            Set(titleRows.flatMap { $0.document.values(of: field) })
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map(InfoRow.init)
                .stablySorted(using: infoSort)
        } ?? []
        tierRows = tierDocuments.map { documents in
            // In their order: Tiers' columns don't sort.
            documents.map {
                TitleRow(document: $0, progress: tiers?.progress[$0.id], lastStudied: tiers?.lastStudied[$0.id])
            }
        }
    }

    /// A column header of the cards was clicked, or another list's or view's sort applies.
    func cardSortChanged() {
        if cardSort != cardRows.sort { makeCardRows(newTable: true) }
    }

    /// Makes the rows of its cards and its paragraph cards again, off the main actor, as there may
    /// be thousands; they are shown once they are made, unless more has changed since.
    func makeCardRows(newTable: Bool = false) {
        cardSorting?.cancel()
        guard let item else { return }
        let list = list
        cardSorting = Task {
            let rows = await browser.cardRows(of: list, in: item)
            guard !Task.isCancelled else { return }
            if newTable { tableID += 1 }
            show(rows)
        }
    }

    private func show(_ rows: [ListView: CardRows]) {
        cardSorting?.cancel()
        self.rows = rows
        // Cards stay selected where they still are.
        cardSelection.formIntersection(cardRows.chosen(cardSelection).map(\.id))
    }

    // MARK: - What is selected in it

    /// A row Pilcrow chose, not the person: its list scrolls only as far as it takes to show it
    /// (BrowserView), as the Human Interface Guidelines ask of an app that selects content out of
    /// sight (Scroll views: "scroll the content to bring the new selection into view") and as Finder
    /// does after View ▸ as Icons or as List. Each is new, as the same row may be chosen again.
    struct RowToReveal: Equatable {
        let id: String
        let serial: Int
    }
    private(set) var rowToReveal: RowToReveal?

    private func reveal(_ id: String?) {
        guard let id else { return }
        rowToReveal = RowToReveal(id: id, serial: (rowToReveal?.serial ?? 0) + 1)
    }

    /// Brings the first of the documents selected in it into sight.
    func reveal(_ ids: [String]) {
        let selected = titleSelection
        reveal(documents.first { ids.contains($0.id) && selected.contains($0.id) }?.id)
    }

    /// The document the right pane shows: the one chosen, or the chosen card's.
    private var documentID: String?
    /// The author, subject, classification, website or type chosen in the view that lists them: the
    /// first, until another is chosen, as the first document is in as Documents. The right pane
    /// shows its first document (shownPreview), as choosing a title shows its document.
    private var infoName: String?
    /// The documents selected, while more than one is (Command-click, Shift-click, Edit ▸ Select
    /// All); empty while one is, which is the one the right pane shows (titleSelection).
    private var severalTitleIDs: Set<String> = []

    /// The row of the page shown; none for a document without the field, which no row is for.
    var infoSelection: InfoRow.ID? {
        get { shownPreview?.row }
        set {
            guard let newValue else { return }
            infoName = newValue
            documentID = nil
            severalTitleIDs = []
        }
    }
    /// The documents selected as Documents, or in Tiers: the one the right
    /// pane shows, so there is always one.
    /// Several can be selected, as in Finder's and Music's lists: the right
    /// pane then shows how many, as Mail's shows "2 Mailboxes Selected".
    var titleSelection: Set<String> {
        get {
            if severalTitleIDs.count > 1 { return severalTitleIDs }
            return document.map { [$0.id] } ?? []
        }
        set {
            guard !newValue.isEmpty else { return }
            if newValue.count == 1 {
                severalTitleIDs = []
                documentID = newValue.first
            } else {
                severalTitleIDs = newValue
            }
        }
    }
    /// The documents selected, while several are.
    var severalTitles: [IRDocument] {
        severalTitleIDs.count > 1 ? documents.filter { severalTitleIDs.contains($0.id) } : []
    }
    /// The cards selected as Cards or as Paragraphs, by their rows' IDs. A list starts with
    /// none. One chosen shows its document on the right, or itself there as Cards (BrowserModel.shownCard);
    /// several, as in Finder's and Music's lists, show how many, as for titles.
    var cardSelection: Set<String> = [] {
        didSet {
            guard cardSelection != oldValue, cardSelection.count == 1 else { return }
            documentID = cardRows.chosen(cardSelection).first?.card.card.docID ?? documentID
        }
    }
    /// The rows of the cards selected, in its order.
    var selectedCardRows: [CardRow] { cardRows.chosen(cardSelection) }

    /// Documents that are gone are no longer selected.
    func keep(_ documents: [IRDocument]) { severalTitleIDs.formIntersection(documents.map(\.id)) }

    // MARK: - What the right pane shows of it

    /// Its documents in their rows' order as Documents, or Tiers', Tier 1's first.
    var documents: [IRDocument] {
        tiers == nil ? titleRows.map(\.document) : tierRows.flatMap(\.self).map(\.document)
    }
    /// A page of the right pane's documents: a document, under the author or the
    /// like (`row`) it is shown for as Authors … as Types.
    struct PreviewPage: Identifiable {
        let row: String?
        let document: IRDocument
        var id: String { row.map { "\($0)\n\(document.id)" } ?? document.id }
    }
    /// The right pane's pages: every document of the list or Tiers, in the order of the rows of the
    /// view shown. As Documents and in Tiers, a page for each row. As Authors … as Types, each row's
    /// documents one after another, in their order as Documents, so a document with two authors has a
    /// page under each. As Cards and as Paragraphs, the documents in the order of their first card. The
    /// documents no row is for come last, in their order as Documents.
    var previews: [PreviewPage] {
        let documents = documents
        guard tiers == nil else { return documents.map { PreviewPage(row: nil, document: $0) } }
        switch view {
        case .documents:
            return documents.map { PreviewPage(row: nil, document: $0) }
        case .cards, .paragraphs:
            let ids = cardRows.documentIDs
            let byID = Dictionary(documents.map { ($0.id, $0) }) { first, _ in first }
            let withCards = Set(ids)
            return (ids.compactMap { byID[$0] } + documents.filter { !withCards.contains($0.id) })
                .map { PreviewPage(row: nil, document: $0) }
        default:
            guard let field = view.field else { return [] }
            let byRow = Dictionary(grouping: documents.flatMap { document in
                document.values(of: field).map { (row: $0, document: document) }
            }) { $0.row }
            return infoRows.flatMap { row in
                (byRow[row.name] ?? []).map { PreviewPage(row: row.name, document: $0.document) }
            } + documents.filter { $0.values(of: field).isEmpty }.map { PreviewPage(row: nil, document: $0) }
        }
    }
    /// The page the right pane shows, or the page of the card it shows: the shown
    /// document's under the row chosen; a row just chosen, its first; a row gone, the document's first;
    /// or the first page.
    private var shownPreview: PreviewPage? {
        let pages = previews
        return pages.first { $0.row == infoName && $0.document.id == documentID }
            ?? infoName.flatMap { name in pages.first { $0.row == name } }
            ?? pages.first { $0.document.id == documentID }
            ?? pages.first
    }
    /// The page shown, by its ID: a page swiped to chooses its row, as choosing the row shows it. As
    /// Paragraphs, whose rows aren't documents, it leaves none chosen.
    var previewID: PreviewPage.ID? {
        get { shownPreview?.id }
        set {
            guard let page = previews.first(where: { $0.id == newValue }) else { return }
            infoName = page.row
            cardSelection = []
            documentID = page.document.id
        }
    }
    /// The document the right pane shows, or the document of the card it shows.
    var document: IRDocument? { shownPreview?.document }

    /// If the right pane shows one of the documents, which are leaving the
    /// list, or several documents are selected, it shows the page after the
    /// one shown, or after the selected (before, if they were the last), alone selected.
    func showNext(after ids: Set<String>) {
        let pages = previews
        let several = severalTitles.count > 1
        severalTitleIDs = []
        let leaving = { (page: PreviewPage) in ids.contains(page.document.id) }
        guard let shown = shownPreview, leaving(shown) || several,
            let first = several ? pages.firstIndex(where: leaving) : pages.firstIndex(where: { $0.id == shown.id }),
            let last = several ? pages.lastIndex(where: leaving) : first
        else { return }
        previewID = (pages[(last + 1)...].first { !leaving($0) } ?? pages[..<first].last { !leaving($0) })?.id
    }
}
