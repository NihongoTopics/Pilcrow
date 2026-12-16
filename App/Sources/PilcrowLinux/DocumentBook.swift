import AnkiCore
import CGtk
import Foundation

/// A document shown as a book (the Mac app's DocumentBook): its own page from the media folder, with
/// the book's paper, type and measure, and none of its own scripts.
@MainActor
enum DocumentBook {
    static let paperScript = """
        const paper = document.createElement("style");
        paper.textContent = ":root { color-scheme: light dark; background: #fffff8; } \\
        @media (prefers-color-scheme: dark) { :root { background: #151515; } }";
        document.documentElement.append(paper);
        """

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
    /// document leaves it where it is (the Mac app's DocumentBook.paragraphScript).
    static let paragraphScript = """
        const irShowParagraph = (view, paragraph) => {
            const block = view.document.querySelector(`[data-ir="${CSS.escape(paragraph)}"]`);
            if (block) { view.scrollBy(0, block.getBoundingClientRect().top - 24); }
        };
        """

    /// The Mac's book type, with the serif faces Linux has in their place: Iowan Old Style and Palatino
    /// are Apple's; TeX Gyre Pagella and P052 are Palatino's likes, and Noto Serif CJK JP is Hiragino Mincho's.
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
                font-family: "Iowan Old Style", Palatino, "TeX Gyre Pagella", "P052", "URW Palladio L",
                    "Hiragino Mincho ProN", "Noto Serif CJK JP", "Noto Serif", ui-serif, serif;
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
            :is(pre, code) { font-family: ui-monospace, "DejaVu Sans Mono", "Noto Sans Mono", monospace; font-size: .85em; }
            pre { white-space: pre-wrap; overflow-wrap: anywhere; }
            :is(h1, h2, h3, h4, h5, h6, h1 + div, figcaption, pre, th, td) { text-align: start; }
            table { border-collapse: collapse; font-size: .9em; }
            .ir-table { max-width: 100%; overflow-x: auto; }
            :is(th, td) { padding: .25em .6em; border-bottom: 1px solid rgba(128, 128, 128, .3); text-align: start;
                    overflow-wrap: break-word; }
        }
        """

    /// Links: a part of the same document is followed; a web address opens in the web browser; anything else stays.
    static func links(_ web: WebView, document: @escaping () -> URL?) {
        web.decideNavigation = { url, clicked in
            guard clicked else { return true }
            if let document = document(), url.absoluteString.hasPrefix(document.absoluteString + "#") { return true }
            if url.scheme == "http" || url.scheme == "https" { OpenURLAction()(url) }
            return false
        }
    }

    /// A document's page: loaded from its address in the media folder, so the page has WebKit's
    /// history, for Go ▸ Back and Forward between the parts of the document its links lead to.
    @MainActor
    final class Book {
        struct Heading: Hashable {
            let id: Int
            let title: String
            var children: [Heading]?
        }

        let web = WebView()
        private(set) var contents: [Heading] = []
        var onContents: ([Heading]) -> Void = { _ in }
        private var shown: (file: URL, modified: Date?)?
        private var paragraph: String?
        private var address: URL?
        private static let headings = "h1, h2, h3, h4, h5, h6"

        init() {
            web.allowsPageScripts(false)
            web.addUserScript(DocumentBook.paperScript)
            web.addUserScript(DocumentBook.bookScript + DocumentBook.paragraphScript, atEnd: true)
            DocumentBook.links(web) { [weak self] in self?.address }
        }

        static func modified(_ file: URL) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        }

        /// A file that changed is loaded again where it is, keeping the place and the history. A paragraph
        /// given is shown as it changes, and once the file has loaded.
        func show(_ file: URL, at paragraph: String? = nil) {
            let modified = Self.modified(file)
            let moved = paragraph != self.paragraph
            self.paragraph = paragraph
            guard shown?.file != file || shown?.modified != modified else {
                if moved { Task { await showParagraph() } }
                return
            }
            let again = shown?.file == file
            shown = (file, modified)
            let address = MediaFiles.baseURL.appending(path: file.lastPathComponent)
            self.address = address
            if again { web.reload() } else { web.load(url: address) }
            Task {
                try? await web.waitForLoad()
                guard shown?.file == file, shown?.modified == modified else { return }
                await showParagraph()
                contents = await readContents()
                onContents(contents)
            }
        }

        private func showParagraph() async {
            guard let paragraph else { return }
            _ = try? await web.call("irShowParagraph(window, paragraph);", ["paragraph": paragraph])
        }

        private func readContents() async -> [Heading] {
            let script = """
                return Array.from(document.querySelectorAll(headings), (h, index) =>
                    ({ index, level: Number(h.localName.slice(1)), title: h.textContent.replace(/\\s+/g, " ").trim() }))
                    .filter((h) => h.title);
                """
            let found = try? await web.call(script, ["headings": Self.headings]) as? [[String: Any]]
            let flat = (found ?? []).compactMap { h -> (index: Int, level: Int, title: String)? in
                guard let index = (h["index"] as? NSNumber)?.intValue, let level = (h["level"] as? NSNumber)?.intValue,
                    let title = h["title"] as? String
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

        func go(to heading: Int) {
            Task {
                _ = try? await web.call(
                    "history.pushState(null, \"\"); document.querySelectorAll(headings)[index].scrollIntoView();",
                    ["headings": Self.headings, "index": heading])
            }
        }

        // MARK: Go ▸ Back and Forward, within the document

        private func place(back: Bool) -> OpaquePointer? {
            guard let list = webkit_web_view_get_back_forward_list(web.view) else { return nil }
            let item = back ? webkit_back_forward_list_get_back_item(list) : webkit_back_forward_list_get_forward_item(list)
            guard let item, let uri = webkit_back_forward_list_item_get_uri(item), let address else { return nil }
            return String(cString: uri).split(separator: "#")[0] == address.absoluteString ? item : nil
        }

        func canGo(back: Bool) -> Bool { place(back: back) != nil }

        func go(back: Bool) {
            if let item = place(back: back) { webkit_web_view_go_to_back_forward_list_item(web.view, item) }
        }
    }
}
