import AnkiCore
import Foundation
import Observation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// What the browser shows: the sidebar's lists (Today, Recently Studied, Bookmarks, Reminders, Collection,
/// Tiers, the favorites and the dossiers), the paragraph cards or the documents of the one chosen, or a
/// document's page, chosen in Favorites or opened from a list, and the selected paragraph card's cards.
@MainActor
@Observable
final class BrowserModel {
    /// The collection, which owns the browser: its store, decks, limits and settings, and the study window.
    private unowned let collection: CollectionModel

    init(collection: CollectionModel) {
        self.collection = collection
    }

    private(set) var documents: [IRDocument] = [] {
        didSet { infoValues = InfoValues(documents) }
    }
    /// The authors, subjects, classifications, websites and types the documents have: the groups of the
    /// views that gather documents (ListView), what Get Info suggests, and the favorites of them shown.
    private(set) var infoValues = InfoValues()
    private(set) var dossiers: [IRDossier] = []
    /// The favorites, all of them, in their order; the sidebar shows those that are there (favoriteItems).
    private(set) var favorites: [IRFavorite] = []
    /// The bookmarked cards, for the paragraph cards' bookmarks and the cards' menu items.
    private(set) var bookmarks = IRBookmarks()
    /// The list the middle column shows, its documents in their own order, and
    /// where it is (listedPosition). They change only once that list is read or
    /// given back, so nothing changes under the sidebar while it handles the click or key.
    private(set) var list: IRList?
    private var listTitles: [IRDocument] = []
    private(set) var listedPosition = ListPosition()
    var listed: SidebarItem? { listedPosition.item }
    /// Tiers, in place of a list: each Tier's documents, Tier 1's first.
    private(set) var tiers: IRTiers?
    private var tierDocuments: [[IRDocument]] = []
    /// Each Tier's new cards a day, Tier 1's first: its deck's daily limit with
    /// today's study limit multiplier, as Settings shows it (CollectionModel).
    var dailyNewCards: [Int] {
        IRDecks.tiers.map { name in
            collection.deckIDs[name].flatMap { collection.baseLimits[$0] }
                .map { Int(StudyLimits.scaled($0.new, by: collection.multiplier)) } ?? 0
        }
    }
    /// When the Tiers' new cards come, study day by study day (IRTiers.schedule).
    private(set) var tierSchedule: IRTierSchedule?
    /// The rows of the list's documents, Paragraphs, Tiers (each Tier's) and the document's page, in
    /// the order their columns sort them (sortRows), else in the list's own; and the list's authors and
    /// the like, sorted as theirs is, else in alphabetical order.
    private(set) var titleRows: [TitleRow] = []
    private(set) var infoRows: [InfoRow] = []
    private(set) var paragraphRows: [ParagraphRow] = []
    private(set) var tierRows: [[TitleRow]] = []
    private(set) var pageRows: [ParagraphRow] = []
    /// Another list's Paragraphs, or a new sort of Paragraphs or a document's page, makes a new table
    /// (BrowserView), its rows read afresh: told of all the rows moved or put in, a table builds a view for
    /// each row, one list's thousands in all, and the app hangs (from Today to Collection, sorted alike).
    private(set) var paragraphTableID = 0
    private(set) var pageTableID = 0
    /// The sort paragraphRows has, and its sorting while a new one is being made, off the main actor.
    private var paragraphRowsSort: [KeyPathComparator<ParagraphRow>] = []
    private var paragraphSorting: Task<Void, Never>?
    /// Today as last read: while a list of cards is studied, it isn't read again (load).
    private var today: IRList?
    /// The day of the month of Today as last read, for its row in the sidebar; none before it is read.
    var todayDayOfMonth: Int? {
        today?.day.map { Calendar.current.component(.day, from: $0) }
    }
    /// The selected paragraph card's document, or the document whose page is open.
    private(set) var contents: IRDocumentContents?
    /// The document as it is now, for drawing a paragraph card inside it as
    /// the study window does; and a number that changes whenever it is read
    /// again, so the preview draws it anew.
    private(set) var documentHTML: String?
    private(set) var documentRevision = 0
    private(set) var error: String?
    /// The selection in each pane. A list starts with no paragraph card
    /// selected; a paragraph card is selected as if chosen in its document
    /// (paragraphID, in its contents), which selects its own card to preview.
    /// Choosing another row closes the pages over the list, as SwiftUI's split view does too, and
    /// forgets the lists held under them.
    var selection: SidebarItem? = .today {
        didSet {
            guard selection != oldValue else { return }
            selectionInFavorites = false
            heldLists = [:]
            path = []
            // A saved search opens with its query in the search field; any other row with the field empty.
            if case .search(let query, _) = selection { queries = [0: query] } else { queries = [:] }
        }
    }
    /// The sidebar row's page: its list or its document, or a saved search's page, which is shown
    /// searched for its query (queries).
    var sidebarPage: SidebarItem? { selection?.page }
    /// Whether the row chosen is the one in Favorites, for a dossier, which has a row in Dossiers too.
    /// Pilcrow choosing a row (New Dossier, Rename Dossier) chooses it where it always is, in Dossiers.
    private var selectionInFavorites = false
    /// The sidebar's selection: the item chosen, in the row chosen, which is in Favorites if it is
    /// chosen there or has no other row (a document, an author and the like, a dossier while Dossiers
    /// is hidden).
    var selectedRow: SidebarRow? {
        get {
            guard let selection else { return nil }
            let elsewhere = switch selection {
            case .dossier: showsDossiers
            case .info, .document, .search: false
            case .today, .recentlyStudied, .bookmarks, .reminders, .collection, .tiers: true
            }
            let inFavorites = showsFavorites && isFavorite(selection) && (selectionInFavorites || !elsewhere)
            return SidebarRow(item: selection, inFavorites: inFavorites)
        }
        set {
            selection = newValue?.item
            selectionInFavorites = newValue?.inFavorites == true
        }
    }
    /// What Settings ▸ Sidebar leaves out of the sidebar. A chosen row left out gives way
    /// to the first row shown, as one that is gone does (keepSelectionShown).
    var hiddenSidebarItems: Set<SidebarOption> { collection.hiddenSidebarItems }
    var listParagraphID: String? {
        didSet { if listParagraphID != nil { severalTitleIDs = [] } }
    }
    var paragraphID: String? {
        didSet { if paragraphID != oldValue { cardID = paragraph?.card.id } }
    }
    var cardID: Int64?

    /// Whether the window has the right pane, the preview (View ▸ Show Preview and Hide Preview),
    /// kept from one launch to the next, as Finder keeps whether it shows its preview pane.
    var showsPreview = UserDefaults.standard.object(forKey: "showsPreview") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsPreview, forKey: "showsPreview") }
    }
    /// The document the right pane shows with no paragraph card selected.
    var listDocumentID: String?
    /// How each list is shown (View ▸ as Paragraphs … as Websites), as Music shows each playlist
    /// in the view chosen for it, and Finder each folder: kept from one launch to the next, by
    /// the sidebar row; as Documents for a list never set.
    private var listViews: [String: ListView] =
        (UserDefaults.standard.dictionary(forKey: "listViews") as? [String: String] ?? [:]).compactMapValues(ListView.init(rawValue:))
    /// How the list shown is shown. Changing it leaves the document the right pane shows, as Xcode's
    /// navigators leave its editor, and chooses it in the new view: its row as Documents, its first
    /// author (or its subject, and so on) as Authors, nothing as Paragraphs. A document without the
    /// field has no row to choose, and stays shown with none chosen. Several
    /// documents selected are rows of the view left, so they are one again: the one shown last. So are
    /// the paragraph cards selected, which go: one leaves its document shown, several the one shown last. The
    /// row chosen is brought into sight (rowToReveal), as Finder shows the selected file in its new view.
    var listView: ListView {
        get { listed.flatMap { listViews[$0.storageKey] } ?? .documents }
        set {
            guard let listed, newValue != listView else { return }
            let shown = shownDocument ?? listDocument
            listViews[listed.storageKey] = newValue
            UserDefaults.standard.set(listViews.mapValues(\.rawValue), forKey: "listViews")
            infoName = newValue.field.flatMap { shown?.values(of: $0).first }
            severalTitleIDs = []
            listParagraphSelection = []
            listDocumentID = shown?.id
            sortRows()
            switch newValue {
            case .paragraphs: break
            case .documents: reveal(shown?.id)
            default: reveal(infoSelection)
            }
        }
    }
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
    /// The author, subject, classification, website or type chosen in the view that lists them: the
    /// first, until another is chosen, as the list's first document is in as Documents. The right pane
    /// shows its first document (listPage), as choosing a title shows its document.
    private var infoName: String?
    /// The row of the page shown; none for a document without the field, which no row is for.
    var infoSelection: InfoRow.ID? {
        get { listPage?.row }
        set {
            guard let newValue else { return }
            infoName = newValue
            listDocumentID = nil
            severalTitleIDs = []
        }
    }
    /// The documents selected in the list or Tiers, while more than
    /// one is (Command-click, Shift-click, Edit ▸ Select All); empty while one
    /// is, which is the one the right pane shows (titleSelection).
    private var severalTitleIDs: Set<String> = []
    /// The paragraph cards selected in Paragraphs, and on the document's page
    /// shown, while more than one is (Command-click, Shift-click, Shift-arrow,
    /// Edit ▸ Select All), as titles are; empty while one is
    /// (listParagraphID, paragraphID) or none (listParagraphSelection, pageParagraphSelection).
    private var severalListParagraphIDs: Set<String> = []
    private var severalPageParagraphIDs: Set<String> = []
    /// The dossier whose name is being typed, just made or being renamed.
    var namingDossier: DossierNaming?
    /// The document whose info Get Info shows, as it is being edited.
    var infoDraft: DocumentInfoDraft?
    /// The pages opened over the sidebar's list, the last one shown: a document's, opened from a
    /// list's documents or a Tier; an author's, a classification's, a subject's, a type's or a
    /// website's, opened from a list shown as those; and a search's, opened by typing in the search
    /// field. Each page starts with nothing selected, and going back gives the page under it what
    /// was selected there.
    var path: [Page] = [] {
        didSet {
            guard path != oldValue else { return }
            // A page opened starts with the search field empty; going back gives a page what was typed there.
            queries = queries.filter { $0.key <= path.count }
            paragraphID = nil
            severalPageParagraphIDs = []
            selectedFor = nil
            giveBackHeldList()
            sortPageRows()
        }
    }

    /// A page opened over a list. A document's has its title, its info and its paragraph cards; an
    /// author's and the like is the list its row in Favorites has, shown the way chosen for it there,
    /// as Finder opens a folder in the window, and the folder in its sidebar alike. A search's is the
    /// page under it, a list or a document's page, with only the paragraph cards its query finds
    /// (queries), as Finder's search goes to a window of results that Back leaves.
    indirect enum Page: Hashable {
        case document(String)
        case list(SidebarItem)
        case search(Page)

        var item: SidebarItem? {
            if case .list(let item) = self { item } else { nil }
        }
    }

    /// The pages from the sidebar's up, the last one shown, each search as the page it searches.
    private var pages: [Page?] {
        var pages = [sidebarPage.map { $0.document.map(Page.document) ?? .list($0) }]
        for page in path {
            if case .search(let searched) = page { pages.append(searched) } else { pages.append(page) }
        }
        return pages
    }
    /// Whether the page shown is a search: one opened by typing, or a saved search chosen in Favorites.
    private var showsSearch: Bool {
        if case .search = path.last { return true }
        if path.isEmpty, case .search = selection { return true }
        return false
    }

    /// Where a list is shown: its row, and its depth in the path, 0 for the sidebar's and one more than
    /// its page's index for a list page's. The same row in the sidebar and as a page is in two places.
    /// And what is searched there: the list shows the paragraph cards whose Text has it, or all of
    /// them while it is empty.
    struct ListPosition: Hashable {
        var item: SidebarItem?
        var depth = 0
        var query = ""

        /// The same list in the same place, searched or not.
        func isPlace(of other: ListPosition) -> Bool { item == other.item && depth == other.depth }
    }

    /// The query of each search's page, by its depth in the path: 0 for a saved search chosen in
    /// Favorites, one more for each page over the sidebar's.
    private var queries: [Int: String] = [:]

    /// The search field's text: the query of the search's page shown, empty on any other page.
    /// Typing on another page opens a search's page over it, which typing goes on searching; the field
    /// emptied there, with Esc or its clear button, goes back to the page searched, as Back does.
    /// A saved search's page stays, showing its page whole.
    var query: String {
        get { queries[path.count] ?? "" }
        set {
            if showsSearch {
                queries[path.count] = newValue
                if newValue.isEmpty, !path.isEmpty { path.removeLast() }
            } else if !newValue.trimmed.isEmpty, let shown = pages.last ?? nil {
                queries[path.count + 1] = newValue
                path.append(.search(shown))
            }
        }
    }

    /// What a page's search searches for: its text, without the spaces around it.
    private func searched(_ depth: Int) -> String { (queries[depth] ?? "").trimmed }

    /// Whether the page shown can be searched: any page but Tiers, which lists documents and not
    /// their paragraph cards.
    var canSearch: Bool { pageDocumentID != nil || listPosition.item.map { $0 != .tiers } ?? false }
    /// Where the window's list is: the last list page's, else the sidebar's. The one place that says
    /// which list is shown; the sidebar, opening a list page and going back change it, and the list
    /// follows, given back as it was held (giveBackHeldList) or read (loadList).
    /// A document chosen in Favorites has its page in place of a list, so no list is shown under it.
    var listPosition: ListPosition {
        let pages = pages
        guard let depth = pages.lastIndex(where: { $0?.item != nil }) else { return ListPosition() }
        return ListPosition(item: pages[depth]?.item, depth: depth, query: searched(depth))
    }
    /// The page in the path whose view shows the list; none for the sidebar's list.
    var listedPathPage: Page? {
        let depth = listedPosition.depth
        return depth > 0 && depth <= path.count ? path[depth - 1] : nil
    }
    /// Each list a list page is opened over, as it was shown, by its depth: given back at once on going
    /// back, as the page under another stays as it was in App Store and Finder, and read again after if
    /// it has changed. A list page is opened from a list shown as authors and the like, never from Tiers.
    private var heldLists: [Int: HeldList] = [:]
    private struct HeldList {
        let position: ListPosition
        let list: IRList?
        let titles: [IRDocument]
        let titleRows: [TitleRow], infoRows: [InfoRow], paragraphRows: [ParagraphRow]
        let paragraphRowsSort: [KeyPathComparator<ParagraphRow>]
        let documentID, paragraphID, infoName: String?
        let titleIDs: Set<String>, paragraphIDs: Set<String>
    }

    /// How each list's rows are sorted, by the column headers clicked (Lists
    /// and tables: click a column heading to sort), as Finder keeps a sort
    /// for each folder and Music one for each playlist: the documents and
    /// Paragraphs by the sidebar row, and each document's page its own; the
    /// Tiers have none. None saved, a list's documents and Paragraphs have their
    /// defaults (TitleRow.defaultSort, ParagraphRow.defaultSort); empty, the list's own order. Kept from one
    /// launch to the next, as Finder keeps a folder's (SavedSorts). The
    /// study window's order doesn't change with them. The rows
    /// are sorted again when one changes (sortRows, paragraphSortChanged, pageSortChanged), as Table's own
    /// documentation has it: in onChange(of:), not while the table reports
    /// the click.
    private var titleSorts = SavedSorts.load("titleSorts", TitleRow.sortColumns)
    private var paragraphSorts = SavedSorts.load("paragraphSorts", ParagraphRow.sortColumns)
    private var pageSorts = SavedSorts.load("pageSorts", ParagraphRow.sortColumns)
    private var infoSorts = SavedSorts.load("infoSorts", InfoRow.sortColumns)

    /// The sort of the list shown's documents.
    var titleSort: [KeyPathComparator<TitleRow>] {
        get { listed.map { titleSorts[$0.storageKey] ?? TitleRow.defaultSort(of: $0) } ?? [] }
        set {
            guard let listed else { return }
            titleSorts[listed.storageKey] = newValue
            SavedSorts.save(titleSorts, "titleSorts", TitleRow.sortColumns)
        }
    }
    /// The sort of the list shown's authors, subjects, classifications, websites or types.
    var infoSort: [KeyPathComparator<InfoRow>] {
        get { listed.flatMap { infoSorts[$0.storageKey] } ?? [] }
        set {
            guard let listed else { return }
            infoSorts[listed.storageKey] = newValue
            SavedSorts.save(infoSorts, "infoSorts", InfoRow.sortColumns)
        }
    }
    /// The sort of the list shown's Paragraphs.
    var paragraphSort: [KeyPathComparator<ParagraphRow>] {
        get { listed.map(paragraphSort(of:)) ?? [] }
        set {
            guard let listed else { return }
            paragraphSorts[listed.storageKey] = newValue
            SavedSorts.save(paragraphSorts, "paragraphSorts", ParagraphRow.sortColumns)
        }
    }
    private func paragraphSort(of item: SidebarItem) -> [KeyPathComparator<ParagraphRow>] {
        paragraphSorts[item.storageKey] ?? ParagraphRow.defaultSort(of: item)
    }
    /// The sort of the document's page shown.
    var pageSort: [KeyPathComparator<ParagraphRow>] {
        get { pageDocumentID.flatMap { pageSorts[$0] } ?? [] }
        set {
            guard let pageDocumentID else { return }
            pageSorts[pageDocumentID] = newValue
            SavedSorts.save(pageSorts, "pageSorts", ParagraphRow.sortColumns)
        }
    }

    /// The sidebar's rows, in its order, without those Settings ▸ Sidebar hides.
    var shownItems: [SidebarItem] {
        SidebarOption.rows.filter { !hiddenSidebarItems.contains($0) }.compactMap(\.item)
            + (showsFavorites ? favoriteItems : [])
            + (showsDossiers ? dossiers.map { .dossier($0.id) } : [])
    }

    /// A sidebar has a row chosen while it shows any (BrowserView): a chosen dossier, document,
    /// author or the like that is gone, a row Settings ▸ Sidebar hides, or none, gives way to the
    /// first row shown.
    func keepSelectionShown() {
        if let selection, shownItems.contains(selection) { return }
        selection = shownItems.first
    }

    /// Whether the sidebar shows Dossiers, where New Dossier puts the dossier it makes.
    var showsDossiers: Bool { !hiddenSidebarItems.contains(.dossiers) }
    /// Whether the sidebar shows Favorites, where Add to Favorites puts what it adds.
    var showsFavorites: Bool { !hiddenSidebarItems.contains(.favorites) }

    private var store: IRStore? { collection.store }
    /// How many paragraph cards Recently Studied lists.
    private nonisolated static let recentlyStudiedLimit = 200
    /// IR2, whose queue Today lists.
    private var deckID: Int64? { collection.deck?.id }
    /// The Tier decks, Tier 1's first, for Change Tier.
    var tierDecks: [Int64?] { IRDecks.tiers.map { collection.deckIDs[$0] } }
    /// Whether Today is read again: not while a list of cards is studied, as reading it would
    /// make IR2 the current deck in place of the session's.
    private var readsToday: Bool { !collection.inCustomStudy }
    /// The decks of the documents the lists shown read (IRList.decks, IRTiers.decks), and of
    /// those Change Tier moved since; deckID(of:) is what is known of a document's.
    private var decks: [String: Int64] = [:]
    /// Tells the user of a save that failed, in an alert over the browser (CollectionModel.alerts).
    private func report(_ alert: CollectionModel.AlertText) { collection.alerts.append(alert) }
    /// The document of the card the study window shows, which can't be postponed or deleted.
    private var studiedDocumentID: String? { collection.review?.irCard?.docID }
    /// The documents Postpone Document asks about, in an alert, before postponing them.
    var documentsToPostpone: [IRDocument] = []
    /// The documents Delete from Collection asks about, in an alert, before deleting them.
    var documentsToDelete: [IRDocument] = []
    /// The dossier Delete Dossier asks about, in an alert, before deleting it.
    var dossierToDelete: IRDossier?
    /// What File ▸ Export Citations… saves, while its save panel is open.
    var citationsToExport: CitationsDocument?
    /// Whether IR2 is there, for File ▸ Show Statistics in a context menu, as in the menu bar.
    var hasDeck: Bool { collection.deck != nil }
    /// The list's paragraph card the paragraph card was selected for.
    private var selectedFor: String?

    var listParagraph: IRListParagraph? { list?.paragraph(id: listParagraphID) }
    /// The document whose page is shown: over the list, or in place of one, chosen in Favorites.
    var pageDocumentID: String? {
        if case .document(let id) = pages.last { id } else { nil }
    }
    /// What the document's page shown is searched for; empty while it isn't.
    var pageQuery: String { pageDocumentID == nil ? "" : searched(path.count) }
    /// The document's page shown, or its search.
    var shownDocumentPage: SidebarItem? {
        pageDocumentID.map { pageQuery.isEmpty ? .document($0) : .search(pageQuery, .document($0)) }
    }
    /// The document's page's title: the document's, or its search's.
    var pageTitle: String { shownDocumentPage.map(name) ?? "" }
    /// The document whose page is shown.
    var pageDocument: IRDocument? { documents.first { $0.id == pageDocumentID } }
    /// The leeches of the document whose page is shown, for the mark before its title, which is
    /// there before the page's cards are read if its list counted them, so the title stays in place.
    var pageLeeches: Int { pageDocumentID.flatMap { progress(of: $0)?.leeches } ?? 0 }
    /// What is known of a document's cards, for its commands (Study Next, Set Reminder…,
    /// Unbury Cards) and its leeches: from all its cards once its page or the right pane has
    /// read them, so a page has its document's commands whatever list it is over, as an
    /// imported document's page is over the list shown, which may not have it; until then,
    /// as the list shown counted them.
    func progress(of id: String) -> IRDocumentProgress? {
        if let contents, contents.docID == id { return contents.progress }
        return (listed == .tiers ? tiers?.progress : list?.progress)?[id]
    }
    /// A document's deck, the Tier Change Tier checks, from where progress(of:) has its cards'
    /// counts. None for a document with no cards, which Change Tier can't move.
    private func deckID(of id: String) -> Int64? {
        if let contents, contents.docID == id { return contents.deckID }
        return decks[id]
    }
    /// The cards of the document whose page is shown, once they are read.
    var pageContents: IRDocumentContents? {
        guard let id = pageDocumentID, contents?.docID == id else { return nil }
        return contents
    }
    /// The document whose cards the right pane shows: the page's, or the selected paragraph card's.
    var contextDocID: String? { pageDocumentID ?? listParagraph?.card.card.docID }
    /// What the right pane is read again for.
    var contextKey: [AnyHashable] { [listed, listParagraphID, pageDocumentID] }
    /// Whether the list shown is searched and has no paragraph card the search finds.
    var listFindsNothing: Bool { !listedPosition.query.isEmpty && list?.paragraphs.isEmpty == true }
    /// Whether the document's page shown is searched and has no paragraph card the search finds.
    var pageFindsNothing: Bool { pageSearch != nil && pageFound?.search == pageSearch && pageRows.isEmpty }
    /// Whether the middle column's list is still being read. Not while another search of it is: the
    /// list searched before stays until the new one is shown.
    var loading: Bool { listPosition.item != nil && !listPosition.isPlace(of: listedPosition) }
    var paragraph: IRBrowserParagraph? { contents?.paragraphs.first { $0.id == paragraphID } }
    /// The selected paragraph card's own card and the cards made from it.
    var cards: [IRBrowserCard] { paragraph.map { [$0.card] + $0.cards } ?? [] }
    var card: IRBrowserCard? { cards.first { $0.id == cardID } }
    /// The list's documents in their rows' order as Documents, or Tiers', Tier 1's first.
    var listDocuments: [IRDocument] {
        listed == .tiers ? tierRows.flatMap(\.self).map(\.document) : titleRows.map(\.document)
    }
    /// A page of the right pane with no paragraph card selected: a document, under the author or the
    /// like (`row`) it is shown for as Authors … as Types.
    struct PreviewPage: Identifiable {
        let row: String?
        let document: IRDocument
        var id: String { row.map { "\($0)\n\(document.id)" } ?? document.id }
    }
    /// The right pane's pages: every document of the list or Tiers, in the order of the rows of the
    /// view shown. As Documents and in Tiers, a page for each row. As Authors … as Types, each row's
    /// documents one after another, in their order as Documents, so a document with two authors has a
    /// page under each. As Paragraphs, the documents in the order of their first paragraph card. The
    /// documents no row is for come last, in their order as Documents.
    var previewPages: [PreviewPage] {
        let documents = listDocuments
        guard listed != .tiers else { return documents.map { PreviewPage(row: nil, document: $0) } }
        switch listView {
        case .documents:
            return documents.map { PreviewPage(row: nil, document: $0) }
        case .paragraphs:
            let ids = Self.documentIDs(of: paragraphRows)
            let byID = Dictionary(documents.map { ($0.id, $0) }) { first, _ in first }
            let withParagraphs = Set(ids)
            return (ids.compactMap { byID[$0] } + documents.filter { !withParagraphs.contains($0.id) })
                .map { PreviewPage(row: nil, document: $0) }
        default:
            guard let field = listView.field else { return [] }
            let byRow = Dictionary(grouping: documents.flatMap { document in
                document.values(of: field).map { (row: $0, document: document) }
            }) { $0.row }
            return infoRows.flatMap { row in
                (byRow[row.name] ?? []).map { PreviewPage(row: row.name, document: $0.document) }
            } + documents.filter { $0.values(of: field).isEmpty }.map { PreviewPage(row: nil, document: $0) }
        }
    }
    /// The page the right pane shows, or last showed while a paragraph card is chosen: the shown
    /// document's under the row chosen; a row just chosen, its first; a row gone, the document's first;
    /// or the first page.
    var listPage: PreviewPage? {
        let pages = previewPages
        return pages.first { $0.row == infoName && $0.document.id == listDocumentID }
            ?? infoName.flatMap { name in pages.first { $0.row == name } }
            ?? pages.first { $0.document.id == listDocumentID }
            ?? pages.first
    }
    /// The page shown, by its ID: a page swiped to chooses its row, as choosing the row shows it.
    var listPageID: PreviewPage.ID? {
        get { listPage?.id }
        set {
            guard let page = previewPages.first(where: { $0.id == newValue }) else { return }
            infoName = page.row
            listDocumentID = page.document.id
        }
    }
    /// Whether View ▸ as Paragraphs … as Websites apply: a list is shown, not Tiers or a document's page.
    var switchesView: Bool { list != nil && pageDocumentID == nil }
    /// The document the right pane shows, or last showed while a paragraph card is chosen.
    var listDocument: IRDocument? { listPage?.document }
    /// The document of what the right pane shows: the paragraph card's, or the document itself;
    /// none while several documents are selected, as the right pane then shows how many.
    var shownDocument: IRDocument? {
        guard !selectsSeveral, !selectsSeveralParagraphs else { return nil }
        let id = contextDocID ?? listDocument?.id
        return documents.first { $0.id == id }
    }
    /// The documents selected in the list: the one the right pane shows, none
    /// while it shows a paragraph card, as Xcode's Project navigator has no
    /// file selected while the editor shows what another navigator chose.
    /// Choosing one shows it on the right, so no paragraph card is selected
    /// then; there is always one while the right pane shows the documents.
    /// Several can be selected, as in Finder's and Music's lists: the right
    /// pane then shows how many, as Mail's shows "2 Mailboxes Selected".
    var titleSelection: Set<String> {
        get {
            guard listParagraphID == nil, severalListParagraphIDs.isEmpty else { return [] }
            if severalTitleIDs.count > 1 { return severalTitleIDs }
            return listDocument.map { [$0.id] } ?? []
        }
        set {
            guard !newValue.isEmpty else { return }
            listParagraphID = nil
            severalListParagraphIDs = []
            if newValue.count == 1 {
                severalTitleIDs = []
                listDocumentID = newValue.first
            } else {
                severalTitleIDs = newValue
            }
        }
    }
    /// The paragraph cards selected in Paragraphs: one is the one the right
    /// pane shows with its cards (listParagraphID); several, as in Finder's
    /// and Music's lists, and the right pane shows how many, as for titles.
    /// Selecting them leaves none of the titles selected, as one does.
    var listParagraphSelection: Set<String> {
        get { severalListParagraphIDs.count > 1 ? severalListParagraphIDs : listParagraphID.map { [$0] } ?? [] }
        set {
            if newValue.count > 1 {
                listParagraphID = nil
                severalTitleIDs = []
                severalListParagraphIDs = newValue
            } else {
                severalListParagraphIDs = []
                listParagraphID = newValue.first
            }
        }
    }
    /// The paragraph cards selected on the document's page shown, as in Paragraphs.
    var pageParagraphSelection: Set<String> {
        get { severalPageParagraphIDs.count > 1 ? severalPageParagraphIDs : paragraphID.map { [$0] } ?? [] }
        set {
            if newValue.count > 1 {
                paragraphID = nil
                severalPageParagraphIDs = newValue
            } else {
                severalPageParagraphIDs = []
                paragraphID = newValue.first
            }
        }
    }
    /// The paragraph cards selected in the list shown (Paragraphs, or the document's page), in its order.
    var selectedParagraphRows: [ParagraphRow] {
        let (rows, ids) = pageDocumentID == nil
            ? (paragraphRows, listParagraphSelection) : (pageRows, pageParagraphSelection)
        return rows.filter { ids.contains($0.id) }
    }
    /// Whether several paragraph cards are selected in the list shown.
    var selectsSeveralParagraphs: Bool {
        (pageDocumentID == nil ? severalListParagraphIDs : severalPageParagraphIDs).count > 1
    }

    /// Whether several documents are selected in the list or Tiers.
    var selectsSeveral: Bool {
        pageDocumentID == nil && listParagraphID == nil && severalTitles.count > 1
    }
    private var severalTitles: [IRDocument] {
        severalTitleIDs.count > 1 ? listDocuments.filter { severalTitleIDs.contains($0.id) } : []
    }
    /// The documents the commands for documents are for: those selected in
    /// the list or a Tier, in their order there, or the one the right pane shows;
    /// while several paragraph cards are selected, their documents, each once, in their order.
    var selectedDocuments: [IRDocument] {
        if selectsSeveralParagraphs {
            return Self.documentIDs(of: selectedParagraphRows).compactMap { id in documents.first { $0.id == id } }
        }
        return selectsSeveral ? severalTitles : shownDocument.map { [$0] } ?? []
    }
    /// The list shown, or its search: what its title names, Study studies, and Add to Favorites adds.
    var listedPage: SidebarItem? {
        listed.map { listedPosition.query.isEmpty ? $0 : .search(listedPosition.query, $0) }
    }
    /// The list's name, as its header has it: “blue” in Today, for a search of it.
    var listTitle: String { listedPage.map(name) ?? "" }

    /// A row's name: a dossier's, an author's or the like's, a document's title, or a row's at the top.
    func name(of item: SidebarItem) -> String {
        switch item {
        case .dossier(let id): dossiers.first { $0.id == id }.map(name) ?? ""
        case .info(_, let name): name
        case .document(let id): documents.first { $0.id == id }?.title ?? ""
        case .search(let query, let page): "“\(query)” in \(name(of: page))"
        case .today, .recentlyStudied, .bookmarks, .reminders, .collection, .tiers: SidebarOption(item)?.title ?? ""
        }
    }
    /// A dossier's name; a Smart Dossier's is its search's, as the search's page has it, with the name the
    /// page searched has now, while that page is there.
    func name(of dossier: IRDossier) -> String {
        guard let favorite = dossier.search.map(IRFavorite.search), isThere(SidebarItem(favorite)) else { return dossier.name }
        return name(of: SidebarItem(favorite))
    }
    /// A row's name in a sentence, in quotation marks; a Smart Dossier's has them, around its query.
    func quotedName(of item: SidebarItem) -> String {
        search(of: item) == nil ? "“\(name(of: item))”" : name(of: item)
    }
    /// A Smart Dossier's search; none for any other row.
    func search(of item: SidebarItem) -> IRSearch? {
        if case .dossier(let id) = item { dossiers.first { $0.id == id }?.search } else { nil }
    }
    /// Whether a page is a search made in a Smart Dossier, which isn't kept: neither Add to Favorites nor
    /// Save as a Smart Dossier applies to it.
    private func searchesSmartDossier(_ page: SidebarItem?) -> Bool {
        if case .search(_, let searched) = page { search(of: searched) != nil } else { false }
    }
    /// A row's symbol: a Smart Dossier's folder with a gear, or the item's (SidebarItem.symbol).
    func symbol(of item: SidebarItem) -> String {
        search(of: item) == nil ? item.symbol : "folder.badge.gearshape"
    }
    /// Whether the middle column has a selection, for Edit ▸ Deselect All.
    var canDeselect: Bool { !selectedParagraphRows.isEmpty }

    func deselect() {
        if pageDocumentID == nil { listParagraphSelection = [] } else { pageParagraphSelection = [] }
    }

    /// What the documents, the dossiers, the bookmarks and `reads` were read from; the right
    /// pane's contents, and Today, may have been read from an earlier one.
    private var revision: IRRevision?
    private var contentsRevision: IRRevision?
    private var todayRevision: IRRevision?
    /// A list as read: its paragraph cards, or Tiers' documents, and its documents in their own order.
    private struct ListRead {
        var list: IRList?
        var titles: [IRDocument] = []
        var tiers: IRTiers?
    }
    /// The lists read since anything they are read from changed (IRRevision), so that choosing
    /// one again shows it at once, and coming back to the window leaves it as it is.
    private var reads: [SidebarItem: ListRead] = [:]

    /// Reads the documents, the dossiers and the list shown again if they
    /// changed, keeping the selection where it still exists. While a list of
    /// cards is studied, Today stays as it was (readsToday).
    func reload() async {
        guard let store else { return }
        do {
            try await readChanges(store)
            // A new selection is read by the view (BrowserView's task), not here as well,
            // unless none is read yet: the view asks before the collection is open.
            if listedPosition == listPosition || listed == nil {
                await loadList()
                if contentsRevision != revision { await loadContents() }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// If what the lists are read from has changed, reads the documents, the dossiers and the
    /// bookmarks again and forgets the lists read.
    private func readChanges(_ store: IRStore) async throws {
        let revision = try await inBackground { try store.revision() }
        guard revision != self.revision else { return }
        (documents, dossiers, favorites, bookmarks) = try await inBackground {
            (try store.documents(), try store.dossiers(), try store.favorites(), try store.bookmarks())
        }
        self.revision = revision
        reads = [:]
        keepSelectionShown()
        // A page whose document, or whose author or the like, is gone, closes, with those over it.
        if let gone = path.firstIndex(where: { !exists($0) }) { path.removeSubrange(gone...) }
        severalTitleIDs.formIntersection(documents.map(\.id))
    }

    /// Reads the list of the sidebar row chosen: Today's paragraph cards from
    /// IR2's queue, the paragraph cards of the cards studied last (Recently
    /// Studied), the paragraph cards with a bookmark (Bookmarks), or the paragraph cards of a dossier's, an
    /// author's, a classification's, a subject's or a type's documents or of all of them, each document's in its order; or for Tiers, each Tier's
    /// documents. A newly chosen list starts with no paragraph card selected
    /// and its first document on the right (Tier 1's first, in Tiers).
    func loadList() async {
        guard let store else { return }
        do {
            try await readChanges(store)
            // No list: no row chosen, as Settings ▸ Sidebar hides every row there is, or a document
            // chosen in Favorites, whose page is shown in its place.
            let position = listPosition
            guard let item = position.item else {
                leaveList(for: position)
                list = nil
                listTitles = []
                tiers = nil
                showTiers()
                listedPosition = position
                sortRows()
                show([], sortedBy: [])
                return
            }
            try await readToday(for: item, from: store)
            if listedPosition == position, reads[item] != nil { return }
            guard let read = try await keptRead(item, from: store) else { return }
            let shown = position.query.isEmpty ? read : try await searched(read, of: item, for: position.query, from: store)
            let sort = paragraphSort(of: item), rows = await paragraphRows(of: shown.list, sortedBy: sort)
            guard listPosition == position else { return }
            if listedPosition != position {
                // Another search of the same list keeps what is selected where it still is, as typing in
                // Music's search field keeps the song selected; another list starts with nothing selected.
                if position.isPlace(of: listedPosition) {
                    severalTitleIDs.formIntersection(shown.titles.map(\.id))
                } else {
                    leaveList(for: position)
                }
                paragraphTableID += 1
            }
            list = shown.list
            listTitles = shown.titles
            tiers = shown.tiers
            showTiers()
            // Today's and Recently Studied's are read with their percentages, below.
            if let tiers { keepDecks(tiers.decks, of: documents.map(\.id)) }
            if let list, item != .today, item != .recentlyStudied { keepDecks(list.decks, of: read.titles.map(\.id)) }
            listedPosition = position
            sortRows()
            show(rows, sortedBy: sort)
            if listParagraph == nil { listParagraphID = nil }
            // The documents show Today's and Recently Studied's percentages once they are read; the
            // lists don't wait for them. So are their paragraph cards' numbers in their
            // documents, and Today's Last Studied, from the same reading.
            if item == .today || item == .recentlyStudied, list?.progress.isEmpty == true {
                let documents = read.titles
                Task {
                    guard let counts = try? await inBackground({
                        try store.list(of: documents, onlyTheirCards: true)
                    }) else { return }
                    if item == .today { today?.takeCounts(of: counts) }
                    reads[item]?.list?.takeCounts(of: counts)
                    keepDecks(counts.decks, of: documents.map(\.id))
                    if listed == item {
                        self.list?.takeCounts(of: counts)
                        sortRows()
                        sortParagraphRows()
                    }
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Reads Today's queue for a list. It changes with the clock too, as learning cards fall due, so it is
    /// read whenever Today is shown, or a Smart Dossier of a search of it; for every other list only as its
    /// row in the sidebar shows the day it is for. While a list of cards is studied, only if the list is
    /// made from it and it was never read.
    private func readToday(for item: SidebarItem, from store: IRStore) async throws {
        let shown = isFromToday(item)
        guard let deckID, readsToday && (shown || todayRevision != revision) || shown && today == nil else { return }
        today = try await inBackground { try store.today(deckID: deckID) }
        todayRevision = revision
        scheduleTiers()
    }

    /// Whether a row's list is made from Today's queue: Today's, or a Smart Dossier's of a search of it.
    private func isFromToday(_ item: SidebarItem) -> Bool {
        if let search = search(of: item) { isFromToday(SidebarItem(search.scope)) } else { item == .today }
    }

    /// A row's list as it was read since anything it is read from changed (reads), else read now.
    private func keptRead(_ item: SidebarItem, from store: IRStore) async throws -> ListRead? {
        if let read = reads[item] { return read }
        let read = try await read(item, from: store)
        if !isFromToday(item) { reads[item] = read }
        return read
    }

    /// Reads a sidebar row's list; none for Today, with no deck to read it from or not read yet.
    private func read(_ item: SidebarItem, from store: IRStore) async throws -> ListRead? {
        switch item {
        case .today:
            guard deckID != nil, let today else { return nil }
            return ListRead(list: today, titles: Self.documents(of: today, in: documents, withNone: false))
        case .recentlyStudied:
            let read = try await inBackground { try store.recentlyStudied(limit: Self.recentlyStudiedLimit) }
            return ListRead(list: read, titles: Self.documents(of: read, in: documents, withNone: false))
        case .bookmarks:
            let all = documents
            let read = try await inBackground { () -> (IRBookmarks, [IRDocument], IRList) in
                let bookmarks = try store.bookmarks()
                let ids = Set(bookmarks.cards.map(\.card.docID))
                let own = all.filter { ids.contains($0.id) }
                return (bookmarks, own, try store.list(of: own, onlyTheirCards: true).bookmarked(bookmarks))
            }
            bookmarks = read.0
            return ListRead(list: read.2, titles: Self.documents(of: read.2, in: read.1, withNone: false))
        case .reminders, .dossier, .info, .document:
            // A document's is never shown, as its page is in place of a list: a Smart Dossier of a search of
            // the page reads it.
            return try await read(of: ownDocuments(of: item, from: store) ?? [], from: store)
        case .collection:
            let all = documents
            let read = try await inBackground { try store.list(of: all) }
            return ListRead(list: read, titles: Self.documents(of: read, in: all, withNone: true))
        case .tiers:
            let all = documents
            return ListRead(tiers: try await inBackground { try store.tiers(of: all) })
        case .search:
            // Never read as a list: a search's page is its page searched (listPosition).
            return nil
        }
    }

    /// A list searched: its paragraph cards whose Text has the query, as Anki's search finds them
    /// (ankiSearch), in their order, and the documents they are in, in theirs. Where Anki can't name
    /// the list's paragraph cards, every document's are searched and the list keeps its own.
    private func searched(_ read: ListRead, of item: SidebarItem, for query: String, from store: IRStore) async throws -> ListRead {
        guard let list = read.list else { return read }
        let search = try await ankiSearch(for: query, on: item, from: store)
        let notes = try await inBackground { try store.paragraphNotes(matching: search ?? store.search(forText: query)) }
        let found = list.filtered(toNotes: notes)
        return ListRead(list: found, titles: Self.documents(of: found, in: read.titles, withNone: false))
    }

    /// The documents a search finds a paragraph card in, as its page lists them: a Smart Dossier's.
    private func documents(foundBy search: IRSearch, from store: IRStore) async throws -> [IRDocument] {
        let page = SidebarItem(search.scope)
        guard let read = try await keptRead(page, from: store) else { return [] }
        return try await searched(read, of: page, for: search.query, from: store).titles
    }

    /// The documents of a list made of documents chosen for it: Reminders', a dossier's in its own
    /// order or its search's, an author's or the like, or a document's one; Reminders' and an author's
    /// in the order they were imported, as in Collection. None for any other list.
    private func ownDocuments(of item: SidebarItem, from store: IRStore) async throws -> [IRDocument]? {
        switch item {
        case .reminders:
            let all = documents
            return try await inBackground {
                let ids = try store.reminderDocumentIDs()
                return all.filter { ids.contains($0.id) }
            }
        case .dossier(let id):
            if let search = search(of: item) { return try await documents(foundBy: search, from: store) }
            let ids = dossiers.first { $0.id == id }?.documents ?? []
            return ids.compactMap { id in documents.first { $0.id == id } }
        case .info(let field, let name):
            return documents.filter { $0.values(of: field).contains(name) }
        case .document(let id):
            return documents.filter { $0.id == id }
        case .today, .recentlyStudied, .bookmarks, .collection, .tiers, .search:
            return nil
        }
    }

    /// The search Anki makes of a page's search, as Anki's browser shows it, which finds what the page
    /// shows (IRStore.search(forText:inDocuments:)): the paragraph cards of every document for
    /// Collection, or of the page's documents, by their DocIds. None for Today, Recently Studied and
    /// Bookmarks, which hold the paragraph cards of cards chosen by study or by a bookmark on a card
    /// made from them, which Anki's search can't name; and none for a page with no documents.
    private func ankiSearch(for query: String, on page: SidebarItem, from store: IRStore) async throws -> String? {
        let ids: [String]?
        switch page {
        case .collection:
            ids = nil
        case .reminders, .dossier, .info, .document:
            guard let own = try await ownDocuments(of: page, from: store), !own.isEmpty else { return nil }
            ids = own.map(\.id)
        case .today, .recentlyStudied, .bookmarks, .tiers, .search:
            return nil
        }
        return try await inBackground { try store.search(forText: query, inDocuments: ids) }
    }

    /// The list of a few of the documents, with those that have no paragraph cards among its documents too.
    private func read(of own: [IRDocument], from store: IRStore) async throws -> ListRead {
        let read = try await inBackground { try store.list(of: own, onlyTheirCards: true) }
        return ListRead(list: read, titles: Self.documents(of: read, in: own, withNone: true))
    }

    /// Reads the selected paragraph card's document and selects the card in
    /// it, keeping the card selected where it still exists; or the document
    /// whose page is shown, keeping its selected paragraph card and card where
    /// they still exist.
    func loadContents() async {
        guard let store, let id = contextDocID else {
            contents = nil
            pageRows = []
            documentHTML = nil
            paragraphID = nil
            selectedFor = nil
            return
        }
        // Another paragraph card of the document already read needs only selecting.
        if pageDocumentID == nil, contents?.docID == id, selectedFor != listParagraphID {
            selectListCard()
            return
        }
        let key = contextKey
        do {
            let (contents, html) = try await inBackground { (try store.contents(of: id), try? store.document(id)) }
            guard contextKey == key else { return }
            self.contents = contents
            contentsRevision = revision
            sortPageRows()
            documentHTML = html
            documentRevision += 1
            if pageDocumentID != nil {
                if paragraph == nil {
                    paragraphID = nil
                    cardID = nil
                } else if cardID != nil, card == nil {
                    cardID = paragraph?.card.id
                }
            } else if selectedFor != listParagraphID || paragraph == nil {
                selectListCard()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Leaves the list shown for the one at `position`, which starts with nothing selected. A list
    /// page opened over it holds it as it is for going back (giveBackHeldList); the lists held from
    /// there on, under pages now closed, go.
    private func leaveList(for position: ListPosition) {
        if position.depth > listedPosition.depth {
            heldLists[listedPosition.depth] = HeldList(
                position: listedPosition, list: list, titles: listTitles,
                titleRows: titleRows, infoRows: infoRows, paragraphRows: paragraphRows, paragraphRowsSort: paragraphRowsSort,
                documentID: listDocumentID, paragraphID: listParagraphID, infoName: infoName,
                titleIDs: severalTitleIDs, paragraphIDs: severalListParagraphIDs)
        }
        heldLists = heldLists.filter { $0.key < position.depth }
        severalTitleIDs = []
        severalListParagraphIDs = []
        listParagraphID = nil
        listDocumentID = nil
        infoName = nil
    }

    /// Going back to a list a list page was opened over, with Back or by choosing its row in the
    /// sidebar again, shows it at once as it was left, with what was selected in it, as Finder's Back
    /// selects the folder left; loadList then reads it again if it has changed.
    private func giveBackHeldList() {
        let position = listPosition
        guard position != listedPosition, let held = heldLists[position.depth], held.position == position else { return }
        heldLists = heldLists.filter { $0.key < position.depth }
        listedPosition = position
        list = held.list
        listTitles = held.titles
        titleRows = held.titleRows
        infoRows = held.infoRows
        paragraphSorting?.cancel()
        paragraphRows = held.paragraphRows
        paragraphRowsSort = held.paragraphRowsSort
        paragraphTableID += 1
        listParagraphID = held.paragraphID
        listDocumentID = held.documentID
        infoName = held.infoName
        severalTitleIDs = held.titleIDs
        severalListParagraphIDs = held.paragraphIDs
    }

    /// Whether a page's document, or its author, subject, classification, website or type, is still there.
    private func exists(_ page: Page) -> Bool {
        switch page {
        case .document(let id): documents.contains { $0.id == id }
        case .list(.info(let field, let name)): documents.contains { $0.values(of: field).contains(name) }
        case .list: true
        case .search(let page): exists(page)
        }
    }

    /// Tiers' documents, each Tier's in its order, and when their new cards come.
    private func showTiers() {
        let byID = Dictionary(documents.map { ($0.id, $0) }) { first, _ in first }
        tierDocuments = tiers?.documents.map { ids in ids.compactMap { byID[$0] } } ?? []
        scheduleTiers()
    }

    /// When the Tiers' new cards come: today's queue's today, as Today last
    /// read it, and the others at each Tier's new cards a day.
    func scheduleTiers() {
        let queued = Set(today?.cards.filter(\.isNew).map(\.id) ?? [])
        tierSchedule = tiers?.schedule(today: queued, limits: dailyNewCards)
    }

    /// The decks of documents a list read: a document with no cards has none.
    private func keepDecks(_ read: [String: Int64], of ids: [String]) {
        for id in ids { decks[id] = read[id] }
    }

    // MARK: - Change Tier

    /// Whether Change Tier applies: one of the documents has cards to move.
    func canMove(_ documents: [IRDocument]) -> Bool { documents.contains { deckID(of: $0.id) != nil } }

    /// The Tier deck Change Tier checks: the documents', if they all have cards in one deck.
    func deck(of documents: [IRDocument]) -> Int64? {
        let all = Set(documents.map { deckID(of: $0.id) })
        return all.count == 1 ? all.first! : nil
    }

    /// Change Tier: moves the cards of all the documents' IR2 notes to that
    /// Tier's deck, as the study window's Change Tier does (IRStore.move);
    /// a document with no cards stays where it is. Each document is in that
    /// Tier at once, in Tiers too, without reading all the cards again:
    /// they stay selected, under their new Tier, as an item of a list
    /// Finder groups by Kind goes to its new group, and the first of them
    /// selected comes into sight (rowToReveal). Today is read again, as
    /// each Tier's limits make its queue.
    func move(_ documentIDs: [String], to deck: Int64) async {
        let moving = documentIDs.filter { deckID(of: $0).map { $0 != deck } ?? false }
        guard !moving.isEmpty else { return }
        for documentID in moving { await move(documentID, to: deck) }
        if listed == .tiers {
            let selected = titleSelection
            reveal(listDocuments.first { moving.contains($0.id) && selected.contains($0.id) }?.id)
        }
        // Once, after all of them.
        await queueChanged()
    }

    private func move(_ documentID: String, to deck: Int64) async {
        guard let store else { return }
        do {
            _ = try await inBackground { try store.move(docID: documentID, to: deck) }
        } catch {
            // In an alert, for each document that didn't move; the list stays as it is.
            let title = documents.first { $0.id == documentID }?.title ?? ""
            let tier = tierDecks.firstIndex(of: deck).map { IRDecks.tierNames[$0] } ?? "the Tier"
            report(.init(title: "Couldn’t move “\(title)” to \(tier)", message: error.localizedDescription))
            return
        }
        decks[documentID] = deck
        if contents?.docID == documentID { contents?.deckID = deck }
        // A card of it shown in the study window takes its new Tier for the notes made from it.
        collection.review?.moved(documentID, to: deck)
        if let tier = tierDecks.firstIndex(of: deck), tiers != nil {
            tiers?.move(documentID, toTier: tier, deck: deck)
            showTiers()
            sortRows()
        }
    }

    // MARK: - Postpone Document

    /// Whether Postpone Document applies to the documents: one of them has
    /// cards, and the study window shows a card of none of them, as for
    /// Delete from Collection.
    func canPostpone(_ documents: [IRDocument]) -> Bool {
        store != nil && canMove(documents) && !documents.contains { $0.id == studiedDocumentID }
    }

    /// Postpone Document, once the alert is answered: each document's cards
    /// start over at the end of the new card queue, but for its mature cards
    /// that aren't overdue (IRStore.postpone), one document after another in
    /// the order they are selected. The documents, the
    /// list and the right pane are read again, as the cards' status and the
    /// documents' places in their Tiers change.
    func postpone(_ documents: [IRDocument]) async {
        guard canPostpone(documents) else { return }
        let ids = documents.map(\.id)
        // Documents postponed before the one that failed stay postponed.
        await change(failure: documents.count == 1
            ? "Couldn’t postpone “\(documents[0].title)”" : "Couldn’t postpone the documents"
        ) { store in
            for id in ids { try store.postpone(docID: id) }
        }
    }

    // MARK: - Unbury Cards

    /// Whether Unbury Cards applies to the documents: one of them has buried cards.
    func canUnbury(_ documents: [IRDocument]) -> Bool {
        store != nil && documents.contains { (progress(of: $0.id)?.buriedCards ?? 0) > 0 }
    }

    /// Unbury Cards: the documents' buried cards come back today
    /// (IRStore.unbury), with no alert, as nothing is lost: Anki would bring
    /// them back the next day anyway. The documents, the list and the right
    /// pane are read again, as the cards' status and Today's queue change.
    func unbury(_ documents: [IRDocument]) async {
        guard canUnbury(documents) else { return }
        let ids = documents.map(\.id)
        await change(failure: documents.count == 1
            ? "Couldn’t unbury the cards of “\(documents[0].title)”" : "Couldn’t unbury the documents’ cards"
        ) { store in
            try store.unbury(docIDs: ids)
        }
    }

    // MARK: - Set Reminder

    /// What File ▸ Set Reminder… asks for, in a sheet: the days the
    /// document's unstudied cards fall due on, from the first through the
    /// last, and how many cards there are, for how many a day that is.
    struct ReminderDraft: Identifiable {
        let document: IRDocument
        let cards: Int
        var first: Date
        var last: Date
        var id: String { document.id }

        /// The days from the first through the last, the last no earlier than the first.
        var days: Int {
            let calendar = Calendar.current
            let days = calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: last)).day ?? 0
            return max(days, 0) + 1
        }
    }

    /// The document File ▸ Set Reminder… is asking about, in a sheet.
    var reminderDraft: ReminderDraft?

    /// Whether Set Reminder… applies: to one document, with cards never
    /// studied, whose card the study window doesn't show, as for Postpone Document.
    func canSetReminder(_ documents: [IRDocument]) -> Bool {
        guard store != nil, documents.count == 1, let document = documents.first else { return false }
        return document.id != studiedDocumentID && (progress(of: document.id)?.unstudiedCards ?? 0) > 0
    }

    /// Set Reminder…: its sheet, with its cards counted as they are now, from
    /// tomorrow through a week later.
    func askForReminder(_ documents: [IRDocument]) async {
        guard let store, canSetReminder(documents), let document = documents.first else { return }
        let id = document.id
        guard let cards = try? await inBackground({ try store.unstudiedCards(of: id).count }),
              cards > 0 else { return }
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now
        reminderDraft = ReminderDraft(
            document: document, cards: cards, first: tomorrow,
            last: calendar.date(byAdding: .day, value: 6, to: tomorrow) ?? tomorrow)
    }

    /// Set Reminder, once its sheet is answered: the document's unstudied
    /// cards fall due over the days chosen (IRStore.setReminder). The
    /// documents, the list and the right pane are read again,
    /// as the cards' status changes, and Reminders lists the document.
    func setReminder(_ draft: ReminderDraft) async {
        reminderDraft = nil
        let (id, first, last) = (draft.document.id, draft.first, draft.last)
        await change(failure: "Couldn’t set a reminder for “\(draft.document.title)”") { store in
            try store.setReminder(docID: id, from: first, through: last)
        }
    }

    // MARK: - Study Next

    /// Whether Study Next applies to the documents: one of them has new
    /// cards that Anki would study. Buried new
    /// cards, such as a postponed document's until the next day, and
    /// suspended ones wouldn't come next wherever they are in the order.
    func canStudyNext(_ documents: [IRDocument]) -> Bool {
        store != nil && documents.contains { (progress(of: $0.id)?.newCards ?? 0) > 0 }
    }

    /// Study Next: the documents' new cards become the first new cards of
    /// their Tiers, in the order they have (IRStore.studyNext), as Music's
    /// Play Next puts songs first in the queue; with no alert, as the cards'
    /// schedules stay and Postpone Document or another Study Next changes the
    /// order again. The documents, the list and the right pane are read
    /// again, as Today's queue and the documents' places in their Tiers change.
    func studyNext(_ documents: [IRDocument]) async {
        guard canStudyNext(documents) else { return }
        let ids = documents.map(\.id)
        await change(failure: documents.count == 1
            ? "Couldn’t move “\(documents[0].title)” before the other new cards"
            : "Couldn’t move the documents before the other new cards"
        ) { store in
            try store.studyNext(docIDs: ids)
        }
    }

    /// Runs a command on the collection, off the main actor; if it fails, an alert with the title
    /// says why. Then the documents, the list and the right pane are read again, as the cards'
    /// status changes, and with it Today's queue and the documents' places in their Tiers.
    private func change(failure: String, _ command: @escaping @Sendable (IRStore) throws -> Void) async {
        guard let store else { return }
        do {
            try await inBackground { try command(store) }
        } catch {
            report(.init(title: failure, message: error.localizedDescription))
        }
        await reload()
        await loadContents()
    }

    /// Today's queue changed, as each Tier's limits make it: Today, if shown,
    /// is read again; so is Tiers' schedule, whose first day is Today's.
    private func queueChanged() async {
        if listed == .today { await loadList() }
        guard listed == .tiers, readsToday, let store, let deckID,
              let today = try? await inBackground({ try store.today(deckID: deckID) })
        else { return }
        self.today = today
        scheduleTiers()
    }

    // MARK: - Bookmarks

    /// Bookmarks the card, or removes its bookmark (Study ▸ Bookmark Card or
    /// Remove Bookmark), with the other cards of its note (IRBookmarks). The
    /// paragraph cards show it at once; Bookmarks, if shown, is read again,
    /// so a paragraph card left with no bookmark leaves it, as a message
    /// unflagged leaves Mail's Flagged mailbox.
    /// Several cards, as the paragraph cards selected: Bookmark Cards bookmarks
    /// them all unless all have a bookmark, and then Remove Bookmarks takes
    /// theirs away, as Mail's Flag flags all the selected messages.
    func toggleBookmark(_ cards: [IRBrowserCard]) async {
        guard let store, !cards.isEmpty else { return }
        let bookmark = !cards.allSatisfy(bookmarks.contains)
        let noteIDs = cards.map(\.card.noteID)
        do {
            bookmarks = try await inBackground {
                for noteID in noteIDs { try store.setBookmark(bookmark, noteID: noteID) }
                return try store.bookmarks()
            }
        } catch {
            // In an alert, named as the command was (BookmarkCommand); the list stays as it is.
            let title = cards.count > 1
                ? (bookmark ? "Couldn’t bookmark the cards" : "Couldn’t remove the bookmarks")
                : (bookmark ? "Couldn’t bookmark the card" : "Couldn’t remove the bookmark")
            report(.init(title: title, message: error.localizedDescription))
            return
        }
        // A card of them shown in the study window takes the bookmark too.
        for noteID in noteIDs { collection.review?.bookmarkChanged(noteID: noteID, to: bookmark) }
        sortRows()
        sortParagraphRows()
        if listed == .bookmarks { await loadList() }
    }

    // MARK: - Open Document

    /// File ▸ Open Document and the context menus, for one of the browser's
    /// documents, as the study window's are for its card's (IRStore.open).
    func canOpen(_ target: ReviewModel.OpenTarget, _ documentID: String?) -> Bool {
        guard let store, let documentID else { return false }
        if target == .pdf { return documents.first { $0.id == documentID }?.attachments.contains(.pdf) == true }
        return store.canOpen(target, documentID)
    }

    func open(
        _ target: ReviewModel.OpenTarget, _ documentID: String, openURL: OpenURLAction, openWindow: OpenWindowAction
    ) {
        let title = documents.first { $0.id == documentID }?.title ?? ""
        store?.open(target, documentID, title: title, openURL: openURL, openWindow: openWindow)
    }

    // MARK: - Make Missing Paragraph Cards

    /// Whether File ▸ Make Missing Paragraph Cards applies: the document the
    /// right pane shows, read (its page, or a paragraph card's document), has
    /// paragraphs without a paragraph card.
    var canMakeMissingCards: Bool {
        guard let id = shownDocument?.id, let contents, contents.docID == id else { return false }
        return !contents.missingParagraphs.isEmpty
    }

    /// File ▸ Make Missing Paragraph Cards: a new paragraph card for each paragraph of the document
    /// that has content and no paragraph card (IRStore.makeMissingParagraphNotes), in its Tier, or in
    /// Tier 8, where import puts a document, if it has no cards. The documents, the list and the page
    /// are read again. If it can't, an alert says why.
    func makeMissingParagraphCards() async {
        guard let store, canMakeMissingCards, let document = shownDocument,
            let tier = deck(of: [document]) ?? tierDecks.last.flatMap({ $0 })
        else { return }
        do {
            let html = try await inBackground { try store.document(document.id) }
            let paragraphs = try await IRPage.paragraphs(html)
            _ = try await inBackground {
                try store.makeMissingParagraphNotes(document.id, paragraphs: paragraphs, deckID: tier)
            }
            decks[document.id] = tier
        } catch {
            report(.init(title: "Couldn’t make the paragraph cards of “\(document.title)”", message: error.localizedDescription))
        }
        await reload()
        await loadContents()
    }

    // MARK: - Delete from Collection

    /// Whether Delete from Collection applies to the documents: not while the study
    /// window shows a card of one of them, whose paragraph is being edited.
    func canDelete(_ documents: [IRDocument]) -> Bool {
        store != nil && !documents.isEmpty && !documents.contains { $0.id == studiedDocumentID }
    }

    /// Delete from Collection, once the alert is answered: the documents'
    /// notes, their files, their places in the dossiers and their info
    /// (IRStore.deleteDocument). The documents and the list are
    /// read again. If the right pane showed one of them, or they were
    /// selected, it shows the document after them in the list (or before
    /// them, if they were the last), as Mail selects the next message after
    /// some are deleted.
    func delete(_ documents: [IRDocument]) async {
        guard let store, canDelete(documents) else { return }
        let ids = documents.map(\.id)
        showNext(after: Set(ids))
        do {
            try await inBackground { for id in ids { try store.deleteDocument(id) } }
        } catch {
            // In an alert; the documents deleted before the one that failed stay deleted, and the list is read again.
            let title = documents.count == 1
                ? "Couldn’t delete “\(documents[0].title)”" : "Couldn’t delete the documents"
            report(.init(title: title, message: error.localizedDescription))
        }
        for id in ids { decks[id] = nil }
        await reload()
    }

    /// If the right pane shows one of the documents, which are leaving the
    /// list, or several documents are selected, it shows the page after the
    /// one shown, or after the selected (before, if they were the last), alone selected.
    private func showNext(after ids: Set<String>) {
        let pages = previewPages
        let several = selectsSeveral
        severalTitleIDs = []
        let leaving = { (page: PreviewPage) in ids.contains(page.document.id) }
        guard let shown = listPage, leaving(shown) || several,
            let first = several ? pages.firstIndex(where: leaving) : pages.firstIndex { $0.id == shown.id },
            let last = several ? pages.lastIndex(where: leaving) : first
        else { return }
        listPageID = (pages[(last + 1)...].first { !leaving($0) } ?? pages[..<first].last { !leaving($0) })?.id
    }

    /// Opens the document's page over the list, from the list's documents or a Tier, or once it is imported.
    func open(documentID: String) {
        guard pageDocumentID != documentID else { return }
        path.append(.document(documentID))
    }

    /// Opens an author's, a classification's, a subject's, a type's or a website's page over the list
    /// shown as those, as a document's opens over the list shown as documents.
    func open(_ item: SidebarItem) {
        guard listPosition.item != item else { return }
        path.append(.list(item))
    }

    // MARK: - Get Info

    /// What File ▸ Get Info and the toolbar's Get Info are for: the search shown, or else the documents selected.
    var canGetInfo: Bool { shownSearch != nil || !selectedDocuments.isEmpty }

    /// File ▸ Get Info: for the search shown, the search Anki makes of it (SearchInfo); else for the documents selected.
    func getInfo() async {
        guard let (query, page) = shownSearch else { return await getInfo(selectedDocuments) }
        guard let store else { return }
        do {
            let search = try await ankiSearch(for: query, on: page, from: store)
            searchInfo = SearchInfo(name: name(of: .search(query, page)), search: search)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The search of the page shown, if it is one: its query and the page it searches.
    private var shownSearch: (query: String, page: SidebarItem)? {
        if case .search(let query, let page) = shownPage { (query, page) } else { nil }
    }

    /// Get Info for a search: its name, and the search Anki makes of it, as Anki's browser shows it,
    /// where Anki can make one (ankiSearch).
    struct SearchInfo: Identifiable {
        let id = UUID()
        let name: String
        let search: String?
    }
    var searchInfo: SearchInfo?

    /// Get Info: shows the document's info to be edited (DocumentInfoSheet).
    func getInfo(documentID: String) async {
        guard let store, let document = documents.first(where: { $0.id == documentID }) else { return }
        infoDraft = await DocumentInfoDraft.read(document, from: store)
    }

    /// Get Info for several documents, as Music's Get Info for several songs:
    /// the fields they can share, each with their value if they all have it,
    /// else empty, with "Mixed" in it. Title, Source and Comments are each
    /// one document's own, so they aren't there.
    struct SeveralInfoDraft: Identifiable {
        enum Field: CaseIterable {
            case author, date, subject, classification, type

            /// The field as one that gathers documents, whose values the sheet suggests; the date isn't one.
            var gathering: IRInfoField? {
                switch self {
                case .author: .author
                case .date: nil
                case .subject: .subject
                case .classification: .classification
                case .type: .type
                }
            }

            var keyPath: WritableKeyPath<IRDocumentInfo, String?> {
                switch self {
                case .author: \.author
                case .date: \.date
                case .subject: \.subject
                case .classification: \.classification
                case .type: \.type
                }
            }
        }

        let id = UUID()
        let documentIDs: [String]
        /// What each field shows: the documents' shared value, or empty.
        var values: [Field: String]
        /// The fields whose documents have different values.
        let mixed: Set<Field>
        let initial: [Field: String]

        /// The fields changed: those to save, for every document.
        var changed: [Field] { Field.allCases.filter { values[$0, default: ""] != initial[$0, default: ""] } }
        var dateIsValid: Bool {
            let date = values[.date, default: ""].trimmed
            return !changed.contains(.date) || date.isEmpty || IRDocumentInfo.isDate(date)
        }
    }

    /// The documents Get Info asks about first, as Music asks "Are you sure
    /// you want to edit information for multiple items?".
    var documentsToGetInfo: [IRDocument] = []
    var severalInfoDraft: SeveralInfoDraft?

    /// Get Info for the documents: one's sheet, or for several, Music's
    /// question first (documentsToGetInfo).
    func getInfo(_ documents: [IRDocument]) async {
        if documents.count == 1 {
            await getInfo(documentID: documents[0].id)
        } else if documents.count > 1 {
            documentsToGetInfo = documents
        }
    }

    /// The sheet for several documents, once the question is answered. Each
    /// document's values are those its own Get Info starts with (IRStore.info(of:)).
    func editInfo(of documents: [IRDocument]) async {
        documentsToGetInfo = []
        guard let store, documents.count > 1 else { return }
        let infos = await inBackground { documents.map(store.info(of:)) }
        var values: [SeveralInfoDraft.Field: String] = [:]
        var mixed: Set<SeveralInfoDraft.Field> = []
        for field in SeveralInfoDraft.Field.allCases {
            let all = Set(infos.map { $0[keyPath: field.keyPath] ?? "" })
            if all.count == 1 { values[field] = all.first! } else { mixed.insert(field) }
        }
        severalInfoDraft = SeveralInfoDraft(
            documentIDs: documents.map(\.id), values: values, mixed: mixed, initial: values)
    }

    /// Saves the fields changed in Get Info for several documents, the same
    /// for each; the fields left as they were keep each document's own, a
    /// "Mixed" field too. An emptied field clears what it is for. If they
    /// can't be saved, an alert says why.
    func saveInfo(_ draft: SeveralInfoDraft) async {
        severalInfoDraft = nil
        guard let store else { return }
        let changed = draft.changed
        guard !changed.isEmpty else { return }
        let updates = changed.map { field in
            (field, draft.values[field, default: ""].trimmed.isEmpty ? nil : draft.values[field, default: ""].trimmed)
        }
        let documents = draft.documentIDs.compactMap { id in self.documents.first { $0.id == id } }
        do {
            try await inBackground {
                for document in documents {
                    var info = store.info(of: document)
                    for (field, value) in updates { info[keyPath: field.keyPath] = value }
                    try store.setInfo(info, of: document.id)
                }
            }
        } catch {
            // As for one document; the documents before the one that failed keep what was saved.
            report(.init(title: "Couldn’t save the documents’ info", message: error.localizedDescription))
        }
        await reload()
    }

    /// Saves what Get Info has (DocumentInfoDraft.save), and reads the documents
    /// and lists again. If it can't be saved, an alert says why.
    func saveInfo(_ draft: DocumentInfoDraft) async {
        infoDraft = nil
        guard let store else { return }
        do {
            try await draft.save(to: store)
        } catch {
            // In an alert; the list stays as it is.
            report(.init(title: "Couldn’t save the document’s info", message: error.localizedDescription))
        }
        // Get Info may have added a PDF to the document or removed its PDF, and the study window
        // may show a card of it.
        collection.review?.pdfChanged(documentID: draft.id)
        await reload()
    }

    /// File ▸ Export Citations…, for the documents selected that have a
    /// citation, as Contacts' File ▸ Export ▸ Export vCard… is for the cards
    /// selected: their citations, in their order, in one BibTeX file, which
    /// a save panel names and places.
    func exportCitations(_ documents: [IRDocument]) {
        guard let store else { return }
        let texts = documents.filter { $0.attachments.contains(.citation) }
            .compactMap { try? IRCitation.text(of: store.media.url(of: .citation, $0.id)).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !texts.isEmpty else { return }
        citationsToExport = CitationsDocument(text: texts.joined(separator: "\n\n") + "\n")
    }

    func canExportCitations(_ documents: [IRDocument]) -> Bool {
        documents.contains { $0.attachments.contains(.citation) }
    }

    // MARK: - Dossiers

    /// Makes a dossier, chosen in the sidebar with its name ready to type;
    /// with the documents given, New Dossier from Selection or Add to Dossier ▸
    /// New Dossier, as Music's New Playlist from Selection and Add to Playlist ▸
    /// New Playlist make a playlist of the songs selected. Not while Settings ▸
    /// Sidebar hides Dossiers, where it would be out of sight: its commands are
    /// dimmed or left out then.
    func newDossier(with documentIDs: [String] = [], inSidebar: Bool = false) {
        guard showsDossiers else { return }
        var dossier = IRDossier(name: "New Dossier")
        dossier.documents = documentIDs.filter { id in documents.contains { $0.id == id } }
        dossiers.append(dossier)
        saveDossiers()
        startRenaming(dossier.id, inSidebar: inSidebar)
    }

    /// Whether Save as a Smart Dossier applies: the page is a search, not made in a Smart Dossier, and the
    /// sidebar shows Dossiers.
    func canSaveAsSmartDossier(_ page: SidebarItem?) -> Bool {
        if case .search = page { showsDossiers && !searchesSmartDossier(page) } else { false }
    }

    /// Save as a Smart Dossier: a dossier of the documents the search finds, searched again each time it is
    /// opened, after the other dossiers, and chosen in the sidebar, as New Dossier's is. Its name is
    /// the search's, so the same search saved again would be a second one just like it: the first is chosen.
    func saveAsSmartDossier(_ page: SidebarItem) {
        guard canSaveAsSmartDossier(page), case .search(let search) = page.favorite else { return }
        let saved = dossiers.first { $0.search == search }
        let dossier = saved ?? IRDossier(name: name(of: page), search: search)
        if saved == nil {
            dossiers.append(dossier)
            saveDossiers()
        }
        selection = .dossier(dossier.id)
        path = []
    }

    /// The dossiers documents are added to: not the Smart Dossiers, whose documents their searches find.
    var dossiersToAddTo: [IRDossier] { dossiers.filter { $0.search == nil } }

    /// Names the dossier; an empty name leaves it as it was.
    func rename(_ id: String, to name: String) {
        let name = name.trimmed
        guard !name.isEmpty, let index = dossiers.firstIndex(where: { $0.id == id }) else { return }
        dossiers[index].name = name
        saveDossiers()
    }

    /// Puts dossiers dragged in the sidebar where they were dropped, as Reminders' lists are dragged
    /// "into any order you like" (Sidebars: people decide "in what order they appear"). The order is
    /// the dossiers' own, so it goes with them to Anki and the other Mac.
    func moveDossiers(from offsets: IndexSet, to destination: Int) {
        dossiers.move(fromOffsets: offsets, toOffset: destination)
        saveDossiers()
    }

    /// Adds documents to the dossier, after those it has; one it has already stays where it is.
    func add(_ documentIDs: [String], to id: String) {
        guard let index = dossiers.firstIndex(where: { $0.id == id && $0.search == nil }) else { return }
        let new = documentIDs.filter { documentID in
            !dossiers[index].documents.contains(documentID) && documents.contains { $0.id == documentID }
        }
        guard !new.isEmpty else { return }
        dossiers[index].documents += new
        saveDossiers()
        if listed == .dossier(id) { Task { await loadList() } }
    }

    /// The dossier the list shows, for Delete Dossier and Remove from Dossier.
    var listedDossier: IRDossier? {
        guard case .dossier(let id) = listed else { return nil }
        return dossiers.first { $0.id == id }
    }

    /// The dossier Rename Dossier names: the list's, but not a Smart Dossier, whose name is its search's.
    var dossierToRename: IRDossier? { listedDossier.flatMap { $0.search == nil ? $0 : nil } }

    /// Where a dossier's name is typed, in a field with the name selected: in
    /// its row, for the sidebar's own + and context menus, as Reminders renames
    /// a list Control-clicked in its sidebar there; else in its list's title,
    /// as Reminders has a list's name typed in its title too and Music a new
    /// playlist's in its page's header. The title is in sight whether or not
    /// the sidebar is: the menu bar's and the toolbar's commands are there with
    /// the sidebar hidden, and Mail's Rename Mailbox… then edits a row no one sees.
    struct DossierNaming: Equatable {
        let id: String
        let inSidebar: Bool
    }

    /// Rename Dossier, and New Dossier's name: the dossier chosen in the
    /// sidebar, its list shown, not a document's page over it, and its name in
    /// a field, selected (Photos' Rename Album).
    func startRenaming(_ id: String, inSidebar: Bool = false) {
        selection = .dossier(id)
        path = []
        namingDossier = DossierNaming(id: id, inSidebar: inSidebar)
    }

    /// Delete Dossier, once the alert is answered: the dossier goes and its
    /// documents stay in the collection, as Photos' Delete Album keeps the
    /// album's photos in the library. A chosen dossier gives way to the first
    /// row shown, as one that is gone does (load).
    func delete(dossier id: String) {
        dossiers.removeAll { $0.id == id }
        saveDossiers()
        if favorites.contains(where: { $0.isOrSearches(.dossier(id)) }) {
            favorites.removeAll { $0.isOrSearches(.dossier(id)) }
            saveFavorites()
        }
        keepSelectionShown()
    }

    /// Whether Remove from Dossier applies: the list is a dossier's, with one of the documents in it.
    func canRemove(_ documents: [IRDocument]) -> Bool {
        documents.contains { listedDossier?.documents.contains($0.id) == true }
    }

    /// Remove from Dossier: the documents leave the dossier the list shows
    /// and stay in the collection, as Photos' Remove from Album keeps the
    /// photos in the library. The page of one of them closes, as the list it
    /// was opened from no longer has it.
    func remove(_ documents: [IRDocument]) async {
        guard let dossier = listedDossier, let index = dossiers.firstIndex(of: dossier) else { return }
        let ids = Set(documents.map(\.id))
        showNext(after: ids)
        dossiers[index].documents.removeAll { ids.contains($0) }
        saveDossiers()
        if let id = pageDocumentID, ids.contains(id), let page = path.firstIndex(of: .document(id)) {
            path.removeSubrange(page...)
        }
        await loadList()
    }

    /// A subject's statistics, as IRStore has them; a Smart Dossier's, of the documents its search finds now.
    func statistics(of subject: IRStatisticsSubject) async throws -> IRStatistics? {
        guard let store else { return nil }
        if case .dossier(let id) = subject {
            // A Statistics window may be restored before the browser has read the dossiers.
            try await readChanges(store)
            let item = SidebarItem.dossier(id)
            if search(of: item) != nil {
                try await readToday(for: item, from: store)
                let own = try await ownDocuments(of: item, from: store) ?? [], name = name(of: item)
                return try await inBackground { try store.statistics(of: own, name: name, onlyTheirCards: true) }
            }
        }
        return try await inBackground { try store.statistics(of: subject) }
    }

    // MARK: - Favorites

    /// The favorites the sidebar shows, in their order: those whose dossier, document, or author or the
    /// like is there. One that isn't stays among the favorites, and is shown again once it is: an author
    /// that no document has any longer comes back when a document has that author again.
    var favoriteItems: [SidebarItem] {
        favorites.map(SidebarItem.init).filter(isThere)
    }

    /// Whether a favorite's dossier, document, or author or the like is there; a search's, if its page is.
    private func isThere(_ item: SidebarItem) -> Bool {
        switch item {
        case .dossier(let id): dossiers.contains { $0.id == id }
        case .document(let id): documents.contains { $0.id == id }
        case .info(let field, let name): infoValues[field].contains(name)
        case .search(_, let page): isThere(page)
        case .today, .recentlyStudied, .bookmarks, .reminders, .collection: true
        case .tiers: false
        }
    }

    func isFavorite(_ item: SidebarItem) -> Bool {
        item.favorite.map(favorites.contains) ?? false
    }

    /// Whether Add to Favorites would remove the items: they are all favorites, as Remove Bookmarks is
    /// for cards that all have one.
    func areFavorites(_ items: [SidebarItem]) -> Bool {
        let chosen = items.compactMap(\.favorite)
        return !chosen.isEmpty && chosen.allSatisfy(favorites.contains)
    }

    /// Whether Add to Favorites, or Remove from Favorites, applies to a page: it can be one, but for a search
    /// made in a Smart Dossier, which can only be removed, and the sidebar shows Favorites.
    func canToggleFavorite(_ page: SidebarItem?) -> Bool {
        guard showsFavorites, let page, page.favorite != nil else { return false }
        return isFavorite(page) || !searchesSmartDossier(page)
    }

    /// The page shown, for File ▸ Add to Favorites and the More menu: the document's page, else the list's
    /// dossier, author or the like, or the search of either or of a list at the top; none for the lists at
    /// the top themselves, which always have their rows.
    var shownPage: SidebarItem? {
        if let page = shownDocumentPage { return page }
        return listedPage?.favorite == nil ? nil : listedPage
    }

    /// Add to Favorites: the items go after the favorites there, as documents go into a dossier; or,
    /// all favorites already, Remove from Favorites takes them out, and a chosen one gives way to the
    /// first row shown if it has no other row.
    func toggleFavorites(_ items: [SidebarItem]) {
        let chosen = items.compactMap(\.favorite)
        guard !chosen.isEmpty else { return }
        if areFavorites(items) {
            favorites.removeAll(where: chosen.contains)
        } else {
            favorites += chosen.filter { !favorites.contains($0) }
        }
        saveFavorites()
        keepSelectionShown()
    }

    /// Puts favorites dragged in the sidebar where they were dropped, as dossiers are (moveDossiers).
    /// Those not shown, whose author or the like no document has, go after the others.
    func moveFavorites(from offsets: IndexSet, to destination: Int) {
        var shown = favoriteItems.compactMap(\.favorite)
        shown.move(fromOffsets: offsets, toOffset: destination)
        favorites = shown + favorites.filter { !shown.contains($0) }
        saveFavorites()
    }

    private func saveFavorites() {
        guard let store else { return }
        let favorites = favorites
        Task {
            do {
                try await inBackground { try store.save(favorites) }
            } catch {
                // In an alert; the sidebar shows the favorites as changed until they are read again.
                report(.init(title: "Couldn’t save the favorites", message: error.localizedDescription))
            }
        }
    }

    private func saveDossiers() {
        guard let store else { return }
        reads = [:]
        let dossiers = dossiers
        Task {
            do {
                try await inBackground { try store.save(dossiers) }
            } catch {
                // In an alert; the sidebar shows the dossiers as changed until they are read again.
                report(.init(title: "Couldn’t save the dossiers", message: error.localizedDescription))
            }
        }
    }

    // MARK: - Studying a list

    /// Which cards the Study button under the list's title takes.
    enum StudyChoice: CaseIterable {
        case all, new, review

        var title: String {
            switch self {
            case .all: "All"
            case .new: "New"
            case .review: "Review"
            }
        }

        func includes(_ card: IRBrowserCard) -> Bool {
            switch self {
            case .all: true
            case .new: card.isNew
            case .review: !card.isNew
            }
        }
    }

    /// What a Study button studies the cards of: a sidebar row's list, or a document whose page is shown.
    enum StudyTarget: Hashable {
        case list(SidebarItem)
        case document(String)

        /// The list's row, or the document's.
        var item: SidebarItem {
            switch self {
            case .list(let item): item
            case .document(let id): .document(id)
            }
        }
    }

    /// The list shown, whose cards the Study buttons study, or the document
    /// whose page is shown; nil while it is read.
    var studyList: StudyTarget? {
        if let page = shownDocumentPage { return pageContents == nil ? nil : studyTarget(of: page) }
        return list == nil ? nil : listedPage.map(studyTarget)
    }

    /// What a page's Study button studies: a list, a document, or the search of either.
    func studyTarget(of page: SidebarItem) -> StudyTarget {
        if case .document(let id) = page { .document(id) } else { .list(page) }
    }

    /// Whether the browser shows a document's page, whose Study buttons Study ▸ Study Document has; else
    /// Study ▸ Study List, for the list shown.
    var studiesDocument: Bool { pageDocumentID != nil }

    /// The choices for a list's or a document's cards. The Today page has All, New and Review.
    /// A document's page has New and Review: its new cards come in the order its Tier gives them.
    /// A list of several documents' cards has Review alone, in the order the cards are due, as its
    /// Due Date column sorts them: no order of several documents' new cards is one you chose, so
    /// it has neither New nor All.
    /// A search's page has its page's choices: a document's, the Today page's, or a list's. Its All is
    /// its cards, not Anki's queue.
    static func studyChoices(for target: StudyTarget) -> [StudyChoice] {
        switch target {
        case .list(.today): [.all, .new, .review]
        case .list(.search(_, .document(let id))): studyChoices(for: .document(id))
        case .list(.search(_, let page)): studyChoices(for: .list(page))
        case .document: [.new, .review]
        case .list: [.review]
        }
    }

    /// The choice each Study button with a menu has (the Today page's and a document's page's): the
    /// last one chosen from its menu or the Study menu, its first choice to begin with.
    private var studyChoiceMade: [StudyTarget: StudyChoice] = [:]
    func studyChoice(for target: StudyTarget) -> StudyChoice {
        studyChoiceMade[target] ?? Self.studyChoices(for: target)[0]
    }

    /// What a Study button, or Study ▸ Study List or Study Document, studies for the list shown or
    /// the document whose page is shown. A document's, a dossier's and Collection's cards are their
    /// documents' paragraph cards and the cards made from their paragraphs, due yet or not; Today's
    /// are the cards in today's queue, each listed under its paragraph card; Recently Studied's are
    /// the cards studied since its last paragraph card's were, each listed under its paragraph card;
    /// Bookmarks' are the bookmarked cards, each listed under its paragraph card. New takes the new
    /// ones, Review the others (in learning steps too). The Today page's All is Anki's queue. Every
    /// other choice is studied as Anki's Custom Study studies cards, in a filtered deck in Anki's
    /// Due order (ReviewSession.customStudy): the new cards by their new card position, the order
    /// their Tier gives them, the others by due date. Collection's Review reads its cards as its
    /// session starts (StudySource.collectionReview). Nil while the list is read, or for a choice
    /// the list doesn't have (studyChoices).
    func studySource(_ choice: StudyChoice) -> StudySource? {
        guard let list = studyList, Self.studyChoices(for: list).contains(choice) else { return nil }
        if list == .list(.today), choice == .all { return .queue }
        if list == .list(.collection) { return .collectionReview }
        guard let cards = shownCards?.filter(choice.includes) else { return nil }
        let name = switch list {
        case .list(.today), .list(.recentlyStudied), .list(.bookmarks), .list(.reminders), .list(.search): name(of: list.item)
        case .list, .document: quotedName(of: list.item)
        }
        let title = switch choice {
        case .all: "all the cards of \(name)"
        case .new: "the new cards of \(name)"
        case .review: "the review cards of \(name)"
        }
        return .cards(StudyList(cardIDs: cards.map(\.id), title: title))
    }

    /// A choice made from a Study button or the Study menu: its cards are studied, and it becomes the
    /// Study button's choice for the list or the document.
    func choose(_ choice: StudyChoice) -> StudySource? {
        if let list = studyList { studyChoiceMade[list] = choice }
        return studySource(choice)
    }

    /// Whether the list or the document has the choice and the choice has cards to study, for its
    /// button and menu item. The Today page's All, Anki's queue, always applies.
    func canStudy(_ choice: StudyChoice) -> Bool {
        guard let list = studyList, Self.studyChoices(for: list).contains(choice) else { return false }
        if list == .list(.today), choice == .all { return true }
        return shownCards?.contains { choice.includes($0) && $0.isStudiable } == true
    }

    /// What Study studies for a paragraph card (its context menu, double-clicking it, Study ▸ Study Paragraph):
    /// the paragraph card and the cards made from its paragraph, as its Cards list has them, read from
    /// its document as it is now, in the order Anki studies cards: the Custom Study Session's Due order,
    /// reviews by due date and new cards by their new card position, and Anki's queue putting the new
    /// cards in among the others. One paragraph only: several paragraphs' cards, mixed in Anki's order,
    /// would be a session in an order nobody chose, as several documents' would (studyChoices).
    /// Nil if the document can't be read, or if there is nothing to study (ParagraphRow.isStudiable).
    func studySource(paragraph row: ParagraphRow) async -> StudySource? {
        guard let store, row.isStudiable else { return nil }
        let docID = row.card.card.docID
        guard let contents = try? await inBackground({ try store.contents(of: docID) }),
            let paragraph = contents.paragraphs.first(where: { $0.id == row.card.card.anchor })
        else { return nil }
        let title = "“\(documents.first { $0.id == docID }?.title ?? "")”"
        return .cards(StudyList(
            cardIDs: ([paragraph.card] + paragraph.cards).map(\.id),
            title: row.number.map { "the cards of paragraph \($0.formatted()) of \(title)" } ?? "the cards of a paragraph of \(title)"))
    }

    /// The cards of the document whose page is shown, or of the list shown; nil while they are read.
    private var shownCards: [IRBrowserCard]? {
        if pageDocumentID != nil { return pageContents.map { _ in pageParagraphs.flatMap { [$0.card] + $0.cards } } }
        return list?.cards
    }

    // MARK: -

    /// Sorts the rows of the list's documents, the Tiers and the document's page, keeping
    /// their own order among rows that sort alike (a stable sort), and lists the authors and the like.
    func sortRows() {
        let titleSort = titleSort
        titleRows = listTitles.map {
            TitleRow(document: $0, progress: list?.progress[$0.id], lastStudied: list?.documentLastStudied[$0.id])
        }.stablySorted(using: titleSort)
        infoRows = listView.field.map { field in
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
        sortPageRows()
    }

    /// A column header of Paragraphs was clicked, or another list's sort applies.
    func paragraphSortChanged() {
        paragraphSorting?.cancel()
        if paragraphSort != paragraphRowsSort { sortParagraphRows(newTable: true) }
    }

    /// A column header of a document's page was clicked.
    func pageSortChanged() {
        sortPageRows()
        pageTableID += 1
    }

    /// Makes Paragraphs' rows again, sorted, off the main actor, as there may be
    /// thousands; they are shown once they are made, unless more has changed since.
    private func sortParagraphRows(newTable: Bool = false) {
        paragraphSorting?.cancel()
        let list = list, sort = paragraphSort
        paragraphSorting = Task {
            let rows = await paragraphRows(of: list, sortedBy: sort)
            guard !Task.isCancelled else { return }
            if newTable { paragraphTableID += 1 }
            show(rows, sortedBy: sort)
        }
    }

    private func show(_ rows: [ParagraphRow], sortedBy sort: [KeyPathComparator<ParagraphRow>]) {
        paragraphSorting?.cancel()
        paragraphRows = rows
        paragraphRowsSort = sort
        // Several paragraph cards stay selected where they still are; one left is selected as one is.
        if !severalListParagraphIDs.isEmpty {
            listParagraphSelection = severalListParagraphIDs.intersection(rows.map(\.id))
        }
    }

    private func paragraphRows(of list: IRList?, sortedBy sort: [KeyPathComparator<ParagraphRow>]) async -> [ParagraphRow] {
        guard let list else { return [] }
        let bookmarks = bookmarks
        return await inBackground {
            return list.paragraphs.map { paragraph in
                ParagraphRow(
                    id: paragraph.id, number: list.numbers[paragraph.id], card: paragraph.card,
                    bookmark: bookmarks.state(ofParagraph: paragraph.card), leeches: list.leeches[paragraph.id] ?? 0,
                    isStudiable: list.studiable.contains(paragraph.id),
                    lastStudied: list.lastStudied[paragraph.id])
            }.stablySorted(using: sort)
        }
    }

    private func sortPageRows() {
        let numbers = Dictionary((pageContents?.paragraphs ?? []).enumerated().map { ($1.id, $0 + 1) }) { first, _ in first }
        pageRows = pageParagraphs.map { paragraph in
            ParagraphRow(
                id: paragraph.id, number: numbers[paragraph.id], card: paragraph.card, bookmark: bookmarks.state(ofParagraph: paragraph.card),
                leeches: paragraph.leeches, isStudiable: paragraph.isStudiable, lastStudied: paragraph.lastStudied)
        }.stablySorted(using: pageSort)
        if !severalPageParagraphIDs.isEmpty {
            pageParagraphSelection = severalPageParagraphIDs.intersection(pageRows.map(\.id))
        }
    }

    /// The paragraph cards of the document's page shown, in its order: those its search finds while
    /// it is searched, once they are found.
    private var pageParagraphs: [IRBrowserParagraph] {
        let all = pageContents?.paragraphs ?? []
        guard let pageSearch, let found = pageFound, found.search == pageSearch else { return all }
        return all.filter { found.notes.contains($0.card.card.noteID) }
    }

    /// A document's page's search: the document and the query.
    struct PageSearch: Hashable {
        let documentID: String
        let query: String
    }
    var pageSearch: PageSearch? {
        pageDocumentID.flatMap { pageQuery.isEmpty ? nil : PageSearch(documentID: $0, query: pageQuery) }
    }
    /// The page's search, and the notes of the paragraph cards it found, by Anki's search.
    private var pageFound: (search: PageSearch, notes: Set<Int64>)?
    /// What the page's search is made again for: another search, or the document read again.
    var pageSearchKey: [AnyHashable] { [pageSearch, documentRevision] }

    /// Searches the document's page shown, as a list is searched (searched(_:for:from:)), and shows
    /// the paragraph cards found, in a new table, as a list searched has.
    func searchPage() async {
        guard let store, let search = pageSearch else {
            if pageFound != nil {
                pageFound = nil
                sortPageRows()
                pageTableID += 1
            }
            return
        }
        do {
            let notes = try await inBackground {
                try store.paragraphNotes(matching: store.search(forText: search.query, inDocuments: [search.documentID]))
            }
            guard pageSearch == search else { return }
            pageFound = (search, notes)
            sortPageRows()
            pageTableID += 1
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The list's paragraph card, as if chosen in its document (which selects
    /// it among its cards too).
    private func selectListCard() {
        guard let listParagraph else { return }
        paragraphID = listParagraph.anchor
        selectedFor = listParagraph.id
    }

    /// The paragraph cards' documents, each once, in their order.
    static func documentIDs(of rows: [ParagraphRow]) -> [String] {
        var seen: Set<String> = []
        return rows.map(\.card.card.docID).filter { seen.insert($0).inserted }
    }

    /// The list's documents: those of its paragraph cards, in the order of
    /// their first paragraph card there; `withNone`, then the documents with
    /// none (a dossier's or Collection's), in the order they come.
    private static func documents(of list: IRList, in documents: [IRDocument], withNone: Bool) -> [IRDocument] {
        var ids: [String] = []
        for paragraph in list.paragraphs where !ids.contains(paragraph.card.card.docID) {
            ids.append(paragraph.card.card.docID)
        }
        let listed = ids.compactMap { id in documents.first { $0.id == id } }
        return withNone ? listed + documents.filter { !ids.contains($0.id) } : listed
    }
}

