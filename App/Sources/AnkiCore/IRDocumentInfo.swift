import Foundation

/// What Get Info sets for a document besides its source URL, as Music's Get
/// Info sets a song's title, artist, year and genre: a title in place of the
/// one the original has, its authors, its date, its subject, its
/// classification and its type (a research paper, a blog post, an interview), one of
/// each at most but the authors; and comments, any text pasted or typed, as Music's Get
/// Info has a song's Comments. A subject and a
/// classification work alike, as two genres would; they are two because the person
/// thinks of them as two.
/// Like the dossiers, it is kept in a file beside the documents,
/// `_ir2_info.json`, one for every document, so a subject, classification or
/// type can be renamed or gathered without rewriting document files, and no
/// document file or note is touched. The source URL stays in the document
/// (`<!-- ir:source URL -->`), where the add-on's Add/Edit Source keeps it.
public struct IRDocumentInfo: Codable, Sendable, Hashable {
    /// The title shown in place of the original's; nil keeps the original's.
    public var title: String?
    /// The authors as they were typed or imported, in one line: "Zoë Belk, Heather Newell" (authors).
    public var author: String?
    /// A day, "2026-10-13", or only a year, "2026" (isDate).
    public var date: String?
    public var subject: String?
    public var classification: String?
    public var type: String?
    /// Text as it was pasted or typed, line breaks and all: a reference in
    /// any style, or a BibTeX entry.
    public var comments: String?

    public init(
        title: String? = nil, author: String? = nil, date: String? = nil, subject: String? = nil,
        classification: String? = nil, type: String? = nil, comments: String? = nil
    ) {
        self.title = title
        self.author = author
        self.date = date
        self.subject = subject
        self.classification = classification
        self.type = type
        self.comments = comments
    }

    /// Whether `text` is a date as Get Info keeps one: a day that exists,
    /// year, month and day as ISO 8601 writes them ("2026-10-13"), or a year
    /// alone ("2026").
    public static func isDate(_ text: String) -> Bool {
        if text.wholeMatch(of: /\d{4}/) != nil { return true }
        guard let match = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})/),
            let year = Int(match.1), let month = Int(match.2), let day = Int(match.3)
        else { return false }
        let components = DateComponents(year: year, month: month, day: day)
        return components.isValidDate(in: Calendar(identifier: .gregorian))
    }

    /// The authors: the names in `author`, which commas part, as a token field
    /// parts what is typed in it (Human Interface Guidelines, Token fields:
    /// "text people enter turns into a token whenever they type a comma") and
    /// as Finder's Get Info lists a file's Authors; each once, in the order written.
    public var authors: [String] { Self.authors(in: author ?? "") }

    /// The names in a line of authors.
    public static func authors(in line: String) -> [String] {
        var seen = Set<String>()
        return line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// The fields of Get Info that gather documents: the documents that share an
/// author, a subject, a classification, the website of their source or a type
/// are a list in the browser, with statistics of its own, as Music's songs are
/// listed by artist and by genre (IRDocument.values(of:)).
/// In the one order Pilcrow gives them everywhere: the sidebar's sections, Settings ▸ Sidebar, the
/// View menu, Get Info and the columns (the user, 2026-12-04). Who wrote a document, what it is about,
/// the field it belongs to, where it came from and what form it takes: from what tells most about a
/// document to what tells least, as menus list the most used first (Human Interface Guidelines, Menus).
public enum IRInfoField: String, Codable, CaseIterable, Sendable {
    case author, subject, classification, website, type
}

extension IRStore {
    /// The file the documents' info is kept in.
    static let documentInfoFile = "_ir2_info.json"

    /// Each document's info, by its ID; documents whose info was never set
    /// aren't in it.
    public func documentInfo() throws -> [String: IRDocumentInfo] {
        try media.json(Self.documentInfoFile) ?? [:]
    }

    /// Sets one document's info, leaving the others' as they are. Info with
    /// nothing in it is kept too, so what was cleared isn't read from the
    /// document's byline again (byline).
    public func setInfo(_ info: IRDocumentInfo, of docID: String) throws {
        var all = try documentInfo()
        all[docID] = info
        try save(all)
    }

    func save(_ info: [String: IRDocumentInfo]) throws {
        try media.writeJSON(Self.documentInfoFile, info)
    }

    /// A document's info as Get Info starts with it: its own, or for one whose info was never set, the
    /// author and date of its byline, as documents imported before import set them have only that line.
    public func info(of document: IRDocument) -> IRDocumentInfo {
        if let info = document.info { return info }
        let byline = byline(document.id)
        return IRDocumentInfo(author: byline?.author, date: byline?.date)
    }

    /// The author and date of the line import puts under the title of a web
    /// page's article: Readability's byline and the page's date, "Felix
    /// Rieseberg, 2026-10-13", either of them alone, in a `<div>` right after
    /// the `<h1>` at the start of the original. A line that ends in a comma
    /// and a date is the byline and that date, a line that is only a date is
    /// the date, and any other line is the byline. Nil where the original
    /// starts otherwise (plain text and Markdown, documents imported before
    /// import wrote the line, or a page with neither).
    public func byline(_ docID: String) -> (author: String?, date: String?)? {
        guard let html = try? String(contentsOf: media.documentURL(docID, original: true), encoding: .utf8),
            let match = html.prefixMatch(
                of: /(?:\s*<!-- ir:source .*? -->\n?)?\s*<h1>.*?<\/h1>\s*<div>(.*?)<\/div>/.dotMatchesNewlines())
        else { return nil }
        let line = Self.plainText(String(match.1))
        guard !line.isEmpty else { return nil }
        if Self.isImportDate(line) { return (nil, line) }
        if let comma = line.range(of: ", ", options: .backwards), Self.isImportDate(String(line[comma.upperBound...])) {
            let author = String(line[..<comma.lowerBound])
            return (author.isEmpty ? nil : author, String(line[comma.upperBound...]))
        }
        return (line, nil)
    }

    /// The date import writes: always a day, year, month and day.
    private static func isImportDate(_ text: String) -> Bool {
        text.count == 10 && IRDocumentInfo.isDate(text)
    }
}
