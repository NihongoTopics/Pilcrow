import AnkiCore
import CGtk
import Foundation

/// File ▸ Open Document ▸ Original, Current and PDF: a copy of a document in a window of its own,
/// drawn by WebKitGTK. Each copy of each document has one window: choosing it again brings it to the front.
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
/// (choosing one shows it); the PDF as WebKitGTK draws one. The window is named for the document,
/// with the copy under it. Coming back to the window reads the file again, as studying edits the
/// current copy and Get Info can replace the PDF.
@MainActor
enum DocumentWindowController {
    private static var windows: [DocumentWindow.Content: DocumentWindowView] = [:]

    static func start() {}

    static func show(_ content: DocumentWindow.Content) {
        if let shown = windows[content] {
            gtk_window_present(pl_window(shown.window))
            return
        }
        let view = DocumentWindowView(content) { windows[content] = nil }
        windows[content] = view
        gtk_window_present(pl_window(view.window))
    }
}

@MainActor
final class DocumentWindowView {
    let window: UnsafeMutablePointer<GtkWidget>
    private let content: DocumentWindow.Content
    private let stack: Widget
    private let missing: Widget
    private var book: DocumentBook.Book?
    private var pdf: WebView?
    private var pdfModified: Date?
    private let headings: Widget?
    private var rows: [Int] = []

    init(_ content: DocumentWindow.Content, closed: @escaping () -> Void) {
        self.content = content
        window = gtk_application_window_new(App.shared.application)
        gtk_window_set_default_size(pl_window(window), 900, 760)
        gtk_application_window_set_show_menubar(pl_appwindow(window), 1)
        let header = gtk_header_bar_new()!
        gtk_header_bar_set_title_widget(pl_headerbar(header), adw_window_title_new(content.title, content.copy.title))
        gtk_window_set_titlebar(pl_window(window), header)
        gtk_window_set_title(pl_window(window), "\(content.title) – \(content.copy.title)")

        stack = gtk_stack_new()
        missing = Gtk.statusPage(
            content.copy == .pdf ? "No PDF" : "No Document", icon: "x-office-document-symbolic",
            description: "“\(content.title)” no longer has this file.")
        gtk_stack_add_named(pl_stack(stack), missing, "missing")
        if content.copy == .pdf {
            let web = WebView()
            DocumentBook.links(web) { content.file }
            pdf = web
            headings = nil
            gtk_stack_add_named(pl_stack(stack), web.widget, "page")
        } else {
            let book = DocumentBook.Book()
            self.book = book
            let list = gtk_list_box_new()!
            gtk_widget_add_css_class(list, "navigation-sidebar")
            headings = list
            let paned = gtk_paned_new(GTK_ORIENTATION_HORIZONTAL)!
            let side = Gtk.scrolled(list)
            gtk_widget_set_size_request(side, 160, -1)
            gtk_paned_set_start_child(pl_paned(paned), side)
            gtk_paned_set_end_child(pl_paned(paned), book.web.widget)
            gtk_paned_set_position(pl_paned(paned), 220)
            gtk_paned_set_shrink_start_child(pl_paned(paned), 0)
            gtk_stack_add_named(pl_stack(stack), paned, "page")
        }
        gtk_window_set_child(pl_window(window), stack)

        book?.onContents = { [weak self] in self?.fill($0) }
        if let headings {
            onSignal(headings, "row-activated") { [weak self] row in
                guard let self, let row else { return }
                let index = Int(gtk_list_box_row_get_index(pl_listboxrow(row.raw)))
                if self.rows.indices.contains(index) { self.book?.go(to: self.rows[index]) }
            }
        }
        onSignal(window, "notify::is-active") { [weak self] _ in
            guard let self, gtk_window_is_active(pl_window(self.window)) != 0 else { return }
            Focus.shared.window = .other
            self.refresh()
        }
        onSignalBool(window, "close-request") { () -> Bool in
            closed()
            return false
        }
        refresh()
    }

    /// Reads the file again if it changed, or shows that it is gone.
    private func refresh() {
        guard FileManager.default.fileExists(atPath: content.file.path) else {
            gtk_stack_set_visible_child_name(pl_stack(stack), "missing")
            return
        }
        gtk_stack_set_visible_child_name(pl_stack(stack), "page")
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
        while let row = gtk_widget_get_first_child(headings) { gtk_list_box_remove(pl_listbox(headings), row) }
        rows = []
        func add(_ items: [DocumentBook.Book.Heading], depth: Int32) {
            for heading in items {
                let label = Gtk.label(heading.title, xalign: 0)
                gtk_label_set_ellipsize(pl_label(label), PANGO_ELLIPSIZE_END)
                gtk_widget_set_margin_start(label, 6 + depth * 16)
                gtk_widget_set_tooltip_text(label, heading.title)
                gtk_list_box_append(pl_listbox(headings), label)
                rows.append(heading.id)
                if let children = heading.children { add(children, depth: depth + 1) }
            }
        }
        add(contents, depth: 0)
    }
}
