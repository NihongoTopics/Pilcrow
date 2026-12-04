import AnkiCore
import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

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
            case .kept: IRStore.url(of: attachment, docID, in: CollectionModel.mediaFolder)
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
             hasCitation ? (try? IRCitation(contentsOf: store.url(of: .citation, document.id)))?.key : nil)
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

/// Get Info: a document's title, authors, date, subject, classification, source
/// URL, type, comments, PDF and citation, in the fields' order (IRInfoField), as Music's Get Info has a song's title,
/// artist, year, genre and comments. The authors are typed in one line with commas
/// between them, as addresses are in Mail's To field, and as Finder's Get Info
/// lists a file's Authors; Mail's field is a token field, which SwiftUI doesn't
/// have on the Mac, so the names stay text. As a name is typed the field
/// suggests the documents' authors that have it in them
/// (textInputSuggestions(_:)), as Mail suggests addresses. The date is a day or
/// a year alone, written as ISO 8601
/// writes them, as import writes it. The subject is typed, or chosen
/// from the subjects the documents have, which the field suggests as
/// it is edited, as Music's Genre field is a combo
/// box; so are the classification and the type. The comments are
/// any text, pasted or typed, in a field that grows with its lines (a
/// TextField on the vertical axis). Save keeps what is typed; Cancel changes
/// nothing. In the browser, for a document there; in the study window, for
/// the card's document.
struct DocumentInfoSheet: View {
    @State var draft: DocumentInfoDraft
    let suggestions: InfoValues
    let cancel: () -> Void
    let save: (DocumentInfoDraft) -> Void
    @State private var choosingPDF = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            TextField("Title", text: $draft.title)
            TextField("Authors", text: $draft.author)
                .suggesting(suggestions[.author], for: draft.author, severalNames: true)
            TextField("Date Published", text: $draft.date, prompt: Text("YYYY-MM-DD or YYYY"))
            TextField("Subject", text: $draft.subject)
                .suggesting(suggestions[.subject], for: draft.subject)
            TextField("Classification", text: $draft.classification)
                .suggesting(suggestions[.classification], for: draft.classification)
            TextField("Source", text: $draft.source, prompt: Text("https://…"))
            TextField("Type", text: $draft.type)
                .suggesting(suggestions[.type], for: draft.type)
            TextField("Comments", text: $draft.comments, axis: .vertical)
                .lineLimit(3...12)
            // The document's PDF, kept, added or removed when the sheet is saved, as the fields are:
            // the file itself, which Open opens in a window of its own (DocumentWindow), as File ▸ Open
            // Document ▸ PDF does, or Add PDF… to choose one.
            LabeledContent("PDF") {
                if let file = draft.pdf.file(.pdf, of: draft.id) {
                    let open = { openWindow.document(.init(title: draft.shownTitle, copy: .pdf, file: file)) }
                    VStack(alignment: .leading) {
                        PDFFileLabel(file: file, open: open)
                            .draggable(AttachmentFile(file: file, name: draft.shownTitle, attachment: .pdf))
                        HStack {
                            Button("Open", action: open)
                            Button("Remove") { draft.pdf = .absent }
                        }
                    }
                } else {
                    Button("Add PDF…") { choosingPDF = true }
                }
            }
            .fileImporter(isPresented: $choosingPDF, allowedContentTypes: [.pdf]) { result in
                if case .success(let file) = result { draft.pdf = .chosen(file) }
            }
            .fileDialogMessage("Choose a PDF for the document")
            // Named for the task, as Notes' Attach File… panel says Attach (Human Interface
            // Guidelines, File management: an open panel's button can reflect the task).
            .fileDialogConfirmationLabel("Add")
            LabeledContent("Citation") {
                CitationRow(draft: $draft)
            }
        }
        .frame(minWidth: 420)
        .padding(20)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: cancel)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(draft) }
                    .disabled(!draft.dateIsValid)
            }
        }
    }
}

/// A PDF as Get Info shows it: its first page as Finder draws its icon, and
/// its pages and size. Double-clicking it opens it, as in Finder; it can be
/// dragged out, named for the document (AttachmentFile). No name:
/// the PDF is the document's, and the file it was added from is elsewhere.
private struct PDFFileLabel: View {
    let file: URL
    let open: () -> Void
    @State private var details: Details?

    var body: some View {
        Label {
            Text(details?.description ?? "")
        } icon: {
            FileIcon(file: file)
        }
        .onTapGesture(count: 2, perform: open)
        .task(id: file) { details = await Details(file) }
    }

    /// What is read from the file: its pages, its size.
    struct Details {
        var pages: Int?
        var bytes: Int?

        init(_ file: URL) async {
            (pages, bytes) = await inBackground {
                (CGPDFDocument(file as CFURL)?.numberOfPages,
                 try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            }
        }

        /// "356 pages, 18 MB", as Finder writes a size.
        var description: String {
            [pages.map { plural($0, "page") }, bytes.map { $0.formatted(.byteCount(style: .file)) }]
                .compactMap(\.self).joined(separator: ", ")
        }
    }
}

/// A file's icon as Finder draws it, for Get Info's PDF and Citation rows:
/// its thumbnail, a PDF's first page, or else the icon its type shares, as
/// for a .bibtex file, which no thumbnail extension draws.
private struct FileIcon: View {
    let file: URL
    @State private var icon: CGImage?
    @Environment(\.displayScale) private var displayScale

    private static let size = CGSize(width: 32, height: 32)

    var body: some View {
        Group {
            if let icon { Image(decorative: icon, scale: displayScale) } else { Color.clear }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .task(id: file) {
            let request = QLThumbnailGenerator.Request(
                fileAt: file, size: Self.size, scale: displayScale, representationTypes: [.icon, .thumbnail])
            request.iconMode = true
            icon = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
    }
}

/// Get Info's Citation row: the document's citation, a BibTeX file, shown as
/// its icon and its citation key, the name LaTeX cites it by; double-clicking
/// it shows it in Quick Look, as the space bar does in Finder, and it can be
/// dragged out, to Finder or a reference manager, named for its key, as the
/// PDF can (AttachmentFile). Add Citation File… chooses one, or one is dropped on the
/// row; Remove takes it away, both saved with the sheet, as the PDF is.
///
/// Adding a citation fills in Title, Authors, Date Published and Type at
/// once (DocumentInfoDraft.choose), and a checklist under the citation names
/// the fields it changed, each ticked: unticking one gives it back what it
/// had, before Save, as Photos and Mail's importers list what they bring in
/// to be unticked, and in one place, under the file that filled them, so the
/// fields stay lined up. A file that isn't one reference is refused in an
/// alert that says why.
private struct CitationRow: View {
    @Binding var draft: DocumentInfoDraft
    @State private var choosing = false
    @State private var preview: URL?
    @State private var problem: Problem?

    struct Problem {
        let name: String
        let explanation: String
    }

    var body: some View {
        Group {
            if let file = draft.citation.file(.citation, of: draft.id) {
                let citation = AttachmentFile(file: file, name: draft.citationKey ?? draft.shownTitle, attachment: .citation)
                VStack(alignment: .leading) {
                    Label {
                        Text(verbatim: draft.citationKey ?? file.deletingPathExtension().lastPathComponent)
                    } icon: {
                        FileIcon(file: file)
                    }
                    .onTapGesture(count: 2) { preview = try? citation.namedCopy() }
                    .draggable(citation)
                    if !draft.checklist.isEmpty {
                        Text("Filled in from the citation:")
                            .foregroundStyle(.secondary)
                        ForEach(draft.checklist, id: \.self) { field in
                            Toggle(field.label, isOn: Binding { draft.uses(field) } set: { draft.use(field, $0) })
                                .toggleStyle(.checkbox)
                        }
                    }
                    Button("Remove") { draft.removeCitation() }
                }
            } else {
                Button("Add Citation File…") { choosing = true }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: UTType.citationFiles) { result in
            if case .success(let file) = result { add(file) }
        }
        .fileDialogMessage("Choose a BibTeX file with the document’s reference")
        .fileDialogConfirmationLabel("Add")
        .dropDestination(for: URL.self) { files, _ in
            guard let file = files.first, UTType.isCitationFile(file) else { return false }
            add(file)
            return true
        }
        .quickLookPreview($preview)
        .alert(
            "Pilcrow can’t add “\(problem?.name ?? "")”", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } },
            presenting: problem
        ) { _ in
        } message: { problem in
            Text(problem.explanation)
        }
    }

    private func add(_ file: URL) {
        do {
            let citation = try IRCitation(contentsOf: file)
            draft.choose(citation: file, citation, type: CitationTypeName.type(for: citation.entryType))
        } catch let error as IRCitation.ReadError {
            problem = Problem(name: file.lastPathComponent, explanation: error.explanation)
        } catch {
            problem = Problem(name: file.lastPathComponent, explanation: error.localizedDescription)
        }
    }
}

extension View {
    /// Get Info's suggestions as a subject, classification or type is typed
    /// (textInputSuggestions(_:)): the documents' values that have what is
    /// typed in them, all of them while it is empty; not the one typed exactly.
    /// In a field of several names, Authors, they are for the name being typed,
    /// the one after the last comma, as Mail suggests addresses for the one
    /// being typed: none until some of it is typed, as the documents' authors
    /// are many, and none of the names the field has already; choosing one
    /// keeps the names before it.
    func suggesting(_ values: [String], for text: String, severalNames: Bool = false) -> some View {
        let start = severalNames ? text.lastIndex(of: ",").map(text.index(after:)) ?? text.startIndex : text.startIndex
        let before = String(text[..<start]), typed = String(text[start...]).trimmed
        let listed = Set(IRDocumentInfo.authors(in: before))
        let suggested = values.filter {
            typed.isEmpty ? !severalNames : $0 != typed && $0.localizedStandardContains(typed) && !listed.contains($0)
        }
        return textInputSuggestions {
            ForEach(suggested, id: \.self) { value in
                Text(value).textInputCompletion(before.isEmpty ? value : "\(before) \(value)")
            }
        }
    }
}
