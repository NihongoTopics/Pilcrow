import AnkiCore
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A BibTeX file, .bib. macOS doesn't declare it; apps that read BibTeX,
    /// such as CotEditor, import it, and Pilcrow's Info.plist imports it too,
    /// as they declare it, for a Mac without them.
    static let bibtex = UTType(importedAs: "org.tug.bibtex.bib", conformingTo: .plainText)

    /// The files a document's citation can come from: a BibTeX file, .bib;
    /// .bibtex, as Oxford Academic names its downloads; and plain text, .txt,
    /// as EndNote saves BibTeX. .bibtex is the type the system gives the
    /// extension, often a dynamic one, as no one declares it; Pilcrow, which
    /// isn't its source, doesn't either (Defining file and data types for your
    /// app). What is in the file decides whether it is a citation (IRCitation).
    static let citationFiles: [UTType] = [.bibtex, .plainText] + [UTType(filenameExtension: "bibtex")].compactMap { $0 }

    /// Whether `file` is one of the files a citation can come from.
    static func isCitationFile(_ file: URL) -> Bool {
        let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType
        return citationFiles.contains { type?.conforms(to: $0) == true }
    }
}

/// A row of Settings ▸ Citations: an entry type, and the Type a citation of
/// that type fills in Get Info. The entry types are BibTeX's and BibLaTeX's
/// own, a fixed list, as Keyboard Shortcuts lists the commands it has; only
/// the names are the person's. The defaults name what the two manuals say
/// each type is (btxdoc, biblatex § 2.1); `misc`, the type for what "do[es]
/// not fit into any other category", names nothing. The names changed from
/// the defaults are the collection's (IRStore.citationTypeNames), so a
/// citation fills in the same Type on every Mac.
struct CitationTypeName: Hashable, Identifiable {
    let entryType: String
    var type: String
    var id: String { entryType }

    static let defaults: [CitationTypeName] = [
        ("article", "Article"), ("book", "Book"), ("mvbook", "Book"), ("inbook", "Book Chapter"),
        ("bookinbook", "Book"), ("suppbook", "Supplement"), ("booklet", "Booklet"), ("collection", "Collection"),
        ("mvcollection", "Collection"), ("incollection", "Book Chapter"), ("suppcollection", "Supplement"),
        ("dataset", "Dataset"), ("manual", "Manual"), ("misc", ""), ("online", "Online Resource"),
        ("patent", "Patent"), ("periodical", "Periodical Issue"), ("suppperiodical", "Supplement"),
        ("proceedings", "Proceedings"), ("mvproceedings", "Proceedings"), ("inproceedings", "Conference Paper"),
        ("reference", "Reference Work"), ("mvreference", "Reference Work"), ("inreference", "Reference Article"),
        ("report", "Report"), ("software", "Software"), ("thesis", "Thesis"), ("unpublished", "Unpublished Work"),
        // BibLaTeX's aliases, and BibTeX's types it keeps (biblatex § 2.1.2).
        ("conference", "Conference Paper"), ("electronic", "Online Resource"), ("mastersthesis", "Master’s Thesis"),
        ("phdthesis", "PhD Thesis"), ("techreport", "Technical Report"), ("www", "Online Resource"),
    ].map { CitationTypeName(entryType: $0.0, type: $0.1) }

    /// Every entry type with its name: the one Settings gave it, or the default.
    @MainActor
    static var saved: [CitationTypeName] {
        get {
            let changed = IRStore.citationTypeNames(in: CollectionModel.mediaFolder)
            return defaults.map { CitationTypeName(entryType: $0.entryType, type: changed[$0.entryType] ?? $0.type) }
        }
        set {
            let changed = zip(defaults, newValue).filter { $0.type != $1.type }.map { ($1.entryType, $1.type) }
            try? IRStore.setCitationTypeNames(Dictionary(uniqueKeysWithValues: changed), in: CollectionModel.mediaFolder)
        }
    }

    /// The Type a citation of `entryType` fills in, in any case; nil for an
    /// entry type the list doesn't have, or whose name is empty.
    @MainActor
    static func type(for entryType: String) -> String? {
        saved.first { $0.entryType == entryType.lowercased() }.map(\.type.trimmed).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// A document's PDF or citation as it leaves Pilcrow, dragged from Get Info
/// to the Finder or another app, or shown in Quick Look: a copy named for
/// what it is, the PDF for its document, "Prosodic Phonology.pdf", the
/// citation for its key, "nespor2007prosodic.bib", as the files Pilcrow keeps
/// are named for the document's ID (Human Interface Guidelines, Drag and
/// drop: content dragged to the Finder "in a format your app can open later").
struct AttachmentFile: Transferable, Sendable {
    let file: URL
    let name: String
    let attachment: IRAttachment

    static var transferRepresentation: some TransferRepresentation {
        // The name given too, without its extension, which the system adds: the Finder names a
        // dropped file by it, not by the copy's.
        FileRepresentation(exportedContentType: .pdf) { SentTransferredFile(try $0.namedCopy()) }
            .suggestedFileName { $0.baseName }
            .exportingCondition { $0.attachment == .pdf }
        FileRepresentation(exportedContentType: .bibtex) { SentTransferredFile(try $0.namedCopy()) }
            .suggestedFileName { $0.baseName }
            .exportingCondition { $0.attachment == .citation }
    }

    /// The name, with "/" and ":", which the Finder doesn't allow in a name, as "-".
    var baseName: String {
        let safe = name.replacing("/", with: "-").replacing(":", with: "-").trimmed
        return safe.isEmpty ? "Untitled" : safe
    }

    var fileName: String { "\(baseName).\(attachment.rawValue)" }

    func namedCopy() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: fileName)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }
}

/// What File ▸ Export Citations… saves: the documents' citations, one
/// after another, in one BibTeX file.
struct CitationsDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.bibtex]
    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

extension IRCitation.ReadError {
    /// Why Get Info didn't add the file, under the alert's title.
    var explanation: String {
        switch self {
        case .noEntry: "It doesn’t have a BibTeX reference."
        case .severalEntries(let count):
            "It has \(count) references. Choose a file with only this document’s reference."
        }
    }
}
