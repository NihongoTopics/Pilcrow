import AnkiCore
import CGtk
import Foundation
import Observation

/// The browser's context menus (BrowserView's DocumentMenuItems, ListMenuItems, DossierMenuItems and
/// FavoriteButton, and Study for a paragraph card), built when they open with only the items that apply,
/// for what was right-clicked: documents, a list, an author or the like, or a paragraph card.
@MainActor @Observable
final class ContextMenu {
    private static let shared = ContextMenu()
    private var documents: [IRDocument] = []
    /// The page Add to Favorites adds in place of the documents: a document's page searched (More).
    private var page: BrowserModel.SidebarItem?
    private var item: BrowserModel.SidebarItem?
    private var items: [BrowserModel.SidebarItem] = []
    private var row: BrowserModel.ParagraphRow?
    private var card: IRBrowserCard?
    private var inSidebar = false

    private static var browser: BrowserModel { BrowserWindow.shared.browser }
    private static var model: CollectionModel { App.shared.collection }
    private static var documents: [IRDocument] { shared.documents }

    /// The actions the menus' items run, for what the menu was opened on.
    static func install() {
        let actions = Actions.shared
        actions.add("ctx-new-dossier") { browser.newDossier(with: documents.map(\.id)) }
        actions.add("ctx-new-dossier-sidebar") { browser.newDossier(inSidebar: true) }
        actions.add("ctx-add-to-dossier") { id in browser.add(documents.map(\.id), to: id) }
        actions.add("ctx-favorite-documents") { browser.toggleFavorites(favoriteItems) }
        actions.add("ctx-favorite-items") { browser.toggleFavorites(shared.items) }
        actions.add("ctx-open") { name in
            guard let id = documents.first?.id,
                let target = ReviewModel.OpenTarget.allCases.first(where: { "\($0)" == name })
            else { return }
            DocumentCommand(browser: browser, documentID: id).open(target, openURL: OpenURLAction(), openWindow: OpenWindowAction())
        }
        actions.add("ctx-statistics") {
            if let document = documents.first { StatisticsWindow.show(.document(document.id), title: document.title) }
        }
        actions.add("ctx-get-info") { let documents = documents; Task { await browser.getInfo(documents) } }
        actions.add("ctx-tier", selected: {
            guard let deck = browser.deck(of: shared.documents), let index = browser.tierDecks.firstIndex(of: deck) else { return "" }
            return String(index)
        }) { value in
            guard let index = Int(value), browser.tierDecks.indices.contains(index), let id = browser.tierDecks[index] else { return }
            let ids = documents.map(\.id)
            Task { await browser.move(ids, to: id) }
        }
        actions.add("ctx-study-next") { let documents = documents; Task { await browser.studyNext(documents) } }
        actions.add("ctx-reminder") { let documents = documents; Task { await browser.askForReminder(documents) } }
        actions.add("ctx-postpone") { browser.documentsToPostpone = documents }
        actions.add("ctx-unbury") { let documents = documents; Task { await browser.unbury(documents) } }
        actions.add("ctx-remove") { let documents = documents; Task { await browser.remove(documents) } }
        actions.add("ctx-delete") { browser.documentsToDelete = documents }
        actions.add("ctx-study-paragraph") {
            guard let row = shared.row else { return }
            Task { if let source = await browser.studySource(paragraph: row) { Commands.study(source) } }
        }
        actions.add("ctx-bookmark-card") {
            guard let card = shared.card else { return }
            Task { await browser.toggleBookmark([card]) }
        }
        actions.add("ctx-list-statistics") {
            if let item = shared.item, let subject = item.statisticsSubject {
                StatisticsWindow.show(subject, title: browser.name(of: item))
            }
        }
        actions.add("ctx-favorite-item") { if let item = shared.item { browser.toggleFavorites([item]) } }
        actions.add("ctx-rename-dossier") {
            if case .dossier(let id) = shared.item { browser.startRenaming(id, inSidebar: shared.inSidebar) }
        }
        actions.add("ctx-delete-dossier") {
            if case .dossier(let id) = shared.item { browser.dossierToDelete = browser.dossiers.first { $0.id == id } }
        }
    }

    // MARK: Building the menus

    /// What Add to Favorites adds: the page, if one was given, else the documents.
    private static var favoriteItems: [BrowserModel.SidebarItem] {
        shared.page.map { [$0] } ?? documents.map { .document($0.id) }
    }

    /// For documents: the documents' commands. In the More menu of a document's page searched, Add to
    /// Favorites adds the search (`page`).
    static func forDocuments(_ ids: [String], page: BrowserModel.SidebarItem? = nil) -> OpaquePointer? {
        let documents = ids.compactMap { id in browser.documents.first { $0.id == id } }
        guard !documents.isEmpty else { return nil }
        shared.documents = documents
        shared.page = page
        shared.row = nil
        return documentMenu(nil)
    }

    /// For paragraph cards: Study for one that can be studied, then their documents' commands.
    static func forParagraphs(_ rows: [BrowserModel.ParagraphRow]) -> OpaquePointer? {
        let ids = BrowserModel.documentIDs(of: rows)
        let documents = ids.compactMap { id in browser.documents.first { $0.id == id } }
        guard !documents.isEmpty else { return nil }
        shared.documents = documents
        shared.page = nil
        shared.row = rows.count == 1 && rows[0].isStudiable ? rows[0] : nil
        return documentMenu(shared.row)
    }

    private static func documentMenu(_ row: BrowserModel.ParagraphRow?) -> OpaquePointer {
        let documents = shared.documents
        return Menu.build { menu in
            if row != nil {
                menu.item("Study", "ctx-study-paragraph")
                menu.divider()
            }
            let dossiers = browser.showsDossiers || !browser.dossiers.isEmpty
            if dossiers {
                menu.submenu("Add to Dossier") { sub in
                    if browser.showsDossiers {
                        sub.item("New Dossier", "ctx-new-dossier")
                        if !browser.dossiers.isEmpty { sub.divider() }
                    }
                    for dossier in browser.dossiers { sub.item(dossier.name, "ctx-add-to-dossier::\(dossier.id)") }
                }
            }
            if browser.showsFavorites {
                menu.item(FavoriteCommand.title(browser, favoriteItems), "ctx-favorite-documents")
            }
            if dossiers || browser.showsFavorites { menu.divider() }
            if documents.count == 1, let document = documents.first {
                let command = DocumentCommand(browser: browser, documentID: document.id)
                let targets = ReviewModel.OpenTarget.allCases.filter(command.canOpen)
                if !targets.isEmpty {
                    menu.submenu("Open Document") { sub in
                        for target in targets { sub.item(target.title, "ctx-open::\(target)") }
                    }
                }
                if browser.hasDeck { menu.item("Show Statistics", "ctx-statistics") }
            }
            menu.item("Get Info", "ctx-get-info")
            if browser.canMove(documents) {
                menu.divider()
                menu.submenu("Change Tier") { sub in
                    for (index, name) in IRDecks.tierNames.enumerated() { sub.item(name, "ctx-tier::\(index)") }
                }
                if browser.canStudyNext(documents) { menu.item("Study Next", "ctx-study-next") }
                if browser.canSetReminder(documents) { menu.item("Set Reminder…", "ctx-reminder") }
                if browser.canPostpone(documents) { menu.item(Commands.postponeTitle(documents), "ctx-postpone") }
                if browser.canUnbury(documents) { menu.item("Unbury Cards", "ctx-unbury") }
            }
            if browser.canRemove(documents) || browser.canDelete(documents) {
                menu.divider()
                if browser.canRemove(documents) { menu.item("Remove from Dossier", "ctx-remove") }
                if browser.canDelete(documents) { menu.item("Delete from Collection", "ctx-delete") }
            }
        }
    }

    /// For one of a paragraph card's cards, in the right pane: Bookmark Card, then its document's commands.
    static func forCard(_ card: IRBrowserCard) -> OpaquePointer? {
        shared.card = card
        let documents = browser.documents.filter { $0.id == card.card.docID }
        shared.documents = documents
        shared.page = nil
        shared.row = nil
        let menu = Menu()
        menu.item(browser.bookmarks.contains(card) ? "Remove Bookmark" : "Bookmark Card", "ctx-bookmark-card")
        if !documents.isEmpty {
            menu.divider()
            let rest = documentMenu(nil)
            g_menu_append_section(menu.menu, nil, pl_menumodel(rest.raw))
            g_object_unref(rest.raw)
        }
        return menu.menu
    }

    /// For a list: in the sidebar, or the header bar's More menu for the list shown (ListMenuItems).
    static func forList(_ item: BrowserModel.SidebarItem, inSidebar: Bool) -> OpaquePointer? {
        shared.item = item
        shared.inSidebar = inSidebar
        var empty = true
        let menu = Menu.build { menu in
            if model.deck != nil {
                if item == .collection {
                    menu.item("Import Document…", "import-document")
                    menu.item("Import from URL…", "import-url")
                    menu.divider()
                    empty = false
                }
                if item.statisticsSubject != nil {
                    menu.item("Show List Statistics", "ctx-list-statistics")
                    empty = false
                }
            }
            if browser.showsFavorites, item.favorite != nil {
                menu.item(FavoriteCommand.title(browser, [item]), "ctx-favorite-item")
                empty = false
            }
            if case .dossier(let id) = item, browser.dossiers.contains(where: { $0.id == id }) {
                menu.divider()
                menu.item("Rename Dossier", "ctx-rename-dossier")
                menu.item("Delete Dossier", "ctx-delete-dossier")
                empty = false
            }
        }
        if empty {
            g_object_unref(menu.raw)
            return nil
        }
        return menu
    }

    /// For authors, subjects and the like, as a list shows them: Add to Favorites.
    static func forInfo(_ items: [BrowserModel.SidebarItem]) -> OpaquePointer? {
        guard browser.showsFavorites, !items.isEmpty else { return nil }
        shared.items = items
        return Menu.build { $0.item(FavoriteCommand.title(browser, items), "ctx-favorite-items") }
    }

    /// Shows a menu at a point of a widget, as a popover; it goes when closed.
    static func show(_ menu: OpaquePointer, at widget: Widget, _ x: Double, _ y: Double) {
        let popover = gtk_popover_menu_new_from_model(pl_menumodel(menu.raw))!
        g_object_unref(menu.raw)
        gtk_widget_set_parent(popover, widget)
        gtk_popover_set_has_arrow(pl_popover(popover), 0)
        gtk_widget_set_halign(popover, GTK_ALIGN_START)
        var rect = GdkRectangle(x: Int32(x), y: Int32(y), width: 1, height: 1)
        gtk_popover_set_pointing_to(pl_popover(popover), &rect)
        onSignal(popover, "closed") {
            // Unparented after the item's action has run, which the popover activates as it closes.
            DispatchQueue.main.async { gtk_widget_unparent(popover) }
        }
        gtk_popover_popup(pl_popover(popover))
    }
}
