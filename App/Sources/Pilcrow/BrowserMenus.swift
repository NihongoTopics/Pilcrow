import AnkiCore
import SwiftUI

/// The context menu of a title or a card, and the More
/// menu of a document's page: the menu bar's commands for the document it
/// belongs to (Context menus: every item is in the menu bar too, an item that
/// doesn't apply is left out where the menu bar dims it, and no keyboard
/// shortcuts), in File's order. Add to Dossier, first, starts with New
/// Dossier, as Photos' Add To starts with New Album and Music's Add to
/// Playlist with New Playlist; the menu bar's New Dossier from Selection
/// names a selection, which a page doesn't have. Open Document has only the
/// copies the document has. Change Tier, Study Next, Set Reminder…, Postpone
/// Document, Unbury Cards and Mark as Read are left out where they don't
/// apply: for a document with no cards, with no new cards, with no cards never
/// studied, with no buried cards, or that isn't completely new
/// (BrowserModel.progress(of:)). Postpone Document, Set Reminder…, Mark as Read
/// and Delete from Collection are left out for the document of the card the
/// study window shows. In a dossier's list, Remove from Dossier
/// takes the document out of it, as Photos' Remove from Album takes a photo
/// out of an album. Delete from Collection is last, as Delete from Library is
/// near the end of a song's in Music. For several titles selected, the items
/// that apply to them all, as Finder's and Music's menus for several items:
/// Add to Dossier, Get Info (Music's Get Info for several songs), Change Tier
/// (their Tier checked if they have one Tier), Study Next, Postpone
/// Documents, Unbury Cards, Mark as Read, Remove from Dossier and Delete from Collection;
/// not the items for one document, Open Document, Show Statistics and Set Reminder….
/// In the More menu of a document's page searched, Add to Favorites adds the search, and Save as a
/// Smart Dossier saves it.
struct DocumentMenuItems: View {
    let browser: BrowserModel
    let documentIDs: [String]
    /// The page Add to Favorites adds, in place of the documents: a document's page searched.
    var page: BrowserModel.SidebarItem? = nil

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let documents = documentIDs.compactMap { id in browser.documents.first { $0.id == id } }
        if !documents.isEmpty {
            // A separator only before a group that has items, as the groups come and go.
            let dossiers = browser.showsDossiers || !browser.dossiersToAddTo.isEmpty
            if dossiers || browser.showsFavorites {
                if dossiers { DossierMenuItems(browser: browser, documents: documents) }
                if browser.showsFavorites {
                    FavoriteButton(browser: browser, items: page.map { [$0] } ?? documents.map { .document($0.id) })
                }
                if browser.canSaveAsSmartDossier(page) { SmartDossierButton(browser: browser, page: page) }
                Divider()
            }
            if documents.count == 1, let document = documents.first {
                OpenDocumentMenu(command: DocumentCommand(browser: browser, documentID: document.id))
                if browser.hasDeck {
                    Button("Show Statistics") { openWindow.statistics(of: document) }
                }
            }
            Button("Get Info") { Task { await browser.getInfo(documents) } }
            if browser.canMove(documents) {
                Divider()
                tierPicker(browser.deck(of: documents), browser.tierDecks) { id in
                    Task { await browser.move(documents.map(\.id), to: id) }
                }
                if browser.canStudyNext(documents) {
                    Button("Study Next") { Task { await browser.studyNext(documents) } }
                }
                if browser.canSetReminder(documents) {
                    Button("Set Reminder…") { Task { await browser.askForReminder(documents) } }
                }
                if browser.canPostpone(documents) {
                    Button(BrowserView.postponeTitle(documents)) { browser.documentsToPostpone = documents }
                }
                if browser.canUnbury(documents) {
                    Button("Unbury Cards") { Task { await browser.unbury(documents) } }
                }
                if browser.canMarkAsRead(documents) {
                    Button("Mark as Read") { Task { await browser.markAsRead(documents) } }
                }
            }
            if browser.canRemove(documents) || browser.canDelete(documents) {
                Divider()
                if browser.canRemove(documents) {
                    Button("Remove from Dossier") { Task { await browser.remove(documents) } }
                }
                if browser.canDelete(documents) {
                    Button("Delete from Collection") { browser.documentsToDelete = documents }
                }
            }
        }
    }
}

/// The items of a list in the sidebar, which its context menu has, and the
/// toolbar's More menu while the list is shown (BrowserToolbar). None studies
/// the list: its page has its own Study button, which Study ▸ Study List is in
/// the menu bar, as Music's More menu leaves out Play, which a playlist's page
/// has. Collection has File's Import Document… and Import from URL…; Collection, a
/// dossier, an author, a classification, a subject and a type, File ▸ Show
/// List Statistics, for their documents together; a dossier, File's Rename
/// Dossier and Delete Dossier, as an album in Photos has Rename Album and
/// Delete Album, but a Smart Dossier no Rename Dossier, as its name is its search's; a search, File's Save
/// as a Smart Dossier. A dossier's name is typed where the menu was opened (DossierNaming).
struct ListMenuItems: View {
    let model: CollectionModel
    let browser: BrowserModel
    let item: BrowserModel.SidebarItem
    /// In the sidebar's context menu, not the More menu.
    let inSidebar: Bool

    @Environment(\.openWindow) private var openWindow

    /// Whether the list has items in the More menu.
    static func apply(to item: BrowserModel.SidebarItem?, _ browser: BrowserModel, _ model: CollectionModel) -> Bool {
        if case .dossier = item { return true }
        if browser.canSaveAsSmartDossier(item) { return true }
        return model.deck != nil && item?.statisticsSubject != nil || browser.canToggleFavorite(item)
    }

    var body: some View {
        if model.deck != nil {
            if item == .collection {
                Button("Import Document…") { model.choosingDocuments = true }
                Button("Import from URL…") { model.askingForAddress = true }
                Divider()
            }
            if let subject = item.statisticsSubject {
                Button("Show List Statistics") { openWindow.statistics(of: subject) }
            }
        }
        if browser.canToggleFavorite(item) {
            FavoriteButton(browser: browser, items: [item])
        }
        if browser.canSaveAsSmartDossier(item) { SmartDossierButton(browser: browser, page: item) }
        if case .dossier(let id) = item, let dossier = browser.dossiers.first(where: { $0.id == id }) {
            if model.deck != nil { Divider() }
            if dossier.search == nil {
                Button("Rename Dossier") { browser.startRenaming(id, inSidebar: inSidebar) }
            }
            Button("Delete Dossier") { browser.dossierToDelete = dossier }
        }
    }
}

/// File ▸ New Dossier from Selection and Add to Dossier, for the documents
/// selected, as Music has File ▸ New ▸ Playlist from Selection and Add to
/// Playlist for the songs selected. The menu bar keeps both while they don't
/// apply, dimmed, as a menu's items stay in place. A context menu and the More
/// menu have Add to Dossier alone, with New Dossier first, as Photos' Add To
/// has New Album and Music's Add to Playlist has New Playlist (Photos and
/// Music Help, macOS 27); left out while there is no dossier and Settings ▸
/// Sidebar hides Dossiers, where a new one would be out of sight.
struct DossierMenuItems: View {
    let browser: BrowserModel?
    let documents: [IRDocument]
    var inMenuBar = false

    var body: some View {
        let ids = documents.map(\.id)
        let dossiers = browser?.dossiersToAddTo ?? []
        let showsDossiers = browser?.showsDossiers == true
        if inMenuBar {
            Button("New Dossier from Selection") { browser?.newDossier(with: ids) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(ids.isEmpty || !showsDossiers)
            // Available with no document selected, its dossiers dimmed, so people can open it and see
            // what it holds (Menus, Submenus); dimmed itself only while there are no dossiers to see.
            Menu("Add to Dossier") { dossierButtons(dossiers, ids) }
                .disabled(dossiers.isEmpty)
        } else if showsDossiers || !dossiers.isEmpty {
            Menu("Add to Dossier") {
                if showsDossiers {
                    Button("New Dossier") { browser?.newDossier(with: ids) }
                    if !dossiers.isEmpty { Divider() }
                }
                dossierButtons(dossiers, ids)
            }
        }
    }

    private func dossierButtons(_ dossiers: [IRDossier], _ ids: [String]) -> some View {
        ForEach(dossiers) { dossier in
            Button(dossier.name) { browser?.add(ids, to: dossier.id) }
                .disabled(ids.isEmpty)
        }
    }
}

/// Save as a Smart Dossier, for a search's page (File, More) or a saved search in Favorites: a dossier of
/// the documents the search finds. Left out of the context menus and the More menu, and dimmed in File,
/// where it doesn't apply (BrowserModel.canSaveAsSmartDossier).
struct SmartDossierButton: View {
    let browser: BrowserModel?
    let page: BrowserModel.SidebarItem?

    var body: some View {
        Button("Save as a Smart Dossier") { if let page { browser?.saveAsSmartDossier(page) } }
    }
}

/// Add to Favorites, for the page shown (File, More) or the items Control-clicked: a dossier, a
/// document, an author or the like, or several documents or authors; Remove from Favorites for
/// those all in Favorites, a label that changes as Bookmark Card's does (Menus, Toggled items).
/// Mail's sidebar has Add to Favorites and Remove from Favorites for its mailboxes (Mail Help,
/// "Use favorite mailboxes"; its context menu, macOS 27). Left out of the context menus and the
/// More menu while Settings ▸ Sidebar hides Favorites, where what it adds would be out of sight. So
/// is a search made in a Smart Dossier, unless it is there to be removed (BrowserModel.canToggleFavorite).
struct FavoriteButton: View {
    let browser: BrowserModel?
    let items: [BrowserModel.SidebarItem]
    /// In the toolbar, with a star, filled while they are favorites, as Bookmark Card's bookmark is
    /// filled while the card has one.
    var inToolbar = false

    var body: some View {
        let favorite = browser?.areFavorites(items) == true
        let title = favorite ? "Remove from Favorites" : "Add to Favorites"
        let toggle: () -> Void = { browser?.toggleFavorites(items) }
        if inToolbar {
            Button(title, systemImage: favorite ? "star.fill" : "star", action: toggle)
                .help(title)
        } else {
            Button(title, action: toggle)
        }
    }
}
