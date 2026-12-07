import AnkiCore
import SwiftUI
import WebKit

/// File ▸ Open Document ▸ Original, Current and PDF: a copy of a document in
/// a window of its own, drawn by WebKit, as Preview and Books show a document
/// in a window of its own: an auxiliary window (Human Interface Guidelines,
/// Windows). Each copy of each document has one, as each document has a
/// Statistics window: choosing the item again brings it to the front.
/// Original and Current are set as a book, as the browser's right pane sets
/// them (DocumentPageView), with the document's table of contents in a
/// sidebar, as Preview has a PDF's (View ▸ Table of Contents) and Pages a
/// document's: choosing a heading shows it. The PDF is drawn as WebKit draws
/// one, and has no sidebar: its outline isn't the app's to read. The window
/// is named for the document, with the copy under it, as Mail puts a
/// mailbox's count under its name. Coming back to the window reads the file
/// again, as studying edits the current copy and Get Info can replace the PDF.
struct DocumentWindow: View {
    /// What the window shows; restored with the window at launch.
    struct Content: Codable, Hashable {
        let title: String
        let copy: Copy
        let file: URL
    }

    /// The copies File ▸ Open Document opens.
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

    static let windowID = "document"

    let content: Content
    @State private var modified: Date?
    @State private var exists: Bool
    @State private var book: DocumentPageView.Book?
    @State private var heading: DocumentPageView.Book.Heading.ID?
    @Environment(\.appearsActive) private var appearsActive

    init(content: Content) {
        self.content = content
        _modified = State(initialValue: DocumentPageView.modified(content.file))
        _exists = State(initialValue: FileManager.default.fileExists(atPath: content.file.path))
    }

    var body: some View {
        ZStack {
            if !exists {
                ContentUnavailableView(
                    content.copy == .pdf ? "No PDF" : "No Document", systemImage: "text.document",
                    description: Text("“\(content.title)” no longer has this file."))
            } else if content.copy == .pdf {
                PDFPageView(file: content.file, modified: modified)
            } else if let book {
                NavigationSplitView {
                    // Collapsed below its top level, as Preview's is.
                    List(book.contents, children: \.children, selection: $heading) { heading in
                        Text(heading.title)
                    }
                    .navigationSplitViewColumnWidth(min: 160, ideal: 220, max: 360)
                } detail: {
                    DocumentPageView(file: content.file, modified: modified, shared: book)
                }
                .onChange(of: heading) { if let heading { book.go(to: heading) } }
            }
        }
        .onAppear { if book == nil, content.copy != .pdf { book = DocumentPageView.Book() } }
        .navigationTitle(content.title)
        .navigationSubtitle(content.copy.title)
        .onChange(of: appearsActive) {
            exists = FileManager.default.fileExists(atPath: content.file.path)
            modified = DocumentPageView.modified(content.file)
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

extension OpenWindowAction {
    /// File ▸ Open Document: the copy's window, which opens or comes to the front.
    func document(_ content: DocumentWindow.Content) {
        self(id: DocumentWindow.windowID, value: content)
    }
}

/// A PDF, drawn by WebKit; a link to a web page in it opens in the web
/// browser, as a document's do (DocumentBook.Links).
private struct PDFPageView: View {
    let file: URL
    let modified: Date?

    @State private var links = DocumentBook.Links()
    @State private var webPage: WebPage?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            if let webPage { WebView(webPage) } else { Color.clear }
        }
        .task(id: modified) {
            links.openURL = openURL
            let page = webPage ?? WebPage(configuration: DocumentBook.configuration(), navigationDecider: links)
            page.load(URLRequest(url: file))
            webPage = page
        }
    }
}
