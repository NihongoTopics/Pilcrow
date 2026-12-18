import AnkiCore
import Foundation

/// A title with an icon and a line under it, in the middle of the space (the Mac's ContentUnavailableView): the
/// "All Done" of a study window, the "2 Documents Selected" of the preview.
@MainActor
final class StatusPage {
    let web = WebView()
    var widget: Widget { web.widget }
    private var loaded = false
    private var pending: String?

    init(compact: Bool = false) {
        web.decideNavigation = { [weak self] url, _ in url.scheme == "about" && self?.web.loaded == false }
        web.load(html: Self.html(compact: compact), baseURL: nil)
        Task { [weak self] in
            try? await self?.web.waitForLoad()
            guard let self else { return }
            loaded = true
            if let pending { web.run(pending) }
        }
    }

    /// `icon` is a Segoe Fluent Icons glyph.
    func show(_ title: String, description: String? = nil, icon: String) {
        let values: [Any] = [title, description ?? "", icon]
        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return }
        let script = "show(...\(String(decoding: data, as: UTF8.self)));"
        if loaded { web.run(script) } else { pending = script }
    }

    private static func html(compact: Bool) -> String {
        """
        <!doctype html><meta charset="utf-8">
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; height: 100%; background: Canvas; color: CanvasText; overflow: hidden;
          font: 14px "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif; user-select: none; cursor: default; }
        body { display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; padding: 24px; box-sizing: border-box; }
        #icon { font-family: "Segoe Fluent Icons", "Segoe MDL2 Assets"; font-size: \(compact ? 48 : 96)px;
          opacity: .45; margin-bottom: 12px; }
        h1 { margin: 0 0 8px; font-size: \(compact ? 20 : 28)px; font-weight: 600; }
        p { margin: 0; max-width: 32em; color: color-mix(in srgb, CanvasText 65%, transparent); user-select: text; }
        </style>
        <div id="icon"></div><h1 id="title"></h1><p id="text"></p>
        <script>
        function show(title, text, icon) {
          document.getElementById("title").textContent = title;
          document.getElementById("text").textContent = text;
          document.getElementById("text").hidden = !text;
          document.getElementById("icon").textContent = icon;
        }
        </script>
        """
    }
}

/// The browser's right pane (the Mac app's PreviewPane): as Cards, the card selected, in its document,
/// with Flip; the document whose page is shown, as a book, at the paragraph card chosen; the list's
/// documents, one page each, side by side (DocumentPagerView), at the paragraph card chosen; or how
/// many are selected. One page: no list of a paragraph card's cards under it.
@MainActor
final class PreviewPane {
    let widget: StackPane
    private var browser: BrowserModel!
    private let cardPage = CardPage()
    private let book = DocumentBook.Book()
    private let pager = Pager()
    private let status = StatusPage(compact: true)
    private var answerSide = false
    private var shownCardID: Int64?

    var places: (back: Bool, forward: Bool, go: (Bool) -> Void)? {
        guard browser?.pageDocument != nil, browser?.shownCard == nil, browser?.selectsSeveralCards == false else { return nil }
        let book = book
        return (book.canGo(back: true), book.canGo(back: false), { book.go(back: $0) })
    }

    init() {
        // Flip sits in a bar under the card, not over the text.
        let flip = ToolbarPane()
        flip.items = [
            .init(kind: .spacer, id: "left"),
            .init(kind: .button, id: "flip", title: "Flip", tooltip: "Flip"),
            .init(kind: .spacer, id: "right"),
        ]
        let card = BoxPane(.vertical, [(cardPage.widget, .fill), (flip, .fixed(46))])
        widget = StackPane()
        widget.add(card, name: "card")
        widget.add(status.widget, name: "status")
        widget.add(book.web.widget, name: "book")
        widget.add(pager.web.widget, name: "pager")
        widget.add(BoxPane(.vertical, []), name: "empty")
        widget.minimumSize = (280, 0)

        flip.onClick = { [weak self] _ in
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
                showStatus("\(count) Cards Selected", icon: "\u{E8FD}")
            } else {
                showStatus("\(count) Paragraph Cards Selected", icon: "\u{E8FD}")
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
            showStatus("\(browser.selectedDocuments.count) Documents Selected", icon: "\u{E8A5}")
        } else if !browser.shown.previews.isEmpty {
            let files = browser.shown.previews.map { page in
                let file = CollectionModel.media.documentURL(page.document.id)
                return Pager.File(id: page.id, title: page.document.title, url: file, modified: DocumentBook.Book.modified(file))
            }
            pager.update(files, page: browser.shown.previewID, paragraph: browser.shownParagraph)
            show("pager")
        } else if browser.listed != nil {
            showStatus("No Documents", icon: "\u{E8A5}")
        } else {
            show("empty")
        }
    }

    private func show(_ page: String) {
        if widget.visible != page { widget.visible = page }
    }

    private func showStatus(_ title: String, icon: String) {
        status.show(title, icon: icon)
        show("status")
    }
}
