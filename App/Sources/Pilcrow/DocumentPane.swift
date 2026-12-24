import AnkiCore
import SwiftUI

/// The page shown: the list chosen in the sidebar, with its title, and under it its cards, its
/// paragraph cards, its documents, or their authors and the like, as the View menu chooses; a
/// document's cards, under the document's title; or Tiers: its title, as Today has it but with
/// no image, and every document under its Tier.
/// A document's page is opened over a list, and an author's, a classification's, a subject's, a
/// type's or a website's over a list shown as those, and a search's over any page but Tiers,
/// in a navigation stack in the column (NavigationStack), whose back button in the toolbar goes back
/// to the page as it was left: each page has its own list (BrowserModel.lists), so the one under
/// another keeps its table, scrolled where it was.
struct DocumentPane: View {
    @Bindable var browser: BrowserModel
    var focus: FocusState<Bool>.Binding
    let study: (StudySource) -> Void
    /// The browser's toolbar, which the list and a document's page each have.
    let toolbar: BrowserToolbar

    /// Which columns the tables show, in what order and how wide, as the
    /// person arranged them (Control-click a column header), kept from one
    /// launch to the next as Finder keeps its columns: one arrangement each
    /// for the documents, Cards, Paragraphs, the Tiers and a document's Paragraphs, as Music's
    /// lists each have their own columns. (A table writes its columns' widths
    /// as it is laid out, so tables sharing one would take each other's
    /// widths, a table being put away its narrowest.)
    /// TableColumnCustomization, in the app's storage as SwiftUI keeps it.
    @AppStorage("titleColumns") private var titleColumns = TableColumnCustomization<BrowserModel.TitleRow>()
    @AppStorage("cardColumns") private var cardColumns = TableColumnCustomization<BrowserModel.CardRow>()
    @AppStorage("paragraphColumns") private var paragraphColumns = TableColumnCustomization<BrowserModel.CardRow>()
    // Not "tierColumns", the arrangement of Tiers' columns while they were the documents' and Progress,
    // Comprehension and Health showed: it would keep them shown beside the schedule's.
    @AppStorage("tierScheduleColumns") private var tierColumns = TableColumnCustomization<BrowserModel.TitleRow>()
    @AppStorage("pageColumns") private var pageColumns = TableColumnCustomization<BrowserModel.CardRow>()

    var body: some View {
        NavigationStack(path: $browser.path) {
            page(browser.sidebarPage, at: 0)
                .navigationDestination(for: BrowserModel.Page.self) { page($0.item, at: $0.depth) }
        }
    }

    /// A table made anew for another list, a new sort or another view has the keyboard if the
    /// one it replaced had it. SwiftUI still has the middle column focused, in the table that
    /// is gone, so the focus is cleared and given again. Not on opening a page or going back:
    /// the new page's table comes in with the navigation stack's animation, and focus given
    /// before it is there goes to nothing while saying the list has it, so the next click in
    /// the list didn't take the keyboard (macOS 27). A page opened or gone back to takes it
    /// when clicked.
    private func keepFocus() {
        guard focus.wrappedValue else { return }
        focus.wrappedValue = false
        Task { focus.wrappedValue = true }
    }

    /// The sidebar's page, or one opened over it. The sidebar's list stays in place while another row's
    /// is read, with a progress indicator over it, so it keeps keyboard focus and AppKit isn't asked to
    /// rebuild it in the middle of the sidebar's selection change: going from one list to another
    /// changes the rows, not the views. A document's page shows at once what it has, as the Human
    /// Interface Guidelines ask (Loading: show something as soon as possible): its header and image, with
    /// the Study button dimmed, and a progress indicator where its cards will be, until they are read.
    /// The page is a view of its own from the moment it opens, with nothing in it yet or not, as it has the
    /// toolbar (BrowserToolbar): an empty Group is no view, and opening one takes the window's toolbar away,
    /// with the search field and the keyboard in it, until the page has something to show.
    private func page(_ item: BrowserModel.SidebarItem?, at depth: Int) -> some View {
        let list = browser.lists[depth]
        let id = item?.document ?? list?.item?.document
        let document = browser.documents.first { $0.id == id }
        return ZStack {
            if let document {
                documentPage(document, browser.list(of: .document(document.id), at: depth))
            } else if let list, list.tiers != nil {
                tierList(list)
            } else if let list, list.list != nil {
                listPage(list)
            }
            if let error = browser.error {
                ContentUnavailableView(
                    "Couldn’t Read the Documents", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if document == nil, browser.loading, browser.path.count == depth {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(toolbar)
    }

    /// A document's page: its title, and under it its classification and subject (or, while it is
    /// searched, what a search lists, SidebarItem.unit), and the
    /// Study button, in a header at the top of the list, the title after the leeches' mark
    /// if one of its cards is a leech (LeechMark); then its paragraph cards in its order, or what the
    /// View menu chooses, none selected to begin with. The right pane shows the document, at the
    /// paragraph card chosen, or the card chosen as Cards.
    /// Clicking the title deselects the cards. Behind the title is the document's
    /// largest image, if it has one. No Progress, Comprehension or Health is under the title:
    /// the percentages are in its row as Documents, and in Show Statistics.
    private func documentPage(_ document: IRDocument, _ list: BrowserList?) -> some View {
        let page = list?.page ?? browser.listPosition.page ?? .document(document.id)
        return VStack(spacing: 0) {
            ListHeader(
                height: ListHeader.documentHeight, title: browser.name(of: page),
                subtitle: page.document == nil ? [page.unit.name] : [document.subject, document.classification].compactMap(\.self),
                leeches: browser.progress(of: document.id)?.leeches ?? 0, loading: list == nil, imageDocument: document,
                action: { list?.cardSelection = [] },
                study: StudyButton(browser: browser, page: page, study: study))
            .movesFocus(focus)
            if let list {
                table(list)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The list's title across the column, fixed, with what the page lists under it (SidebarItem.unit),
    /// whatever view it is shown in; and under it its rows.
    /// Choosing a title shows the document on the right, and its image behind
    /// the list's title; switching between views changes neither, as Xcode's
    /// navigators leave its editor.
    private func listPage(_ list: BrowserList) -> some View {
        let nameField = titleNameField(list), page = list.page ?? .today
        return VStack(spacing: 0) {
            ListHeader(
                title: browser.name(of: page), nameField: nameField, subtitle: [page.unit.name], imageDocument: list.document,
                study: StudyButton(browser: browser, page: page, study: study))
            .movesFocus(focus, unless: nameField != nil)
            table(list)
        }
    }

    /// A page's cards, its paragraph cards, its documents, or their authors, subjects, classifications,
    /// websites or types, as the View menu chooses (as Cards … as Types).
    private func table(_ list: BrowserList) -> some View {
        let view = list.view
        return Group {
            if view == .cards || view == .paragraphs {
                cardTable(list).id([view, list.tableID] as [AnyHashable])
            } else if let field = view.field {
                // A table of its own for each view, as as Documents and as Paragraphs have, so a switch
                // between two of them makes a new one too, which the row chosen is revealed in.
                infoTable(field, list).id(field)
            } else {
                titleTable(list)
            }
        }
        // A row Pilcrow chose comes into sight, the list scrolled only as far as it takes, as scrollTo
        // does with no anchor (BrowserList.rowToReveal). Around the tables, as a switch of view makes
        // a new one: the reader stays, and the new table is in it when the row is revealed.
        .scrollsToRevealedRow(list.rowToReveal)
        .overlay {
            // Over where the rows would be, as Music's search shows No Results.
            if list.findsNothing { ContentUnavailableView.search(text: list.position.query) }
        }
        // A column header clicked (BrowserList.titleSort).
        .onChange(of: list.titleSort) { list.sortRows() }
        .onChange(of: list.infoSort) { list.sortRows() }
        .onChange(of: list.cardSort) { list.cardSortChanged() }
        .onChange(of: list.tableID) { keepFocus() }
        .onChange(of: list.view) { keepFocus() }
    }

    /// The dossier's name in a field in its title, while it is typed there (DossierNaming).
    private func titleNameField(_ list: BrowserList) -> DossierNameField? {
        guard case .dossier(let id) = list.item, browser.namingDossier == .init(id: id, inSidebar: false),
            let dossier = browser.dossiers.first(where: { $0.id == id })
        else { return nil }
        return DossierNameField(browser: browser, dossier: dossier) { focus.wrappedValue = true }
    }

    /// Tiers: when each Tier's new cards come. Its title, as a list's, with
    /// no image or Study button, and no taller than the title, as the chart
    /// takes the room an image would. Under it the chart (TierChart), and
    /// under that every document, in a section for its Tier, Tier 1's first,
    /// as Finder's View ▸ Use Groups lists a folder's items under their kinds;
    /// a Tier with no documents has its section too, as it is a pace a
    /// document can be given. The documents are shown on the right in that
    /// order, as a list's documents are.
    /// The chart has its whole height where the window has it, and scrolls
    /// where it hasn't; the documents have the rest, never less than a few
    /// rows. They are one column of views, not the panes of a split view: a
    /// VSplitView here, in the navigation stack of a split view's column,
    /// never settles its panes' sizes with the window once the column is
    /// narrowed (macOS 27), and AppKit ends the app.
    private func tierList(_ list: BrowserList) -> some View {
        VStack(spacing: 0) {
            ListHeader(
                height: 0, title: browser.name(of: .tiers), subtitle: [BrowserModel.SidebarItem.tiers.unit.name],
                imageDocument: nil, study: nil)
                .movesFocus(focus)
            if let schedule = list.tierSchedule {
                TierChart(
                    schedule: schedule,
                    titles: Dictionary(browser.documents.map { ($0.id, $0.title) }) { first, _ in first },
                    dailyNewCards: browser.dailyNewCards, selection: list.titleSelection,
                    insets: EdgeInsets(
                        top: 0, leading: ListHeader.insets.leading, bottom: 4, trailing: ListHeader.insets.trailing))
                // The chart takes the room first (View.layoutPriority); the documents get the rest.
                .layoutPriority(1)
            }
            tierTable(list)
                .frame(minHeight: 140)
                .scrollsToRevealedRow(list.rowToReveal)
        }
    }

    /// A Tier's new cards a day.
    private func dailyNewCards(_ tier: Int) -> Int {
        browser.dailyNewCards.indices.contains(tier) ? browser.dailyNewCards[tier] : 0
    }

    /// The list's documents, a row each, with their columns: Title, then those
    /// the Tiers share (TitleRow.columns), as Finder lists files with their Name,
    /// Date Modified, Size and Kind. Clicking a column header sorts by it, and
    /// again the other way (Lists and tables); Control-clicking the headers
    /// shows or hides columns (Title stays, as Finder's Name does), and they can
    /// be dragged into another order and resized. Title and the percentages show
    /// to begin with. A title with a leech among its
    /// document's cards comes after the leeches' mark (LeechMark). A row can be
    /// dragged to a dossier, and double-clicked to open its page
    /// (opensDocuments).
    private func titleTable(_ list: BrowserList) -> some View {
        Table(
            of: BrowserModel.TitleRow.self, selection: Bindable(list).titleSelection, sortOrder: Bindable(list).titleSort,
            columnCustomization: $titleColumns
        ) {
            TableColumn("Title", value: \.text, comparator: .localizedStandard) { row in
                HStack(spacing: LeechMark.spacing) {
                    LeechMark(leeches: row.leeches)
                    cell(row.text).help(row.text)
                }
            }
            .width(min: 120, ideal: 300)
            .customizationID("text")
            .disabledCustomizationBehavior(.visibility)
            TableColumnForEach(BrowserModel.TitleRow.columns) { column in
                TableColumn(column.title, sortUsing: column.comparator) { row in documentCell(column, row) }
                    .width(min: column.width.min, ideal: column.width.ideal, max: column.width.max)
                    .customizationID(column.id)
                    .defaultVisibility(column.shown ? .visible : .hidden)
            }
        } rows: {
            titleRows(list.titleRows)
        }
        .focused(focus)
        .opensDocuments(of: list, browser)
    }

    /// The list as authors, subjects, classifications, websites or types: their names, as Music shows a
    /// playlist as Artists, sorted as the list's documents are. One is chosen at a time, the first to
    /// begin with, and the right pane shows its documents, as Music shows the chosen artist's songs.
    /// Double-clicking one, or Return, opens its page over the list, as a title opens its document's:
    /// its list as its row in Favorites shows it, as Finder opens a folder from a list in its own view.
    /// Control-clicking one, or one of several selected, has Add to Favorites for them (FavoriteButton), and
    /// they can be dragged there.
    private func infoTable(_ field: IRInfoField, _ list: BrowserList) -> some View {
        Table(
            of: BrowserModel.InfoRow.self, selection: Bindable(list).infoSelection, sortOrder: Bindable(list).infoSort
        ) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { row in
                Text(row.name)
                    .lineLimit(1)
                    .movesFocus(focus)
            }
            .customizationID("name")
        } rows: {
            ForEach(list.infoRows) { row in
                TableRow(row).draggable(PageDrag(page: .info(field, row.name)))
            }
        }
        .focused(focus)
        // Add to Favorites, for the one Control-clicked or those selected, in the list's order.
        .contextMenu(forSelectionType: String.self) { names in
            let ordered = list.infoRows.map(\.name).filter(names.contains)
            if browser.showsFavorites, !ordered.isEmpty {
                FavoriteButton(browser: browser, items: ordered.map { .info(field, $0) })
            }
        } primaryAction: { names in
            if let name = names.first { browser.open(.info(field, name)) }
        }
    }

    /// Documents' rows, which can be dragged to a dossier and to Favorites.
    private func titleRows(_ rows: [BrowserModel.TitleRow]) -> some TableRowContent<BrowserModel.TitleRow> {
        ForEach(rows) { row in
            TableRow(row).draggable(PageDrag(page: .document(row.document.id)))
        }
    }

    /// Each Tier's documents, in the Tier's own order, with when their new
    /// cards come: Title, after its color in the chart if it is one of the
    /// three documents of its Tier there that have one; New Cards, its cards not yet studied (none for a document whose
    /// cards have all been); Starts and Finishes, the dates its first and
    /// last come on, if new cards are studied every day. Each Tier's heading has its new cards a day on the other
    /// side. The list's documents' other columns can be shown too
    /// (TitleRow.columns), hidden to begin with. Its headers don't sort,
    /// a table with no sort order (Table's initializers without sortOrder,
    /// whose columns have no sort comparator, TableColumn's initializers
    /// without a value), and its columns are arranged as the documents' are, with an
    /// arrangement of their own.
    private func tierTable(_ list: BrowserList) -> some View {
        let schedule = list.tierSchedule
        return Table(
            of: BrowserModel.TitleRow.self, selection: Bindable(list).titleSelection,
            columnCustomization: $tierColumns
        ) {
            TableColumn("Title") { row in
                HStack(spacing: 6) {
                    if let place = schedule?.places[row.id], place < TierMark.colors.count,
                       let first = schedule?.spans[row.id]?.first, first < TierChart.days {
                        TierMarkSymbol(color: TierMark.color(place))
                    } else {
                        Color.clear.frame(width: 8, height: 8)
                    }
                    LeechMark(leeches: row.leeches)
                    cell(row.text).help(row.text)
                }
            }
            .width(min: 120, ideal: 300)
            .customizationID("text")
            .disabledCustomizationBehavior(.visibility)
            TableColumn("New Cards") { row in
                let count = schedule?.spans[row.id]?.newCards ?? 0
                cell(count == 0 ? "None" : count.formatted(), numeric: true)
                    .foregroundStyle(count == 0 ? .secondary : .primary)
            }
            .width(min: 50, ideal: 72, max: 120)
            .customizationID("newCards")
            TableColumn("Starts") { row in cell(schedule?.spans[row.id]?.first.map { schedule?.name(ofDay: $0) ?? "" } ?? "") }
                .width(min: 60, ideal: 100, max: 160)
                .customizationID("starts")
            TableColumn("Finishes") { row in cell(schedule?.spans[row.id]?.last.map { schedule?.name(ofDay: $0) ?? "" } ?? "") }
                .width(min: 60, ideal: 100, max: 160)
                .customizationID("finishes")
            // The documents' other columns, hidden to begin with, with no sort.
            TableColumnForEach(BrowserModel.TitleRow.columns) { column in
                TableColumn(column.title) { row in documentCell(column, row) }
                    .width(min: column.width.min, ideal: column.width.ideal, max: column.width.max)
                    .customizationID(column.id)
                    .defaultVisibility(.hidden)
            }
        } rows: {
            ForEach(Array(list.tierRows.enumerated()), id: \.offset) { tier, rows in
                Section {
                    titleRows(rows)
                } header: {
                    HStack {
                        Text(IRDecks.tierNames[tier])
                        Spacer()
                        Text(plural(dailyNewCards(tier), "new card") + " a day")
                            .fontWeight(.regular)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .focused(focus)
        .opensDocuments(of: list, browser)
    }

    /// Cards (as Cards) or paragraph cards (as Paragraphs), a row each,
    /// with their columns: the bookmark (a filled
    /// bookmark on the paragraph card itself, a half-filled one on a card made
    /// from its paragraph only, as Monokakido's Dictionaries tells an entry
    /// bookmarked from one with a bookmarked example; none for neither), the paragraph number (the paragraph
    /// card's number in its document, as the document's page numbers them), Text
    /// (its first line, after the leeches' mark if one of its cards is a leech, LeechMark),
    /// Kind (of cards alone), Due Date, Last Studied and Date Created; sorted and arranged as the
    /// documents are (titleTable). The bookmark, the paragraph number and Text show to begin with, and
    /// of cards, Kind and Due Date. The bookmark's column is
    /// first and has the symbol for its heading, as Mail's flag column has
    /// the flag, and the paragraph number's has the pilcrow (¶); sorted, the paragraph cards bookmarked themselves come first.
    /// The bookmark's column is as wide as the symbol, and the paragraph
    /// number's as a four-digit number.
    /// Columns of numbers and dates have a largest width, so the Text column
    /// takes the room the table has over, as Finder's Name does; and every
    /// other column is at least as wide as its heading (11-point text, with room
    /// for the sort indicator), as a table made narrow and widened again
    /// leaves its columns at their least.
    private func cardTable(_ list: BrowserList) -> some View {
        let view = list.view, rows = list.cardRows
        let columns = view == .cards ? $cardColumns : list.item?.document == nil ? $paragraphColumns : $pageColumns
        return Table(
            rows.rows, selection: Bindable(list).cardSelection, sortOrder: Bindable(list).cardSort,
            columnCustomization: columns
        ) {
            TableColumn(Text(Image(systemName: "bookmark")).accessibilityLabel("Bookmark"), value: \.bookmark) { row in
                BookmarkMark(state: row.bookmark)
                    .movesFocus(focus, alignment: .center)
            }
            // As wide as the symbol, 14 points at the rows' size (measured on macOS 27), and not resized: a
            // fixed width (width(_:)), which a width saved before is kept within too.
            .width(14)
            .customizationID("bookmark")
            // As wide as a four-digit number, "1,067", 36.2 points in the rows' digits of one width (measured on
            // macOS 27), and widened for more. A cell is as wide as its column; the table's spacing between columns
            // is outside it. The ID isn't "number", the one the column had while it was 50 points at least, so that
            // width, saved with the columns, is left behind.
            TableColumn(Text("¶").accessibilityLabel("Paragraph Number"), value: \.numberValue) { row in
                cell(row.number?.formatted() ?? "", numeric: true, dimmed: row.card.isBuried)
            }
            .width(min: 37, ideal: 37, max: 80)
            .customizationID("paragraphNumber")
            TableColumn("Text", value: \.text, comparator: .localizedStandard) { row in
                HStack(spacing: LeechMark.spacing) {
                    if view == .cards { LeechMark(ofCard: row.leeches > 0) } else { LeechMark(leeches: row.leeches) }
                    cell(row.text, dimmed: row.card.isBuried)
                }
            }
            .width(min: 120, ideal: 300)
            .customizationID("text")
            .disabledCustomizationBehavior(.visibility)
            if view == .cards {
                TableColumn("Kind", value: \.kind, comparator: .localizedStandard) { row in
                    cell(row.kind, dimmed: row.card.isBuried)
                }
                .width(min: 50, ideal: 76, max: 140)
                .customizationID("kind")
            }
            TableColumn("Due Date", value: \.due) { row in
                cell(row.card.due?.formatted(date: .abbreviated, time: .omitted) ?? "", dimmed: row.card.isBuried)
            }
            .width(min: 86, ideal: 110, max: 140)
            .customizationID("due")
            .defaultVisibility(view == .cards ? .visible : .hidden)
            // When its cards were last studied, as Music's Last Played; Recently Studied's are sorted by it,
            // the most recent first, to begin with.
            TableColumn("Last Studied", value: \.lastStudiedValue) { row in
                cell(row.lastStudied?.formatted(date: .abbreviated, time: .shortened) ?? "", dimmed: row.card.isBuried)
            }
            .width(min: 94, ideal: 160, max: 200)
            .customizationID("lastStudied")
            .defaultVisibility(.hidden)
            // When the card was made: import makes a document's paragraph cards in their order, so every
            // list's but Recently Studied's are sorted by it to begin with.
            TableColumn("Date Created", value: \.created) { row in
                cell(row.created.formatted(date: .abbreviated, time: .shortened), dimmed: row.card.isBuried)
            }
            .width(min: 94, ideal: 160, max: 200)
            .customizationID("created")
            .defaultVisibility(.hidden)
        }
        .focused(focus)
        // Study ▸ Study Card or Study Paragraph, as Study, for the row's cards; Study ▸ Bookmark Card; then its
        // document's items, as the menu bar has them while the row is selected. Control-clicking one of several
        // selected has Bookmark Cards and the items for their documents, as for titles (opensDocuments), and no
        // Study: one row is studied at a time (BrowserModel.studySource(_:)). Double-clicking a card, or Return on
        // it, studies it, as double-clicking a song in Music plays it: the table's primary action
        // (contextMenu(forSelectionType:menu:primaryAction:)).
        .contextMenu(forSelectionType: String.self) { ids in
            let chosen = rows.chosen(ids)
            if !chosen.isEmpty {
                // Left out with nothing to study (its cards all buried or suspended), where the menu bar dims it.
                if chosen.count == 1, chosen[0].isStudiable {
                    Button("Study") { studyRow(chosen[0]) }
                }
                let bookmark = BookmarkCommand(browser: browser, cards: chosen.map(\.card))
                Button(bookmark.title) { bookmark.toggle() }
                Divider()
                DocumentMenuItems(browser: browser, documentIDs: BrowserModel.documentIDs(of: chosen))
            }
        } primaryAction: { ids in
            let chosen = rows.chosen(ids)
            if chosen.count == 1 { studyRow(chosen[0]) }
        }
    }

    /// Studies the card, or the paragraph card and its cards, in the study window, which
    /// opens, or leaves the card it shows for them (CollectionModel.study).
    private func studyRow(_ row: BrowserModel.CardRow) {
        Task { if let source = await browser.studySource(row) { study(source) } }
    }

    /// A cell of a column the list's documents and the Tiers share.
    @ViewBuilder
    private func documentCell(_ column: BrowserModel.TitleRow.Column, _ row: BrowserModel.TitleRow) -> some View {
        let text = column.text(row)
        if column.whole {
            cell(text).help(text)
        } else {
            cell(text, numeric: column.numeric)
        }
    }

    /// A cell's text, on one line; numbers at the trailing edge, as Finder's
    /// Size and Music's track numbers are, in digits of one width. A buried card's
    /// row is dimmed, as Music dims a song it can't play now and Finder a file it is still
    /// copying: there, but not to be used yet. No mark, as nothing is to be done about it.
    private func cell(_ text: String, numeric: Bool = false, dimmed: Bool = false) -> some View {
        Text(text)
            .foregroundStyle(dimmed ? .secondary : .primary)
            .lineLimit(1)
            .monospacedDigit()
            .movesFocus(focus, alignment: numeric ? .trailing : .leading)
    }
}

private extension View {
    /// Scrolls the tables inside to the row, each time it is revealed anew.
    func scrollsToRevealedRow(_ row: BrowserList.RowToReveal?) -> some View {
        ScrollViewReader { proxy in
            // A table made for a new view is scrolled while it is a few rows high, and once it has its
            // height the row is near its top, not at its bottom edge as Finder's is. A bare SwiftUI app does
            // the same from a menu command, scrolling at once, after the update or once the table appears
            // (macOS 27, 2026-12-04); the row is in sight, which is what matters.
            onChange(of: row) {
                if let row { proxy.scrollTo(row.id) }
            }
        }
    }

    /// A click on a list's row moves the keyboard to that list, as in Mail.
    /// SwiftUI's table selects the row but leaves focus where it was when the
    /// document or card on the right (a web view) has it; the tap runs
    /// alongside the table's own selection (simultaneousGesture(_:including:)).
    /// None while a field in it is typed in, which a click would take the keyboard from.
    func movesFocus(
        _ focus: FocusState<Bool>.Binding, alignment: Alignment = .leading, unless typing: Bool = false
    ) -> some View {
        frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(.rect)
            .simultaneousGesture(
                TapGesture().onEnded { focus.wrappedValue = true }, including: typing ? .subviews : .all)
    }

    /// Double-clicking a title in the list, or Return on it, opens its
    /// document's page, as double-clicking an album in Music opens it: the
    /// list's primary action (contextMenu(forSelectionType:menu:primaryAction:));
    /// with several selected, the first of them in the list's order.
    /// Control-clicking a title has its document's items (DocumentMenuItems),
    /// as Control-clicking a song in Music has Get Info; Control-clicking one
    /// of several titles selected has the items for them all. The list's
    /// order, as `ids` is a set.
    func opensDocuments(of list: BrowserList, _ browser: BrowserModel) -> some View {
        contextMenu(forSelectionType: String.self) { ids in
            let ordered = list.documents.map(\.id).filter(ids.contains)
            if !ordered.isEmpty { DocumentMenuItems(browser: browser, documentIDs: ordered) }
        } primaryAction: { ids in
            if let id = list.documents.map(\.id).first(where: ids.contains) { browser.open(.document(id)) }
        }
    }
}

/// A paragraph card's bookmark, as Monokakido's Dictionaries shows an entry's
/// three states: filled, the paragraph card itself is bookmarked; filled in
/// its lower half, a card made from its paragraph is, not the paragraph card;
/// nothing, neither. SF Symbols has no half-filled bookmark, so the lower half
/// of `bookmark.fill` is laid over `bookmark`: the two have the same outline.
private struct BookmarkMark: View {
    let state: IRBookmarkState

    var body: some View {
        switch state {
        case .itself:
            Image(systemName: "bookmark.fill")
                .help("Bookmarked")
                .accessibilityLabel("Bookmarked")
        case .madeCard:
            Image(systemName: "bookmark")
                .overlay {
                    Image(systemName: "bookmark.fill")
                        .mask {
                            GeometryReader { geometry in
                                Color.black
                                    .frame(height: geometry.size.height * Self.filled)
                                    .frame(maxHeight: .infinity, alignment: .bottom)
                            }
                        }
                }
                .help("A card made from it is bookmarked")
                .accessibilityLabel("A card made from it is bookmarked")
        case .none:
            Color.clear
        }
    }

    /// How much of the bookmark's height is filled, from the bottom: as in Dictionaries.
    private static let filled = 0.55
}

/// The mark before a document's title, a paragraph card's text or a card that has a leech: a
/// card that has lapsed three times, which is suspended and no longer comes up for study, so
/// that people can find it and postpone its document or rewrite it. An exclamation mark in a
/// filled circle, in gray, as Music has before a song whose file it can't find and so can't
/// play (Music User Guide, Symbols used in Music: "The song can't be located"); before the
/// name, where Mail has an unread message's dot and Reminders a reminder's priority. A tooltip
/// says how many leeches there are; nothing is there for none, so the names without it start
/// at the column's edge, as Reminders' titles without a priority do.
struct LeechMark: View {
    /// A document's leeches, or those among a paragraph card's cards.
    var leeches = 0
    /// The mark is on a card that is a leech itself.
    var ofCard = false

    /// Between the mark and the name after it.
    static let spacing: CGFloat = 4

    var body: some View {
        if ofCard || leeches > 0 {
            let label = ofCard ? "Leech" : plural(leeches, "leech", "leeches")
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.secondary)
                .help(label)
                .accessibilityLabel(label)
        }
    }
}
