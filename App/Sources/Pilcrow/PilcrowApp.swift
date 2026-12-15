import AnkiCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct PilcrowApp: App {
    @State private var model = CollectionModel()

    var body: some Scene {
        // The primary window (Human Interface Guidelines, Windows): it opens at
        // launch. The Window menu lists it, to open it or bring it to the front
        // (The menu bar).
        Window("Browser", id: BrowserView.windowID) {
            BrowserView(model: model)
                // At least 1300 points wide, so the sidebar and the preview at their widest (220 and
                // 460 points) and the list all fit. When the preview is dragged wider than a narrower window has
                // room for, AppKit stops the app while it updates the window's constraints (macOS 27;
                // a bare split view with an inspector does the same at 800 points, and not at 1300,
                // tried 2026-12-13).
                .frame(minWidth: 1300, minHeight: 500)
                .task { await model.openAtLaunch() }
                .modifier(DayWhenActive(model: model))
        }
        .defaultSize(width: 1400, height: 800)
        .defaultLaunchBehavior(.presented)
        .commands {
            MenuCommands(model: model)
            // View ▸ Show/Hide Toolbar and Customize Toolbar… for the browser's toolbar.
            ToolbarCommands()
            // View ▸ Show/Hide Sidebar (⌃⌘S), as Finder's and Music's View menus have it
            // (Human Interface Guidelines, Sidebars: Show Sidebar and Hide Sidebar in the View menu).
            SidebarCommands()
            // Edit ▸ Find, Spelling and Grammar, Substitutions, Transformations and Speech: the system's,
            // as TextEdit and Safari have them, for the paragraph being edited and the text fields.
            TextEditingCommands()
        }
        // An auxiliary window, for the one task of studying: only studying
        // opens it (so it isn't in the Window menu), and closing it ends studying.
        Window("Study", id: ContentView.windowID) {
            ContentView(model: model)
                .modifier(DayWhenActive(model: model))
        }
        // Its width is its content's (ContentView); its height, at least 400 points, is the user's.
        .windowResizability(.contentSize)
        .defaultSize(width: 1000, height: 700)
        .defaultLaunchBehavior(.suppressed)
        // A window people work in on its own, not one that goes with the browser, which a second
        // Window scene is taken for (windowManagerRole: the scene's type and place decide). As the
        // browser's associate, Stage Manager brought the browser in front of it whenever another
        // Pilcrow window closed.
        .windowManagerRole(.principal)
        .commandsRemoved()
        // One window for each document, Collection and dossier, as Finder's Get Info opens one for each
        // item; Show Statistics opens it. The group keeps its commands, which are the system's for its
        // windows (WindowGroup: "commands for standard window management"): the Window menu lists each
        // open window and has the tab commands, as Preview's does. A window opened with nothing to show,
        // by the + in the tab bar, shows the Collection's (WindowGroup: a default value).
        WindowGroup(id: StatisticsView.windowID, for: IRStatisticsSubject.self) { $subject in
            StatisticsView(model: model, subject: subject)
                .frame(minWidth: 520, minHeight: 400)
        } defaultValue: {
            .collection
        }
        // Tall enough for its first three charts.
        .defaultSize(width: 640, height: 820)
        // One window for each copy of each document, as Statistics has one for each document;
        // File ▸ Open Document and Get Info's PDF open it. It keeps its commands, as Statistics does.
        // The tab bar's +, which SwiftUI gives every window group's windows, has no document to open.
        WindowGroup("Document", id: DocumentWindow.windowID, for: DocumentWindow.Content.self) { $content in
            if let content {
                DocumentWindow(content: content)
            } else {
                ContentUnavailableView(
                    "No Document", systemImage: "text.document",
                    description: Text("To open a document, select it in the browser, then choose File ▸ Open Document."))
            }
        }
        // A page of a book: the document's measure (DocumentBook.bookCSS) with its margins, beside the sidebar.
        .defaultSize(width: 980, height: 900)
        Settings {
            SettingsView(model: model)
        }
    }
}

/// The menu bar, laid out as Apple's Human Interface Guidelines describe
/// (The menu bar): document commands in File, Deselect All and changes to the paragraph in
/// Edit, as Paragraphs … as Websites and Source Text in View, its formatting in Format, and studying and
/// making cards in Study. Items stay in place and are dimmed when they don't
/// apply. The study window edits a document, so the commands for its card
/// apply only while it is the front window, as the Edit and Format commands
/// of TextEdit and Pages act on the document in the front window and are
/// dimmed while none is. Study's single keys (Space, 1–5) are menu
/// shortcuts, as Space is Photos' Open/Close Viewer; while the caret is in
/// the paragraph or a field, they type there, so the menu items give up
/// their keys. Esc and Return are the page's, and so is Space while the
/// page has the keyboard (IRPageScript). Edit ▸ Undo and Redo are the
/// system's: they undo typing in text fields, the paragraph and the fields on
/// a card, not answers or other changes to the collection.
private struct MenuCommands: Commands {
    let model: CollectionModel

    @Environment(\.openWindow) private var openWindow
    /// The browser, while its window is the key window.
    @FocusedValue(BrowserModel.self) private var browser
    /// The card studied, while the study window is the key window.
    @FocusedValue(ReviewModel.self) private var review
    /// Where Go ▸ Back and Forward lead in the key window: the study window, or one that shows a document's page.
    @FocusedValue(\.places) private var places

    var body: some Commands {
        let editing = review?.editing == true
        // Not while the paragraph is being edited, where keys type into it. (While a sheet is up,
        // SwiftUI disables the app's menu items, as the sheet is modal.)
        let singleKeys = review != nil && !editing
        let document = review?.irCard != nil
        // The documents selected in the browser, or the one its right pane shows: what its File items are for.
        let selected = browser?.selectedDocuments ?? []
        CommandGroup(replacing: .newItem) {
            // The browser's + in its Dossiers header, as Music's File ▸ New ▸ Playlist (⌘N) is
            // its sidebar's (The menu bar: list commands there even when the window has them).
            Button("New Dossier") { browser?.newDossier() }
                .keyboardShortcut("n")
                .disabled(browser?.showsDossiers != true)
            // For the documents selected in the browser, as Music's File ▸ New ▸ Playlist from
            // Selection (⇧⌘N) and Song ▸ Add to Playlist are for its songs.
            DossierMenuItems(browser: browser, documents: selected, inMenuBar: true)
            // For the search's page shown, as the More menu has it.
            SmartDossierButton(browser: browser, page: browser?.shownPage)
                .disabled(browser?.canSaveAsSmartDossier(browser?.shownPage) != true)
            // For the dossier the browser lists, as its context menu in the sidebar has them; its name
            // is typed in its list's title, in sight whether or not the sidebar is (DossierNaming).
            let dossier = browser?.listedDossier, named = browser?.dossierToRename
            Button("Rename Dossier") { if let named { browser?.startRenaming(named.id) } }
                .disabled(named == nil)
            Button("Delete Dossier") { browser?.dossierToDelete = dossier }
                .disabled(dossier == nil)
            Divider()
            // The browser comes to the front, to show the document once it is imported.
            Button("Import Document…") {
                openWindow(id: BrowserView.windowID)
                model.choosingDocuments = true
            }
            .disabled(model.deck == nil)
            Button("Import from URL…") {
                openWindow(id: BrowserView.windowID)
                model.askingForAddress = true
            }
            .disabled(model.deck == nil)
            // For the documents selected in the browser, as Contacts' File ▸ Export ▸ Export vCard… is
            // for its cards: their citations in one BibTeX file, for a paper's bibliography. Export,
            // as the Human Interface Guidelines keep it for "a format your app doesn't typically handle".
            Button("Export Citations…") { browser?.exportCitations(selected) }
                .disabled(browser?.canExportCitations(selected) != true)
            Divider()
            // Collection-wide, so not while a card is studied or a document imported.
            let canCopy = model.deck != nil && !model.studying && model.importing == 0
            Button("Copy PBIR Decks from Anki…") {
                openWindow(id: BrowserView.windowID)
                model.askToCopy(.fromAnki)
            }
            .disabled(!canCopy)
            Button("Copy PBIR Decks to Anki…") {
                openWindow(id: BrowserView.windowID)
                model.askToCopy(.toAnki)
            }
            .disabled(!canCopy)
            Divider()
            // In the study window, for the card shown; in the browser, for the document the right
            // pane shows, as Show Statistics and Get Info are.
            OpenDocumentMenu(command: DocumentCommand(review: review, browser: browser), inMenuBar: true)
            // The document the browser's right pane shows: the selected paragraph card's, or the document itself.
            let shown = browser?.shownDocument
            // A verb, as an item that does something has (Menus), and Show, as the Format menu's
            // Show Fonts and the Edit menu's Show Spelling and Grammar open their windows.
            Button("Show Statistics") { if let shown { openWindow.statistics(of: shown) } }
                .disabled(shown == nil || model.deck == nil)
            // For the list the browser shows, its documents together, as its row's context menu and the
            // More menu have it: named for the list, as Study ▸ Study List is, and as Reminders' Pin List
            // and Mail's Rename Mailbox… name what they are for, beside the document's.
            let listSubject = browser?.listedPage?.statisticsSubject
            Button("Show List Statistics") { if let listSubject { openWindow.statistics(of: listSubject) } }
                .disabled(listSubject == nil || model.deck == nil)
            // For the page shown, as the More menu has it: the document's page, or the list's dossier, author
            // or the like (BrowserModel.shownPage); dimmed for the other lists and while Favorites is hidden.
            let page = browser?.shownPage
            FavoriteButton(browser: browser, items: page.map { [$0] } ?? [])
                .disabled(page == nil || browser?.showsFavorites != true)
            // As Music's Song ▸ Get Info, for that document or the titles selected, or in the study
            // window for the card's document, as Open Document is; without ⌘I, which is Format ▸ Italic.
            // On a search's page, for the search (BrowserModel.getInfo()).
            Button("Get Info") {
                if let review {
                    Task { await review.getInfo() }
                } else {
                    Task { await browser?.getInfo() }
                }
            }
            .disabled(review.map { $0.irCard == nil } ?? (browser?.canGetInfo != true))
            // A new paragraph card for each of that document's paragraphs without one (a card
            // discarded, a note deleted in Anki), as import makes them, so they can be edited again.
            // Named as import's own words have it ("makes … a paragraph card"), as Finder's Make Alias:
            // not Restore, as the cards are new (Human Interface Guidelines, The menu bar: Revert To
            // restores a version, which "replaces the current document").
            Button("Make Missing Paragraph Cards") { Task { await browser?.makeMissingParagraphCards() } }
                .disabled(browser?.canMakeMissingCards != true)
        }
        // After Close All, as Finder's File menu has Get Info, Rename and Move to Trash. Placed after
        // Import and Export, which comes right there: SwiftUI leaves out every group before or after
        // Save once an app has a window group that presents data, as Statistics and Document are
        // (macOS 27; a bare app does the same, tried 2026-11-29).
        CommandGroup(after: .importExport) {
            // In the study window, for the card shown, whose Tier is checked; in the browser, for
            // the document the right pane shows, as Show Statistics and Get Info are, its Tier
            // checked, or the documents selected, their Tier checked if they have one. Choosing one
            // moves the whole documents there.
            let tierDecks = IRDecks.tiers.map { model.deckIDs[$0] }
            if let review {
                tierPicker(review.irCard?.deckID, tierDecks, applies: document) { id in Task { await review.move(to: id) } }
            } else {
                tierPicker(browser?.deck(of: selected), tierDecks, applies: browser?.canMove(selected) == true) { id in
                    if let browser { Task { await browser.move(selected.map(\.id), to: id) } }
                }
            }
            // Beside Change Tier, as they all change when the documents are read: for the documents selected
            // in the browser, or the one its right pane shows; not the study window's. Study Next, as
            // Music's Play Next, puts their new cards first; Postpone Document, after an alert, last.
            Button("Study Next") { Task { await browser?.studyNext(selected) } }
                .disabled(browser?.canStudyNext(selected) != true)
            // For one document, after a sheet that asks for the days; not the study window's.
            Button("Set Reminder…") { Task { await browser?.askForReminder(selected) } }
                .disabled(browser?.canSetReminder(selected) != true)
            Button(BrowserView.postponeTitle(selected)) { browser?.documentsToPostpone = selected }
                .disabled(browser?.canPostpone(selected) != true)
            // Brings their buried cards back today: those Postpone Document buried, and those Anki buried
            // after a card of their note was studied. Anki's own word, as the cards' status is Buried.
            Button("Unbury Cards") { Task { await browser?.unbury(selected) } }
                .disabled(browser?.canUnbury(selected) != true)
            Divider()
            // Takes the documents out of the dossier the browser lists.
            Button("Remove from Dossier") { Task { await browser?.remove(selected) } }
                .disabled(browser?.canRemove(selected) != true)
            // For the same documents, after an alert; not the study window's.
            Button("Delete from Collection") { browser?.documentsToDelete = selected }
                .disabled(browser?.canDelete(selected) != true)
        }
        CommandGroup(after: .pasteboard) {
            // Under Select All, with the shortcut the Human Interface Guidelines give it
            // (Keyboards): in the browser, the paragraph card, so the documents show.
            Button("Deselect All") { browser?.deselect() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(browser?.canDeselect != true)
            // On the front, where the paragraph is edited.
            Divider()
            ForEach(ParagraphItem.allCases, id: \.self) { item in
                Button(item.title) { item.run(review) }
                    .disabled(!item.applies(review))
            }
        }
        // After the standard Toolbar and Sidebar items, in the order the Human
        // Interface Guidelines list them (The menu bar, View menu).
        // At the top, as Finder's as Icons, as List are.
        CommandGroup(before: .toolbar) {
            listViewToggles(browser)
            Divider()
        }
        CommandGroup(after: .sidebar) {
            // Under Show/Hide Sidebar, as in Finder's View menu, with its name and shortcut, for the
            // browser's right pane; named for what choosing it does, as Show/Hide Sidebar is.
            Button(browser?.showsPreview == false ? "Show Preview" : "Hide Preview") {
                browser?.showsPreview.toggle()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(browser == nil)
            Divider()
            sourceTextToggle(review)
        }
        // Checked as the selection in the paragraph is, as in a text editor. In the
        // order of the Font items of the Human Interface Guidelines (The menu bar,
        // Format menu: Bold, Italic, Underline), TextEdit and Notes: Highlight after
        // Underline, as both have it, and Superscript and Subscript after them, in
        // the order of their Baseline items. Directly in Format, not in a Font
        // submenu: the submenus of Apple's apps set the text styles apart from the
        // menu's other items, and Format has none here, so a submenu would only
        // hide them (Menus: "Use submenus sparingly").
        CommandGroup(replacing: .textFormatting) {
            formatToggle(.bold, review)
                .keyboardShortcut("b")
            formatToggle(.italic, review)
                .keyboardShortcut("i")
            formatToggle(.underline, review)
                .keyboardShortcut("u")
            formatToggle(.highlight, review)
            formatToggle(.superscript, review)
            formatToggle(.subscript, review)
        }
        // The Window menu's items for the browser and the study window, in alphabetical
        // order. The study scene's commandsRemoved() takes both away, so the browser
        // is put back, and the study window is listed while it is open, to bring it
        // to the front (The menu bar), but not to open it. The system lists the open
        // Statistics and document windows after them.
        CommandGroup(replacing: .singleWindowList) {
            Button("Browser") { openWindow(id: BrowserView.windowID) }
            if model.studying {
                Button("Study") { openWindow(id: ContentView.windowID) }
            }
        }
        // After a link to another part of a document (a footnote, a figure) was followed, or a heading
        // chosen in its table of contents: back to where the reader was, and forward again, in the
        // study window and the windows that show a document's page. A Go menu after View, with
        // Safari's and Finder's keys, as Preview and Finder have Back and Forward; not in the toolbar,
        // which Apple gives them where going from place to place is what the window is for (Safari,
        // Finder), and Preview, where a link is an aside from reading, doesn't.
        CommandMenu("Go") {
            Button("Back") { places?.go(true) }
                .keyboardShortcut("[")
                .disabled(places?.back != true)
            Button("Forward") { places?.go(false) }
                .keyboardShortcut("]")
                .disabled(places?.forward != true)
        }
        CommandMenu("Study") {
            // The Study button under the browser's title, for the list it shows or the document whose page
            // it shows (The menu bar: "Even when commands are available elsewhere in your app, it's
            // important to list them in the menu bar"), Today's too: no item of its own
            // studies Today's cards, as Music's one Play is for what is selected (Music Help, Keyboard
            // shortcuts). A submenu of the button's own choices, named for what it studies, as Sort by
            // holds Date, Score and Time (Menus: a submenu
            // when a term would repeat in more than two items). All, New and Review always, each dimmed
            // where the list or the document doesn't have it, or has nothing to study, as Menus asks
            // for an unavailable item. Choosing one studies its cards, and on the Today page makes it
            // the Study button's choice. Available when none of its items apply, as Open Document is.
            Menu(browser?.studiesDocument == true ? "Study Document" : "Study List") {
                ForEach(BrowserModel.StudyChoice.allCases, id: \.self) { choice in
                    Button(choice.title) {
                        guard let source = browser?.choose(choice) else { return }
                        model.study(source)
                        openWindow(id: ContentView.windowID)
                    }
                    .disabled(browser?.studyList == nil || browser?.canStudy(choice) != true)
                }
            }
            // The selected paragraph card and the cards made from its paragraph, as its context menu's Study
            // and double-clicking it (the menu bar lists the context menus' commands, Human Interface
            // Guidelines, Context menus).
            // Named for the paragraph, as the browser's Paragraphs are, since the cards made from it are studied
            // too, not the paragraph card alone. Dimmed while several are selected: one paragraph is studied at a time.
            let rows = browser?.selectedParagraphRows ?? []
            let row = rows.count == 1 ? rows.first : nil
            Button("Study Paragraph") {
                guard let browser, let row else { return }
                Task {
                    guard let source = await browser.studySource(paragraph: row) else { return }
                    model.study(source)
                    openWindow(id: ContentView.windowID)
                }
            }
            .disabled(row?.isStudiable != true)
            Divider()
            // An option of how studying goes on, shown by its checkmark (Human
            // Interface Guidelines, Menus: toggled items).
            Toggle("Infinite Review", isOn: Bindable(model).infiniteReview)
            Divider()
            // ⌘Return, as where text is typed, so also while the paragraph is being edited.
            Button("Flip") { Task { await review?.showAnswer() } }
                .keyboardShortcut(review != nil ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .disabled(review?.phase != .question)
            ForEach(Answer.allCases) { answer in
                Button(answer.title) { Task { await review?.give(answer) } }
                    .keyboardShortcut(singleKeys ? KeyboardShortcut(answer.key, modifiers: []) : nil)
                    .disabled(review?.phase != .answer)
            }
            Divider()
            // Available when none of its items apply, as Open Document is.
            Menu("Create") { createItems(review) }
            Divider()
            // In the study window, for the card shown; in the browser, for the card the right pane shows.
            let bookmark = BookmarkCommand(review: review, browser: browser)
            Button(bookmark.title) { bookmark.toggle() }
                .keyboardShortcut("d")
                .disabled(!bookmark.applies)
        }
    }
}

/// Study ▸ Bookmark Card, which the toolbars and a card's context menu have
/// too: it bookmarks the card, or, on a card that has one, Remove Bookmark
/// takes it away, a label that changes with the card as Books' Bookmark Page
/// and Remove Bookmark do (Menus, Toggled items: a changeable label), with
/// Books' and Preview's ⌘D. The card is the study window's while it is the
/// front window, else the one the browser's right pane shows.
@MainActor
struct BookmarkCommand {
    let review: ReviewModel?
    let browser: BrowserModel?

    /// In the browser, the card its right pane shows, or the paragraph cards selected while several are.
    private var browserCards: [IRBrowserCard] {
        guard review == nil, let browser else { return [] }
        return browser.selectsSeveralParagraphs ? browser.selectedParagraphRows.map(\.card) : browser.card.map { [$0] } ?? []
    }
    var applies: Bool { review.map { $0.irCard != nil } ?? !browserCards.isEmpty }
    /// Whether the card has a bookmark; for several, whether all have one.
    var bookmarked: Bool {
        if let review { return review.bookmarked }
        return !browserCards.isEmpty && browserCards.allSatisfy { browser?.bookmarks.contains($0) == true }
    }
    var title: String {
        browserCards.count > 1
            ? (bookmarked ? "Remove Bookmarks" : "Bookmark Cards") : (bookmarked ? "Remove Bookmark" : "Bookmark Card")
    }
    /// The bookmark's symbol, filled while the card has one, as Books' toolbar button is.
    var symbol: String { bookmarked ? "bookmark.fill" : "bookmark" }

    func toggle() {
        if let review {
            Task { await review.toggleBookmark() }
        } else if let browser, !browserCards.isEmpty {
            let cards = browserCards
            Task { await browser.toggleBookmark(cards) }
        }
    }
}

/// File ▸ Open Document, for the study window's card's document while it is
/// the front window, else for one of the browser's documents: the one its
/// right pane shows, or the one a context menu is for.
@MainActor
struct DocumentCommand {
    let review: ReviewModel?
    let browser: BrowserModel?
    private let documentID: String?

    init(review: ReviewModel?, browser: BrowserModel?) {
        self.review = review
        self.browser = browser
        documentID = review == nil ? browser?.shownDocument?.id : nil
    }

    /// For a document of the browser's, as its context menu has them.
    init(browser: BrowserModel, documentID: String) {
        review = nil
        self.browser = browser
        self.documentID = documentID
    }

    func canOpen(_ target: ReviewModel.OpenTarget) -> Bool {
        review.map { $0.canOpen(target) } ?? (browser?.canOpen(target, documentID) == true)
    }

    func open(_ target: ReviewModel.OpenTarget, openURL: OpenURLAction, openWindow: OpenWindowAction) {
        if let review {
            Task { await review.open(target, openURL: openURL, openWindow: openWindow) }
        } else if let documentID {
            browser?.open(target, documentID, openURL: openURL, openWindow: openWindow)
        }
    }
}

/// File ▸ Open Document, in the menu bar and a document's context menu. A
/// submenu stays available when none of its items apply, so people can open
/// it and see what it holds (Human Interface Guidelines, Menus).
/// A context menu has only the items that apply, and no submenu if none does
/// (Context menus: "Hide unavailable menu items, don't dim them").
struct OpenDocumentMenu: View {
    let command: DocumentCommand
    var inMenuBar = false
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let targets = ReviewModel.OpenTarget.allCases.filter { inMenuBar || command.canOpen($0) }
        if !targets.isEmpty {
            Menu("Open Document") {
                ForEach(targets, id: \.self) { target in
                    Button(target.title) { command.open(target, openURL: openURL, openWindow: openWindow) }
                        .disabled(!command.canOpen(target))
                }
            }
        }
    }
}

/// The Format menu's items, which the study window's toolbar has too, with their symbols.
enum FormatItem: String {
    case bold, italic, underline, highlight, superscript, `subscript`

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .subscript: "textformat.subscript"
        case .superscript: "textformat.superscript"
        }
    }

    var state: KeyPath<ReviewModel.FontState, Bool> {
        switch self {
        case .highlight: \.highlight
        case .bold: \.bold
        case .italic: \.italic
        case .underline: \.underline
        case .subscript: \.`subscript`
        case .superscript: \.superscript
        }
    }
}

/// Edit ▸ Extract, Merge Previous and Merge Next, in the menu's order, which
/// the study window's toolbar has too, with their symbols: arrows and the line
/// between two paragraphs. A merge takes this paragraph up or down across the
/// line; Extract parts it from what is before and after the selection.
enum ParagraphItem: String, CaseIterable {
    case extract, mergePrevious, mergeNext

    var title: String {
        switch self {
        case .extract: "Extract"
        case .mergePrevious: "Merge Previous"
        case .mergeNext: "Merge Next"
        }
    }

    var symbol: String {
        switch self {
        case .extract: "arrow.up.and.line.horizontal.and.arrow.down"
        case .mergePrevious: "arrow.up.to.line"
        case .mergeNext: "arrow.down.to.line"
        }
    }

    /// On the front, where the paragraph is edited; a merge, with a paragraph on that side.
    @MainActor func applies(_ review: ReviewModel?) -> Bool {
        switch self {
        case .extract: review?.onFront == true
        case .mergePrevious: review?.canMerge.previous == true
        case .mergeNext: review?.canMerge.next == true
        }
    }

    @MainActor func run(_ review: ReviewModel?) {
        switch self {
        case .extract: review?.command("extract")
        case .mergePrevious: review?.command("merge", "prev")
        case .mergeNext: review?.command("merge", "next")
        }
    }
}

/// A Format item: checked when the selection has it; choosing it adds or
/// removes it. On the front, where the paragraph is edited.
@MainActor
func formatToggle(_ item: FormatItem, _ review: ReviewModel?) -> some View {
    Toggle(item.title, isOn: Binding { review?.font[keyPath: item.state] == true } set: { _ in
        review?.command(item.rawValue)
    })
    .disabled(review?.onFront != true)
}

/// File ▸ Change Tier's items, which the browser's context menus
/// have too: Tier 1 … Tier 8, the Tier the card or document is in (`deck`)
/// checked. Choosing one moves the whole document there. In the menu bar,
/// with nothing to move, the Tiers are dimmed and the submenu stays
/// available, so people can open it and see what it holds (Menus, Submenus).
@MainActor
func tierPicker(
    _ deck: Int64?, _ tierDecks: [Int64?], applies: Bool = true, move: @escaping (Int64) -> Void
) -> some View {
    Menu("Change Tier") {
        // Toggles, as View ▸ as Paragraphs … as Websites are: an inline picker adds separators around its items.
        ForEach(IRDecks.tierNames.indices, id: \.self) { index in
            let tier = tierDecks.indices.contains(index) ? tierDecks[index] : nil
            Toggle(IRDecks.tierNames[index], isOn: Binding { tier != nil && tier == deck } set: { _ in
                if let tier { move(tier) }
            })
        }
        .disabled(!applies)
    }
}

/// View ▸ as Paragraphs … as Websites, at the top, as Music's View menu has
/// as Playlist … as Genres for a playlist, checked as the list shown is
/// shown; with ⌘1 to ⌘7, as Finder's as Icons … as Gallery have ⌘1 to ⌘4.
/// Dimmed for Tiers and a document's page, which have none of them.
@MainActor @ViewBuilder
func listViewToggles(_ browser: BrowserModel?) -> some View {
    ForEach(Array(BrowserModel.ListView.allCases.enumerated()), id: \.element) { index, view in
        Toggle(view.title, isOn: Binding { browser?.listView == view } set: { _ in browser?.listView = view })
            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
    }
    .disabled(browser?.switchesView != true)
}

/// View ▸ Source Text, which the study window's toolbar has too.
@MainActor @ViewBuilder
func sourceTextToggle(_ review: ReviewModel?, symbol: Bool = false) -> some View {
    let isOn = Binding { review?.sourceText == true } set: { _ in review?.toggleSourceText() }
    Group {
        if symbol {
            Toggle("Source Text", systemImage: "chevron.left.forwardslash.chevron.right", isOn: isOn)
        } else {
            Toggle("Source Text", isOn: isOn)
        }
    }
    .disabled(review?.canToggleSource != true)
}

/// Study ▸ Create's items, in the menu bar and the study window's toolbar:
/// cards made from the paragraph, on a paragraph card's back.
@MainActor @ViewBuilder
func createItems(_ review: ReviewModel?) -> some View {
    let kinds: [IRCard.Kind] = [.basic, .trueOrFalse, .multipleChoice, .enumeration]
    // Checked when all the selected text is in clozes; choosing it then removes them, as Highlight does.
    Toggle("Cloze", isOn: Binding { review?.font.cloze == true } set: { _ in review?.create(nil) })
        .disabled(review?.onBack != true)
    ForEach(kinds, id: \.self) { kind in
        Button(kind.title) { review?.create(kind) }
            .disabled(review?.onBack != true)
    }
}

/// The File menu's dialogs and alerts, shown over the browser, which comes to
/// the front for them (and to show a document once it is imported).
struct FileDialogs: ViewModifier {
    @Bindable var model: CollectionModel
    @State private var address = ""

    func body(content: Content) -> some View {
        content
            // File ▸ Import Document…: one file or several, as Music's and Photos'
            // Import panels take several, imported at once, one after another.
            .fileImporter(
                isPresented: $model.choosingDocuments,
                allowedContentTypes: DocumentImport.fileTypes.compactMap { UTType(filenameExtension: $0) },
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result { Task { await model.importDocuments(urls) } }
            }
            .fileDialogMessage("Choose articles to read: HTML, plain text or Markdown")
            // Its button stays Open, as Contacts' File ▸ Import… panel's does: the files become new
            // documents, not part of one shown, as with Add PDF… (Add).
            // File ▸ Import from URL…: a small dialog asks for the address, as Music's
            // Open Stream URL does; the page is imported at once.
            .alert("Import from URL", isPresented: $model.askingForAddress) {
                TextField("https://", text: $address)
                Button("Import") {
                    let text = address.trimmed
                    address = ""
                    guard let url = URL(address: text), DocumentImport.isWebAddress(url) else {
                        model.alerts.append(.init(title: "Couldn’t import “\(text)”", message: "A web address starts with http:// or https://."))
                        return
                    }
                    Task { await model.importDocuments([url]) }
                }
                Button("Cancel", role: .cancel) { address = "" }
            } message: {
                Text("Enter the address of a web page, or of a text or Markdown file.")
            }
            // File ▸ Copy PBIR Decks from Anki… and to Anki…: an alert asks first, as
            // Finder's Empty Trash… does (Alerts: an uncommon action that replaces data and
            // can't be undone; the default button does what was chosen, with Cancel beside it).
            .alert(
                copyTitle,
                isPresented: Binding { model.copyToConfirm != nil && model.copyProfiles.count < 2 } set: {
                    if !$0 { model.copyToConfirm = nil }
                },
                presenting: model.copyToConfirm
            ) { direction in
                Button("Copy") { Task { await copyDecks(direction, profile: model.copyProfile, model) } }
                Button("Cancel", role: .cancel) {}
            } message: { direction in
                Text(Self.copyMessage(direction))
            }
            // With more than one profile in Anki, a sheet asks instead, with a pop-up button to choose
            // the profile: an alert holds only buttons and a text field (Alerts), and a sheet is
            // where people supply what an action needs, as Disk Utility's Erase sheet asks
            // for the format with its question (Sheets, Pop-up buttons).
            .sheet(isPresented: Binding { model.copyToConfirm != nil && model.copyProfiles.count >= 2 } set: {
                if !$0 { model.copyToConfirm = nil }
            }) {
                if let direction = model.copyToConfirm {
                    CopyProfileSheet(direction: direction, model: model)
                }
            }
            // A failed import, or what a copy did, one alert after another.
            .alerts($model.alerts)
    }

    private var copyTitle: String {
        guard let direction = model.copyToConfirm else { return "" }
        return Self.copyTitle(direction)
    }

    static func names(_ direction: CollectionModel.CopyDirection) -> (from: String, to: String) {
        direction == .fromAnki ? ("Anki", "Pilcrow") : ("Pilcrow", "Anki")
    }

    static func copyTitle(_ direction: CollectionModel.CopyDirection) -> String {
        let (from, to) = names(direction)
        return "Copy the PBIR decks from \(from) to \(to)?"
    }

    static func copyMessage(_ direction: CollectionModel.CopyDirection) -> String {
        let (from, to) = names(direction)
        return "\(to)’s Tier decks are replaced with \(from)’s, and \(from)’s document files are copied to \(to). "
            + "Both collections and their media folders are backed up first. "
            + "Quit Anki first: Pilcrow reads and writes Anki’s collection only while Anki is closed."
    }
}

extension View {
    /// Alerts one after another, each with OK: the first until it is answered, then the next.
    func alerts(_ alerts: Binding<[CollectionModel.AlertText]>) -> some View {
        alert(
            alerts.wrappedValue.first?.title ?? "",
            isPresented: Binding { !alerts.wrappedValue.isEmpty } set: {
                if !$0, !alerts.wrappedValue.isEmpty { alerts.wrappedValue.removeFirst() }
            }
        ) {
            Button("OK") {}
        } message: {
            Text(alerts.wrappedValue.first?.message ?? "")
        }
    }
}

/// What an alert or a panel presents while it is there: a value, or a list
/// that isn't empty. Dismissing the alert clears it.
protocol Presentable {
    var isAbsent: Bool { get }
    static var absent: Self { get }
}

extension Optional: Presentable {
    var isAbsent: Bool { self == nil }
    static var absent: Self { nil }
}

extension Array: Presentable {
    var isAbsent: Bool { isEmpty }
    static var absent: Self { [] }
}

extension Binding where Value: Presentable {
    /// For an alert's or a panel's isPresented: true while the value is there.
    var isPresented: Binding<Bool> {
        Binding<Bool> { !wrappedValue.isAbsent } set: { if !$0 { wrappedValue = .absent } }
    }
}

/// Copy PBIR Decks' question when Anki has more than one profile: the
/// alert's title and text, the profile to copy from or to, and the alert's
/// buttons, Copy the default (Return) and Cancel (Escape).
private struct CopyProfileSheet: View {
    let direction: CollectionModel.CopyDirection
    @Bindable var model: CollectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(FileDialogs.copyTitle(direction)).font(.headline)
            Text(FileDialogs.copyMessage(direction)).fixedSize(horizontal: false, vertical: true)
            Picker("Anki profile:", selection: $model.copyProfile) {
                ForEach(model.copyProfiles, id: \.self) { Text($0) }
            }
            .fixedSize()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Copy") {
                    let profile = model.copyProfile
                    dismiss()
                    Task { await copyDecks(direction, profile: profile, model) }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// Copies the decks; an alert then says what was copied, or why not.
@MainActor
private func copyDecks(_ direction: CollectionModel.CopyDirection, profile: String, _ model: CollectionModel) async {
    let (from, to) = FileDialogs.names(direction)
    do {
        let summary = try await model.copyDecks(direction, profile: profile)
        var lines = ["\(summary.copied.joined(separator: ", ")): \(plural(summary.cards, "card"))."]
        if !summary.emptied.isEmpty {
            let emptied = summary.emptied.joined(separator: ", ")
            lines.append(summary.emptied.count == 1
                ? "\(emptied) is empty, as \(from)’s PBIR deck has no \(emptied)."
                : "\(emptied) are empty, as \(from)’s PBIR deck doesn’t have them.")
        }
        lines.append(summary.documentFiles == 1 ? "1 document file was copied." : "\(summary.documentFiles.formatted()) document files were copied.")
        lines.append("The backups are in \((summary.backup.path as NSString).abbreviatingWithTildeInPath).")
        model.alerts.append(.init(title: "Copied the PBIR decks from \(from) to \(to)", message: lines.joined(separator: " ")))
    } catch {
        model.alerts.append(.init(title: "Couldn’t copy the PBIR decks from \(from) to \(to)", message: error.localizedDescription))
    }
}

/// The day again as a window of Pilcrow's becomes the key window, which it
/// does as Pilcrow comes back to the front (SwiftUI, appearsActive): the
/// collection waits for each new day (CollectionModel), but a clock or time
/// zone changed meanwhile moves when it begins.
private struct DayWhenActive: ViewModifier {
    let model: CollectionModel
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.onChange(of: appearsActive) {
            if appearsActive { Task { await model.followDay() } }
        }
    }
}
