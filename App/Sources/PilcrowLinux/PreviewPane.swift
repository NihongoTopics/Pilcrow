import AnkiCore
import CGtk
import Foundation

/// The browser's right pane (the Mac app's CardPane): the selected paragraph card, or a card made
/// from it, with Flip; the document whose page is shown, as a book; the list's documents, one page
/// each, side by side (DocumentPagerView); or how many are selected. Under a paragraph card, its cards.
@MainActor
final class PreviewPane {
    let widget: Widget
    private var browser: BrowserModel!
    private let stack: Widget
    private let paned: Widget
    private let cardKind: Widget
    private let cardStatus: Widget
    private let cardPage = CardPage()
    private let book = DocumentBook.Book()
    private let pager = Pager()
    private let status: Widget
    private let cardList: Widget
    private let cardsHeading: Widget
    private let cardsBox: Widget
    private var answerSide = false
    private var shownCardID: Int64?
    private var listedCards: [Int64] = []
    private var updatingList = false
    private var shownCards = ""

    var places: (back: Bool, forward: Bool, go: (Bool) -> Void)? {
        guard browser?.pageDocument != nil, browser?.card == nil, browser?.selectsSeveralParagraphs == false else { return nil }
        let book = book
        return (book.canGo(back: true), book.canGo(back: false), { book.go(back: $0) })
    }

    init() {
        cardKind = Gtk.label("", classes: ["heading", "dim-label"], xalign: 0)
        gtk_widget_set_hexpand(cardKind, 1)
        cardStatus = Gtk.label("", classes: ["dim-label"], xalign: 1)
        let cardHeader = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 8, [cardKind, cardStatus])
        Gtk.setMargins(cardHeader, horizontal: 20, vertical: 10)
        gtk_widget_set_vexpand(cardPage.widget, 1)
        // Flip sits in a toolbar under the card (libadwaita's bottom bar), not over the text.
        let flip = Gtk.button("Flip")
        let flipBar = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, [flip], classes: ["toolbar"])
        gtk_widget_set_halign(flip, GTK_ALIGN_CENTER)
        gtk_widget_set_hexpand(flip, 1)
        let cardView = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(pl_toolbarview(cardView), cardHeader)
        adw_toolbar_view_set_content(pl_toolbarview(cardView), cardPage.widget)
        adw_toolbar_view_add_bottom_bar(pl_toolbarview(cardView), flipBar)
        adw_toolbar_view_set_bottom_bar_style(pl_toolbarview(cardView), ADW_TOOLBAR_RAISED_BORDER)
        let card = cardView

        status = adw_status_page_new()
        gtk_widget_add_css_class(status, "compact")
        stack = gtk_stack_new()
        gtk_stack_add_named(pl_stack(stack), card, "card")
        gtk_stack_add_named(pl_stack(stack), status, "status")
        gtk_stack_add_named(pl_stack(stack), book.web.widget, "book")
        gtk_stack_add_named(pl_stack(stack), pager.web.widget, "pager")
        gtk_stack_add_named(pl_stack(stack), gtk_box_new(GTK_ORIENTATION_VERTICAL, 0), "empty")
        gtk_widget_set_vexpand(stack, 1)

        cardList = gtk_list_box_new()
        gtk_widget_add_css_class(cardList, "navigation-sidebar")
        cardsHeading = Gtk.label("", classes: ["heading"], xalign: 0)
        Gtk.setMargins(cardsHeading, horizontal: 12, vertical: 6)
        let listScroll = Gtk.scrolled(cardList)
        gtk_widget_set_vexpand(listScroll, 1)
        cardsBox = Gtk.box(GTK_ORIENTATION_VERTICAL, spacing: 0, [cardsHeading, listScroll])
        gtk_widget_set_size_request(cardsBox, -1, 80)

        paned = gtk_paned_new(GTK_ORIENTATION_VERTICAL)
        gtk_paned_set_start_child(pl_paned(paned), stack)
        gtk_paned_set_end_child(pl_paned(paned), cardsBox)
        gtk_paned_set_resize_end_child(pl_paned(paned), 0)
        gtk_paned_set_shrink_end_child(pl_paned(paned), 0)
        gtk_paned_set_shrink_start_child(pl_paned(paned), 0)
        widget = paned
        gtk_widget_set_size_request(widget, 280, -1)

        onSignal(flip, "clicked") { [weak self] in
            guard let self else { return }
            self.answerSide.toggle()
            self.update()
        }
        onSignal(cardList, "row-selected") { [weak self] row in self?.cardSelected(row) }
        let click = gtk_gesture_click_new()!
        pl_set_button(click.raw, 3)
        onSignalPress(click) { [weak self] x, y in self?.cardMenu(x, y) }
        gtk_widget_add_controller(cardList, pl_controller(click.raw))
    }

    func start(_ browser: BrowserModel) {
        self.browser = browser
        pager.onPage = { [weak browser] id in browser?.listPageID = id }
        observe { [weak self] in self?.update() }
        observe { [weak self] in self?.updateCards() }
    }

    private func update() {
        guard let browser else { return }
        if let card = browser.card {
            if card.id != shownCardID {
                shownCardID = card.id
                answerSide = false
            }
            gtk_label_set_text(pl_label(cardKind), card.card.kind.rawValue)
            gtk_label_set_text(pl_label(cardStatus), card.status)
            var hasher = Hasher()
            hasher.combine(card.id)
            hasher.combine(answerSide)
            hasher.combine(browser.documentRevision)
            cardPage.show(IRPage.display(
                id: hasher.finalize(), card: card.card, document: browser.documentHTML, answerSide: answerSide, pick: 0,
                preview: true))
            show("card")
        } else if browser.selectsSeveralParagraphs {
            showStatus("\(browser.selectedParagraphRows.count) Paragraph Cards Selected", icon: "view-list-symbolic")
        } else if let document = browser.pageDocument {
            book.show(CollectionModel.media.documentURL(document.id))
            show("book")
        } else if browser.selectsSeveral {
            showStatus("\(browser.selectedDocuments.count) Documents Selected", icon: "x-office-document-symbolic")
        } else if !browser.previewPages.isEmpty {
            let files = browser.previewPages.map { page in
                let file = CollectionModel.media.documentURL(page.document.id)
                return Pager.File(id: page.id, title: page.document.title, url: file, modified: DocumentBook.Book.modified(file))
            }
            pager.update(files, page: browser.listPageID)
            show("pager")
        } else if browser.list != nil || browser.tiers != nil {
            showStatus("No Documents", icon: "x-office-document-symbolic")
        } else {
            show("empty")
        }
    }

    private func show(_ page: String) {
        if let current = gtk_stack_get_visible_child_name(pl_stack(stack)), String(cString: current) == page { return }
        gtk_stack_set_visible_child_name(pl_stack(stack), page)
    }

    private func showStatus(_ title: String, icon: String) {
        adw_status_page_set_title(pl_statuspage(status), title)
        adw_status_page_set_icon_name(pl_statuspage(status), icon)
        show("status")
    }

    // MARK: The paragraph card's cards

    private func updateCards() {
        guard let browser else { return }
        let shows = browser.paragraph != nil
        if (gtk_widget_get_visible(cardsBox) != 0) != shows {
            gtk_widget_set_visible(cardsBox, shows ? 1 : 0)
            if shows { gtk_paned_set_position(pl_paned(paned), max(gtk_widget_get_height(paned) - 220, 160)) }
        }
        let cards = browser.cards
        let signature = cards.map { card in
            "\(card.id)|\(card.title)|\(card.status)|\(card.isLeech)|\(card.isBuried)|\(browser.bookmarks.contains(card))"
        }.joined(separator: "\n")
        updatingList = true
        defer { updatingList = false }
        if signature != shownCards {
            shownCards = signature
            gtk_label_set_markup(pl_label(cardsHeading), "Cards  <span weight=\"normal\" alpha=\"55%\">\(cards.count)</span>")
            gtk_list_box_remove_all(pl_listbox(cardList))
            listedCards = cards.map(\.id)
            for card in cards {
                let title = Gtk.label(card.title, classes: card.isBuried ? ["dim-label"] : [], xalign: 0)
                gtk_label_set_ellipsize(pl_label(title), PANGO_ELLIPSIZE_END)
                gtk_widget_set_hexpand(title, 1)
                var line: [Widget] = []
                if card.isLeech {
                    let mark = gtk_image_new_from_icon_name("dialog-warning-symbolic")!
                    gtk_widget_set_tooltip_text(mark, "Leech")
                    gtk_widget_add_css_class(mark, "dim-label")
                    line.append(mark)
                }
                line.append(title)
                if browser.bookmarks.contains(card) {
                    let mark = gtk_image_new_from_icon_name("user-bookmarks-symbolic")!
                    gtk_widget_set_tooltip_text(mark, "Bookmarked")
                    line.append(mark)
                }
                let detail = Gtk.label("\(card.card.kind.rawValue) · \(card.status)", classes: ["caption", "dim-label"], xalign: 0)
                let box = Gtk.box(GTK_ORIENTATION_VERTICAL, spacing: 2, [Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 4, line), detail])
                Gtk.setMargins(box, horizontal: 4, vertical: 3)
                gtk_list_box_append(pl_listbox(cardList), box)
            }
        }
        let index = browser.cardID.flatMap { listedCards.firstIndex(of: $0) }
        if let index, let row = gtk_list_box_get_row_at_index(pl_listbox(cardList), Int32(index)) {
            if gtk_list_box_get_selected_row(pl_listbox(cardList)) != row { gtk_list_box_select_row(pl_listbox(cardList), row) }
        } else {
            gtk_list_box_unselect_all(pl_listbox(cardList))
        }
    }

    private func cardSelected(_ row: Pointer?) {
        guard !updatingList, let browser else { return }
        guard let row else { return }
        let index = Int(gtk_list_box_row_get_index(pl_listboxrow(row)))
        guard listedCards.indices.contains(index) else { return }
        browser.cardID = listedCards[index]
    }

    private func cardMenu(_ x: Double, _ y: Double) {
        guard let browser, let row = gtk_list_box_get_row_at_y(pl_listbox(cardList), Int32(y)) else { return }
        let index = Int(gtk_list_box_row_get_index(row))
        guard listedCards.indices.contains(index), let card = browser.cards.first(where: { $0.id == listedCards[index] }),
            let menu = ContextMenu.forCard(card)
        else { return }
        ContextMenu.show(menu, at: cardList, x, y)
    }
}

/// The list's documents side by side, one page each, scrolled from one to the next (the Mac app's
/// DocumentPagerView); the page scrolled to chooses its document, as choosing it scrolls to it.
@MainActor
final class Pager {
    struct File: Hashable {
        let id: String
        let title: String
        let url: URL
        let modified: Date?
    }

    let web = WebView()
    var onPage: (String) -> Void = { _ in }
    private var files: [File] = []
    private var page: String?
    private var loading = false

    init() {
        web.allowsPageScripts(false)
        web.addUserScript("""
            if (window !== top) {
            \(DocumentBook.paperScript)
            addEventListener("wheel", () => top.postMessage("ir-swipe", "*"), { passive: true });
            }
            """, allFrames: true)
        web.addUserScript("""
            var irFollowing = null;
            const irSwipe = () => { irFollowing = null; };
            document.addEventListener("wheel", irSwipe, { passive: true });
            addEventListener("message", event => { if (event.data === "ir-swipe") { irSwipe(); } });
            document.addEventListener("load", event => {
                if (event.target.parentElement?.id === "ir-pager") { event.target.classList.add("ir-loaded"); }
            }, true);
            """)
        web.addUserScript("""
            if (window !== top) {
            \(DocumentBook.bookScript)
            }
            """, allFrames: true, atEnd: true)
        web.addUserScript("""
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
            """, atEnd: true)
        web.addMessageHandler("pager") { [weak self] id in self?.rested(on: id) }
        DocumentBook.links(web) { nil }
    }

    func update(_ files: [File], page: String?) {
        if files != self.files {
            self.files = files
            self.page = page
            loading = true
            web.load(html: Self.html(files), baseURL: MediaFiles.baseURL)
            Task {
                try? await web.waitForLoad()
                loading = false
                show()
            }
        } else if page != self.page {
            self.page = page
            if !loading { show(scrolling: true) }
        }
    }

    private func show(scrolling: Bool = false) {
        guard let page else { return }
        Task {
            _ = try? await web.call("""
                const pager = document.getElementById("ir-pager");
                const frame = [...(pager?.children ?? [])].find(frame => frame.dataset.id === id);
                if (frame) {
                    irFollowing = Math.abs(pager.scrollLeft - frame.offsetLeft) < 1 ? null : id;
                    pager.scrollTo({ left: frame.offsetLeft, behavior: scrolling ? "smooth" : "instant" });
                }
                """, ["id": page, "scrolling": scrolling])
        }
    }

    private func rested(on id: String) {
        guard id != page else { return }
        page = id
        onPage(id)
    }

    private static func html(_ files: [File]) -> String {
        let frames = files.map { file in
            """
            <iframe src="\(escaped(file.url.lastPathComponent))?m=\(Int(file.modified?.timeIntervalSince1970 ?? 0))" \
            data-id="\(escaped(file.id))" title="\(escaped(file.title))" loading="lazy"></iframe>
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
}
