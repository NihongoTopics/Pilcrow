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
        pager.onPage = { [weak browser] id in browser?.listPageID = id }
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
        } else if !browser.previewPages.isEmpty {
            let files = browser.previewPages.map { page in
                let file = CollectionModel.media.documentURL(page.document.id)
                return Pager.File(id: page.id, title: page.document.title, url: file, modified: DocumentBook.Book.modified(file))
            }
            pager.update(files, page: browser.listPageID, paragraph: browser.shownParagraph)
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
    /// The paragraph to show the page's document at (its data-ir), as it is chosen.
    private var paragraph: String?
    private var loading = false

    init() {
        web.allowsPageScripts(false)
        web.addUserScript("""
            if (window !== top) {
            \(DocumentBook.paperScript)
            addEventListener("wheel", () => top.postMessage("ir-swipe", "*"), { passive: true });
            }
            """, allFrames: true)
        // A frame is shown at the paragraph asked for last (irAtParagraph), at once if its document has
        // loaded, else as it does.
        web.addUserScript(DocumentBook.paragraphScript + """
            const irAtParagraph = frame => {
                if (frame.dataset.paragraph && frame.classList.contains("ir-loaded")) {
                    irShowParagraph(frame.contentWindow, frame.dataset.paragraph);
                }
            };
            var irFollowing = null;
            const irSwipe = () => { irFollowing = null; };
            document.addEventListener("wheel", irSwipe, { passive: true });
            addEventListener("message", event => { if (event.data === "ir-swipe") { irSwipe(); } });
            document.addEventListener("load", event => {
                if (event.target.parentElement?.id === "ir-pager") {
                    event.target.classList.add("ir-loaded");
                    irAtParagraph(event.target);
                }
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

    func update(_ files: [File], page: String?, paragraph: String?) {
        let moved = page != self.page || paragraph != self.paragraph
        self.paragraph = paragraph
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
        } else if moved {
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
                    frame.dataset.paragraph = paragraph;
                    irAtParagraph(frame);
                }
                """, ["id": page, "paragraph": paragraph ?? "", "scrolling": scrolling])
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
