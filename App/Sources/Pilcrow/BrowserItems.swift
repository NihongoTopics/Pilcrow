import AnkiCore
import Foundation

/// What the browser shows, apart from the state it is in (BrowserModel): the sidebar's rows and
/// Settings ▸ Sidebar's items, a list's views, the rows of each table, and the sorts kept for them.
extension BrowserModel {
    /// The views of a list (View ▸ as Cards … as Types), as Music's View menu has as Songs,
    /// as Albums, as Artists, as Composers and as Genres for a playlist. Each lists what it is named
    /// for: the list's cards; the paragraph cards of their paragraphs; the documents they belong to, as
    /// Albums lists the albums of the songs; and those documents' authors, subjects, classifications,
    /// websites or types, as Artists lists the artists, in the fields' order (IRInfoField).
    enum ListView: String, CaseIterable {
        case cards, paragraphs, documents, authors, subjects, classifications, websites, types

        static let allCases: [ListView] = [.cards, .paragraphs, .documents] + IRInfoField.allCases.map(ListView.init)

        /// The view that lists a field's values.
        init(_ field: IRInfoField) {
            switch field {
            case .author: self = .authors
            case .subject: self = .subjects
            case .classification: self = .classifications
            case .website: self = .websites
            case .type: self = .types
            }
        }

        /// What the view lists of the documents.
        var field: IRInfoField? {
            switch self {
            case .cards, .paragraphs, .documents: nil
            case .authors: .author
            case .subjects: .subject
            case .classifications: .classification
            case .websites: .website
            case .types: .type
            }
        }

        /// What it lists: "Documents".
        var name: String {
            switch self {
            case .cards: "Cards"
            case .paragraphs: "Paragraphs"
            case .documents: "Documents"
            default: field?.plural ?? ""
            }
        }

        /// Its menu item, "as Documents", as Music's "as Albums".
        var title: String { "as " + name }
    }

    /// An author, subject, classification, website or type of the list's documents, as Music's
    /// playlist as Artists lists the playlist's artists.
    struct InfoRow: Identifiable {
        let name: String
        var id: String { name }

        /// The comparator the Name column's header makes, by its customization ID, for saving sorts.
        static var sortColumns: [String: KeyPathComparator<InfoRow>] {
            ["name": .init(\.name, comparator: .localizedStandard)]
        }
    }

    /// A document in the list or a Tier, with what its columns show and sort
    /// by. What it doesn't have sorts first: an empty text, or -1 for
    /// percentages not read yet.
    struct TitleRow: Identifiable {
        let document: IRDocument
        let progress: IRDocumentProgress?
        /// When the last studied of its cards was studied; none if none was, which sorts as studied before all the others.
        let lastStudied: Date?
        var id: String { document.id }
        var text: String { document.title }
        var progressValue: Int { progress?.progress ?? -1 }
        var comprehension: Int { progress?.comprehension ?? -1 }
        var health: Int { progress?.health ?? -1 }
        /// Its leeches, for the mark before its title (LeechMark); none while its cards aren't read.
        var leeches: Int { progress?.leeches ?? 0 }
        var date: String { document.date ?? "" }
        var author: String { document.author ?? "" }
        var classification: String { document.classification ?? "" }
        var subject: String { document.subject ?? "" }
        var type: String { document.type ?? "" }
        var created: Date { document.created ?? .distantPast }
        var lastStudiedValue: Date { lastStudied ?? .distantPast }

        /// The sort a list's documents have until a column header is clicked, the
        /// documents' side of its cards' sort: Recently Studied's by Last
        /// Studied, the most recent first; every other list's by Date Created,
        /// the oldest first. Tiers' rows aren't sorted.
        static func defaultSort(of item: SidebarItem) -> [KeyPathComparator<TitleRow>] {
            switch item {
            case .recentlyStudied: [KeyPathComparator(\.lastStudiedValue, order: .reverse)]
            case .tiers: []
            default: [sortColumns["created"]!]
            }
        }

        /// The comparator each column's header makes, by the column's
        /// customization ID (BrowserView's titleTable), for saving sorts.
        static var sortColumns: [String: KeyPathComparator<TitleRow>] {
            columns.reduce(into: ["text": .init(\.text, comparator: .localizedStandard)]) { $0[$1.id] = $1.comparator }
        }

        /// The columns after Title, which both the list's documents and the Tiers have, in their order:
        /// the percentages, the info Get Info gives, Date Created and Last Studied.
        static var columns: [Column] {
            // Shown in the list's documents to begin with.
            func percent(
                _ id: String, _ title: String, _ ideal: CGFloat, _ sort: KeyPathComparator<TitleRow>,
                _ value: KeyPath<IRDocumentProgress, Int>
            ) -> Column {
                Column(id, title, 37, ideal, 160, sort, numeric: true, shown: true) { row in
                    row.progress.map { "\($0[keyPath: value])%" } ?? ""
                }
            }
            func dateAndTime(_ date: Date?) -> String { date?.formatted(date: .abbreviated, time: .shortened) ?? "" }
            let text = String.StandardComparator.localizedStandard
            return [
                // Resizable, as Finder's and Music's value columns are, from the width of "100%" up; each starts as
                // wide as its heading (macOS 27's header), which leaves the Title column its room. A heading the
                // table sorts by is bold, with the sort indicator, and is shortened until the column is widened.
                percent("progress", "Progress", 51, .init(\.progressValue), \.progress),
                percent("comprehension", "Comprehension", 87, .init(\.comprehension), \.comprehension),
                percent("health", "Health", 39, .init(\.health), \.health),
                Column("date", "Date Published", 104, 110, 140, .init(\.date, comparator: text)) { $0.date },
                Column("author", "Authors", 60, 140, 300, .init(\.author, comparator: text), whole: true) { $0.author },
                Column("subject", "Subject", 64, 100, 200, .init(\.subject, comparator: text)) { $0.subject },
                Column("classification", "Classification", 108, 120, 200, .init(\.classification, comparator: text)) { $0.classification },
                Column("type", "Type", 50, 100, 200, .init(\.type, comparator: text)) { $0.type },
                Column("created", "Date Created", 94, 160, 200, .init(\.created)) { dateAndTime($0.document.created) },
                // When any of its cards was last studied, as Music's Last Played for an album; Recently Studied's
                // documents are sorted by it, the most recent first, to begin with.
                Column("lastStudied", "Last Studied", 94, 160, 200, .init(\.lastStudiedValue)) { dateAndTime($0.lastStudied) },
            ]
        }

        /// A column of documents' rows: its customization ID, which its sort is saved under too
        /// (SavedSorts), its heading, its least, first and largest widths, its sort, and its cell's text.
        struct Column: Identifiable {
            let id: String
            let title: String
            let width: (min: CGFloat, ideal: CGFloat, max: CGFloat)
            let comparator: KeyPathComparator<TitleRow>
            /// A number, at the cell's trailing edge.
            let numeric: Bool
            /// Shown in the list's documents to begin with; the Tiers show none of these to begin with.
            let shown: Bool
            /// A text that may be cut short, whole in a tooltip.
            let whole: Bool
            let text: (TitleRow) -> String

            init(
                _ id: String, _ title: String, _ min: CGFloat, _ ideal: CGFloat, _ max: CGFloat,
                _ comparator: KeyPathComparator<TitleRow>, numeric: Bool = false, shown: Bool = false, whole: Bool = false,
                text: @escaping (TitleRow) -> String
            ) {
                (self.id, self.title, width, self.comparator) = (id, title, (min, ideal, max), comparator)
                (self.numeric, self.shown, self.whole, self.text) = (numeric, shown, whole, text)
            }
        }
    }

    /// A card in a list as Cards, or a paragraph card in a list as Paragraphs,
    /// with what its columns show and sort by; its ID is the list's selection's. As Cards, the row is
    /// about its card alone; a paragraph card's is about the cards made from its paragraph too. A number
    /// not read yet sorts last, as does the due date of a new card; one never
    /// studied sorts as studied before all the others.
    struct CardRow: Identifiable {
        let id: String
        /// Its paragraph's number in its document, as the document's page numbers its paragraph cards.
        let number: Int?
        let card: IRBrowserCard
        /// Its bookmark: on itself, on a card made from its paragraph only, or none.
        let bookmark: IRBookmarkState
        /// The leeches among its cards, for the mark before its text.
        let leeches: Int
        /// Whether Anki would study one of its cards: not all suspended or buried. Study is for these.
        let isStudiable: Bool
        /// When the last studied of its cards was studied.
        let lastStudied: Date?
        var numberValue: Int { number ?? .max }
        var lastStudiedValue: Date { lastStudied ?? .distantPast }
        var text: String { card.title }
        var kind: String { card.card.kind.title }
        var due: Date { card.due ?? .distantFuture }
        var created: Date { card.created }

        /// The comparator each column's header makes, by the column's
        /// customization ID (BrowserView's cardTable), for saving sorts.
        static var sortColumns: [String: KeyPathComparator<CardRow>] {
            [
                "bookmark": .init(\.bookmark), "paragraphNumber": .init(\.numberValue), "text": .init(\.text, comparator: .localizedStandard),
                "kind": .init(\.kind, comparator: .localizedStandard), "due": .init(\.due), "created": .init(\.created),
                "lastStudied": .init(\.lastStudiedValue),
            ]
        }

        /// The sort a list's cards and its paragraph cards have until a column header is clicked:
        /// Recently Studied's by Last Studied, the most recent first; every
        /// other list's by Date Created, the oldest first, which keeps each
        /// document's paragraph cards together, in the order import made them. A document's page has its
        /// cards in its order, each paragraph's together, by the paragraph number.
        static func defaultSort(of item: SidebarItem) -> [KeyPathComparator<CardRow>] {
            switch item {
            case .recentlyStudied: [KeyPathComparator(\.lastStudiedValue, order: .reverse)]
            case .today, .bookmarks, .reminders, .dossier, .collection, .info: [sortColumns["created"]!]
            case .document: [sortColumns["paragraphNumber"]!]
            case .tiers: []
            case .search(_, let scope): defaultSort(of: scope)
            }
        }
    }

    /// The rows of a list as Cards or as Paragraphs, sorted.
    struct CardRows: Sendable {
        let rows: [CardRow]
        /// The sort they have.
        let sort: [KeyPathComparator<CardRow>]
        /// Their documents, each once, in their order.
        let documentIDs: [String]
        /// Where each row is, by its ID.
        private let places: [String: Int]

        init(_ rows: [CardRow] = [], sortedBy sort: [KeyPathComparator<CardRow>] = []) {
            self.rows = rows.stablySorted(using: sort)
            self.sort = sort
            documentIDs = BrowserModel.documentIDs(of: self.rows)
            places = Dictionary(self.rows.enumerated().map { ($1.id, $0) }) { first, _ in first }
        }

        /// The rows with the IDs, in their order.
        func chosen(_ ids: Set<String>) -> [CardRow] { ids.compactMap { places[$0] }.sorted().map { rows[$0] } }
    }

    /// The sidebar's rows: Today, Recently Studied (the cards studied last),
    /// Bookmarks (the cards with a bookmark), Reminders (the documents with a reminder), Collection (every document) and Tiers at the top,
    /// the favorites under Favorites (dossiers, documents, authors, subjects, classifications, websites
    /// and types, IRInfoField, and searches), and the dossiers under Dossiers.
    enum SidebarItem: Hashable {
        case today
        case recentlyStudied
        case bookmarks
        /// The documents that have a reminder (File ▸ Set Reminder…), with all their cards.
        case reminders
        case dossier(String)
        /// The documents whose info has the value for the field: an author's, a classification's.
        case info(IRInfoField, String)
        /// A document, whose page is shown in place of a list: a favorite's row in the sidebar.
        case document(String)
        case collection
        case tiers
        /// A search's query in a page, which shows the page's paragraph cards whose Text has it
        /// (IRSearch): a favorite's row in the sidebar, and a page searched. The page is never Tiers
        /// or another search, as a search is typed over the page it was made in.
        indirect case search(String, SidebarItem)

        init(_ favorite: IRFavorite) {
            switch favorite {
            case .dossier(let id): self = .dossier(id)
            case .document(let id): self = .document(id)
            case .info(let field, let name): self = .info(field, name)
            case .search(let search): self = .search(search.query, SidebarItem(search.scope))
            }
        }

        init(_ scope: IRSearch.Scope) {
            switch scope {
            case .today: self = .today
            case .recentlyStudied: self = .recentlyStudied
            case .bookmarks: self = .bookmarks
            case .reminders: self = .reminders
            case .collection: self = .collection
            case .favorite(let favorite): self = SidebarItem(favorite)
            }
        }

        /// What a search of it keeps as its page; none for Tiers and a search, which aren't searched.
        var searchScope: IRSearch.Scope? {
            switch self {
            case .today: .today
            case .recentlyStudied: .recentlyStudied
            case .bookmarks: .bookmarks
            case .reminders: .reminders
            case .collection: .collection
            case .dossier, .document, .info: favorite.map { .favorite($0) }
            case .tiers, .search: nil
            }
        }

        /// What Favorites keeps it as; none for the rows at the top, which the sidebar always has.
        var favorite: IRFavorite? {
            switch self {
            case .dossier(let id): .dossier(id)
            case .document(let id): .document(id)
            case .info(let field, let name): .info(field, name)
            case .search(let query, let page): page.searchScope.map { .search(IRSearch(query: query, scope: $0)) }
            case .today, .recentlyStudied, .bookmarks, .reminders, .collection, .tiers: nil
            }
        }

        /// The page a search is in; any other item is a page itself.
        var page: SidebarItem {
            if case .search(_, let page) = self { page } else { self }
        }

        /// The document, for a document's row.
        var document: String? {
            if case .document(let id) = self { id } else { nil }
        }

        /// Its symbol in the sidebar, but a Smart Dossier's (BrowserModel.symbol(of:)): a row's at the top
        /// (SidebarOption.symbol); a dossier's folder; an
        /// author's, a subject's and the like's (IRInfoField.symbol); a document's page of text; and a
        /// search's magnifying glass, the symbol of the search field it was typed in.
        var symbol: String {
            switch self {
            case .dossier: SidebarOption.dossiers.symbol
            case .info(let field, _): field.symbol
            case .document: "text.document"
            case .search: "magnifyingglass"
            case .today, .recentlyStudied, .bookmarks, .reminders, .collection, .tiers: SidebarOption(self)?.symbol ?? ""
            }
        }

        /// What the page lists, which its header says under its title and its list is shown as until
        /// another view is chosen (Junichi, 2026-12-16): the cards studied today, studied last or bookmarked;
        /// the paragraph cards a search finds; or documents. So a Smart Dossier and the search it was made
        /// from, with the same title, are told apart in any view.
        var unit: ListView {
            switch self {
            case .today, .recentlyStudied, .bookmarks: .cards
            case .search, .document: .paragraphs
            case .reminders, .collection, .tiers, .dossier, .info: .documents
            }
        }

        /// What its view is saved under. A search has one of its own, whatever it searches its page for.
        var viewKey: String {
            if case .search = self { "search \(storageKey)" } else { storageKey }
        }

        /// What its sorts are saved under. A search's are its page's: it shows the page's
        /// paragraph cards, as the page shows them.
        var storageKey: String {
            switch self {
            case .today: "today"
            case .recentlyStudied: "recentlyStudied"
            case .bookmarks: "bookmarks"
            case .reminders: "reminders"
            case .dossier(let id): "dossier \(id)"
            case .info(let field, let name): "\(field.rawValue) \(name)"
            case .document(let id): "document \(id)"
            // Collection's sorts are kept under its old name, All Documents.
            case .collection: "allDocuments"
            case .tiers: "tiers"
            case .search(_, let page): page.storageKey
            }
        }

        /// What Show List Statistics shows: Collection's, a dossier's, an author's, a subject's,
        /// a classification's, a website's or a type's documents together; none for the lists of cards,
        /// Tiers and searches, and none for a document, whose page has its own Show Statistics.
        var statisticsSubject: IRStatisticsSubject? {
            switch self {
            case .collection: .collection
            case .dossier(let id): .dossier(id)
            case .info(let field, let name): .info(field, name)
            case .today, .recentlyStudied, .bookmarks, .reminders, .tiers, .document, .search: nil
            }
        }
    }

    /// A row of the sidebar: its item, and whether it is the item's row in Favorites. A dossier in
    /// Favorites has a row in Dossiers too, and only the row chosen is highlighted.
    struct SidebarRow: Hashable {
        let item: SidebarItem
        var inFavorites = false
    }

    /// An item of Settings ▸ Sidebar, which shows or hides it: a row at the top, or a section
    /// with all its rows, as Finder's Settings ▸ Sidebar has one for each of its rows and one
    /// for its Tags section (Recent Tags).
    enum SidebarOption: String {
        case today, recentlyStudied, bookmarks, reminders, collection, tiers
        case favorites, dossiers

        /// The rows at the top, and the sections under them, in the sidebar's order.
        static let rows: [SidebarOption] = [.today, .recentlyStudied, .bookmarks, .reminders, .collection, .tiers]
        static let sections: [SidebarOption] = [.favorites, .dossiers]

        /// The option of a row at the top; none for the rows of the sections.
        init?(_ item: SidebarItem) {
            switch item {
            case .today: self = .today
            case .recentlyStudied: self = .recentlyStudied
            case .bookmarks: self = .bookmarks
            case .reminders: self = .reminders
            case .collection: self = .collection
            case .tiers: self = .tiers
            case .dossier, .info, .document, .search: return nil
            }
        }

        /// The row a row option is for; none for a section.
        var item: SidebarItem? {
            switch self {
            case .today: .today
            case .recentlyStudied: .recentlyStudied
            case .bookmarks: .bookmarks
            case .reminders: .reminders
            case .collection: .collection
            case .tiers: .tiers
            case .favorites, .dossiers: nil
            }
        }

        /// The row's name, or the section's heading.
        var title: String {
            switch self {
            case .today: "Today"
            case .recentlyStudied: "Recently Studied"
            case .bookmarks: "Bookmarks"
            case .reminders: "Reminders"
            case .collection: "Collection"
            case .tiers: "Tiers"
            case .favorites: "Favorites"
            case .dossiers: "Dossiers"
            }
        }

        /// The row's symbol in the sidebar (BrowserView), or the section's in Settings ▸ Sidebar; Today's
        /// there has the day's date on its calendar. Favorites has a star.
        var symbol: String {
            switch self {
            case .today: "calendar"
            case .recentlyStudied: "clock"
            case .bookmarks: "bookmark"
            case .reminders: "bell"
            case .collection: "books.vertical"
            case .tiers: "square.3.layers.3d"
            case .favorites: "star"
            case .dossiers: "folder"
            }
        }

        /// The options kept under a key of the user defaults from one launch to the next
        /// (CollectionModel's collapsedSidebarSections).
        static func saved(_ key: String) -> Set<SidebarOption> {
            Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(SidebarOption.init(rawValue:)))
        }

        static func save(_ options: Set<SidebarOption>, _ key: String) {
            UserDefaults.standard.set(options.map(\.rawValue).sorted(), forKey: key)
        }

        /// What Settings ▸ Sidebar hides. An option no longer there (the sections Authors, Subjects,
        /// Classifications, Websites and Types had) is left out as it is read (saved).
        static var savedHidden: Set<SidebarOption> { saved("hiddenSidebarItems") }

        static func saveHidden(_ hidden: Set<SidebarOption>) { save(hidden, "hiddenSidebarItems") }
    }
}

extension IRInfoField {
    /// What its values are called together: the view of a list that lists them (View ▸ as Authors),
    /// as Music's View ▸ as Artists.
    var plural: String {
        switch self {
        case .author: "Authors"
        case .subject: "Subjects"
        case .classification: "Classifications"
        case .website: "Websites"
        case .type: "Types"
        }
    }

    /// The symbol of one of its values, a favorite's row in the sidebar, and its documents' Statistics:
    /// an author's signature; a subject's closed book; a classification's building with columns, whose
    /// classical columns are new in macOS 27, and macOS 26 has the plainer building of the same name;
    /// a website's globe, as Safari's websites in its Settings have; a type's pencil and ruler.
    var symbol: String {
        switch self {
        case .author: "signature"
        case .subject: "text.book.closed"
        case .classification:
            if #available(macOS 27, *) { "building.classical.columns" } else { "building.columns" }
        case .website: "globe"
        case .type: "pencil.and.ruler"
        }
    }
}

/// The lists' sorts, kept in the app's storage (UserDefaults) from one launch
/// to the next: for each list, its comparators in order, each as its column's
/// customization ID and its direction, since a comparator itself can't be
/// saved. A column not known any longer is left out.
enum SavedSorts {
    struct Sort: Codable {
        let column: String
        let ascending: Bool
    }

    static func load<Row>(_ key: String, _ columns: [String: KeyPathComparator<Row>]) -> [String: [KeyPathComparator<Row>]] {
        guard let data = UserDefaults.standard.data(forKey: key),
            let saved = try? JSONDecoder().decode([String: [Sort]].self, from: data)
        else { return [:] }
        // A list sorted only by a column that is gone (New Card Number) has its default sort again,
        // not the list's own order, which an empty sort means.
        return saved.compactMapValues { sorts in
            let comparators = sorts.compactMap { sort in
                columns[sort.column].map { column in
                    var comparator = column
                    comparator.order = sort.ascending ? .forward : .reverse
                    return comparator
                }
            }
            return comparators.isEmpty && !sorts.isEmpty ? nil : comparators
        }
    }

    static func save<Row>(_ sorts: [String: [KeyPathComparator<Row>]], _ key: String, _ columns: [String: KeyPathComparator<Row>]) {
        let saved = sorts.mapValues { comparators in
            comparators.compactMap { comparator in
                columns.first { $0.value.keyPath == comparator.keyPath }.map {
                    Sort(column: $0.key, ascending: comparator.order == .forward)
                }
            }
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: key)
    }
}

extension Array {
    /// Sorted by the comparators, the first deciding first; elements they
    /// find alike keep their order. No comparators, as it is.
    func stablySorted<Comparator: SortComparator>(using comparators: [Comparator]) -> [Element]
    where Comparator.Compared == Element {
        guard !comparators.isEmpty else { return self }
        return enumerated().sorted { a, b in
            for comparator in comparators {
                let order = comparator.compare(a.element, b.element)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return a.offset < b.offset
        }.map(\.element)
    }
}
