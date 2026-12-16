import AnkiCore
import CGtk
import Foundation

/// The browser's middle column (BrowserView's DocumentPane): the list's header with its Study button,
/// and its cards, paragraph cards, documents, or authors and the like (as the View menu chooses); Tiers with
/// their chart; or a document's page. A web page draws it (BrowserPageHTML) from what this sends it,
/// and tells this what is clicked, chosen and typed.
@MainActor
final class BrowserPage {
    let web = WebView()
    private var browser: BrowserModel!
    private var model: CollectionModel { App.shared.collection }
    private var shownStructure = ""
    private var shownSelection = ""
    private var shownReveal: BrowserModel.RowToReveal?
    private var kind = Kind.none

    /// What the middle column shows. A list as Cards and as Paragraphs each keep their own columns, as
    /// the Mac's do (BrowserView's cardColumns and paragraphColumns).
    enum Kind: String {
        case none, titles, info, cards, paragraphs, page, tiers
    }

    func focus() { gtk_widget_grab_focus(web.widget) }

    func start(_ browser: BrowserModel) {
        self.browser = browser
        web.addMessageHandler("browser") { [weak self] body in self?.handle(body) }
        // The page loads once (about:blank); nothing navigates it away after that.
        web.decideNavigation = { url, _ in url.scheme == "about" && !self.web.loaded }
        web.load(html: BrowserPageHTML.page, baseURL: nil)
        Task { [weak self] in
            try? await self?.web.waitForLoad()
            guard let self else { return }
            observe { [weak self] in self?.sendStructure() }
            observe { [weak self] in self?.sendSelection() }
            observe { [weak self] in self?.sendReveal() }
        }
    }

    // MARK: What the page shows

    private func currentKind() -> Kind {
        guard let browser else { return .none }
        if browser.pageDocumentID != nil { return browser.pageContents == nil ? .none : .page }
        // Another search of the list keeps the list searched before until the new one is shown
        // (BrowserModel.loading).
        guard browser.listedPosition.isPlace(of: browser.listPosition) else { return .none }
        if browser.list != nil {
            switch browser.listView {
            case .cards: return .cards
            case .paragraphs: return .paragraphs
            case .documents: return .titles
            default: return .info
            }
        }
        return browser.tiers != nil ? .tiers : .none
    }

    private func sendStructure() {
        guard let browser else { return }
        let kind = currentKind()
        var state: [String: Any] = ["kind": kind.rawValue, "back": !browser.path.isEmpty]
        if let error = browser.error {
            state["error"] = ["title": "Couldn’t Read the Documents", "text": error]
        }
        state["loading"] = browser.pageDocumentID != nil ? browser.pageContents == nil : browser.loading
        // The header: a document's title, with its subject and classification, or the list's with what the
        // page lists under it (SidebarItem.unit), whatever view it is shown in.
        if let id = browser.pageDocumentID {
            if let document = browser.pageDocument {
                let page = browser.shownDocumentPage ?? .document(id)
                state["header"] = header(
                    browser.pageTitle,
                    subtitle: page.document == nil
                        ? [page.unit.name] : [document.subject, document.classification].compactMap(\.self),
                    leeches: browser.pageLeeches,
                    study: browser.pageContents == nil ? nil : browser.studyTarget(of: browser.shownDocumentPage ?? .document(id)),
                    clickable: true)
            }
        } else if browser.listedPosition.isPlace(of: browser.listPosition), browser.list != nil || browser.tiers != nil {
            let unit = (browser.listed == .tiers ? .tiers : browser.listedPage ?? .today).unit
            state["header"] = header(
                browser.listTitle, subtitle: [unit.name], leeches: 0,
                study: browser.list != nil ? browser.studyTarget(of: browser.listedPage ?? .today) : nil, clickable: false)
        }
        state["table"] = table(kind)
        // A search with nothing found says so over where the rows would be, as an Adwaita status page.
        if kind == .page ? browser.pageFindsNothing : kind != .none && browser.listFindsNothing {
            state["noResults"] = true
        }
        if kind == .tiers, let schedule = browser.tierSchedule {
            state["chart"] = TierChartData.make(
                schedule, titles: Dictionary(browser.documents.map { ($0.id, $0.title) }) { first, _ in first },
                dailyNewCards: browser.dailyNewCards)
        }
        let json = Self.json(state)
        self.kind = kind
        guard json != shownStructure else { return }
        shownStructure = json
        shownSelection = ""
        web.run("app.update(\(json))")
        sendSelection()
    }

    private func header(
        _ title: String, subtitle: [String], leeches: Int, study: BrowserModel.StudyTarget?, clickable: Bool
    ) -> [String: Any] {
        var header: [String: Any] = ["title": title, "subtitle": subtitle, "leeches": leeches, "clickable": clickable]
        if let study {
            let choices = BrowserModel.studyChoices(for: study)
            let choice = browser.studyChoice(for: study)
            header["study"] = [
                "choice": "\(choice)", "title": choice.title,
                "choices": choices.map { ["id": "\($0)", "title": $0.title, "enabled": browser.canStudy($0)] },
                "enabled": browser.canStudy(choice),
            ]
        }
        return header
    }

    private func table(_ kind: Kind) -> [String: Any]? {
        let shown = UserDefaults.standard.stringArray(forKey: "linuxColumns.\(kind.rawValue)")
        switch kind {
        case .none:
            return nil
        case .titles:
            let columns = [Self.column("text", "Title", width: 300, flexible: true, always: true)]
                + BrowserModel.TitleRow.columns.map { Self.column($0) }
            return [
                "kind": kind.rawValue, "key": "titles \(browser.listed?.storageKey ?? "")", "multiple": true,
                "columns": columns, "shown": shown ?? ["text"] + BrowserModel.TitleRow.columns.filter(\.shown).map(\.id),
                "sort": Self.sort(browser.titleSort, BrowserModel.TitleRow.sortColumns),
                "rows": browser.titleRows.map(Self.titleRow),
            ]
        case .info:
            return [
                "kind": kind.rawValue, "key": "info \(browser.listed?.storageKey ?? "") \(browser.listView.rawValue)", "multiple": false,
                "columns": [Self.column("name", "Name", width: 300, flexible: true, always: true)], "shown": ["name"],
                "sort": Self.sort(browser.infoSort, BrowserModel.InfoRow.sortColumns),
                "rows": browser.infoRows.map { ["id": $0.id, "c": [$0.name]] },
            ]
        case .cards, .paragraphs, .page:
            let rows = kind == .page ? browser.pageRows : browser.cardRows
            let key = kind == .page ? "page \(browser.pageDocumentID ?? "") \(browser.pageTableID)"
                : "\(kind.rawValue) \(browser.listed?.storageKey ?? "") \(browser.cardTableID)"
            let cards = kind == .cards
            return [
                "kind": kind.rawValue, "key": key, "multiple": true,
                "columns": cards ? Self.cardColumns : Self.paragraphColumns,
                "shown": shown ?? (cards ? ["bookmark", "paragraphNumber", "text", "kind", "due"] : ["bookmark", "paragraphNumber", "text"]),
                "sort": Self.sort(rows.sort, BrowserModel.CardRow.sortColumns),
                "rows": rows.rows.map { Self.cardRow($0, card: cards) },
            ]
        case .tiers:
            let schedule = browser.tierSchedule
            let columns = [
                Self.column("text", "Title", width: 300, flexible: true, always: true),
                Self.column("newCards", "New Cards", width: 72, numeric: true),
                Self.column("starts", "Starts", width: 100), Self.column("finishes", "Finishes", width: 100),
            ] + BrowserModel.TitleRow.columns.map { Self.column($0) }
            let sections = browser.tierRows.enumerated().map { tier, rows -> [String: Any] in
                let daily = browser.dailyNewCards.indices.contains(tier) ? browser.dailyNewCards[tier] : 0
                return [
                    "title": IRDecks.tierNames.indices.contains(tier) ? IRDecks.tierNames[tier] : "",
                    "detail": plural(daily, "new card") + " a day",
                    "rows": rows.map { Self.tierRow($0, schedule: schedule) },
                ]
            }
            return [
                "kind": kind.rawValue, "key": "tiers", "multiple": true, "columns": columns,
                "shown": shown ?? ["text", "newCards", "starts", "finishes"], "sort": NSNull(), "sections": sections,
            ]
        }
    }

    private static func tierRow(_ row: BrowserModel.TitleRow, schedule: IRTierSchedule?) -> [String: Any] {
        var cells = titleRow(row)
        let span = schedule?.spans[row.id]
        let count: Int = span?.newCards ?? 0
        let titleCells: [String] = cells["c"] as? [String] ?? []
        let starts: String = span?.first.map { schedule?.name(ofDay: $0) ?? "" } ?? ""
        let finishes: String = span?.last.map { schedule?.name(ofDay: $0) ?? "" } ?? ""
        let head: [String] = [titleCells.first ?? row.text, count == 0 ? "None" : count.formatted(), starts, finishes]
        cells["c"] = head + Array(titleCells.dropFirst())
        if let place = schedule?.places[row.id], place < TierChartData.colors,
           let first = span?.first, first < TierChartData.days {
            cells["mark"] = place
        }
        if count == 0 { cells["dimCells"] = [1] }
        return cells
    }

    private static func column(
        _ id: String, _ title: String, width: Double, numeric: Bool = false, flexible: Bool = false,
        always: Bool = false, sortable: Bool = true, whole: Bool = false
    ) -> [String: Any] {
        ["id": id, "title": title, "width": width, "numeric": numeric, "flexible": flexible, "always": always,
         "sortable": sortable, "whole": whole]
    }

    private static func column(_ column: BrowserModel.TitleRow.Column) -> [String: Any] {
        Self.column(column.id, column.title, width: Double(column.width.ideal), numeric: column.numeric, whole: column.whole)
    }

    private static let paragraphColumns: [[String: Any]] = [
        column("bookmark", "", width: 22),
        column("paragraphNumber", "¶", width: 44, numeric: true),
        column("text", "Text", width: 300, flexible: true, always: true),
        column("due", "Due Date", width: 110),
        column("lastStudied", "Last Studied", width: 160),
        column("created", "Date Created", width: 160),
    ]

    /// As Cards: the paragraph cards' columns, with Kind after Text (BrowserView's cardTable).
    private static let cardColumns: [[String: Any]] = Array(paragraphColumns.prefix(3))
        + [column("kind", "Kind", width: 120)] + paragraphColumns.dropFirst(3)

    private static func titleRow(_ row: BrowserModel.TitleRow) -> [String: Any] {
        ["id": row.id, "c": [row.text] + BrowserModel.TitleRow.columns.map { $0.text(row) }, "l": row.leeches]
    }

    /// A row of cards or paragraph cards. As Cards the leeches' mark is on a card that is a leech itself
    /// (BrowserView's LeechMark(ofCard:)), and Kind is after Text.
    private static func cardRow(_ row: BrowserModel.CardRow, card: Bool) -> [String: Any] {
        let bookmark = switch row.bookmark {
        case .itself: "itself"
        case .madeCard: "madeCard"
        default: ""
        }
        let cells = [bookmark, row.number?.formatted() ?? "", row.text] + (card ? [row.kind] : []) + [
            row.card.due?.formatted(date: .abbreviated, time: .omitted) ?? "",
            row.lastStudied?.formatted(date: .abbreviated, time: .shortened) ?? "",
            row.created.formatted(date: .abbreviated, time: .shortened),
        ]
        var cellsRow: [String: Any] = ["id": row.id, "l": card ? (row.leeches > 0 ? 1 : 0) : row.leeches, "dim": row.card.isBuried, "c": cells]
        if card { cellsRow["lt"] = "Leech" }
        return cellsRow
    }

    /// The column the rows are sorted by first, and which way; none for an order no column header made.
    private static func sort<Row>(_ sort: [KeyPathComparator<Row>], _ columns: [String: KeyPathComparator<Row>]) -> Any {
        guard let first = sort.first, let id = columns.first(where: { $0.value.keyPath == first.keyPath })?.key else { return NSNull() }
        return ["column": id, "ascending": first.order == .forward]
    }

    private func selection() -> [String] {
        guard let browser else { return [] }
        switch kind {
        case .none: return []
        case .titles, .tiers: return Array(browser.titleSelection)
        case .info: return browser.infoSelection.map { [$0] } ?? []
        case .cards, .paragraphs: return Array(browser.listCardSelection)
        case .page: return Array(browser.pageSelection)
        }
    }

    private func sendSelection() {
        _ = currentKind()
        let json = Self.json(selection().sorted())
        guard json != shownSelection else { return }
        shownSelection = json
        web.run("app.select(\(json))")
    }

    private func sendReveal() {
        guard let reveal = browser?.rowToReveal, reveal != shownReveal else { return }
        shownReveal = reveal
        web.run("app.reveal(\(Self.json(reveal.id)))")
    }

    static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: What the page tells

    private func handle(_ body: String) {
        guard let browser, let message = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
            let type = message["type"] as? String
        else { return }
        let ids = message["ids"] as? [String] ?? []
        switch type {
        case "select":
            setSelection(ids)
        case "primary":
            primary(ids)
        case "menu":
            let x = message["x"] as? Double ?? 0, y = message["y"] as? Double ?? 0
            menu(ids, x, y)
        case "sort":
            if let column = message["column"] as? String { sort(by: column) }
        case "columns":
            if let shown = message["shown"] as? [String], let table = message["table"] as? String {
                UserDefaults.standard.set(shown, forKey: "linuxColumns.\(table)")
                sendStructure()
            }
        case "study":
            guard let value = message["choice"] as? String,
                let choice = BrowserModel.StudyChoice.allCases.first(where: { "\($0)" == value }),
                browser.canStudy(choice), let source = browser.choose(choice)
            else { return }
            Commands.study(source)
        case "back":
            if !browser.path.isEmpty { browser.path.removeLast() }
        case "title":
            browser.pageSelection = []
        case "focus":
            // The page's focus can be reported after another window (a study window the page's Study
            // button opened) has become the active one; it is the browser's only while its window is.
            if gtk_window_is_active(pl_window(BrowserWindow.shared.window)) != 0 { Focus.shared.window = .browser }
        default:
            break
        }
    }

    private func setSelection(_ ids: [String]) {
        switch kind {
        case .none: break
        case .titles, .tiers: browser.titleSelection = Set(ids)
        case .info: if let id = ids.first { browser.infoSelection = id }
        case .cards, .paragraphs: browser.listCardSelection = Set(ids)
        case .page: browser.pageSelection = Set(ids)
        }
        // The page keeps what the model chose, which may be less than was clicked.
        shownSelection = ""
        sendSelection()
    }

    /// Double-click or Return: a document opens its page; an author or the like, its list; a card or a
    /// paragraph card is studied (BrowserView's primary actions).
    private func primary(_ ids: [String]) {
        switch kind {
        case .titles, .tiers:
            if let id = browser.listDocuments.map(\.id).first(where: ids.contains) { browser.open(documentID: id) }
        case .info:
            if let name = ids.first, let field = browser.listView.field { browser.open(.info(field, name)) }
        case .cards, .paragraphs, .page:
            let rows = (kind == .page ? browser.pageRows : browser.cardRows).chosen(Set(ids))
            guard rows.count == 1, rows[0].isStudiable else { return }
            let row = rows[0]
            Task { if let source = await browser.studySource(row) { Commands.study(source) } }
        case .none:
            break
        }
    }

    private func menu(_ ids: [String], _ x: Double, _ y: Double) {
        let menu: OpaquePointer?
        switch kind {
        case .titles, .tiers:
            menu = ContextMenu.forDocuments(browser.listDocuments.map(\.id).filter(ids.contains))
        case .info:
            guard let field = browser.listView.field else { return }
            menu = ContextMenu.forInfo(browser.infoRows.map(\.name).filter(ids.contains).map { .info(field, $0) })
        case .cards, .paragraphs, .page:
            menu = ContextMenu.forCards((kind == .page ? browser.pageRows : browser.cardRows).chosen(Set(ids)))
        case .none:
            menu = nil
        }
        if let menu { ContextMenu.show(menu, at: web.widget, x, y) }
    }

    /// A column header clicked: the rows sorted by it, or the other way if they are already.
    private func sort(by column: String) {
        func resorted<Row>(_ sort: [KeyPathComparator<Row>], _ columns: [String: KeyPathComparator<Row>]) -> [KeyPathComparator<Row>]? {
            guard let comparator = columns[column] else { return nil }
            if var first = sort.first, first.keyPath == comparator.keyPath {
                first.order = first.order == .forward ? .reverse : .forward
                return [first] + sort.dropFirst()
            }
            return [comparator] + sort.filter { $0.keyPath != comparator.keyPath }
        }
        switch kind {
        case .titles:
            if let sort = resorted(browser.titleSort, BrowserModel.TitleRow.sortColumns) {
                browser.titleSort = sort
                browser.sortRows()
            }
        case .info:
            if let sort = resorted(browser.infoSort, BrowserModel.InfoRow.sortColumns) {
                browser.infoSort = sort
                browser.sortRows()
            }
        case .cards, .paragraphs:
            if let sort = resorted(browser.cardSort, BrowserModel.CardRow.sortColumns) {
                browser.cardSort = sort
                browser.cardSortChanged()
            }
        case .page:
            if let sort = resorted(browser.pageSort, BrowserModel.CardRow.sortColumns) {
                browser.pageSort = sort
                browser.pageSortChanged()
            }
        case .tiers, .none:
            break
        }
    }
}

extension IRTierSchedule {
    /// A day's name in the Tiers' Starts and Finishes columns: Today, or its date.
    func name(ofDay day: Int) -> String {
        day == 0 ? "Today" : date(day).formatted(date: .abbreviated, time: .omitted)
    }
}

/// What the page draws Tiers' chart from (the Mac app's TierChart): for each Tier with new cards in the
/// next 91 days, its new cards a day, its documents' titles, and for each day the places of the
/// documents its new cards come from.
enum TierChartData {
    static let days = 91
    static let colors = 3

    static func make(_ schedule: IRTierSchedule, titles: [String: String], dailyNewCards: [Int]) -> [String: Any] {
        let rows: [[String: Any]] = schedule.days.indices.compactMap { tier in
            let days = Array(schedule.days[tier].prefix(Self.days))
            guard let last = days.flatMap(\.self).max() else { return nil }
            let documents = Array(schedule.documents[tier].prefix(last + 1))
            return [
                "tier": tier, "name": IRDecks.tierNames.indices.contains(tier) ? IRDecks.tierNames[tier] : "",
                "rate": dailyNewCards.indices.contains(tier) ? dailyNewCards[tier] : 0,
                "days": days, "ids": documents, "titles": documents.map { titles[$0] ?? "" },
            ]
        }
        let dates = (0..<Self.days).map { day in
            day == 0 ? "Today" : schedule.date(day).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        let axis = stride(from: 0, to: Self.days, by: 7).map { day in
            day == 0 ? "Today" : schedule.date(day).formatted(.dateTime.month(.abbreviated).day())
        }
        return ["rows": rows, "dates": dates, "axis": axis]
    }
}
