import AnkiCore
import Foundation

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
