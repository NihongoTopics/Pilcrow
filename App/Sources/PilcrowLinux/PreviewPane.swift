import AnkiCore
import CGtk
import Foundation

/// The browser's right pane (the Mac app's PreviewPane): as Cards, the card selected, in its document,
/// with Flip; the document whose page is shown, as a book, at the paragraph card chosen; the list's
/// documents, one page each, side by side (DocumentPagerView), at the paragraph card chosen; or how
/// many are selected. One page: no list of a paragraph card's cards under it.
@MainActor
final class PreviewPane {
    let widget: Widget
    private var browser: BrowserModel!
    private let stack: Widget
    private let cardPage = CardPage()
    private let book = DocumentBook.Book()
    private let pager = Pager()
    private let status: Widget
    private var answerSide = false
    private var shownCardID: Int64?

    var places: (back: Bool, forward: Bool, go: (Bool) -> Void)? {
        guard browser?.pageDocument != nil, browser?.shownCard == nil, browser?.selectsSeveralCards == false else { return nil }
        let book = book
        return (book.canGo(back: true), book.canGo(back: false), { book.go(back: $0) })
    }

    init() {
        gtk_widget_set_vexpand(cardPage.widget, 1)
        // Flip sits in a toolbar under the card (libadwaita's bottom bar), not over the text.
        let flip = Gtk.button("Flip")
        let flipBar = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, [flip], classes: ["toolbar"])
        gtk_widget_set_halign(flip, GTK_ALIGN_CENTER)
        gtk_widget_set_hexpand(flip, 1)
        let card = adw_toolbar_view_new()!
        adw_toolbar_view_set_content(pl_toolbarview(card), cardPage.widget)
        adw_toolbar_view_add_bottom_bar(pl_toolbarview(card), flipBar)
        adw_toolbar_view_set_bottom_bar_style(pl_toolbarview(card), ADW_TOOLBAR_RAISED_BORDER)

        status = adw_status_page_new()
        gtk_widget_add_css_class(status, "compact")
        stack = gtk_stack_new()
        gtk_stack_add_named(pl_stack(stack), card, "card")
        gtk_stack_add_named(pl_stack(stack), status, "status")
        gtk_stack_add_named(pl_stack(stack), book.web.widget, "book")
        gtk_stack_add_named(pl_stack(stack), pager.web.widget, "pager")
        gtk_stack_add_named(pl_stack(stack), gtk_box_new(GTK_ORIENTATION_VERTICAL, 0), "empty")
        gtk_widget_set_vexpand(stack, 1)
        widget = stack
        gtk_widget_set_size_request(widget, 280, -1)

        onSignal(flip, "clicked") { [weak self] in
            guard let self else { return }
            self.answerSide.toggle()
            self.update()
        }
    }

    func start(_ browser: BrowserModel) {
        self.browser = browser
        pager.onPage = { [weak browser] id in browser?.shown.previewID = id }
        observe { [weak self] in self?.update() }
    }

    private func update() {
        guard let browser else { return }
        if browser.selectsSeveralCards {
            // As for several titles, and Mail's "2 Mailboxes Selected".
            let count = browser.selectedCardRows.count
            if browser.listsCards {
                showStatus("\(count) Cards Selected", icon: "view-list-symbolic")
            } else {
                showStatus("\(count) Paragraph Cards Selected", icon: "view-list-symbolic")
            }
        } else if let card = browser.shownCard {
            // Each card is shown front first.
            if card.id != shownCardID {
                shownCardID = card.id
                answerSide = false
            }
            // The card before stays until its document is read.
            if browser.contents?.docID == card.card.docID {
                var hasher = Hasher()
                hasher.combine(card.id)
                hasher.combine(answerSide)
                hasher.combine(browser.documentRevision)
                cardPage.show(IRPage.display(
                    id: hasher.finalize(), card: card.card, document: browser.documentHTML, answerSide: answerSide, pick: 0,
                    preview: true))
            }
            show("card")
        } else if let document = browser.pageDocument {
            // At once: the file doesn't wait for the cards.
            book.show(CollectionModel.media.documentURL(document.id), at: browser.shownParagraph)
            show("book")
        } else if browser.selectsSeveral {
            showStatus("\(browser.selectedDocuments.count) Documents Selected", icon: "x-office-document-symbolic")
        } else if !browser.shown.previews.isEmpty {
            let files = browser.shown.previews.map { page in
                let file = CollectionModel.media.documentURL(page.document.id)
                return Pager.File(id: page.id, title: page.document.title, url: file, modified: DocumentBook.Book.modified(file))
            }
            pager.update(files, page: browser.shown.previewID, paragraph: browser.shownParagraph)
            show("pager")
        } else if browser.listed != nil {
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
}

