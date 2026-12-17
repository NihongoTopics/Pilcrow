import AnkiCore
import CGtk
import Foundation

/// The menu bar and its commands, as the Mac app's MenuCommands: the File, Edit, View, Format, Go,
/// Study, Window and Help menus. ⌘ shortcuts are Ctrl ones here; Study's 1–5 and Space are taken by
/// the study window itself, so typing in a field is never taken for an answer.
@MainActor
enum Commands {
    private static var model: CollectionModel { App.shared.collection }
    /// The browser while it has the keyboard, as the Mac's focused BrowserModel.
    private static var browser: BrowserModel? { Focus.shared.window == .browser ? BrowserWindow.shared.browser : nil }
    /// The card studied while the study window has the keyboard.
    private static var review: ReviewModel? { Focus.shared.window == .study ? model.review : nil }
    private static var selected: [IRDocument] { browser?.selectedDocuments ?? [] }
    private static var places: (back: Bool, forward: Bool, go: (Bool) -> Void)? {
        if let review { return (review.canGo.back, review.canGo.forward, { review.go(back: $0) }) }
        if Focus.shared.window == .browser { return BrowserWindow.shared.places }
        return nil
    }

    static func install() {
        let actions = Actions.shared
        // File
        actions.add("new-dossier", ["<Control>n"], enabled: { browser?.showsDossiers == true }) { browser?.newDossier() }
        actions.add("new-dossier-from-selection", ["<Shift><Control>n"],
                    enabled: { !selected.isEmpty && browser?.showsDossiers == true }) { browser?.newDossier(with: selected.map(\.id)) }
        actions.add("add-to-dossier", enabled: { !selected.isEmpty && browser?.dossiersToAddTo.isEmpty == false }) { id in
            browser?.add(selected.map(\.id), to: id)
        }
        // Not a Smart Dossier, whose name is its search's (BrowserModel.dossierToRename).
        actions.add("rename-dossier", enabled: { browser?.dossierToRename != nil }) {
            if let dossier = browser?.dossierToRename { browser?.startRenaming(dossier.id) }
        }
        actions.add("delete-dossier", enabled: { browser?.listedDossier != nil }) { browser?.dossierToDelete = browser?.listedDossier }
        actions.add("import-document", enabled: { model.deck != nil }) {
            BrowserWindow.shared.present()
            model.choosingDocuments = true
        }
        actions.add("import-url", enabled: { model.deck != nil }) {
            BrowserWindow.shared.present()
            model.askingForAddress = true
        }
        actions.add("export-citations", enabled: { browser?.canExportCitations(selected) == true }) { browser?.exportCitations(selected) }
        let canCopy: @MainActor @Sendable () -> Bool = { model.deck != nil && !model.studying && model.importing == 0 }
        actions.add("copy-from-anki", enabled: canCopy) {
            BrowserWindow.shared.present()
            model.askToCopy(.fromAnki)
        }
        actions.add("copy-to-anki", enabled: canCopy) {
            BrowserWindow.shared.present()
            model.askToCopy(.toAnki)
        }
        actions.add("open-document", enabled: { documentCommand != nil }) { name in
            guard let target = ReviewModel.OpenTarget.allCases.first(where: { "\($0)" == name }) else { return }
            documentCommand?.open(target, openURL: OpenURLAction(), openWindow: OpenWindowAction())
        }
        actions.add("show-statistics", enabled: { browser?.shownDocument != nil && model.deck != nil }) {
            if let document = browser?.shownDocument { StatisticsWindow.show(.document(document.id), title: document.title) }
        }
        actions.add("show-list-statistics", enabled: { browser?.shown.page?.statisticsSubject != nil && model.deck != nil }) {
            if let browser, let item = browser.shown.page, let subject = item.statisticsSubject {
                StatisticsWindow.show(subject, title: browser.name(of: item))
            }
        }
        actions.add("toggle-favorite", enabled: { browser?.canToggleFavorite(browser?.shownPage) == true }) {
            if let page = browser?.shownPage { browser?.toggleFavorites([page]) }
        }
        // For the search's page shown, below Add to Favorites, as the More menu has it.
        actions.add("save-smart-dossier", enabled: { browser?.canSaveAsSmartDossier(browser?.shownPage) == true }) {
            if let page = browser?.shownPage { browser?.saveAsSmartDossier(page) }
        }
        // On a search's page, for the search (BrowserModel.getInfo()).
        actions.add("get-info", enabled: { review.map { $0.irCard != nil } ?? (browser?.canGetInfo == true) }) {
            if let review {
                Task { await review.getInfo() }
            } else if let browser {
                Task { await browser.getInfo() }
            }
        }
        actions.add("make-missing-cards", enabled: { browser?.canMakeMissingCards == true }) {
            if let browser { Task { await browser.makeMissingParagraphCards() } }
        }
        actions.add("change-tier", selected: { currentTier }, enabled: {
            review.map { $0.irCard != nil } ?? (browser?.canMove(selected) == true)
        }) { value in
            guard let index = Int(value), let id = tierDecks[index] else { return }
            if let review {
                Task { await review.move(to: id) }
            } else if let browser {
                let ids = selected.map(\.id)
                Task { await browser.move(ids, to: id) }
            }
        }
        actions.add("study-next", enabled: { browser?.canStudyNext(selected) == true }) {
            if let browser { let documents = selected; Task { await browser.studyNext(documents) } }
        }
        actions.add("set-reminder", enabled: { browser?.canSetReminder(selected) == true }) {
            if let browser { let documents = selected; Task { await browser.askForReminder(documents) } }
        }
        actions.add("postpone", enabled: { browser?.canPostpone(selected) == true }) { browser?.documentsToPostpone = selected }
        actions.add("unbury", enabled: { browser?.canUnbury(selected) == true }) {
            if let browser { let documents = selected; Task { await browser.unbury(documents) } }
        }
        // For completely new documents, read elsewhere: after the commands for when to read them.
        actions.add("mark-as-read", enabled: { browser?.canMarkAsRead(selected) == true }) {
            if let browser { let documents = selected; Task { await browser.markAsRead(documents) } }
        }
        actions.add("remove-from-dossier", enabled: { browser?.canRemove(selected) == true }) {
            if let browser { let documents = selected; Task { await browser.remove(documents) } }
        }
        actions.add("delete-documents", enabled: { browser?.canDelete(selected) == true }) { browser?.documentsToDelete = selected }
        actions.add("settings", ["<Control>comma"]) { SettingsDialog.show() }
        actions.add("quit", ["<Control>q"]) { App.shared.quit() }
        // File ▸ Close Window, ⌘W on the Mac (where AppKit gives every window the command).
        actions.add("close-window", ["<Control>w"], enabled: { App.shared.activeWindow != nil }) {
            if let window = App.shared.activeWindow { gtk_window_close(window) }
        }
        // Edit
        // Ctrl+F, GNOME's shortcut for search: the keyboard to the browser's search field.
        actions.add("search", ["<Control>f"], enabled: { browser?.canSearch == true }) { BrowserWindow.shared.startSearch() }
        actions.add("deselect-all", ["<Shift><Control>a"], enabled: { browser?.canDeselect == true }) { browser?.deselect() }
        for item in ParagraphItem.allCases {
            actions.add(item.action, enabled: { item.applies(review) }) { item.run(review) }
        }
        // View
        actions.add("list-view", selected: { BrowserWindow.shared.browser.shown.view.rawValue },
                    enabled: { browser?.switchesView == true }) { value in
            if let view = BrowserModel.ListView(rawValue: value) { browser?.shown.view = view }
        }
        for (index, view) in BrowserModel.ListView.allCases.enumerated() {
            pl_set_accels(App.shared.application, "app.list-view::\(view.rawValue)", "<Control>\(index + 1)", nil)
        }
        actions.add("toggle-preview", ["<Shift><Control>p"], enabled: { browser != nil }) { browser?.showsPreview.toggle() }
        actions.add("source-text", state: { review?.sourceText == true }, enabled: { review?.canToggleSource == true }) {
            review?.toggleSourceText()
        }
        // Format
        let formatKeys: [FormatItem: String] = [.bold: "<Control>b", .italic: "<Control>i", .underline: "<Control>u"]
        for item in FormatItem.allCases {
            actions.add(item.rawValue, formatKeys[item].map { [$0] } ?? [], state: { review?.font[keyPath: item.state] == true },
                        enabled: { review?.onFront == true }) { review?.command(item.rawValue) }
        }
        // Go
        actions.add("go-back", ["<Control>bracketleft", "<Alt>Left"], enabled: { places?.back == true }) { places?.go(true) }
        actions.add("go-forward", ["<Control>bracketright", "<Alt>Right"], enabled: { places?.forward == true }) { places?.go(false) }
        // Study
        actions.add("study-list", enabled: { browser?.studyList != nil }) { value in
            guard let browser, let choice = BrowserModel.StudyChoice.allCases.first(where: { "\($0)" == value }),
                browser.canStudy(choice), let source = browser.choose(choice)
            else { return }
            study(source)
        }
        actions.add("study-paragraph", enabled: { studiedRow?.isStudiable == true }) {
            guard let browser, let row = studiedRow else { return }
            Task { if let source = await browser.studySource(row) { study(source) } }
        }
        actions.add("infinite-review", state: { model.infiniteReview }) { model.infiniteReview.toggle() }
        actions.add("flip", ["<Control>Return"], enabled: { review?.phase == .question }) {
            if let review { Task { await review.showAnswer() } }
        }
        for answer in Answer.allCases {
            actions.add(answer.action, enabled: { review?.phase == .answer }) {
                if let review { Task { await review.give(answer) } }
            }
        }
        actions.add("create-cloze", state: { review?.font.cloze == true }, enabled: { review?.onBack == true }) { review?.create(nil) }
        actions.add("create", enabled: { review?.onBack == true }) { value in
            if let kind = IRCard.Kind(rawValue: value) { review?.create(kind) }
        }
        actions.add("bookmark", ["<Control>d"], enabled: { bookmark.applies }) { bookmark.toggle() }
        // Window
        actions.add("show-browser") { BrowserWindow.shared.present() }
        actions.add("show-study", enabled: { model.studying }) { StudyWindow.shared.present() }
        // Help
        actions.add("help", ["F1"]) { HelpWindow.show() }
        actions.add("about") { App.shared.showAbout() }
        ContextMenu.install()
        actions.startUpdating()
        updateMenuBar()
    }

    static func study(_ source: StudySource) {
        model.study(source)
        StudyWindow.shared.present()
    }

    private static var documentCommand: DocumentCommand? {
        if let review { return review.irCard == nil ? nil : DocumentCommand(review: review, browser: nil) }
        guard let browser, browser.shownDocument != nil else { return nil }
        return DocumentCommand(review: nil, browser: browser)
    }

    static var bookmark: BookmarkCommand {
        BookmarkCommand(review: review, browser: browser)
    }

    private static var studiedRow: BrowserModel.CardRow? {
        let rows = browser?.selectedCardRows ?? []
        return rows.count == 1 ? rows.first : nil
    }

    private static var tierDecks: [Int64?] { IRDecks.tiers.map { model.deckIDs[$0] } }

    /// The tier the change-tier items mark: the card's, or the selected documents' if they share one.
    private static var currentTier: String {
        let deck = review != nil ? review?.irCard?.deckID : browser?.deck(of: selected)
        guard let deck, let index = tierDecks.firstIndex(of: deck) else { return "" }
        return String(index)
    }

    private static var shownMenuBar = ""

    /// The menu bar, rebuilt when a label in it changes (Hide Preview, Remove Bookmark, Study Card, a
    /// dossier's name), as SwiftUI's menus follow the state they read.
    private static func updateMenuBar() {
        observe {
            let labels = labelSignature
            guard labels != shownMenuBar else { return }
            shownMenuBar = labels
            let bar = menuBar()
            gtk_application_set_menubar(App.shared.application, pl_menumodel(bar.raw))
            g_object_unref(bar.raw)
        }
    }

    private static var labelSignature: String {
        [
            browser?.showsPreview == false ? "show" : "hide",
            bookmark.title,
            FavoriteCommand.title(browser, browser?.shownPage.map { [$0] } ?? []),
            postponeTitle(selected),
            browser?.studiesDocument == true ? "doc" : "list",
            browser?.listsCards == true ? "card" : "paragraph",
            model.studying ? "studying" : "",
            BrowserWindow.shared.browser.dossiersToAddTo.map { "\($0.id)=\($0.name)" }.joined(separator: "\u{1}"),
        ].joined(separator: "\u{0}")
    }

    static func postponeTitle(_ documents: [IRDocument]) -> String {
        documents.count > 1 ? "Postpone Documents" : "Postpone Document"
    }

    private static func menuBar() -> OpaquePointer {
        Menu.build { bar in
            bar.submenu("_File") { file in
                file.item("New Dossier", "new-dossier")
                file.item("New Dossier from Selection", "new-dossier-from-selection")
                file.submenu("Add to Dossier") { menu in
                    for dossier in BrowserWindow.shared.browser.dossiersToAddTo {
                        menu.item(dossier.name, "add-to-dossier::\(dossier.id)")
                    }
                }
                file.item("Rename Dossier", "rename-dossier")
                file.item("Delete Dossier", "delete-dossier")
                file.divider()
                file.item("Import Document…", "import-document")
                file.item("Import from URL…", "import-url")
                file.item("Export Citations…", "export-citations")
                file.divider()
                file.item("Copy PBIR Decks from Anki…", "copy-from-anki")
                file.item("Copy PBIR Decks to Anki…", "copy-to-anki")
                file.divider()
                file.submenu("Open Document") { menu in
                    for target in ReviewModel.OpenTarget.allCases { menu.item(target.title, "open-document::\(target)") }
                }
                file.item("Show Statistics", "show-statistics")
                file.item("Show List Statistics", "show-list-statistics")
                file.item(FavoriteCommand.title(browser, browser?.shownPage.map { [$0] } ?? []), "toggle-favorite")
                file.item("Save as a Smart Dossier", "save-smart-dossier")
                file.item("Get Info", "get-info")
                file.item("Make Missing Paragraph Cards", "make-missing-cards")
                file.divider()
                file.submenu("Change Tier") { menu in
                    for (index, name) in IRDecks.tierNames.enumerated() { menu.item(name, "change-tier::\(index)") }
                }
                file.item("Study Next", "study-next")
                file.item("Set Reminder…", "set-reminder")
                file.item(postponeTitle(selected), "postpone")
                file.item("Unbury Cards", "unbury")
                file.item("Mark as Read", "mark-as-read")
                file.divider()
                file.item("Remove from Dossier", "remove-from-dossier")
                file.item("Delete from Collection", "delete-documents")
                file.divider()
                file.item("Close Window", "close-window")
                file.item("Settings", "settings")
                file.item("Quit", "quit")
            }
            bar.submenu("_Edit") { edit in
                edit.item("Deselect All", "deselect-all")
                edit.divider()
                for item in ParagraphItem.allCases { edit.item(item.title, item.action) }
            }
            bar.submenu("_View") { view in
                for item in BrowserModel.ListView.allCases { view.item(item.title, "list-view::\(item.rawValue)") }
                view.divider()
                view.item(browser?.showsPreview == false ? "Show Preview" : "Hide Preview", "toggle-preview")
                view.divider()
                view.item("Source Text", "source-text")
            }
            bar.submenu("F_ormat") { format in
                for item in FormatItem.allCases { format.item(item.title, item.rawValue) }
            }
            bar.submenu("_Go") { go in
                go.item("Back", "go-back")
                go.item("Forward", "go-forward")
            }
            bar.submenu("_Study") { study in
                study.submenu(browser?.studiesDocument == true ? "Study Document" : "Study List") { menu in
                    for choice in BrowserModel.StudyChoice.allCases { menu.item(choice.title, "study-list::\(choice)") }
                }
                study.item(browser?.listsCards == true ? "Study Card" : "Study Paragraph", "study-paragraph")
                study.divider()
                study.item("Infinite Review", "infinite-review")
                study.divider()
                study.item("Flip", "flip")
                for answer in Answer.allCases { study.item(answer.title, answer.action, accel: String(answer.rawValue)) }
                study.divider()
                study.submenu("Create") { menu in
                    menu.item("Cloze", "create-cloze")
                    for kind in createKinds { menu.item(kind.title, "create::\(kind.rawValue)") }
                }
                study.divider()
                study.item(bookmark.title, "bookmark")
            }
            bar.submenu("_Window") { window in
                window.item("Browser", "show-browser")
                if model.studying { window.item("Study", "show-study") }
            }
            bar.submenu("_Help") { help in
                help.item("Pilcrow Help", "help")
                help.item("About Pilcrow", "about")
            }
        }
    }

    static let createKinds: [IRCard.Kind] = [.basic, .trueOrFalse, .multipleChoice, .enumeration]
}

/// Add to Favorites, or Remove from Favorites when every item is one already (FavoriteButton).
@MainActor
enum FavoriteCommand {
    static func title(_ browser: BrowserModel?, _ items: [BrowserModel.SidebarItem]) -> String {
        browser?.areFavorites(items) == true ? "Remove from Favorites" : "Add to Favorites"
    }
}

extension ParagraphItem {
    var action: String {
        switch self {
        case .extract: "extract"
        case .mergePrevious: "merge-previous"
        case .mergeNext: "merge-next"
        }
    }
}

extension Answer {
    var action: String { "answer-\(rawValue)" }
}
