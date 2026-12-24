import AnkiCore
import SwiftUI

/// The browser window, laid out like an album in Music but quieter: Today,
/// Collection and Tiers, the favorites and the dossiers in the sidebar, as Music has its playlists
/// there; the chosen list's cards or documents as the "tracks"; and the preview, the list's
/// documents, or the card selected in a list as Cards. Double-clicking a title opens its
/// document's page over the list, with a back button in the toolbar.
/// It is a split view of three columns, as the Human Interface Guidelines describe (Split
/// views, Sidebars) and as Mail's window is: each column keeps its selection highlighted, and
/// selecting in one fills the next. View ▸ Hide Sidebar hides the first. The preview, the last,
/// is always there: it is the document itself, not details about it, which an inspector is for.
struct BrowserView: View {
    let model: CollectionModel
    @Bindable private var browser: BrowserModel

    init(model: CollectionModel) {
        self.model = model
        browser = model.browser
    }

    /// Whether the middle column's list (the documents, the cards, a Tier or a document's page) has the
    /// keyboard, whose arrow keys move in it. Never the sidebar, as in Finder and Music: the arrow keys
    /// never choose a sidebar row, and a click in the sidebar leaves the keyboard in the list.
    @FocusState private var focus: Bool
    /// Whether the window has given the middle column's list the keyboard,
    /// which it does once, when the list is first read.
    @State private var focusedAtOpen = false
    @Environment(\.openWindow) private var openWindow
    /// Whether this window is the key window.
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model, browser: browser, focus: $focus)
                // 200 points to begin with, Finder's (TSidebarViewController's
                // defaultSidebarWidth), and at most 220, with the system's own
                // minimum. The minimum leaves room for the sidebar button in the
                // toolbar, which stays at its leading edge while the sidebar is
                // hidden (Toolbars: the leading edge's items are always available);
                // with Finder's 118 points the button went into the overflow menu.
                .navigationSplitViewColumnWidth(ideal: 200, max: 220)
        } content: {
            DocumentPane(browser: browser, focus: $focus, study: study, toolbar: BrowserToolbar(model: model, browser: browser))
                // Room for the titles and the columns shown to begin with. The preview has the rest,
                // as the message has in Mail, and takes what a wider window adds.
                .navigationSplitViewColumnWidth(min: 400, ideal: 620)
        } detail: {
            PreviewPane(browser: browser)
                // On this column, at whose end of the toolbar the field is, and not on each page of the
                // middle one: the field stays, with the keyboard in it, as typing opens a search's page.
                // On a page, each page pushed brings a field of its own, and the keys typed after the first
                // go nowhere; on the middle column's navigation stack, the toolbar has no field; and on the
                // split view, AppKit stops the app as it reopens the window with its last state, if the
                // toolbar can be customized (macOS 27, a bare split view too).
                .modifier(Search(browser: browser))
                // No narrower than Finder's preview pane (its split view item's minimum thickness). After
                // the search field: the split view takes no width from inside it.
                .navigationSplitViewColumnWidth(min: 240, ideal: 580)
        }
        // The window opens with the keyboard in the middle column's list, as
        // Finder's opens with it in the files, so the arrow keys go through the
        // titles at once (it had no first responder, and the arrow keys did
        // nothing until a list was clicked). Only once: a list read later
        // doesn't take the keyboard from where it is.
        .onChange(of: browser.listed == nil, initial: true) {
            guard !focusedAtOpen, browser.listed != nil else { return }
            focusedAtOpen = true
            focus = true
        }
        // The window's name is in the Window menu; the title bar stays empty, as in Music.
        .toolbar(removing: .title)
        // For the View menu's document items.
        .focusedSceneValue(browser)
        // As the collection opens or closes, and as each day begins, for Today and what is due.
        .task(id: model.day) { await browser.reload() }
        .task(id: browser.listPosition) { await browser.loadList() }
        .task(id: browser.contextDocID) { await browser.loadContents() }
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

    static let windowID = "browser"
    /// The browser's one customizable toolbar.
    static let toolbarID = "browser"
}
