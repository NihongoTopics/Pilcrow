import AnkiCore
import Foundation

/// File ▸ Open Document ▸ Original, Current and PDF: a copy of a document in a window of its own,
/// drawn by WebView2. Each copy of each document has one window: choosing it again brings it to the front.
enum DocumentWindow {
    struct Content: Codable, Hashable {
        let title: String
        let copy: Copy
        let file: URL
    }

    enum Copy: String, Codable {
        case original, current, pdf

        var title: String {
            switch self {
            case .original: "Original"
            case .current: "Current"
            case .pdf: "PDF"
            }
        }

        /// The document's file this copy is, in the media folder.
        func file(of docID: String, in media: IRMediaFolder) -> URL {
            self == .pdf ? media.url(of: .pdf, docID) : media.documentURL(docID, original: self == .original)
        }
    }
}

extension DocumentWindow.Content {
    /// A copy of one of the collection's documents.
    @MainActor
    init(_ docID: String, _ copy: DocumentWindow.Copy, title: String) {
        self.init(title: title, copy: copy, file: copy.file(of: docID, in: CollectionModel.media))
    }
}

/// The windows of File ▸ Open Document, one for each copy of each document (the Mac app's
/// DocumentWindow): Original and Current set as a book, with the document's headings in a sidebar
/// (choosing one shows it); the PDF as WebView2 draws one. The window is named for the document,
/// with the copy after it. Coming back to the window reads the file again, as studying edits the
/// current copy and Get Info can replace the PDF.
@MainActor
enum DocumentWindowController {
    private static var windows: [DocumentWindow.Content: DocumentWindowView] = [:]

    static func start() {}

    static func show(_ content: DocumentWindow.Content) {
        if let shown = windows[content] {
            shown.window.present()
            return
        }
        let view = DocumentWindowView(content) { windows[content] = nil }
        windows[content] = view
        view.window.present()
    }
}

/// The headings of a document, those under the top level indented; choosing one calls `choose` with its index.
@MainActor
private final class HeadingsPane {
    let web = WebView()
    var choose: (Int) -> Void = { _ in }
    private var loaded = false
    private var pending: String?

    init() {
        web.addMessageHandler("headings") { [weak self] in if let index = Int($0) { self?.choose(index) } }
        web.decideNavigation = { [weak self] url, _ in url.scheme == "about" && self?.web.loaded == false }
        web.load(html: """
            <!doctype html><meta charset="utf-8"><style>
            :root { color-scheme: light dark; --accent: var(--pl-accent, #0078d4); }
            html, body { margin: 0; height: 100%; background: color-mix(in srgb, CanvasText 4%, Canvas); color: CanvasText;
              font: 14px "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif; user-select: none; cursor: default; }
            #list { padding: 6px; box-sizing: border-box; height: 100%; overflow-y: auto; }
            div.row { height: 30px; line-height: 30px; padding-right: 10px; border-radius: 6px; white-space: nowrap;
              overflow: hidden; text-overflow: ellipsis; }
            div.row:hover { background: color-mix(in srgb, CanvasText 8%, transparent); }
            div.row:active { background: var(--accent); color: var(--pl-accent-fg, #fff); }
            </style><div id="list"></div>
            <script>
            function setHeadings(items) {
              const list = document.getElementById("list");
              list.textContent = "";
              items.forEach((h, i) => {
                const row = document.createElement("div");
                row.className = "row"; row.textContent = h.title; row.title = h.title;
                row.style.paddingLeft = (10 + h.depth * 16) + "px";
                row.addEventListener("click", () => window.webkit.messageHandlers.headings.postMessage(String(i)));
                list.append(row);
              });
            }
            </script>
            """, baseURL: nil)
        Task { [weak self] in
            try? await self?.web.waitForLoad()
            guard let self else { return }
            loaded = true
            if let pending { web.run(pending) }
        }
    }

    func show(_ items: [(title: String, depth: Int)]) {
        let values = items.map { ["title": $0.title, "depth": $0.depth] as [String: Any] }
        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return }
        let script = "setHeadings(\(String(decoding: data, as: UTF8.self)));"
        if loaded { web.run(script) } else { pending = script }
    }
}

@MainActor
final class DocumentWindowView {
    let window: NativeWindow
    private let content: DocumentWindow.Content
    private let stack = StackPane()
    private var book: DocumentBook.Book?
    private var pdf: WebView?
    private var pdfModified: Date?
    private let headings: HeadingsPane?
    private var rows: [Int] = []

    init(_ content: DocumentWindow.Content, closed: @escaping () -> Void) {
        self.content = content
        window = NativeWindow(title: "\(content.title) – \(content.copy.title)", width: 900, height: 760)
        let missing = StatusPage()
        missing.show(content.copy == .pdf ? "No PDF" : "No Document", description: "“\(content.title)” no longer has this file.",
                     icon: "\u{E8A5}")
        stack.add(missing.widget, name: "missing")
        if content.copy == .pdf {
            let web = WebView()
            DocumentBook.links(web) { content.file }
            pdf = web
            headings = nil
            stack.add(web.widget, name: "page")
        } else {
            let book = DocumentBook.Book()
            self.book = book
            let list = HeadingsPane()
            headings = list
            list.web.widget.minimumSize = (160, 0)
            stack.add(SplitPane(.horizontal, list.web.widget, book.web.widget, position: 220, shrinkFirst: false, shrinkSecond: true),
                      name: "page")
        }
        stack.visible = "missing"
        window.content = stack

        book?.onContents = { [weak self] in self?.fill($0) }
        headings?.choose = { [weak self] index in
            guard let self, self.rows.indices.contains(index) else { return }
            self.book?.go(to: self.rows[index])
        }
        window.onActiveChanged = { [weak self] active in
            guard let self, active else { return }
            Focus.shared.window = .other
            self.refresh()
        }
        window.onCloseRequest = {
            closed()
            return true
        }
        refresh()
    }

    /// Reads the file again if it changed, or shows that it is gone.
    private func refresh() {
        guard FileManager.default.fileExists(atPath: content.file.path) else {
            stack.visible = "missing"
            return
        }
        stack.visible = "page"
        if let book { book.show(content.file) }
        if let pdf {
            let modified = DocumentBook.Book.modified(content.file)
            if pdfModified != modified || !pdf.loaded {
                pdfModified = modified
                pdf.load(url: content.file)
            }
        }
    }

    /// The sidebar: the document's headings, those under the top level indented.
    private func fill(_ contents: [DocumentBook.Book.Heading]) {
        guard let headings else { return }
        rows = []
        var items: [(title: String, depth: Int)] = []
        func add(_ list: [DocumentBook.Book.Heading], depth: Int) {
            for heading in list {
                items.append((heading.title, depth))
                rows.append(heading.id)
                if let children = heading.children { add(children, depth: depth + 1) }
            }
        }
        add(contents, depth: 0)
        headings.show(items)
    }
}
