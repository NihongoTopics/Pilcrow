import AnkiCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The browser window, laid out like an album in Music but quieter: Today,
/// Collection and Tiers, the favorites and the dossiers in the sidebar, as Music has its playlists
/// there; the chosen list's paragraph cards or documents as the "tracks";
/// the selected card's preview above the paragraph card's cards, or with no
/// card selected, the list's documents. Double-clicking a title opens its
/// document's page over the list, with a back button in the toolbar.
/// It is a split view, as the Human Interface Guidelines describe (Split
/// views, Sidebars), with the preview as its inspector, as Finder has its
/// preview pane: each pane keeps its selection highlighted, and selecting in
/// one fills the next. View ▸ Hide Sidebar and Hide Preview hide either side.
struct BrowserView: View {
    let model: CollectionModel
    @Bindable private var browser: BrowserModel

    init(model: CollectionModel) {
        self.model = model
        browser = model.browser
    }

    /// Which list the arrow keys move in. Tab and Shift-Tab move between the lists.
    @FocusState private var focus: Pane?
    /// Whether the window has given the middle column's list the keyboard,
    /// which it does once, when the list is first read.
    @State private var focusedAtOpen = false
    @Environment(\.openWindow) private var openWindow
    /// Whether this window is the key window.
    @Environment(\.appearsActive) private var appearsActive

    /// The lists that take the keyboard: the middle column's (the documents,
    /// Paragraphs, a Tier or a document's page) and the right pane's cards.
    /// Not the sidebar, as in Finder and Music: the arrow keys never choose
    /// a sidebar row, and a click in the sidebar leaves the keyboard in the
    /// middle column's list.
    enum Pane: Hashable { case list, cards }

    var body: some View {
        NavigationSplitView {
            List(selection: $browser.selectedRow) {
                // Today, Recently Studied, Bookmarks, Reminders, Collection and Tiers at the top, with no section,
                // as Music's Home, New and Radio are above its Library and Playlists sections.
                // Settings ▸ Sidebar hides any of them, and any of the sections below.
                // Each row has a symbol (Sidebars: "Consider using familiar symbols"), as each of
                // Finder's, Photos' and Reminders' rows has one. Today has today's date on a calendar,
                // as Reminders' Today has, the day of Anki's day whose queue it lists; Recently
                // Studied has the clock of Finder's Recents; Bookmarks, the bookmark the cards are
                // marked with, as Photos' Favorites has the heart of its Favorite button; Reminders, the
                // bell of a reminder's alert; Collection,
                // all the documents, books on a shelf (the user's choice; a document is the documents' own);
                // Tiers, Change Tier's layers.
                if shows(.today) {
                    sidebarRow(.today, browser.todayDayOfMonth.map { "\($0).calendar" })
                }
                if shows(.recentlyStudied) { sidebarRow(.recentlyStudied) }
                if shows(.bookmarks) { sidebarRow(.bookmarks) }
                if shows(.reminders) { sidebarRow(.reminders) }
                if shows(.collection) { sidebarRow(.collection) }
                if shows(.tiers) { sidebarRow(.tiers) }
                if model.importing > 0 {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Importing…").foregroundStyle(.secondary)
                    }
                    .selectionDisabled()
                }
                // The sections below collapse and expand, with the arrow their headings show under the
                // pointer, as the sections of Finder's and Mail's sidebars do (Sidebars: "Group hierarchy
                // with disclosure controls if your app has a lot of content"; Section's isExpanded).
                // Favorites, above Dossiers, as Mail's Favorites is above its mailboxes: dossiers, documents,
                // and authors, subjects, classifications, websites and types, each with its symbol
                // (SidebarItem.symbol), dragged into any order, as the dossiers are. None, no section.
                if shows(.favorites), !browser.favoriteItems.isEmpty {
                    Section("Favorites", isExpanded: expanded(.favorites)) {
                        ForEach(browser.favoriteItems, id: \.self, content: favoriteRow)
                            .onMove(perform: browser.moveFavorites)
                    }
                }
                if shows(.dossiers) {
                    Section(isExpanded: expanded(.dossiers)) {
                        ForEach(browser.dossiers, content: dossierRow)
                            .onMove(perform: browser.moveDossiers)
                    } header: {
                        // A + button that makes a dossier with its name ready to type, as
                        // Notes' New Folder makes a folder in its sidebar.
                        HStack {
                            Text("Dossiers")
                            Spacer()
                            Button {
                                browser.newDossier(inSidebar: true)
                            } label: {
                                Image(systemName: "plus")
                            }
                            .buttonStyle(.borderless)
                            .help("New Dossier")
                            .accessibilityLabel("New Dossier")
                        }
                        // The button stays a button of its own, not part of the heading.
                        .accessibilityElement(children: .contain)
                    }
                }
            }
            // The sidebar always has a row chosen: Command-clicking the chosen row
            // chooses it again. Unless no row is left, as Settings ▸ Sidebar hides
            // every row there is.
            .onChange(of: browser.selectedRow) { old, new in
                if new == nil, let old, browser.shownItems.contains(old.item) { browser.selectedRow = old }
            }
            // A dossier whose name is to be typed in its row has to be in sight: Dossiers expands for it.
            .onChange(of: browser.namingDossier) {
                if browser.namingDossier?.inSidebar == true { model.collapsedSidebarSections.remove(.dossiers) }
            }
            // A click anywhere in the sidebar, on a row or below them, leaves
            // the keyboard in the middle column's list, as Finder's files keep
            // it; but not while a dossier's name is typed.
            .simultaneousGesture(TapGesture().onEnded {
                if browser.namingDossier == nil { focus = .list }
            })
            // The menu bar's commands for the row Control-clicked (Context
            // menus): a list's items (ListMenuItems), or a favorite document's (DocumentMenuItems); the
            // empty part of the sidebar has File ▸ New Dossier (while the
            // sidebar shows Dossiers), as the empty part of a Finder window has
            // New Folder. An item that doesn't apply is left out, not dimmed
            // (Context menus: "Hide unavailable menu items, don't dim them").
            .contextMenu(forSelectionType: BrowserModel.SidebarRow.self) { rows in
                if let item = rows.first?.item {
                    if let id = item.document {
                        DocumentMenuItems(browser: browser, documentIDs: [id])
                    } else {
                        ListMenuItems(model: model, browser: browser, item: item, inSidebar: true)
                    }
                } else if browser.showsDossiers {
                    Button("New Dossier") { browser.newDossier(inSidebar: true) }
                }
            }
            // 200 points to begin with, Finder's (TSidebarViewController's
            // defaultSidebarWidth), and at most 220, with the system's own
            // minimum. The minimum leaves room for the sidebar button in the
            // toolbar, which stays at its leading edge while the sidebar is
            // hidden (Toolbars: the leading edge's items are always available);
            // with Finder's 118 points the button went into the overflow menu.
            .navigationSplitViewColumnWidth(ideal: 200, max: 220)
        } detail: {
            DocumentPane(browser: browser, focus: $focus, study: study, toolbar: BrowserToolbar(model: model, browser: browser))
        }
        // On the split view, not on each page: the field stays, with the keyboard in it, as typing opens a
        // search's page. On a page, each page pushed brings a field of its own, and the keys typed after the
        // first go nowhere; on the middle column's navigation stack, the toolbar has no field (macOS 27).
        .modifier(Search(browser: browser))
        .modifier(Preview(browser: browser, focus: $focus))
        // The keyboard leaves the cards as the preview they are in is hidden.
        .onChange(of: browser.showsPreview) {
            if !browser.showsPreview, focus == .cards { focus = .list }
        }
        // Tab and Shift-Tab go through the lists in reading order, the middle
        // column's and then the cards, not in AppKit's key view loop, which
        // orders views by where they start.
        .onKeyPress(keys: [.tab, Self.backTab]) { press in
            // The cards list is there only while a paragraph card is selected and the preview shown.
            let order = browser.paragraph == nil || !browser.showsPreview ? Self.order.filter { $0 != .cards } : Self.order
            guard let current = focus, let index = order.firstIndex(of: current) else { return .ignored }
            let back = press.key == Self.backTab || press.modifiers.contains(.shift)
            focus = order[(index + (back ? order.count - 1 : 1)) % order.count]
            return .handled
        }
        // The window opens with the keyboard in the middle column's list, as
        // Finder's opens with it in the files, so the arrow keys go through the
        // titles at once (it had no first responder, and the arrow keys did
        // nothing until a list was clicked). Only once: a list read later
        // doesn't take the keyboard from where it is.
        .onChange(of: browser.listed == nil, initial: true) {
            guard !focusedAtOpen, browser.listed != nil else { return }
            focusedAtOpen = true
            if focus == nil { focus = .list }
        }
        // The window's name is in the Window menu; the title bar stays empty, as in Music.
        .toolbar(removing: .title)
        // For the View menu's document items.
        .focusedSceneValue(browser)
        // As the collection opens or closes, and as each day begins, for Today and what is due.
        .task(id: model.day) { await browser.reload() }
        .task(id: browser.listPosition) { await browser.loadList() }
        .task(id: browser.contextKey) { await browser.loadContents() }
        .task(id: browser.pageSearchKey) { await browser.searchPage() }
        // Asks first, as Music asks before Delete from Library: an uncommon action
        // that can't be undone (Alerts), its button doing what was chosen, with Cancel beside it.
        // For several documents, as Notes asks "Are you sure you want to delete these 3 notes?".
        .alert(
            Self.deleteQuestion(browser.documentsToDelete),
            isPresented: $browser.documentsToDelete.isPresented,
            presenting: browser.documentsToDelete
        ) { documents in
            // Music's Delete Song and Delete Songs, for its Delete from Library.
            Button(documents.count == 1 ? "Delete Document" : "Delete Documents") {
                Task { await browser.delete(documents) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { documents in
            if documents.count == 1 {
                Text("Its current copy, its original, its images, its PDF, its paragraph cards and the cards made from them are deleted, and it leaves its dossiers.")
            } else {
                Text("Their current copies, their originals, their images, their PDFs, their paragraph cards and the cards made from them are deleted, and they leave their dossiers.")
            }
        }
        // Asks first, as for Delete from Collection: its cards' schedules can't be had back (Alerts: an
        // uncommon destructive action that can't be undone).
        .alert(
            Self.postponeQuestion(browser.documentsToPostpone),
            isPresented: $browser.documentsToPostpone.isPresented,
            presenting: browser.documentsToPostpone
        ) { documents in
            Button(Self.postponeTitle(documents)) { Task { await browser.postpone(documents) } }
            Button("Cancel", role: .cancel) {}
        } message: { documents in
            if documents.count == 1 {
                Text("Its cards start over as new cards, suspended ones too, after all the other new cards: its paragraph cards in its order, then the cards made from them. Its mature cards that aren’t overdue keep their schedules. You can’t undo this.")
            } else {
                Text("Their cards start over as new cards, suspended ones too, after all the other new cards, one document after another: its paragraph cards in its order, then the cards made from them. Their mature cards that aren’t overdue keep their schedules. You can’t undo this.")
            }
        }
        // Asks first, as Photos asks before Delete Album; the documents stay, as an album's photos do.
        .alert(
            Self.deleteQuestion(browser.dossierToDelete, browser),
            isPresented: $browser.dossierToDelete.isPresented,
            presenting: browser.dossierToDelete
        ) { dossier in
            Button("Delete") { browser.delete(dossier: dossier.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its documents stay in your collection.")
        }
        // Get Info for several documents asks first, as Music asks "Are you sure you want to
        // edit information for multiple items?" with Edit Items.
        .alert(
            "Are you sure you want to edit information for multiple documents?",
            isPresented: $browser.documentsToGetInfo.isPresented,
            presenting: browser.documentsToGetInfo
        ) { documents in
            Button("Edit Documents") { Task { await browser.editInfo(of: documents) } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $browser.severalInfoDraft) { draft in
            SeveralInfoSheet(browser: browser, draft: draft, save: { draft in Task { await browser.saveInfo(draft) } })
        }
        .sheet(item: $browser.reminderDraft) { draft in
            ReminderSheet(
                draft: draft, cancel: { browser.reminderDraft = nil },
                save: { draft in Task { await browser.setReminder(draft) } })
        }
        .sheet(item: $browser.searchInfo) { info in
            SearchInfoSheet(info: info) { browser.searchInfo = nil }
        }
        .sheet(item: $browser.infoDraft) { draft in
            DocumentInfoSheet(
                draft: draft, suggestions: browser.infoValues, cancel: { browser.infoDraft = nil },
                save: { draft in Task { await browser.saveInfo(draft) } })
        }
        // Today again once the studied list's cards are back in their decks.
        .onChange(of: model.inCustomStudy) { Task { await browser.reload() } }
        // Studying adds and changes cards, so read them again on coming back to this window: it
        // appears active as it becomes the key window (SwiftUI, appearsActive).
        .onChange(of: appearsActive) {
            if appearsActive { Task { await browser.reload() } }
        }
        .modifier(FileDialogs(model: model))
        // File ▸ Export Citations…: a save panel for the BibTeX file of the documents' citations,
        // with no message and Save, as Calendar's and Contacts' File ▸ Export panels have. It comes
        // after FileDialogs because a file panel takes its message and button from every view
        // around it, and Import Document…'s message would otherwise be its own.
        .fileExporter(
            isPresented: $browser.citationsToExport.isPresented,
            document: browser.citationsToExport, contentType: .bibtex, defaultFilename: "Citations"
        ) { result in
            if case .failure(let error) = result {
                model.alerts.append(.init(title: "Couldn’t export the citations", message: error.localizedDescription))
            }
        }
    }

    private static func postponeQuestion(_ documents: [IRDocument]) -> String {
        documents.count == 1
            ? "Are you sure you want to postpone “\(documents[0].title)”?"
            : "Are you sure you want to postpone these \(documents.count) documents?"
    }

    /// File ▸ Postpone Document, or Postpone Documents for several, as Finder's Compress names how many it takes.
    static func postponeTitle(_ documents: [IRDocument]) -> String {
        documents.count > 1 ? "Postpone Documents" : "Postpone Document"
    }

    private static func deleteQuestion(_ documents: [IRDocument]) -> String {
        documents.count == 1
            ? "Are you sure you want to delete “\(documents[0].title)” from your collection?"
            : "Are you sure you want to delete these \(documents.count) documents from your collection?"
    }

    private static func deleteQuestion(_ dossier: IRDossier?, _ browser: BrowserModel) -> String {
        guard let dossier else { return "" }
        let kind = dossier.search == nil ? "dossier" : "Smart Dossier"
        return "Are you sure you want to delete the \(kind) \(browser.quotedName(of: .dossier(dossier.id)))?"
    }

    /// Studies the cards in the study window, which opens or comes to the front.
    private func study(_ source: StudySource) {
        model.study(source)
        openWindow(id: ContentView.windowID)
    }

    /// Whether Settings ▸ Sidebar shows the row or section.
    private func shows(_ option: BrowserModel.SidebarOption) -> Bool {
        !browser.hiddenSidebarItems.contains(option)
    }

    /// A row at the top, with its name and symbol, or another symbol given.
    private func sidebarRow(_ item: BrowserModel.SidebarItem, _ symbol: String? = nil) -> some View {
        listRow(Label(browser.name(of: item), systemImage: symbol ?? item.symbol), .init(item: item))
    }

    /// A sidebar row, which chooses its list. While a document's page is open over that list, the
    /// row stays chosen, and clicking it again goes back to the list: System Settings does this with
    /// General, and App Store with Categories (seen on macOS 27, 2026-11-25). Clicking the chosen row
    /// doesn't change the selection, so the click is also read as a tap. On another row, the tap
    /// comes before the selection changes, finds the old row still chosen, and does nothing.
    private func listRow(_ label: some View, _ row: BrowserModel.SidebarRow) -> some View {
        label
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .tag(row)
            .simultaneousGesture(TapGesture().onEnded {
                if browser.selectedRow == row { browser.path = [] }
            })
    }

    /// Whether a section is expanded, which its heading's arrow changes (CollectionModel.collapsedSidebarSections).
    private func expanded(_ section: BrowserModel.SidebarOption) -> Binding<Bool> {
        Binding {
            !model.collapsedSidebarSections.contains(section)
        } set: { expanded in
            if expanded {
                model.collapsedSidebarSections.remove(section)
            } else {
                model.collapsedSidebarSections.insert(section)
            }
        }
    }

    /// A favorite: a dossier, whose list it shows and which takes titles dropped on it, as its row in
    /// Dossiers does (dossierRow); an author, subject, classification, website or type, whose list is the documents
    /// that have it; or a document, whose page it shows.
    private func favoriteRow(_ item: BrowserModel.SidebarItem) -> some View {
        let name = browser.name(of: item)
        let dossierID: String? = if case .dossier(let id) = item, browser.search(of: item) == nil { id } else { nil }
        return listRow(
            Label(name, systemImage: browser.symbol(of: item))
                .lineLimit(1)
                .help(name),
            .init(item: item, inFavorites: true))
        .takesDocuments(into: dossierID, browser)
    }

    /// A dossier, which takes titles dropped on it from a list's documents (as
    /// Music's playlists take songs); just made or being renamed, a field with its name selected.
    /// With a folder, as a folder of one's own has in Finder's sidebar, and as New Dossier has. A Smart
    /// Dossier has a gear on its folder, and takes no titles, as its search finds its documents.
    /// SwiftUI's sidebar shows nothing on a row while something is dragged over it, and has
    /// no way to say where the dragged titles go once dropped; Pilcrow draws nothing of its own.
    private func dossierRow(_ dossier: IRDossier) -> some View {
        let item = BrowserModel.SidebarItem.dossier(dossier.id), name = browser.name(of: dossier)
        return listRow(
            Label {
                if browser.namingDossier == .init(id: dossier.id, inSidebar: true) {
                    DossierNameField(browser: browser, dossier: dossier) { focus = .list }
                } else {
                    Text(name)
                        .lineLimit(1)
                        .help(name)
                }
            } icon: {
                Image(systemName: browser.symbol(of: item))
            },
            .init(item: item))
        .takesDocuments(into: dossier.search == nil ? dossier.id : nil, browser)
    }

    static let windowID = "browser"
    /// The browser's one customizable toolbar; CardPane's items are in it too.
    static let toolbarID = "browser"
    private static let order: [Pane] = [.list, .cards]
    /// Shift-Tab, as AppKit reports it.
    private static let backTab = KeyEquivalent("\u{19}")
}

private extension View {
    /// A dossier's row in the sidebar takes titles dropped on it, as a copy (dropConfiguration): the
    /// documents stay where they were dragged from. macOS 26's dropDestination(for:isEnabled:action:)
    /// refuses a drop without a configuration; the older dropDestination(for:action:isTargeted:) is
    /// deprecated. Another row (no dossier, or a Smart Dossier) takes none.
    func takesDocuments(into dossierID: String?, _ browser: BrowserModel) -> some View {
        dropDestination(for: DocumentDrag.self, isEnabled: dossierID != nil) { documents, _ in
            if let dossierID { browser.add(documents.map(\.id), to: dossierID) }
        }
        .dropConfiguration { _ in DropConfiguration(operation: .copy) }
    }

    /// Scrolls the tables inside to the row, each time it is revealed anew.
    func scrollsToRevealedRow(_ row: BrowserModel.RowToReveal?) -> some View {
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
    /// SwiftUI's List selects the row but leaves focus where it was when the
    /// document or card on the right (a web view) has it; the tap runs
    /// alongside the List's own selection (simultaneousGesture(_:including:)).
    /// None while a field in it is typed in, which a click would take the keyboard from.
    func movesFocus(
        _ focus: FocusState<BrowserView.Pane?>.Binding, to pane: BrowserView.Pane, alignment: Alignment = .leading,
        unless typing: Bool = false
    ) -> some View {
        frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(.rect)
            .simultaneousGesture(
                TapGesture().onEnded { focus.wrappedValue = pane }, including: typing ? .subviews : .all)
    }

    /// Double-clicking a title in the list, or Return on it, opens its
    /// document's page, as double-clicking an album in Music opens it: the
    /// list's primary action (contextMenu(forSelectionType:menu:primaryAction:));
    /// with several selected, the first of them in the list's order.
    /// Control-clicking a title has its document's items (DocumentMenuItems),
    /// as Control-clicking a song in Music has Get Info; Control-clicking one
    /// of several titles selected has the items for them all. The list's
    /// order, as `ids` is a set.
    func opensDocuments(_ browser: BrowserModel) -> some View {
        contextMenu(forSelectionType: String.self) { ids in
            let ordered = browser.listDocuments.map(\.id).filter(ids.contains)
            if !ordered.isEmpty { DocumentMenuItems(browser: browser, documentIDs: ordered) }
        } primaryAction: { ids in
            if let id = browser.listDocuments.map(\.id).first(where: ids.contains) { browser.open(documentID: id) }
        }
    }
}

/// The preview, an inspector, as Finder's preview pane is (its split view item is made
/// with inspectorWithViewController:), which View ▸ Hide Preview hides and Show Preview
/// shows again, and which hides as its divider is dragged to the edge. On the split
/// view, outside the middle column's navigation stack, so a page pushed onto the stack
/// has the preview too. It declares no toolbar items: a view in the inspector that
/// has toolbar items gives the toolbar a section of its own over the preview, parted
/// at its divider (macOS 27), and the browser's toolbar is one section over the middle
/// column and the preview, as Finder's is over its files and its preview pane (BrowserToolbar).
private struct Preview: ViewModifier {
    @Bindable var browser: BrowserModel
    var focus: FocusState<BrowserView.Pane?>.Binding

    func body(content: Content) -> some View {
        content.inspector(isPresented: $browser.showsPreview) {
            CardPane(browser: browser, focus: focus)
                // 460 points to begin with, its widest, and no narrower than 240,
                // as Finder's preview pane (its split view item's minimum
                // thickness). Finder's widest is 480, but SwiftUI counts an
                // inspector's width twice in the window's least width, and at
                // 480 the window's 1300 points have no room for the sidebar at
                // its widest: on a document's page, AppKit stops the app. The
                // middle column, like Finder's file list, has no width of its
                // own and takes the rest.
                .inspectorColumnWidth(min: 240, ideal: 460, max: 460)
        }
    }
}

/// The toolbar can be customized, as in Apple's Mac apps (Toolbars;
/// toolbar(id:content:)): Control-click it, or View ▸ Customize Toolbar…
/// Every item is a menu bar command, dimmed when its menu item is
/// (Toolbars, macOS), with the symbol Finder's toolbar items have for
/// the same kind of command (New Folder, Delete). The toolbar has two
/// sections, parted at the sidebar's divider: the sidebar's, with only the
/// sidebar button (New Dossier is the + in the Dossiers heading, beside the
/// rows it adds to), and one over the middle column and the preview together,
/// as Finder's is over its files and its preview pane (Preview). There, what
/// makes documents comes first, as Mail's New Message does; then, after a
/// space, Get Info, More and Preview, and at the trailing edge the search field (Search). How the list is
/// shown is chosen in the View menu alone (as Paragraphs … as Websites), as
/// Music's playlists' views are. Preview, Add to Favorites, Bookmark Card, Make Missing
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
private struct BrowserToolbar: ViewModifier {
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
        preview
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

    /// View ▸ Show/Hide Preview as Finder's Preview item, with its name and
    /// symbol, for people who add it, as Finder has it: at the trailing edge,
    /// over the preview, and there while the preview is hidden, as the sidebar
    /// button is at the leading edge.
    private var preview: some CustomizableToolbarContent {
        ToolbarItem(id: "preview") {
            Button("Preview", systemImage: "sidebar.trailing") { browser.showsPreview.toggle() }
                .help(browser.showsPreview ? "Hide Preview" : "Show Preview")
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
                } else if let item = browser.listedPage {
                    ListMenuItems(model: model, browser: browser, item: item, inSidebar: false)
                }
            }
            .menuIndicator(.hidden)
            .disabled(browser.pageDocument == nil && !ListMenuItems.apply(to: browser.listedPage, browser, model))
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
private struct Search: ViewModifier {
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

/// The context menu of a title, a paragraph card or a card, and the More
/// menu of a document's page: the menu bar's commands for the document it
/// belongs to (Context menus: every item is in the menu bar too, an item that
/// doesn't apply is left out where the menu bar dims it, and no keyboard
/// shortcuts), in File's order. Add to Dossier, first, starts with New
/// Dossier, as Photos' Add To starts with New Album and Music's Add to
/// Playlist with New Playlist; the menu bar's New Dossier from Selection
/// names a selection, which a page doesn't have. Open Document has only the
/// copies the document has. Change Tier, Study Next, Set Reminder…, Postpone
/// Document and Unbury Cards are left out where they don't apply: for a
/// document with no cards, with no new cards, with no cards never studied,
/// or with no buried cards (BrowserModel.progress(of:)). Postpone Document,
/// Set Reminder… and Delete from Collection are left out for the document of
/// the card the study window shows. In a dossier's list, Remove from Dossier
/// takes the document out of it, as Photos' Remove from Album takes a photo
/// out of an album. Delete from Collection is last, as Delete from Library is
/// near the end of a song's in Music. For several titles selected, the items
/// that apply to them all, as Finder's and Music's menus for several items:
/// Add to Dossier, Get Info (Music's Get Info for several songs), Change Tier
/// (their Tier checked if they have one Tier), Study Next, Postpone
/// Documents, Unbury Cards, Remove from Dossier and Delete from Collection;
/// not the items for one document, Open Document, Show Statistics and Set Reminder….
/// In the More menu of a document's page searched, Add to Favorites adds the search, and Save as a
/// Smart Dossier saves it.
private struct DocumentMenuItems: View {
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
private struct ListMenuItems: View {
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

/// The name of a dossier just made or being renamed, in a field in its
/// sidebar row with the name selected, as Notes' new folder has its name: Return or clicking elsewhere
/// keeps what is typed (an empty name keeps the one it had), Esc keeps the
/// name it had.
private struct DossierNameField: View {
    let browser: BrowserModel
    let dossier: IRDossier
    /// Gives the middle column's list the keyboard once the name is kept
    /// with Return, Esc or another row chosen, as the sidebar doesn't keep it.
    let leave: () -> Void

    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $name)
            .focused($focused)
            .onAppear { name = dossier.name }
            // The field takes the keyboard once its row has appeared (task(priority:_:)): asked for
            // as the row appears (onAppear), the keyboard isn't given, and the name isn't selected.
            .task { focused = true }
            .onSubmit {
                done()
                leave()
            }
            .onExitCommand {
                browser.namingDossier = nil
                leave()
            }
            .onChange(of: focused) { if !focused { done() } }
            // Choosing another row is clicking elsewhere too; the field keeps
            // the keyboard then (BrowserView's sidebar), so it ends here.
            .onChange(of: browser.selection) {
                done()
                leave()
            }
    }

    private func done() {
        guard browser.namingDossier?.id == dossier.id else { return }
        browser.rename(dossier.id, to: name)
        browser.namingDossier = nil
    }
}

/// File ▸ Set Reminder…, for one document: the first and the last day its
/// cards never studied fall due on, From and To, as Calendar's event has its
/// start and end, each in the system's date field with its calendar to choose
/// from (DatePicker; the Human Interface Guidelines' graphical picker for a
/// range is AppKit's alone, NSDatePicker's range mode). Under them, how many
/// cards that is a day on average, before Set Reminder is clicked; and what
/// else it does. From is today at the
/// earliest; To, From at the earliest, and follows it.
private struct ReminderSheet: View {
    @State var draft: BrowserModel.ReminderDraft
    let cancel: () -> Void
    let save: (BrowserModel.ReminderDraft) -> Void

    var body: some View {
        Form {
            Section {
                DatePicker("From", selection: $draft.first, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                DatePicker("To", selection: $draft.last, in: draft.first..., displayedComponents: .date)
            } header: {
                Text("Set a reminder for “\(draft.document.title)”")
                    .font(.headline)
                    .lineLimit(2)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(perDay)
                    Text("The \(plural(draft.cards, "card")) you haven’t studied \(draft.cards == 1 ? "becomes" : "become") due on these days, in their order in the document. The cards you have studied keep their schedules.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(width: 420)
        .padding(20)
        .onChange(of: draft.first) { if draft.last < draft.first { draft.last = draft.first } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: cancel)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Set Reminder") { save(draft) }
            }
        }
    }

    /// "About 2.5 cards a day", over the days chosen.
    private var perDay: String {
        let average = Double(draft.cards) / Double(draft.days)
        let number = average.formatted(.number.precision(.fractionLength(0...1)))
        return "About \(number) \(average == 1 ? "card" : "cards") a day, over \(plural(draft.days, "day"))."
    }
}

/// Get Info for several documents, as Music's for several songs: a title
/// with how many ("3 Documents", as Music's "%S Items"), and the fields they
/// can share, each with their value if they all have it, else empty with
/// "Mixed" in it, as in Music. A field changed is saved for them all; one left
/// as it was keeps each document's own.
private struct SeveralInfoSheet: View {
    let browser: BrowserModel
    @State var draft: BrowserModel.SeveralInfoDraft
    let save: (BrowserModel.SeveralInfoDraft) -> Void

    /// A field, which suggests the documents' values for it as one document's Get Info does; none for the date.
    private func field(_ title: String, _ field: BrowserModel.SeveralInfoDraft.Field, prompt: String? = nil) -> some View {
        TextField(
            title, text: Binding { draft.values[field, default: ""] } set: { draft.values[field] = $0 },
            prompt: draft.mixed.contains(field) ? Text("Mixed") : prompt.map { Text($0) })
            .suggesting(
                field.gathering.map { browser.infoValues[$0] } ?? [], for: draft.values[field, default: ""],
                severalNames: field == .author)
    }

    var body: some View {
        Form {
            Section {
                field("Authors", .author)
                field("Date Published", .date, prompt: "YYYY-MM-DD or YYYY")
                field("Subject", .subject)
                field("Classification", .classification)
                field("Type", .type)
            } header: {
                Text("\(draft.documentIDs.count) Documents").font(.headline)
            }
        }
        .frame(minWidth: 420)
        .padding(20)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { browser.severalInfoDraft = nil }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(draft) }
                    .disabled(!draft.dateIsValid)
            }
        }
    }
}

/// Get Info for a search: its name, and its query, the search Anki makes of it as Anki's browser shows it, as text
/// that can be selected and copied but not changed, to search for the same paragraph cards in Anki; no
/// query where Anki's search can't name the page's paragraph cards (Today, Recently Studied, Bookmarks). SwiftUI
/// has no text field that can't be edited: one given a constant still takes what is typed (macOS 27).
/// Nothing in the sheet is edited, so it has Done alone. A grouped form, as System Settings shows a
/// value that can't be changed: the search's name heads its group, and Query and its value share
/// the group's row, as About's Serial Number does. A sheet shows no navigation title (macOS 27).
private struct SearchInfoSheet: View {
    let info: BrowserModel.SearchInfo
    let done: () -> Void

    var body: some View {
        Form {
            Section(info.name) {
                if let search = info.search {
                    LabeledContent("Query") {
                        Text(search).textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: done)
            }
        }
    }
}

/// A document dragged from a list's documents to a dossier in the sidebar.
struct DocumentDrag: Codable, Transferable {
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .pilcrowDocument)
    }
}

extension UTType {
    /// Pilcrow's own type for a dragged document, declared in its Info.plist (build-app.sh).
    static let pilcrowDocument = UTType(exportedAs: "local.ankimac.ir.document")
}

/// The list chosen in the sidebar (Today, Recently Studied, Collection or a dossier): its
/// title, with under it its documents, or their paragraph cards (in their
/// list's default sort, ParagraphRow.defaultSort), as the View menu chooses. Or Tiers: its title, as Today has it but with
/// no image, and every document under its Tier.
/// A document's page is opened over either, and an author's, a classification's, a subject's, a
/// type's or a website's over a list shown as those, and a search's over a list or a document's page,
/// in a navigation stack in the column (NavigationStack), whose back button in the toolbar goes back
/// to the page as it was left.
private struct DocumentPane: View {
    @Bindable var browser: BrowserModel
    var focus: FocusState<BrowserView.Pane?>.Binding
    let study: (StudySource) -> Void
    /// The browser's toolbar, which the list and a document's page each have.
    let toolbar: BrowserToolbar

    /// Which columns the tables show, in what order and how wide, as the
    /// person arranged them (Control-click a column header), kept from one
    /// launch to the next as Finder keeps its columns: one arrangement each
    /// for the documents, Paragraphs, the Tiers and a document's page, as Music's
    /// lists each have their own columns. (A table writes its columns' widths
    /// as it is laid out, so tables sharing one would take each other's
    /// widths, a table being put away its narrowest.)
    /// TableColumnCustomization, in the app's storage as SwiftUI keeps it.
    @AppStorage("titleColumns") private var titleColumns = TableColumnCustomization<BrowserModel.TitleRow>()
    @AppStorage("paragraphColumns") private var paragraphColumns = TableColumnCustomization<BrowserModel.ParagraphRow>()
    // Not "tierColumns", the arrangement of Tiers' columns while they were the documents' and Progress,
    // Comprehension and Health showed: it would keep them shown beside the schedule's.
    @AppStorage("tierScheduleColumns") private var tierColumns = TableColumnCustomization<BrowserModel.TitleRow>()
    @AppStorage("pageColumns") private var pageColumns = TableColumnCustomization<BrowserModel.ParagraphRow>()

    // The lists stay in place while another list is read, with the loading
    // or empty state over them, so they keep keyboard focus and AppKit isn't
    // asked to rebuild them in the middle of the sidebar's selection change:
    // going from one list to another changes the rows, not the views.
    var body: some View {
        NavigationStack(path: $browser.path) {
            Group {
                // A document chosen in Favorites has its page in place of the sidebar's list.
                if browser.sidebarPage?.document != nil {
                    shownDocumentPage
                } else {
                    listPage(shows: browser.listedPosition.depth == 0)
                }
            }
            .navigationDestination(for: BrowserModel.Page.self) { page in
                switch page {
                case .document, .search(.document):
                    shownDocumentPage
                case .list, .search:
                    listPage(shows: browser.listedPathPage == page)
                }
            }
        }
        // A column header clicked (BrowserModel.titleSort).
        .onChange(of: browser.titleSort) { browser.sortRows() }
        .onChange(of: browser.infoSort) { browser.sortRows() }
        .onChange(of: browser.paragraphSort) { browser.paragraphSortChanged() }
        .onChange(of: browser.pageSort) { browser.pageSortChanged() }
        // A table made anew for another list, a new sort or another view has the keyboard if the
        // one it replaced had it. SwiftUI still has the middle column focused, in the table that
        // is gone, so the focus is cleared and given again. Not on opening a page or going back:
        // the new page's table comes in with the navigation stack's animation, and focus given
        // before it is there goes to nothing while saying the list has it, so the next click in
        // the list didn't take the keyboard (macOS 27). A page opened or gone back to takes it
        // when clicked.
        .onChange(of: browser.paragraphTableID) { keepFocus() }
        .onChange(of: browser.listView) { keepFocus() }
        .onChange(of: browser.pageTableID) { keepFocus() }
    }

    private func keepFocus() {
        guard focus.wrappedValue == .list else { return }
        focus.wrappedValue = nil
        Task { focus.wrappedValue = .list }
    }

    /// The sidebar's list, or a list page opened over it. Each shows the list when it is the one shown
    /// there (BrowserModel.listedPosition), and nothing while another is shown over it or is being read
    /// for it. The sidebar's list stays while another row's is read.
    private func listPage(shows: Bool) -> some View {
        Group {
            if shows {
                if browser.list != nil {
                    lists
                } else if browser.tiers != nil {
                    tierList
                }
            }
        }
        // A row Pilcrow chose comes into sight, the list scrolled only as far as it takes, as scrollTo
        // does with no anchor (BrowserModel.rowToReveal). Around the lists, as a switch of view makes
        // a new table: the reader stays, and the new table is in it when the row is revealed.
        .scrollsToRevealedRow(browser.rowToReveal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let error = browser.error {
                errorView(error)
            } else if browser.loading {
                ProgressView()
            } else if shows, browser.listFindsNothing {
                // Under the header, over where the rows would be, as Music's search shows No Results.
                ContentUnavailableView.search(text: browser.listedPosition.query)
                    .padding(.top, ListHeader.height)
            }
        }
        .modifier(toolbar)
    }

    /// A document's page, with the browser's toolbar, and an error over it if the documents couldn't be read.
    private var shownDocumentPage: some View {
        documentPage
            .overlay {
                if let error = browser.error { errorView(error) }
            }
            .modifier(toolbar)
    }

    private func errorView(_ error: String) -> some View {
        ContentUnavailableView(
            "Couldn’t Read the Documents", systemImage: "exclamationmark.triangle", description: Text(error))
    }

    /// A document's page: its title, and under it its classification and subject, and the
    /// Study button, in a header at the top of the list, the title after the leeches' mark
    /// if one of its cards is a leech (LeechMark); then its paragraph cards in its order,
    /// none selected to begin with. Clicking the title deselects the
    /// paragraph card, so the right pane shows the document. Behind the title is the document's
    /// largest image, if it has one. No Progress, Comprehension or Health is under the title:
    /// the percentages are in the columns of its list, and in Show Statistics.
    /// It shows at once what it has, as the Human Interface Guidelines ask
    /// (Loading: show something as soon as possible): the header and image, with the Study
    /// button dimmed, and a progress indicator where the paragraph cards will be, until the cards are read.
    /// The header is above the table, fixed, as a list's is: a table's rows
    /// are its columns' cells, with no row across them all.
    private var documentPage: some View {
        VStack(spacing: 0) {
            if let document = browser.pageDocument {
                let contents = browser.pageContents
                ListHeader(
                    height: ListHeader.documentHeight, title: browser.pageTitle,
                    subtitle: [document.subject, document.classification].compactMap(\.self),
                    leeches: browser.pageLeeches, loading: contents == nil, imageDocument: document, action: { browser.pageParagraphSelection = [] },
                    study: StudyButton(
                        browser: browser, list: browser.studyTarget(of: browser.shownDocumentPage ?? .document(document.id)),
                        study: study))
                .movesFocus(focus, to: .list)
                if contents != nil {
                    paragraphTable(
                        browser.pageRows, selection: $browser.pageParagraphSelection, sortOrder: $browser.pageSort,
                        columns: $pageColumns)
                    .id(browser.pageTableID)
                    .overlay {
                        if browser.pageFindsNothing { ContentUnavailableView.search(text: browser.pageQuery) }
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
    /// The list's title across the column, fixed, and under it its paragraph
    /// cards, its documents, or their authors, subjects, classifications, websites
    /// or types, as the View menu chooses (as Paragraphs … as Types).
    /// Choosing a title shows the document on the right, and its image behind
    /// the list's title; switching between views changes neither, as Xcode's
    /// navigators leave its editor.
    private var lists: some View {
        VStack(spacing: 0) {
            let nameField = titleNameField
            ListHeader(
                title: browser.listTitle, nameField: nameField, imageDocument: browser.listDocument,
                study: StudyButton(browser: browser, list: browser.studyTarget(of: browser.listedPage ?? .today), study: study))
            .movesFocus(focus, to: .list, unless: nameField != nil)
            if browser.listView == .paragraphs {
                paragraphTable(
                    browser.paragraphRows, selection: $browser.listParagraphSelection,
                    sortOrder: $browser.paragraphSort, columns: $paragraphColumns)
                .id(browser.paragraphTableID)
            } else if let field = browser.listView.field {
                // A table of its own for each view, as as Documents and as Paragraphs have, so a switch
                // between two of them makes a new one too, which the row chosen is revealed in.
                infoTable(field).id(field)
            } else {
                titleTable
            }
        }
    }

    /// The dossier's name in a field in its title, while it is typed there (DossierNaming).
    private var titleNameField: DossierNameField? {
        guard let dossier = browser.listedDossier, browser.namingDossier == .init(id: dossier.id, inSidebar: false)
        else { return nil }
        return DossierNameField(browser: browser, dossier: dossier) { focus.wrappedValue = .list }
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
    private var tierList: some View {
        VStack(spacing: 0) {
            ListHeader(height: 0, title: browser.listTitle, imageDocument: nil, study: nil)
                .movesFocus(focus, to: .list)
            if let schedule = browser.tierSchedule {
                TierChart(
                    schedule: schedule,
                    titles: Dictionary(browser.documents.map { ($0.id, $0.title) }) { first, _ in first },
                    dailyNewCards: browser.dailyNewCards, selection: browser.titleSelection,
                    insets: EdgeInsets(
                        top: 0, leading: ListHeader.insets.leading, bottom: 4, trailing: ListHeader.insets.trailing))
                // The chart takes the room first (View.layoutPriority); the documents get the rest.
                .layoutPriority(1)
            }
            tierTable
                .frame(minHeight: 140)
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
    private var titleTable: some View {
        Table(
            of: BrowserModel.TitleRow.self, selection: $browser.titleSelection, sortOrder: $browser.titleSort,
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
            titleRows(browser.titleRows)
        }
        .focused(focus, equals: .list)
        .opensDocuments(browser)
    }

    /// The list as authors, subjects, classifications, websites or types: their names, as Music shows a
    /// playlist as Artists, sorted as the list's documents are. One is chosen at a time, the first to
    /// begin with, and the right pane shows its documents, as Music shows the chosen artist's songs.
    /// Double-clicking one, or Return, opens its page over the list, as a title opens its document's:
    /// its list as its row in Favorites shows it, as Finder opens a folder from a list in its own view.
    /// Control-clicking one, or one of several selected, has Add to Favorites for them (FavoriteButton).
    private func infoTable(_ field: IRInfoField) -> some View {
        Table(browser.infoRows, selection: $browser.infoSelection, sortOrder: $browser.infoSort) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { row in
                Text(row.name)
                    .lineLimit(1)
                    .movesFocus(focus, to: .list)
            }
            .customizationID("name")
        }
        .focused(focus, equals: .list)
        // Add to Favorites, for the one Control-clicked or those selected, in the list's order.
        .contextMenu(forSelectionType: String.self) { names in
            let ordered = browser.infoRows.map(\.name).filter(names.contains)
            if browser.showsFavorites, !ordered.isEmpty {
                FavoriteButton(browser: browser, items: ordered.map { .info(field, $0) })
            }
        } primaryAction: { names in
            if let name = names.first { browser.open(.info(field, name)) }
        }
    }

    /// Documents' rows, which can be dragged to a dossier.
    private func titleRows(_ rows: [BrowserModel.TitleRow]) -> some TableRowContent<BrowserModel.TitleRow> {
        ForEach(rows) { row in
            TableRow(row).draggable(DocumentDrag(id: row.document.id))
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
    private var tierTable: some View {
        let schedule = browser.tierSchedule
        return Table(
            of: BrowserModel.TitleRow.self, selection: $browser.titleSelection,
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
            ForEach(Array(browser.tierRows.enumerated()), id: \.offset) { tier, rows in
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
        .focused(focus, equals: .list)
        .opensDocuments(browser)
    }

    /// Paragraph cards, a row each, with their columns: the bookmark (a filled
    /// bookmark on the paragraph card itself, a half-filled one on a card made
    /// from its paragraph only, as Monokakido's Dictionaries tells an entry
    /// bookmarked from one with a bookmarked example; none for neither), the paragraph number (the paragraph
    /// card's number in its document, as the document's page numbers them), Text
    /// (its first line, after the leeches' mark if one of its cards is a leech, LeechMark),
    /// Due Date, Last Studied and Date Created; sorted and arranged as the documents are (titleTable).
    /// The bookmark, the paragraph number and Text show to begin with. The bookmark's column is
    /// first and has the symbol for its heading, as Mail's flag column has
    /// the flag, and the paragraph number's has the pilcrow (¶); sorted, the paragraph cards bookmarked themselves come first.
    /// The bookmark's column is as wide as the symbol, and the paragraph
    /// number's as a four-digit number.
    /// Columns of numbers and dates have a largest width, so the Text column
    /// takes the room the table has over, as Finder's Name does; and every
    /// other column is at least as wide as its heading (11-point text, with room
    /// for the sort indicator), as a table made narrow and widened again
    /// leaves its columns at their least.
    private func paragraphTable(
        _ rows: [BrowserModel.ParagraphRow], selection: Binding<Set<String>>,
        sortOrder: Binding<[KeyPathComparator<BrowserModel.ParagraphRow>]>, columns: Binding<TableColumnCustomization<BrowserModel.ParagraphRow>>
    ) -> some View {
        Table(
            rows, selection: selection, sortOrder: sortOrder,
            columnCustomization: columns
        ) {
            TableColumn(Text(Image(systemName: "bookmark")).accessibilityLabel("Bookmark"), value: \.bookmark) { row in
                BookmarkMark(state: row.bookmark)
                    .movesFocus(focus, to: .list, alignment: .center)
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
                    LeechMark(leeches: row.leeches)
                    cell(row.text, dimmed: row.card.isBuried)
                }
            }
            .width(min: 120, ideal: 300)
            .customizationID("text")
            .disabledCustomizationBehavior(.visibility)
            TableColumn("Due Date", value: \.due) { row in
                cell(row.card.due?.formatted(date: .abbreviated, time: .omitted) ?? "", dimmed: row.card.isBuried)
            }
            .width(min: 74, ideal: 110, max: 140)
            .customizationID("due")
            .defaultVisibility(.hidden)
            // When its cards were last studied, as Music's Last Played; Recently Studied's are sorted by it,
            // the most recent first, to begin with.
            TableColumn("Last Studied", value: \.lastStudiedValue) { row in
                cell(row.lastStudied?.formatted(date: .abbreviated, time: .shortened) ?? "", dimmed: row.card.isBuried)
            }
            .width(min: 94, ideal: 160, max: 200)
            .customizationID("lastStudied")
            .defaultVisibility(.hidden)
            // When the paragraph card was made: import makes a document's in their order, so every list's
            // Paragraphs but Recently Studied's are sorted by it to begin with.
            TableColumn("Date Created", value: \.created) { row in
                cell(row.created.formatted(date: .abbreviated, time: .shortened), dimmed: row.card.isBuried)
            }
            .width(min: 94, ideal: 160, max: 200)
            .customizationID("created")
            .defaultVisibility(.hidden)
        }
        .focused(focus, equals: .list)
        // Study ▸ Study Paragraph, as Study, for the paragraph card and its cards; then its document's items,
        // as the menu bar has them while the paragraph card is selected. Control-clicking one of several selected
        // has the items for their documents, as for titles (opensDocuments), and no Study: one paragraph is
        // studied at a time (BrowserModel.studySource(paragraph:)). Double-clicking a paragraph card, or Return on
        // it, studies it, as double-clicking a song in Music plays it: the table's primary action
        // (contextMenu(forSelectionType:menu:primaryAction:)).
        .contextMenu(forSelectionType: String.self) { ids in
            let chosen = rows.filter { ids.contains($0.id) }
            if !chosen.isEmpty {
                // Left out with nothing to study (its cards all buried or suspended), where the menu bar dims it.
                if chosen.count == 1, chosen[0].isStudiable {
                    Button("Study") { studyParagraph(chosen[0]) }
                    Divider()
                }
                DocumentMenuItems(browser: browser, documentIDs: BrowserModel.documentIDs(of: chosen))
            }
        } primaryAction: { ids in
            let chosen = rows.filter { ids.contains($0.id) }
            if chosen.count == 1 { studyParagraph(chosen[0]) }
        }
    }

    /// Studies the paragraph card and its cards in the study window, which
    /// opens, or leaves the card it shows for them (CollectionModel.study).
    private func studyParagraph(_ row: BrowserModel.ParagraphRow) {
        Task { if let source = await browser.studySource(paragraph: row) { study(source) } }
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
    /// Size and Music's track numbers are, in digits of one width. A buried paragraph card's
    /// row is dimmed, as Music dims a song it can't play now and Finder a file it is still
    /// copying: there, but not to be used yet. No mark, as nothing is to be done about it;
    /// the card's status in the right pane says Buried.
    private func cell(_ text: String, numeric: Bool = false, dimmed: Bool = false) -> some View {
        Text(text)
            .foregroundStyle(dimmed ? .secondary : .primary)
            .lineLimit(1)
            .monospacedDigit()
            .movesFocus(focus, to: .list, alignment: numeric ? .trailing : .leading)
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
private struct LeechMark: View {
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

/// The list's name, or a document's title and under it its subject and
/// classification, with the Study button under them, over the largest image
/// (DocumentImage) of the document the right pane shows (on a document's page,
/// the document's), as Music sets an artist's name over their picture. Clicking
/// a document's title shows the document in the right pane: no paragraph card is
/// selected then. The header is the same height with an image or without, so it
/// doesn't change size as its image changes with the document on the right; a
/// name of more than two lines ends in an ellipsis (the standard truncation,
/// Text fields and truncationMode(_:)). No Progress, Comprehension or Health is
/// under a name: they are in the columns of the documents' rows, and in Show
/// Statistics.
/// Over a picture the text is dark or light, whichever reads on the picture's
/// color (HeaderPicture), as Music's pages turn light or dark with their
/// artwork's color whatever the Mac's appearance; with none, the title stands
/// on the column's own background.
private struct ListHeader: View {
    /// How far the title and the button are set in from the column's edges: as
    /// far as a row of an inset list is (measured on macOS 27). The picture isn't.
    static let insets = EdgeInsets(top: 14, leading: 16, bottom: 4, trailing: 16)
    /// A list's header's height: two thirds of a document's page's, so the lists get the room.
    static let height: CGFloat = 161
    /// A document's page's header's height, with room for two lines of title
    /// and the classification and subject. A column too narrow for those in a
    /// line makes it taller.
    static let documentHeight: CGFloat = 250

    var height: CGFloat = Self.height
    let title: String
    /// A dossier's name in a field, in place of its title, while it is typed (DossierNaming).
    var nameField: DossierNameField? = nil
    /// A document's classification and subject.
    var subtitle: [String] = []
    /// A document's leeches, for the mark before its title (LeechMark).
    var leeches = 0
    /// Whether the document's cards are still being read: the Study button is dimmed then.
    var loading = false
    /// The document to take the image from.
    let imageDocument: IRDocument?
    /// Clicking the title.
    var action: (() -> Void)? = nil
    /// None in Tiers.
    let study: StudyButton?

    @Environment(\.colorScheme) private var colorScheme
    /// The picture, and the document it is for, so another document's isn't
    /// shown while this one's is read.
    @State private var loaded: (id: String?, picture: DocumentImage.Picture?)?
    private var picture: DocumentImage.Picture? { loaded?.id == imageDocument?.id ? loaded?.picture : nil }
    /// The height of the title, the line under it and the button, which stand on the picture's color.
    @State private var textHeight: CGFloat = 0

    var body: some View {
        // The document's book face (bookCSS), at the Large Title size;
        // Japanese falls back to Hiragino Mincho, as on the page.
        let font = Font.custom("IowanOldStyle-Bold", size: 26, relativeTo: .largeTitle)
        let name = Text(title)
            .font(font)
            .lineLimit(2)
            .truncationMode(.tail)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                // Only the name shows the document, not the row or the button under it.
                if let nameField {
                    // The title as it is, but for the field's caret and selection, as Reminders' list title.
                    nameField
                        .font(font)
                        .textFieldStyle(.plain)
                } else if let action {
                    // A document's title, after the leeches' mark, on the title's first line.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        LeechMark(leeches: leeches)
                            .font(.title2)
                        name
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .onTapGesture(perform: action)
                            // The whole title, which two lines may cut short (an expansion tooltip: Entering data).
                            .help(title)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Shows the document")
                            .accessibilityAction(.default, action)
                    }
                } else {
                    name
                }
                // On one line if it fits, with Music's divider between them, as its album header has
                // "R&B/Soul · 2024 · Lossless"; else one under another, so no name breaks in two.
                if !subtitle.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Text(subtitle.joined(separator: " · "))
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(subtitle.indices, id: \.self) { Text(subtitle[$0]) }
                        }
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(subtitle.joined(separator: ", "))
                }
            }
            if let study { study.disabled(loading) }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .padding(Self.insets)
        .environment(\.colorScheme, picture.map { $0.isDark ? .dark : .light } ?? colorScheme)
        .background {
            if let picture {
                HeaderPicture(picture: picture, textHeight: textHeight + 20 + Self.insets.bottom)
            }
        }
        .task(id: imageDocument?.id) {
            var picture: DocumentImage.Picture?
            if let imageDocument { picture = await DocumentImage.picture(for: imageDocument) }
            loaded = (imageDocument?.id, picture)
        }
    }
}

/// A header's picture, drawn as Music draws an artist's at the top of their
/// page: whole and sharp at the top, across the column and up under the
/// toolbar, whose own bar, as SwiftUI draws it, is over it on every page
/// (Junichi's choice), within the header and nowhere else (not under the
/// sidebar: the Human Interface Guidelines ask that only of a full-screen
/// background, Layout); then blurring more and more toward the title, and
/// turning into the picture's own color behind the title and the button, so
/// that they read on it whatever the picture shows. Music's color fills its
/// whole page; here it turns into the column's own background at the foot of
/// the header, so that the list under it looks the same whichever document is
/// chosen.
private struct HeaderPicture: View {
    let picture: DocumentImage.Picture
    /// The height, from the bottom, that stands on the color alone: the title
    /// and what is under it.
    let textHeight: CGFloat

    /// How far above the title the picture starts to blur.
    private static let blurRise: CGFloat = 36
    /// How far above the title the color starts to show.
    private static let colorRise: CGFloat = 24
    /// The foot of the header, under the Study button, where the color turns
    /// into the column's background.
    private static let foot: CGFloat = 24

    var body: some View {
        GeometryReader { layers(in: $0.size) }
            .ignoresSafeArea(edges: .top)
            .accessibilityHidden(true)
    }

    private func layers(in size: CGSize) -> some View {
        let image = Image(decorative: picture.image, scale: 1)
        let (red, green, blue) = picture.color
        // Heights from the top, and the gradients' stops as fractions of the whole.
        let title = max(0, size.height - textHeight)
        let solid = size.height - Self.foot
        let colorStart = max(0, title - Self.colorRise)
        let blurStart = max(0, title - Self.blurRise)
        func at(_ y: CGFloat) -> CGFloat { size.height > 0 ? min(1, max(0, y / size.height)) : 0 }
        func ramp(from top: CGFloat, to bottom: CGFloat, _ from: Color = .clear, _ to: Color = .black) -> LinearGradient {
            LinearGradient(
                stops: [.init(color: from, location: at(top)), .init(color: to, location: at(bottom))],
                startPoint: .top, endPoint: .bottom)
        }
        return ZStack {
            image.resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
            image.resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .blur(radius: 24, opaque: true)
                .mask(ramp(from: blurStart, to: solid))
            Color(.sRGB, red: red, green: green, blue: blue)
                .mask(ramp(from: colorStart, to: solid))
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .mask(ramp(from: size.height - Self.foot, to: size.height, .black, .clear))
    }
}

/// The Study button under a list's or a document's title, for the choices it
/// has (BrowserModel.studyChoices), as the Play button was in Keynote's
/// toolbar: a click studies the cards of the choice it shows; its menu has the
/// choices (All, New and Review on the Today page, New and Review on a
/// document's page), and choosing one studies those cards at once and makes it
/// the button's choice (Pull-down buttons). Pull-down buttons asks for three
/// items or more because people have to open the menu before they can do
/// anything; this button does its choice with a click, so two are enough. With
/// one choice, Review, it is a plain button. A choice with nothing to study is
/// dimmed. SwiftUI's Menu with a primary action: the click is the primary
/// action, the menu is on the indicator.
private struct StudyButton: View {
    @Bindable var browser: BrowserModel
    let list: BrowserModel.StudyTarget
    let study: (StudySource) -> Void

    var body: some View {
        let choices = BrowserModel.studyChoices(for: list)
        let choice = browser.studyChoice(for: list)
        Group {
            if choices.count > 1 {
                Menu {
                    ForEach(choices, id: \.self) { option in
                        Button(option.title) { start(option) }
                            .disabled(!browser.canStudy(option))
                    }
                } label: {
                    label(choice)
                } primaryAction: {
                    start(choice)
                }
                .menuStyle(.button)
            } else {
                Button { start(choice) } label: { label(choice) }
                    .disabled(!browser.canStudy(choice))
            }
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .help("Study \(choice.title)")
        .accessibilityLabel("Study \(choice.title)")
    }

    /// Its choice, after the play symbol.
    private func label(_ choice: BrowserModel.StudyChoice) -> some View {
        Label(choice.title, systemImage: "play.fill")
            .labelStyle(.titleAndIcon)
    }

    private func start(_ choice: BrowserModel.StudyChoice) {
        if let source = browser.choose(choice) { study(source) }
    }
}

/// The selected card as it is studied (its paragraph alone, without the rest
/// of the document), with Flip to turn it between its front and back, and
/// below it the paragraph card's cards. With no card selected, the list's
/// documents instead, a page each, as they are now, with the edits made while
/// studying; on a document's page, that document.
private struct CardPane: View {
    @Bindable var browser: BrowserModel
    var focus: FocusState<BrowserView.Pane?>.Binding

    @State private var page = CardPage()
    /// Whether the preview shows the card's back. Each card is shown front first.
    @State private var answerSide = false

    var body: some View {
        Group {
            // With no paragraph card selected there are no cards to list, so the document has the whole pane.
            if browser.paragraph == nil {
                preview
            } else {
                VSplitView {
                    preview
                        .frame(maxWidth: .infinity, minHeight: 160, idealHeight: 400, maxHeight: .infinity)
                        // The preview takes the room first (View.layoutPriority); the card list gets the rest.
                        .layoutPriority(1)
                    cardList
                }
            }
        }
        .onChange(of: browser.card?.id) { answerSide = false }
    }

    @ViewBuilder
    private var preview: some View {
        if let card = browser.card {
            VStack(spacing: 0) {
                HStack {
                    Text(card.card.kind.rawValue).fontWeight(.semibold)
                    Spacer()
                    Text(card.status)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                // Drawn as the study window draws it: its paragraph in the whole document, the
                // rest dimmed, scrolled to the middle of the view.
                CardWebView(
                    page: page,
                    // Each side of a card, and each reading of the document, is new content to the web view.
                    display: IRPage.display(
                        id: Self.displayID(card.id, answerSide, browser.documentRevision), card: card.card,
                        document: browser.documentHTML, answerSide: answerSide, pick: 0, preview: true))
                // As in the study window, but with no ratings: it only turns the card over.
                .overlay(alignment: .bottom) {
                    Button("Flip") { answerSide.toggle() }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .padding(.bottom, 16)
                }
            }
        } else if browser.selectsSeveralParagraphs {
            // As for several titles, and Mail's "2 Mailboxes Selected".
            ContentUnavailableView(
                "\(browser.selectedParagraphRows.count) Paragraph Cards Selected", systemImage: "paragraphsign")
        } else if let document = browser.pageDocument {
            // At once: the file doesn't wait for the cards.
            let file = Self.file(of: document)
            DocumentPageView(file: file, modified: DocumentPageView.modified(file))
        } else if browser.selectsSeveral {
            // As Mail's viewer shows "2 Mailboxes Selected" for several mailboxes.
            ContentUnavailableView("\(browser.selectedDocuments.count) Documents Selected", systemImage: "text.document")
        } else if !browser.previewPages.isEmpty {
            documents
        } else if browser.list != nil || browser.tiers != nil {
            ContentUnavailableView("No Documents", systemImage: "text.document")
        } else {
            // While the first list is read: a view with nothing in it, so the
            // pane keeps its width (inspectorColumnWidth), which
            // with no view at all is set on nothing, and the pane grew past
            // its widest.
            Color.clear
        }
    }

    /// The list's documents, in the order of the view's rows (previewPages), swiped between in
    /// the web page itself (DocumentPagerView).
    private var documents: some View {
        DocumentPagerView(
            files: browser.previewPages.map { page in
                let file = Self.file(of: page.document)
                return .init(id: page.id, title: page.document.title, url: file, modified: DocumentPageView.modified(file))
            },
            page: $browser.listPageID)
    }

    private var cardList: some View {
        // In place even when the card is deselected, for the same reasons as the paragraph cards.
        List(selection: $browser.cardID) {
            if !browser.cards.isEmpty {
                Section {
                    ForEach(browser.cards) { card in
                        VStack(alignment: .leading, spacing: 2) {
                            // A bookmarked card has the paragraph cards' filled bookmark at the trailing
                            // end of its first line, where Mail's message list has a message's flag; a
                            // leech, the leeches' mark before it, as its paragraph card and its document have.
                            HStack(alignment: .firstTextBaseline, spacing: LeechMark.spacing) {
                                LeechMark(ofCard: card.isLeech)
                                // Dimmed while it is buried, as its paragraph card's row is.
                                Text(card.title)
                                    .foregroundStyle(card.isBuried ? .secondary : .primary)
                                    .lineLimit(1)
                                if browser.bookmarks.contains(card) {
                                    Spacer()
                                    BookmarkMark(state: .itself)
                                }
                            }
                            Text("\(card.card.kind.rawValue) · \(card.status)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .movesFocus(focus, to: .cards)
                    }
                } header: {
                    Text("Cards \(Text("\(browser.cards.count)").foregroundStyle(.secondary).fontWeight(.regular))")
                }
            }
        }
        .focused(focus, equals: .cards)
        // Study ▸ Bookmark Card for the card, then its document's items, as for
        // the paragraph card the cards are listed for.
        .contextMenu(forSelectionType: Int64.self) { ids in
            if let id = ids.first, let card = browser.cards.first(where: { $0.id == id }) {
                Button(browser.bookmarks.contains(card) ? "Remove Bookmark" : "Bookmark Card") {
                    Task { await browser.toggleBookmark([card]) }
                }
                Divider()
                DocumentMenuItems(browser: browser, documentIDs: [card.card.docID])
            }
        }
        // At least as high as its header, which is drawn 28 points high (measured on macOS 27),
        // so the divider never reaches the window's edge (Human Interface Guidelines, Split views).
        .frame(maxWidth: .infinity, minHeight: 28, maxHeight: .infinity)
    }

    /// A document as it is now: the preview shows no other copy.
    private static func file(of document: IRDocument) -> URL {
        CollectionModel.media.documentURL(document.id)
    }

    private static func displayID(_ cardID: Int64, _ answerSide: Bool, _ revision: Int) -> Int {
        var hasher = Hasher()
        hasher.combine(cardID)
        hasher.combine(answerSide)
        hasher.combine(revision)
        return hasher.finalize()
    }
}

/// Documents side by side in one web page, a frame each, which the trackpad
/// swipes between as on the web: a horizontal scroll container that snaps to
/// whole pages (CSS Scroll Snap, scroll-snap-type), WebKit's own scrolling.
/// A sideways swipe over a document, which doesn't scroll sideways, goes on
/// to the container; up and down scroll the document. Each document is set
/// as a book (DocumentBook), and is loaded only as it comes
/// near (loading="lazy"). Each frame is as wide as the pane, also in a pane
/// narrower than a frame's own 300 pixels (min-width), which a flex item
/// doesn't otherwise shrink below.
/// The page stays below the toolbar. A web view under a toolbar keeps its
/// page's start below it, and WebKit draws a band in the page's color over
/// what scrolls in the page itself, not over a frame's own scrolling: a
/// document's text would pass under the toolbar's buttons (tried on macOS 27).
private struct DocumentPagerView: View {
    struct File: Hashable {
        let id: String
        let title: String
        let url: URL
        let modified: Date?
    }

    let files: [File]
    /// The document shown: followed when it changes, and set as pages are swiped.
    @Binding var page: String?

    @State private var pager: Pager?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            if let pager { WebView(pager.webPage) } else { Color.clear }
        }
        .onAppear {
            if pager == nil { pager = Pager() }
            update()
        }
        .onChange(of: files) { update() }
        .onChange(of: page) { update() }
    }

    private func update() {
        guard let pager else { return }
        pager.links.openURL = openURL
        pager.onPage = { page = $0 }
        if pager.files != files {
            pager.load(files, showing: page)
        } else if pager.page != page {
            pager.page = page
            pager.show(scrolling: true)
        }
    }

    /// The strip of frames, on the book's paper.
    private static func html(_ files: [File]) -> String {
        let frames = files.map { file in
            """
            <iframe src="\(escaped(file.url.lastPathComponent))" data-id="\(escaped(file.id))" \
            title="\(escaped(file.title))" loading="lazy"></iframe>
            """
        }
        return """
            <!doctype html>
            <html><head><meta charset="utf-8"><style>
            :root { color-scheme: light dark; background: #fffff8; }
            @media (prefers-color-scheme: dark) { :root { background: #151515; } }
            html, body { margin: 0; height: 100%; overflow: hidden; }
            #ir-pager { display: flex; height: 100%; overflow-x: auto; overflow-y: hidden;
                scroll-snap-type: x mandatory; overscroll-behavior-x: contain; }
            #ir-pager > iframe { flex: 0 0 100%; min-width: 0; height: 100%; border: 0;
                scroll-snap-align: start; scroll-snap-stop: always; }
            #ir-pager > iframe:not(.ir-loaded) { opacity: 0; }
            </style></head>
            <body><div id="ir-pager">\(frames.joined())</div></body></html>
            """
    }

    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("\"", with: "&quot;").replacing("<", with: "&lt;")
    }

    @MainActor
    final class Pager {
        let links = DocumentBook.Links()
        let webPage: WebPage
        var files: [File] = []
        /// The document shown, or to show once the page has loaded.
        var page: String?
        var onPage: (String) -> Void = { _ in }
        private let messages = Messages()

        init() {
            let configuration = DocumentBook.configuration()
            let controller = configuration.userContentController
            // The book's paper, and then the book, in the documents' frames only. A frame also
            // tells the strip of the wheel events it gets (irFollowing).
            controller.addUserScript(WKUserScript(
                source: """
                    if (window !== top) {
                    \(DocumentBook.paperScript)
                    addEventListener("wheel", () => top.postMessage("ir-swipe", "*"), { passive: true });
                    }
                    """,
                injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
            // Each frame is shown once its document has loaded, and until then the strip's paper
            // shows through: a frame waiting for its document holds an empty one, which declares
            // no color scheme, and is drawn on an opaque white canvas in Dark Mode (CSS Color
            // Adjustment, "Effects of the Used Color Scheme"). Until then the frame isn't drawn
            // (opacity), but is there to scroll: a frame hidden with visibility, and made visible
            // while it is in view, takes no scrolling from WebKit until the strip has moved to
            // another page (measured on macOS 27). Listened for from the start, as a
            // frame's load event doesn't bubble and can come before the strip's document ends.
            // The strip scrolls for the app too, to the title chosen in the list (show), and
            // that scroll isn't the person's: irFollowing is the document it is on its way to,
            // and until it rests there, where it rests isn't reported. A swipe on the way takes
            // over. A swipe over a document sends its wheel events to the document's frame, not
            // the strip, so each frame tells the strip of them (postMessage, above).
            controller.addUserScript(WKUserScript(
                source: """
                    let irFollowing = null;
                    const irSwipe = () => { irFollowing = null; };
                    document.addEventListener("wheel", irSwipe, { passive: true });
                    addEventListener("message", event => { if (event.data === "ir-swipe") { irSwipe(); } });
                    document.addEventListener("load", event => {
                        if (event.target.parentElement?.id === "ir-pager") { event.target.classList.add("ir-loaded"); }
                    }, true);
                    """,
                injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
            controller.addUserScript(WKUserScript(
                source: """
                    if (window !== top) {
                    \(DocumentBook.bookScript)
                    }
                    """,
                injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient))
            // The document the strip rests on, unless the app sent it there.
            controller.addUserScript(WKUserScript(
                source: """
                    const pager = document.getElementById("ir-pager");
                    let settling;
                    pager?.addEventListener("scroll", () => {
                        clearTimeout(settling);
                        settling = setTimeout(() => {
                            const id = pager.children[Math.round(pager.scrollLeft / pager.clientWidth)]?.dataset.id;
                            if (irFollowing !== null) {
                                if (id === irFollowing) { irFollowing = null; }
                            } else if (id) {
                                webkit.messageHandlers.pager.postMessage(id);
                            }
                        }, 150);
                    });
                    """,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            webPage = WebPage(configuration: configuration, navigationDecider: links)
            controller.add(messages, contentWorld: .defaultClient, name: "pager")
            messages.pager = self
        }

        /// Loads the strip, and shows the document at once once it has loaded.
        func load(_ files: [File], showing page: String?) {
            self.files = files
            self.page = page
            // A strip that didn't load has no document to show.
            Task {
                do {
                    for try await _ in webPage.load(html: DocumentPagerView.html(files), baseURL: MediaSchemeHandler.baseURL) {}
                    show()
                } catch {}
            }
        }

        /// Shows the document: scrolling there, so the pages are seen going by,
        /// when a title is chosen in the Today page's documents; at once when the pages load.
        func show(scrolling: Bool = false) {
            guard let page else { return }
            Task {
                _ = try? await webPage.callJavaScript(
                    """
                    const pager = document.getElementById("ir-pager");
                    const frame = [...(pager?.children ?? [])].find(frame => frame.dataset.id === id);
                    if (frame) {
                        irFollowing = Math.abs(pager.scrollLeft - frame.offsetLeft) < 1 ? null : id;
                        pager.scrollTo({ left: frame.offsetLeft, behavior: scrolling ? "smooth" : "instant" });
                    }
                    """,
                    arguments: ["id": page, "scrolling": scrolling], contentWorld: .defaultClient)
            }
        }

        /// The document the strip rests on, unless the app sent it there.
        private func rested(on id: String) {
            guard id != page else { return }
            page = id
            onPage(id)
        }

        /// The strip's messages; it holds the pager weakly, as the page's user content controller keeps it.
        private final class Messages: NSObject, WKScriptMessageHandler {
            weak var pager: Pager?

            func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
                guard let id = message.body as? String else { return }
                MainActor.assumeIsolated { pager?.rested(on: id) }
            }
        }
    }
}
