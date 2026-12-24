import AnkiCore
import SwiftUI
import WebKit

/// The preview: the list's documents, a page each, as they are now, with the edits made while studying;
/// on a document's page, that document. A paragraph card chosen, as Paragraphs,
/// shows its document at its paragraph. As Cards, the card chosen is shown as it is studied
/// (its paragraph in the document, the rest dimmed), with Flip to turn it between its front and back.
/// Nothing in it says which card it is: its row does.
struct PreviewPane: View {
    @Bindable var browser: BrowserModel

    @State private var page = CardPage()
    /// Whether the preview shows the card's back. Each card is shown front first.
    @State private var answerSide = false

    var body: some View {
        Group {
            if browser.selectsSeveralCards {
                // As for several titles, and Mail's "2 Mailboxes Selected".
                let count = browser.selectedCardRows.count
                if browser.listsCards {
                    ContentUnavailableView("\(count) Cards Selected", systemImage: "rectangle.stack")
                } else {
                    ContentUnavailableView("\(count) Paragraph Cards Selected", systemImage: "paragraphsign")
                }
            } else if let card = browser.shownCard {
                preview(of: card)
            } else if let document = browser.pageDocument {
                // At once: the file doesn't wait for the cards.
                let file = Self.file(of: document)
                DocumentPageView(file: file, modified: DocumentPageView.modified(file), paragraph: browser.shownParagraph)
            } else if browser.selectsSeveral {
                // As Mail's viewer shows "2 Mailboxes Selected" for several mailboxes.
                ContentUnavailableView("\(browser.selectedDocuments.count) Documents Selected", systemImage: "text.document")
            } else if !browser.shown.previews.isEmpty {
                documents
            } else if browser.listed != nil {
                ContentUnavailableView("No Documents", systemImage: "text.document")
            } else {
                // While the first list is read.
                Color.clear
            }
        }
        .onChange(of: browser.shownCard?.id) { answerSide = false }
    }

    private func preview(of card: IRBrowserCard) -> some View {
        // Drawn as the study window draws it: its paragraph in the whole document, the
        // rest dimmed, scrolled to the middle of the view. The card before stays until its document is read.
        CardWebView(
            page: page,
            // Each side of a card, and each reading of the document, is new content to the web view.
            display: browser.contents?.docID == card.card.docID
                ? IRPage.display(
                    id: Self.displayID(card.id, answerSide, browser.documentRevision), card: card.card,
                    document: browser.documentHTML, answerSide: answerSide, pick: 0, preview: true) : nil)
        // As in the study window, but with no ratings: it only turns the card over.
        .overlay(alignment: .bottom) {
            Button("Flip") { answerSide.toggle() }
                .buttonStyle(.glass)
                .controlSize(.large)
                .padding(.bottom, 16)
        }
    }

    /// The list's documents, in the order of the view's rows (previewPages), swiped between in
    /// the web page itself (DocumentPagerView).
    private var documents: some View {
        DocumentPagerView(
            files: browser.shown.previews.map { page in
                let file = Self.file(of: page.document)
                return .init(id: page.id, title: page.document.title, url: file, modified: DocumentPageView.modified(file))
            },
            page: Bindable(browser.shown).previewID, paragraph: browser.shownParagraph)
    }

    /// A document as it is now: the preview shows no other copy.
    private static func file(of document: IRDocument) -> URL {
        CollectionModel.media.documentURL(document.id)
    }

    private static func displayID(_ cardID: Int64, _ answerSide: Bool, _ revision: Int) -> Int {
        var hasher = Hasher()
        hasher.combine(cardID)
        hasher.combine(answerSide)
        hasher.combine(revision)
        return hasher.finalize()
    }
}

/// Documents side by side in one web page, a frame each, which the trackpad
/// swipes between as on the web: a horizontal scroll container that snaps to
/// whole pages (CSS Scroll Snap, scroll-snap-type), WebKit's own scrolling.
/// A sideways swipe over a document, which doesn't scroll sideways, goes on
/// to the container; up and down scroll the document. Each document is set
/// as a book (DocumentBook), and is loaded only as it comes
/// near (loading="lazy"). Each frame is as wide as the pane, also in a pane
/// narrower than a frame's own 300 pixels (min-width), which a flex item
/// doesn't otherwise shrink below.
/// The page stays below the toolbar. A web view under a toolbar keeps its
/// page's start below it, and WebKit draws a band in the page's color over
/// what scrolls in the page itself, not over a frame's own scrolling: a
/// document's text would pass under the toolbar's buttons (tried on macOS 27).
private struct DocumentPagerView: View {
    struct File: Hashable {
        let id: String
        let title: String
        let url: URL
        let modified: Date?
    }

    let files: [File]
    /// The document shown: followed when it changes, and set as pages are swiped.
    @Binding var page: String?
    /// The paragraph to show it at (its data-ir), as it is chosen.
    let paragraph: String?

    @State private var pager: Pager?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            if let pager { WebView(pager.webPage) } else { Color.clear }
        }
        .onAppear {
            if pager == nil { pager = Pager() }
            update()
        }
        .onChange(of: files) { update() }
        .onChange(of: page) { update() }
        .onChange(of: paragraph) { update() }
    }

    private func update() {
        guard let pager else { return }
        pager.links.openURL = openURL
        pager.onPage = { page = $0 }
        let moved = pager.page != page || pager.paragraph != paragraph
        (pager.page, pager.paragraph) = (page, paragraph)
        if pager.files != files {
            pager.load(files)
        } else if moved {
            pager.show(scrolling: true)
        }
    }

    /// The strip of frames, on the book's paper.
    private static func html(_ files: [File]) -> String {
        let frames = files.map { file in
            """
            <iframe src="\(escaped(file.url.lastPathComponent))" data-id="\(escaped(file.id))" \
            title="\(escaped(file.title))" loading="lazy"></iframe>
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

    @MainActor
    final class Pager {
        let links = DocumentBook.Links()
        let webPage: WebPage
        var files: [File] = []
        /// The document shown, or to show once the page has loaded.
        var page: String?
        var paragraph: String?
        var onPage: (String) -> Void = { _ in }
        private let messages = Messages()

        init() {
            let configuration = DocumentBook.configuration()
            let controller = configuration.userContentController
            // The book's paper, and then the book, in the documents' frames only. A frame also
            // tells the strip of the wheel events it gets (irFollowing).
            controller.addUserScript(WKUserScript(
                source: """
                    if (window !== top) {
                    \(DocumentBook.paperScript)
                    addEventListener("wheel", () => top.postMessage("ir-swipe", "*"), { passive: true });
                    }
                    """,
                injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
            // Each frame is shown once its document has loaded, and until then the strip's paper
            // shows through: a frame waiting for its document holds an empty one, which declares
            // no color scheme, and is drawn on an opaque white canvas in Dark Mode (CSS Color
            // Adjustment, "Effects of the Used Color Scheme"). Until then the frame isn't drawn
            // (opacity), but is there to scroll: a frame hidden with visibility, and made visible
            // while it is in view, takes no scrolling from WebKit until the strip has moved to
            // another page (measured on macOS 27). Listened for from the start, as a
            // frame's load event doesn't bubble and can come before the strip's document ends.
            // The strip scrolls for the app too, to the title chosen in the list (show), and
            // that scroll isn't the person's: irFollowing is the document it is on its way to,
            // and until it rests there, where it rests isn't reported. A swipe on the way takes
            // over. A swipe over a document sends its wheel events to the document's frame, not
            // the strip, so each frame tells the strip of them (postMessage, above).
            // A frame is shown at the paragraph asked for last (irAtParagraph), at once if its document has
            // loaded, else as it does, before the frame is drawn.
            controller.addUserScript(WKUserScript(
                source: DocumentBook.paragraphScript + """
                    const irAtParagraph = frame => {
                        if (frame.dataset.paragraph && frame.classList.contains("ir-loaded")) {
                            irShowParagraph(frame.contentWindow, frame.dataset.paragraph);
                        }
                    };
                    let irFollowing = null;
                    const irSwipe = () => { irFollowing = null; };
                    document.addEventListener("wheel", irSwipe, { passive: true });
                    addEventListener("message", event => { if (event.data === "ir-swipe") { irSwipe(); } });
                    document.addEventListener("load", event => {
                        if (event.target.parentElement?.id === "ir-pager") {
                            event.target.classList.add("ir-loaded");
                            irAtParagraph(event.target);
                        }
                    }, true);
                    """,
                injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
            controller.addUserScript(WKUserScript(
                source: """
                    if (window !== top) {
                    \(DocumentBook.bookScript)
                    }
                    """,
                injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient))
            // The document the strip rests on, unless the app sent it there.
            controller.addUserScript(WKUserScript(
                source: """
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
                    """,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            webPage = WebPage(configuration: configuration, navigationDecider: links)
            controller.add(messages, contentWorld: .defaultClient, name: "pager")
            messages.pager = self
        }

        /// Loads the strip, and shows the document at once once it has loaded.
        func load(_ files: [File]) {
            self.files = files
            // A strip that didn't load has no document to show.
            Task {
                do {
                    for try await _ in webPage.load(html: DocumentPagerView.html(files), baseURL: MediaSchemeHandler.baseURL) {}
                    show()
                } catch {}
            }
        }

        /// Shows the document: scrolling there, so the pages are seen going by,
        /// when a row of another document is chosen in the list; at once when the pages load.
        func show(scrolling: Bool = false) {
            guard let page else { return }
            Task {
                _ = try? await webPage.callJavaScript(
                    """
                    const pager = document.getElementById("ir-pager");
                    const frame = [...(pager?.children ?? [])].find(frame => frame.dataset.id === id);
                    if (frame) {
                        irFollowing = Math.abs(pager.scrollLeft - frame.offsetLeft) < 1 ? null : id;
                        pager.scrollTo({ left: frame.offsetLeft, behavior: scrolling ? "smooth" : "instant" });
                        frame.dataset.paragraph = paragraph;
                        irAtParagraph(frame);
                    }
                    """,
                    arguments: ["id": page, "paragraph": paragraph ?? "", "scrolling": scrolling], contentWorld: .defaultClient)
            }
        }

        /// The document the strip rests on, unless the app sent it there.
        private func rested(on id: String) {
            guard id != page else { return }
            page = id
            onPage(id)
        }

        /// The strip's messages; it holds the pager weakly, as the page's user content controller keeps it.
        private final class Messages: NSObject, WKScriptMessageHandler {
            weak var pager: Pager?

            func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
                guard let id = message.body as? String else { return }
                MainActor.assumeIsolated { pager?.rested(on: id) }
            }
        }
    }
}
