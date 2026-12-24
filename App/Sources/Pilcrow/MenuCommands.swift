import AnkiCore
import SwiftUI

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
struct MenuCommands: Commands {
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
            let listSubject = browser?.shown.page?.statisticsSubject
            Button("Show List Statistics") { if let listSubject { openWindow.statistics(of: listSubject) } }
                .disabled(listSubject == nil || model.deck == nil)
            // For the page shown, as the More menu has it: the document's page, or the list's dossier, author
            // or the like (BrowserModel.shownPage); dimmed for the other lists and while Favorites is hidden.
            let page = browser?.shownPage
            FavoriteButton(browser: browser, items: page.map { [$0] } ?? [])
                .disabled(browser?.canToggleFavorite(page) != true)
            // For the search's page shown, below Add to Favorites, as the More menu has it.
            SmartDossierButton(browser: browser, page: page)
                .disabled(browser?.canSaveAsSmartDossier(page) != true)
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
            // For completely new documents, read elsewhere: after the commands for when to read them. No
            // alert, and Mail's words.
            Button("Mark as Read") { Task { await browser?.markAsRead(selected) } }
                .disabled(browser?.canMarkAsRead(selected) != true)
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
            // The selected row's cards, as its context menu's Study
            // and double-clicking it (the menu bar lists the context menus' commands, Human Interface
            // Guidelines, Context menus): as Cards, the card; else named for the paragraph, as the browser's
            // Paragraphs are, since the cards made from it are studied too, not the paragraph card alone.
            // Dimmed while several are selected: one is studied at a time.
            let rows = browser?.selectedCardRows ?? []
            let row = rows.count == 1 ? rows.first : nil
            Button(browser?.listsCards == true ? "Study Card" : "Study Paragraph") {
                guard let browser, let row else { return }
                Task {
                    guard let source = await browser.studySource(row) else { return }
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
            // In the study window, for the card shown; in the browser, for the cards selected.
            let bookmark = BookmarkCommand(review: review, browser: browser)
            Button(bookmark.title) { bookmark.toggle() }
                .keyboardShortcut("d")
                .disabled(!bookmark.applies)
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

/// View ▸ as Cards … as Types, at the top, as Music's View menu has
/// as Playlist … as Genres for a playlist, checked as the page shown is
/// shown; with ⌘1 to ⌘8, as Finder's as Icons … as Gallery have ⌘1 to ⌘4.
/// Dimmed for Tiers, which has none of them.
@MainActor @ViewBuilder
func listViewToggles(_ browser: BrowserModel?) -> some View {
    ForEach(Array(BrowserModel.ListView.allCases.enumerated()), id: \.element) { index, view in
        Toggle(view.title, isOn: Binding { browser?.shown.view == view } set: { _ in browser?.shown.view = view })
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
