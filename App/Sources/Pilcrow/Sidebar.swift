import AnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// The sidebar: Today to Tiers, then Favorites and Dossiers. A view of its own, as the list and the preview
/// are, so what changes only here updates only this column. Clicking a section's arrow animates everything
/// SwiftUI updates with it, and when that takes in the list's table, the section's rows aren't cut off at their
/// heading but slide over the rows above it (macOS 27).
struct Sidebar: View {
    let model: CollectionModel
    @Bindable var browser: BrowserModel
    /// Whether the middle column's list has the keyboard (BrowserView).
    var focus: FocusState<Bool>.Binding

    var body: some View {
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
            // (SidebarItem.symbol), dragged into any order, as the dossiers are. Any page that can be a
            // favorite can be dropped between them (PageDrag), or on the heading, which puts it first. With
            // none, a row says so and takes the first: a section without rows takes no drop.
            if shows(.favorites) {
                Section("Favorites", isExpanded: expanded(.favorites)) {
                    ForEach(browser.favoriteItems, id: \.self, content: favoriteRow)
                        .onMove(perform: browser.moveFavorites)
                        .dropDestination(for: PageDrag.self) { pages, offset in
                            browser.putInFavorites(pages.map(\.page), at: offset)
                        }
                    if browser.favoriteItems.isEmpty {
                        Text("Drag items here")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .selectionDisabled()
                            .dropDestination(for: PageDrag.self, isEnabled: true) { pages, _ in
                                browser.putInFavorites(pages.map(\.page), at: 0)
                            }
                            .dropConfiguration { _ in DropConfiguration(operation: .copy) }
                    }
                }
            }
            if shows(.dossiers) {
                Section(isExpanded: expanded(.dossiers)) {
                    ForEach(browser.dossiers, content: dossierRow)
                        // Not onMove: a row it moves can't be dropped in another section (macOS 27, a bare
                        // SwiftUI app), and a dossier can be dropped in Favorites.
                        .dropDestination(for: DossierDrag.self) { dossiers, offset in
                            browser.moveDossiers(dossiers.map(\.id), to: offset)
                        }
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
            if browser.namingDossier == nil { focus.wrappedValue = true }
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

    /// A dossier, dragged into any order among the dossiers, or to Favorites (PageDrag); it takes titles
    /// dropped on it from a list's documents (as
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
                    DossierNameField(browser: browser, dossier: dossier) { focus.wrappedValue = true }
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
        .draggable(PageDrag(page: .dossier(dossier.id)))
    }
}

private extension View {
    /// A dossier's row in the sidebar takes titles dropped on it, as a copy (dropConfiguration): the
    /// documents stay where they were dragged from. macOS 26's dropDestination(for:isEnabled:action:)
    /// refuses a drop without a configuration; the older dropDestination(for:action:isTargeted:) is
    /// deprecated. Another row (no dossier, or a Smart Dossier) takes none.
    func takesDocuments(into dossierID: String?, _ browser: BrowserModel) -> some View {
        dropDestination(for: PageDrag.self, isEnabled: dossierID != nil) { pages, _ in
            if let dossierID { browser.add(pages.compactMap(\.document), to: dossierID) }
        }
        .dropConfiguration { _ in DropConfiguration(operation: .copy) }
    }
}

/// The name of a dossier just made or being renamed, in a field in its
/// sidebar row with the name selected, as Notes' new folder has its name: Return or clicking elsewhere
/// keeps what is typed (an empty name keeps the one it had), Esc keeps the
/// name it had.
struct DossierNameField: View {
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
            // the keyboard then (Sidebar), so it ends here.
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

/// What a row dragged stands for: the page it opens, whatever view its list is shown in. A title's is its
/// document's page, an author's or the like the list of their documents, and a dossier's in the sidebar its
/// list. Favorites takes any, and a dossier takes a document. A card's row opens no page, as double-clicking
/// it studies it, so it can't be dragged.
struct PageDrag: Codable, Transferable {
    let page: IRFavorite

    var document: String? { if case .document(let id) = page { id } else { nil } }
    var dossier: String? { if case .dossier(let id) = page { id } else { nil } }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .pilcrowPage)
        ProxyRepresentation { DossierDrag(id: $0.dossier ?? "") }
            .exportingCondition { $0.dossier != nil }
    }
}

/// A dossier's page, as the dossiers in the sidebar take it: no other page can be put among them.
struct DossierDrag: Codable, Transferable {
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .pilcrowDossier)
    }
}

extension UTType {
    /// Pilcrow's own types for a dragged page, declared in its Info.plist (build-app.sh).
    static let pilcrowPage = UTType(exportedAs: "local.ankimac.ir.page")
    static let pilcrowDossier = UTType(exportedAs: "local.ankimac.ir.dossier")
}
