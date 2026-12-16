import SwiftUI
import WebKit

/// Document files from the media folder, with their images served from
/// there and their own scripts not run, set as a book, after Tufte CSS, to
/// give an impression of the whole work at a glance: what paper or book it is.
@MainActor
enum DocumentBook {
    /// A page for documents: images from the media folder, and none of the documents' own scripts.
    static func configuration() -> WebPage.Configuration {
        var configuration = WebPage.Configuration()
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        configuration.urlSchemeHandlers[MediaSchemeHandler.urlScheme] = MediaSchemeHandler(folder: CollectionModel.media.url)
        return configuration
    }

    /// The book's paper and its color scheme, given as the document starts, so the
    /// page is dark in Dark Mode before it has loaded and bookScript has run: the
    /// purpose of the color-scheme meta element in the HTML standard (rendering the
    /// page background in the color scheme "immediately", "rather than waiting for
    /// all CSS in the page to load"). A style element, as the document's head isn't
    /// there yet.
    static let paperScript = """
        const paper = document.createElement("style");
        paper.textContent = ":root { color-scheme: light dark; background: #fffff8; } \
        @media (prefers-color-scheme: dark) { :root { background: #151515; } }";
        document.documentElement.append(paper);
        """

    /// Sets the document as a book (bookCSS) and puts each table in a box of
    /// its own, which scrolls if the table is wider than the view.
    static let bookScript = """
        const style = document.createElement("style");
        style.textContent = \(bookCSS.jsonLiteral);
        document.documentElement.append(style);
        document.documentElement.classList.add("ir-book");
        for (const table of document.querySelectorAll("table")) {
            const box = document.createElement("div");
            box.className = "ir-table";
            table.replaceWith(box);
            box.append(table);
        }
        """

    /// Scrolls a window that shows a document to one of its paragraphs, which starts a little below the
    /// top, at once, as a heading chosen in a table of contents is shown. A paragraph no longer in the
    /// document leaves it where it is.
    static let paragraphScript = """
        const irShowParagraph = (view, paragraph) => {
            const block = view.document.querySelector(`[data-ir="${CSS.escape(paragraph)}"]`);
            if (block) { view.scrollBy(0, block.getBoundingClientRect().top - 24); }
        };
        """

    /// The book: a warm off-white page (dark in Dark Mode), a book serif, and
    /// for Japanese the Hiragino Mincho face, at a size that leaves the
    /// title, the opening and the shape of the text in view together; a
    /// column centered in the view, italic headings (upright in Japanese,
    /// which has no italic), the title over the byline that import adds, and
    /// figures set into the text. After Tufte CSS (github.com/edwardtufte/tufte-css),
    /// with fonts that come with macOS instead of its ET Book. The margins are
    /// the ones Tufte CSS uses on a narrow screen, the same on each side. Its
    /// wide left margin on a wide screen balances sidenotes on the right, and
    /// these documents have none.
    /// The text is justified, and nothing is wider than the view: a word or
    /// address too long for the line breaks where it must. In a table, words
    /// stay whole (a column of page numbers would otherwise narrow to a digit
    /// a line), and a table that doesn't fit scrolls sideways in its own box
    /// (.ir-table), not the page.
    static let bookCSS = """
        html.ir-book {
            color-scheme: light dark;
            background: #fffff8;
            color: #111;
            font-size: 15px;
            @media (prefers-color-scheme: dark) {
                background: #151515;
                color: #ddd;
            }
            body {
                max-width: 36em; margin: 0 auto; padding: 3.5em 8% 5em;
                font-family: "Iowan Old Style", Palatino, "Hiragino Mincho ProN", ui-serif, serif;
                line-height: 1.65; font-kerning: normal; font-variant-numeric: oldstyle-nums;
                font-synthesis: none; hyphens: auto; -webkit-hyphens: auto;
                text-align: justify; overflow-wrap: anywhere;
            }
            h1 { font-weight: 400; font-size: 2.2em; line-height: 1.15; margin: 0 0 .35em; }
            h1 + div { font-style: italic; font-size: 1.15em; margin: 0 0 2.2em; }
            h2 { font-weight: 400; font-style: italic; font-size: 1.5em; line-height: 1.2; margin: 2em 0 .6em; }
            :is(h3, h4, h5, h6) { font-weight: 400; font-style: italic; font-size: 1.2em; margin: 1.6em 0 .5em; }
            p { margin: 0 0 1em; }
            :is(ul, ol) { padding-left: 1.5em; }
            a { color: inherit; text-decoration-thickness: 1px; text-underline-offset: 2px; }
            :is(img, svg, video, canvas) { max-width: 100%; height: auto; }
            figure { margin: 1.6em 0; }
            figcaption { font-size: .85em; line-height: 1.4; opacity: .75; margin-top: .4em; }
            blockquote { margin: 1.2em 0; padding-left: 1.5em; }
            hr { border: 0; border-top: 1px solid currentColor; opacity: .25; margin: 2.2em 0; }
            :is(pre, code) { font-family: ui-monospace, Menlo, monospace; font-size: .85em; }
            pre { white-space: pre-wrap; overflow-wrap: anywhere; }
            :is(h1, h2, h3, h4, h5, h6, h1 + div, figcaption, pre, th, td) { text-align: start; }
            table { border-collapse: collapse; font-size: .9em; }
            .ir-table { max-width: 100%; overflow-x: auto; }
            :is(th, td) { padding: .25em .6em; border-bottom: 1px solid rgba(128, 128, 128, .3); text-align: start;
                    overflow-wrap: break-word; }
        }
        """

    /// What a document's page (DocumentPageView, DocumentPagerView) does with links.
    @MainActor
    final class Links: WebPage.NavigationDeciding {
        var openURL: OpenURLAction?
        /// The address of the document the page shows (DocumentPageView.Book), whose links to its
        /// own parts the page follows.
        var document: URL?

        /// A link to another part of the document goes there, in the page's own history (Go ▸ Back).
        /// Any other link would take the document's place, so a web page opens in the default web
        /// browser instead, and the rest do nothing.
        func decidePolicy(
            for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences
        ) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            if let document, url.absoluteString.hasPrefix(document.absoluteString + "#") { return .allow }
            if url.scheme == "http" || url.scheme == "https" { openURL?(url) }
            return .cancel
        }
    }
}

/// Go ▸ Back and Forward, for the key window: whether there is a place to go
/// back or forward to, after a link to another part of a document was followed
/// or a heading chosen in its table of contents, and going there.
struct Places {
    let back: Bool
    let forward: Bool
    let go: @MainActor (_ back: Bool) -> Void
}

extension FocusedValues {
    @Entry var places: Places?
}

/// One document, set as a book (DocumentBook), on a document's page. A link
/// to another part of the document goes there, and Go ▸ Back and Forward
/// return, in the window the page is in.
struct DocumentPageView: View {
    let file: URL
    let modified: Date?
    /// The paragraph to show the document at (its data-ir), as it is chosen.
    var paragraph: String? = nil
    /// The page, when the view around this one uses it too (DocumentWindow's table of contents).
    var shared: Book?

    @State private var own: Book?
    @Environment(\.openURL) private var openURL

    private var book: Book? { shared ?? own }

    /// When the file last changed, so the page shows edits made while studying.
    static func modified(_ file: URL) -> Date? {
        try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    var body: some View {
        ZStack {
            if let book { WebView(book.webPage) } else { Color.clear }
        }
        .onAppear {
            if book == nil { own = Book() }
            show()
        }
        .onChange(of: file) { show() }
        .onChange(of: modified) { show() }
        .onChange(of: paragraph) { show() }
        .focusedSceneValue(\.places, book.map { book in Places(back: book.canGo(back: true), forward: book.canGo(back: false)) { book.go(back: $0) } })
    }

    private func show() {
        book?.links.openURL = openURL
        book?.show(file, modified: modified, at: paragraph)
    }

    /// The page a document is shown in. The document is loaded from its address in the media
    /// folder (MediaSchemeHandler, which says it is UTF-8), not given as text, so the page has
    /// WebKit's history: a page loaded from a string has none, and could follow a link to another
    /// part of the document but not go back.
    @MainActor @Observable
    final class Book {
        /// A heading of the document, in its table of contents, with the headings under it.
        struct Heading: Identifiable, Hashable {
            /// Its place among the document's headings.
            let id: Int
            let title: String
            var children: [Heading]?
        }

        @ObservationIgnored let links = DocumentBook.Links()
        let webPage: WebPage
        /// The document's table of contents, read from the page once it has loaded.
        private(set) var contents: [Heading] = []
        @ObservationIgnored private var shown: (file: URL, modified: Date?)?
        @ObservationIgnored private var paragraph: String?
        private static let headings = "h1, h2, h3, h4, h5, h6"

        init() {
            let configuration = DocumentBook.configuration()
            configuration.userContentController.addUserScript(WKUserScript(
                source: DocumentBook.paperScript,
                injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
            configuration.userContentController.addUserScript(WKUserScript(
                source: DocumentBook.bookScript + DocumentBook.paragraphScript,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            webPage = WebPage(configuration: configuration, navigationDecider: links)
        }

        /// A file that changed is loaded again where it is, keeping the place and the history. A paragraph
        /// given is shown as it changes, and once the file has loaded.
        func show(_ file: URL, modified: Date?, at paragraph: String? = nil) {
            let moved = paragraph != self.paragraph
            self.paragraph = paragraph
            guard shown?.file != file || shown?.modified != modified else {
                if moved { Task { await showParagraph() } }
                return
            }
            let again = shown?.file == file
            shown = (file, modified)
            let address = MediaSchemeHandler.baseURL.appending(path: file.lastPathComponent)
            links.document = address
            Task {
                do {
                    if again {
                        for try await _ in webPage.reload(fromOrigin: true) {}
                    } else {
                        for try await _ in webPage.load(URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData)) {}
                    }
                } catch {
                    pageLog.error("A document page didn’t load: \(error.localizedDescription, privacy: .public)")
                }
                // A later file came while this one loaded.
                guard shown?.file == file, shown?.modified == modified else { return }
                await showParagraph()
                contents = await readContents()
            }
        }

        private func showParagraph() async {
            guard let paragraph else { return }
            _ = try? await webPage.callJavaScript(
                "irShowParagraph(window, paragraph);", arguments: ["paragraph": paragraph], contentWorld: .defaultClient)
        }

        // MARK: Table of contents

        /// The document's headings as an outline: each heading holds the ones that follow it
        /// at a lower level. A document whose title is its only top heading, as import writes
        /// it, lists its sections beside the title, not under it, so they are in sight.
        private func readContents() async -> [Heading] {
            let script = """
                return Array.from(document.querySelectorAll(headings), (h, index) =>
                    ({ index, level: Number(h.localName.slice(1)), title: h.textContent.replace(/\\s+/g, " ").trim() }))
                    .filter((h) => h.title);
                """
            let found = try? await webPage.callJavaScript(
                script, arguments: ["headings": Self.headings], contentWorld: .defaultClient) as? [[String: Any]]
            let flat = (found ?? []).compactMap { h -> (index: Int, level: Int, title: String)? in
                guard let index = h["index"] as? Int, let level = h["level"] as? Int, let title = h["title"] as? String
                else { return nil }
                return (index, level, title)
            }
            func outline(_ items: ArraySlice<(index: Int, level: Int, title: String)>) -> [Heading] {
                var result: [Heading] = []
                var start = items.startIndex
                while start < items.endIndex {
                    var end = start + 1
                    while end < items.endIndex, items[end].level > items[start].level { end += 1 }
                    let children = outline(items[(start + 1)..<end])
                    result.append(Heading(id: items[start].index, title: items[start].title, children: children.isEmpty ? nil : children))
                    start = end
                }
                return result
            }
            let top = outline(flat[...])
            guard top.count == 1, let sections = top[0].children else { return top }
            return [Heading(id: top[0].id, title: top[0].title)] + sections
        }

        /// Shows a heading chosen in the table of contents, as a new place in the page's
        /// history, so Go ▸ Back returns to where the reader was.
        func go(to heading: Heading.ID) {
            Task {
                do {
                    try await webPage.callJavaScript(
                        "history.pushState(null, \"\"); document.querySelectorAll(headings)[index].scrollIntoView();",
                        arguments: ["headings": Self.headings, "index": heading], contentWorld: .defaultClient)
                } catch {
                    pageLog.error("A document page didn’t show a heading: \(error.localizedDescription, privacy: .public)")
                }
            }
        }

        // MARK: Go ▸ Back and Forward

        /// The place before or after this one in the page's history, if it is in this document
        /// (the page of the browser's right pane has shown other documents before it).
        private func place(back: Bool) -> WebPage.BackForwardList.Item? {
            let list = webPage.backForwardList
            guard let item = back ? list.backList.last : list.forwardList.first, let document = links.document,
                item.url.absoluteString.split(separator: "#")[0] == document.absoluteString
            else { return nil }
            return item
        }

        func canGo(back: Bool) -> Bool { place(back: back) != nil }

        func go(back: Bool) {
            if let item = place(back: back) { webPage.load(item) }
        }
    }
}
