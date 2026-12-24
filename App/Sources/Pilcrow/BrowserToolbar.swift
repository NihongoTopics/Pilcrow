import AnkiCore
import SwiftUI

/// The toolbar can be customized, as in Apple's Mac apps (Toolbars;
/// toolbar(id:content:)): Control-click it, or View ▸ Customize Toolbar…
/// Every item is a menu bar command, dimmed when its menu item is
/// (Toolbars, macOS), with the symbol Finder's toolbar items have for
/// the same kind of command (New Folder, Delete). The toolbar has two
/// sections, parted at the sidebar's divider: the sidebar's, with only the
/// sidebar button (New Dossier is the + in the Dossiers heading, beside the
/// rows it adds to), and one over the middle column and the preview together. There, what
/// makes documents comes first, as Mail's New Message does; then, after a
/// space, Get Info and More, and at the trailing edge the search field (Search). How the list is
/// shown is chosen in the View menu alone (as Cards … as Types), as
/// Music's playlists' views are. Add to Favorites, Bookmark Card, Make Missing
/// Paragraph Cards and Delete from Collection are for people who add them
/// (defaultCustomization(_:options:)). Studying isn't in the toolbar: each
/// list's and document's page has its Study button under its title, and the
/// Study menu has it too.
///
/// The views of the middle column's navigation stack have it, the list and a
/// document's page alike, so its items are in the section after the separator
/// over the sidebar's divider, and stay while a document's page is open:
/// SwiftUI puts a toolbar's items in the section of the column whose view has
/// the toolbar (ToolbarItemPlacement.automatic: "the current toolbar
/// section"), and a page pushed onto a navigation stack has its own toolbar.
/// On the whole split view, the spaces between the groups went into the
/// sidebar's section, before the sidebar button.
struct BrowserToolbar: ViewModifier {
    let model: CollectionModel
    @Bindable var browser: BrowserModel

    func body(content: Content) -> some View {
        content.toolbar(id: BrowserView.toolbarID) { items }
    }

    @ToolbarContentBuilder
    private var items: some CustomizableToolbarContent {
        makingItems
        shownItems
        ToolbarSpacer(.fixed)
        getInfo
        more
        favorite
    }

    /// File ▸ Get Info, with the info symbol: for the search shown, or else the documents selected.
    private var getInfo: some CustomizableToolbarContent {
        ToolbarItem(id: "getInfo") {
            Button("Get Info", systemImage: "info.circle") { Task { await browser.getInfo() } }
                .disabled(!browser.canGetInfo)
                .help("Get Info")
        }
    }

    /// File ▸ Add to Favorites, for the page shown; not in the toolbar to begin with, as Bookmark Card isn't.
    private var favorite: some CustomizableToolbarContent {
        ToolbarItem(id: "favorite") {
            let page = browser.shownPage
            FavoriteButton(browser: browser, items: page.map { [$0] } ?? [], inToolbar: true)
                .disabled(!browser.canToggleFavorite(page))
        }
        .defaultCustomization(.hidden)
    }

    /// More, for what the column shows, as Music's More button is for the
    /// playlist or album it shows (Toolbars: "Add a More menu to contain
    /// additional actions"): on a document's page, the items of its title's
    /// context menu; on a list, those of its row in the sidebar. Only what
    /// applies there, as a context menu has it; dimmed where nothing does
    /// (Recently Studied, Bookmarks, Tiers, a search made in a Smart Dossier),
    /// as the toolbar's items are. A
    /// space after what makes documents, with the search field at the trailing
    /// edge; as the ellipsis alone, as Music's, with no arrow.
    private var more: some CustomizableToolbarContent {
        ToolbarItem(id: "more") {
            Menu("More", systemImage: "ellipsis") {
                if let id = browser.pageDocumentID {
                    DocumentMenuItems(browser: browser, documentIDs: [id], page: browser.shownPage)
                } else if let item = browser.shown.page {
                    ListMenuItems(model: model, browser: browser, item: item, inSidebar: false)
                }
            }
            .menuIndicator(.hidden)
            .disabled(browser.pageDocument == nil && !ListMenuItems.apply(to: browser.shown.page, browser, model))
            .help("More")
        }
    }

    /// What makes documents, as Mail's New Message and Notes' New Note make
    /// theirs, first (ToolbarItemPlacement.primaryAction: the leading edge).
    @ToolbarContentBuilder
    private var makingItems: some CustomizableToolbarContent {
        ToolbarItem(id: "importDocument", placement: .primaryAction) {
            Button("Import Document…", systemImage: "square.and.arrow.down") { model.choosingDocuments = true }
            .disabled(model.deck == nil)
            .help("Import Document…")
        }
        ToolbarItem(id: "importURL", placement: .primaryAction) {
            Button("Import from URL…", systemImage: "link") { model.askingForAddress = true }
                .disabled(model.deck == nil)
                .help("Import from URL…")
        }
    }

    /// What is about the card, or the document, the right pane shows.
    @ToolbarContentBuilder
    private var shownItems: some CustomizableToolbarContent {
        // Study ▸ Bookmark Card, for the card the right pane shows; not in the toolbar to begin with.
        ToolbarItem(id: "bookmark", placement: .primaryAction) {
            let bookmark = BookmarkCommand(review: nil, browser: browser)
            Button(bookmark.title, systemImage: bookmark.symbol) { bookmark.toggle() }
                .disabled(!bookmark.applies)
                .help(bookmark.title)
        }
        .defaultCustomization(.hidden)
        // File ▸ Make Missing Paragraph Cards, for the document the right pane shows. Not in the
        // toolbar to begin with, as an occasional command (Toolbars: customization suits "advanced
        // functionality that not everyone needs"), with a symbol of text with a plus.
        ToolbarItem(id: "makeMissingCards", placement: .primaryAction) {
            Button("Make Missing Paragraph Cards", systemImage: "text.badge.plus") {
                Task { await browser.makeMissingParagraphCards() }
            }
            .disabled(!browser.canMakeMissingCards)
            .help("Make Missing Paragraph Cards")
        }
        .defaultCustomization(.hidden)
        // As Finder's Delete toolbar item, not in the toolbar to begin with, with its symbol.
        ToolbarItem(id: "deleteDocument", placement: .primaryAction) {
            Button("Delete from Collection", systemImage: "trash") { browser.documentsToDelete = browser.selectedDocuments }
                .disabled(!browser.canDelete(browser.selectedDocuments))
                .help("Delete from Collection")
        }
        .defaultCustomization(.hidden)
    }
}

/// Search: the system's search field, in the toolbar at its trailing edge, as Finder's and Music's are,
/// where people can move it or take it out (Customize Toolbar lists it as Search). What is typed shows
/// the page's paragraph cards whose Text has it, as Anki's search finds them (BrowserModel.query), at
/// once, as Music's search field narrows a playlist; the page's title says so: “blue” in Today. Typing
/// on a list or a document's page opens a search's page over it, with Back, as Finder's search does;
/// on a saved search's page, it searches that page again. The field is dimmed on Tiers, which lists
/// documents, not paragraph cards (Search fields: "if search isn't available, consider disabling the
/// field"). Esc, or the field's clear button, goes back to the page whole (BrowserModel.query).
///
/// The field keeps the text being typed, and the pages follow once it has it. Bound to the pages' query
/// itself, the field was given the text from before each key as the window redrew, then the new text, which
/// left the insertion point at the end (macOS 27).
struct Search: ViewModifier {
    let browser: BrowserModel

    /// Whether the pages are enabled, as the window has it.
    @Environment(\.isEnabled) private var isEnabled
    /// The field's text: the query of the page shown, and what is typed over it.
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            // Only the search field is dimmed on Tiers: the pages keep the window's state.
            .environment(\.isEnabled, isEnabled)
            .searchable(text: $text, placement: .toolbar)
            .disabled(!browser.canSearch)
            // What the page takes: spaces alone don't open a search, and leave the field empty.
            .onChange(of: text) {
                browser.query = text
                text = browser.query
            }
            .onChange(of: browser.query) { text = browser.query }
    }
}
