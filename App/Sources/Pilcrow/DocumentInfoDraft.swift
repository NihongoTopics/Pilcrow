import AnkiCore
import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// A document's title, authors, date, subject, classification, source URL,
/// type, comments, PDF and citation as Get Info edits them, in the browser and
/// the study window; the authors are in one line, with commas between them
/// (IRDocumentInfo.authors), and the date is a day ("2026-10-13"), a year
/// alone ("2026") or empty.
struct DocumentInfoDraft: Identifiable {
    let id: String
    /// The original's title, which a title left as it is, or emptied, shows again.
    let importedTitle: String
    var title: String
    var author: String
    var date: String
    var subject: String
    var classification: String
    var source: String
    var type: String
    var comments: String
    /// Its PDF and its citation as the sheet leaves them, saved with the rest.
    var pdf: Attached
    var citation: Attached
    /// The citation's key, read from its file: how Get Info shows the citation.
    var citationKey: String?
    /// The fields the citation chosen filled in, with the value each had and the citation's.
    private var filled: [Filled: (before: String, citation: String)] = [:]

    /// A file of the document's: the one it has, a file chosen to add, or none.
    enum Attached: Equatable {
        case kept, chosen(URL), absent

        /// The file the sheet shows: the document's copy, or the file chosen.
        @MainActor
        func file(_ attachment: IRAttachment, of docID: String) -> URL? {
            switch self {
            case .kept: CollectionModel.media.url(of: attachment, docID)
            case .chosen(let file): file
            case .absent: nil
            }
        }
    }

    /// A field a citation fills in, named in the checklist by its label in Get Info.
    enum Filled: CaseIterable {
        case title, authors, date, type

        var label: LocalizedStringKey {
            switch self {
            case .title: "Title"
            case .authors: "Authors"
            case .date: "Date Published"
            case .type: "Type"
            }
        }

        var field: WritableKeyPath<DocumentInfoDraft, String> {
            switch self {
            case .title: \.title
            case .authors: \.author
            case .date: \.date
            case .type: \.type
            }
        }
    }

    /// The citation chosen, `citation` read from `file`, to be added: each of
    /// Title, Authors and Date Published it gives, and Type, `type`, the name
    /// Settings ▸ Citations gives its entry type, goes in its field where it
    /// differs from what the field has. What a citation chosen before filled
    /// in goes back first.
    mutating func choose(citation file: URL, _ citation: IRCitation, type: String?) {
        unfill()
        self.citation = .chosen(file)
        citationKey = citation.key
        let values: [Filled: String?] = [
            .title: citation.title, .authors: citation.authors.joined(separator: ", "), .date: citation.date, .type: type,
        ]
        for field in Filled.allCases {
            guard let value = values[field] ?? nil, !value.isEmpty else { continue }
            let before = self[keyPath: field.field]
            guard value != (field == .title ? shownTitle : before.trimmed) else { continue }
            filled[field] = (before, value)
            self[keyPath: field.field] = value
        }
    }

    /// Takes the citation away; what a citation chosen in the sheet filled in goes back.
    mutating func removeCitation() {
        unfill()
        citation = .absent
        citationKey = nil
    }

    private mutating func unfill() {
        for field in checklist where uses(field) { use(field, false) }
        filled = [:]
    }

    /// The fields the citation chosen filled in, in Get Info's order, for
    /// the checklist under it: those that have its value, or the one they
    /// had; a field edited since is the person's own.
    var checklist: [Filled] {
        Filled.allCases.filter { field in
            filled[field].map { [$0.before, $0.citation].contains(self[keyPath: field.field]) } ?? false
        }
    }

    /// Whether a field has the citation's value: its checkbox, ticked.
    func uses(_ field: Filled) -> Bool { filled[field].map { self[keyPath: field.field] == $0.citation } ?? false }

    /// Gives a field the citation's value, or the one it had.
    mutating func use(_ field: Filled, _ uses: Bool) {
        guard let values = filled[field] else { return }
        self[keyPath: field.field] = uses ? values.citation : values.before
    }

    var dateIsValid: Bool { date.trimmed.isEmpty || IRDocumentInfo.isDate(date.trimmed) }

    /// The title as the sheet has it, or the original's while it is empty, as saving it would show.
    var shownTitle: String { title.trimmed.isEmpty ? importedTitle : title.trimmed }

    /// The document's info as Get Info shows it (IRStore.info(of:)).
    static func read(_ document: IRDocument, from store: IRStore) async -> DocumentInfoDraft {
        let hasCitation = document.attachments.contains(.citation)
        let (source, info, citationKey) = await inBackground {
            (store.source(document.id), store.info(of: document),
             hasCitation ? (try? IRCitation(contentsOf: store.media.url(of: .citation, document.id)))?.key : nil)
        }
        return DocumentInfoDraft(
            id: document.id, importedTitle: document.importedTitle, title: document.title,
            author: info.author ?? "", date: info.date ?? "",
            subject: info.subject ?? "", classification: info.classification ?? "",
            source: source, type: info.type ?? "", comments: info.comments ?? "",
            pdf: document.attachments.contains(.pdf) ? .kept : .absent,
            citation: hasCitation ? .kept : .absent, citationKey: citationKey)
    }

    /// Saves what Get Info has: an empty field clears what it is for, and a
    /// title that is empty or the original's own shows the original's again.
    /// The source URL is written at the start of the document. A PDF or
    /// citation chosen is added, in place of the one it had; one removed goes
    /// into Anki's media trash (IRStore.remove).
    func save(to store: IRStore) async throws {
        let nonEmpty = { (text: String) in text.trimmed.isEmpty ? nil : text.trimmed }
        let newTitle = nonEmpty(title)
        let info = IRDocumentInfo(
            title: newTitle == importedTitle ? nil : newTitle, author: nonEmpty(author), date: nonEmpty(date),
            subject: nonEmpty(subject), classification: nonEmpty(classification), type: nonEmpty(type),
            comments: nonEmpty(comments))
        let draft = self
        try await inBackground {
            try store.setInfo(info, of: draft.id)
            try store.setSource(draft.id, draft.source)
            for (attachment, attached) in [(IRAttachment.pdf, draft.pdf), (.citation, draft.citation)] {
                switch attached {
                case .kept: break
                case .chosen(let file): try store.set(attachment, draft.id, from: file)
                case .absent: try store.remove(attachment, draft.id)
                }
            }
        }
    }
}

/// The values the documents have for each field of Get Info that gathers
/// them (IRInfoField), each once, in alphabetical order, as Music lists its
/// artists and genres: the browser's Authors, Subjects, Classifications, Websites
/// and Types, and what Get Info suggests as one is typed.
struct InfoValues {
    private var values: [IRInfoField: [String]] = [:]

    init(_ documents: [IRDocument] = []) {
        for field in IRInfoField.allCases {
            values[field] = Set(documents.flatMap { $0.values(of: field) })
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    subscript(field: IRInfoField) -> [String] { values[field] ?? [] }
}
