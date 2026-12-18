import AnkiCore
import Foundation

/// What a BibTeX entry type is called as a document's type (the Mac app's Citations.swift; its
/// names are kept in the collection's media folder, so both apps share them).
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
        ("conference", "Conference Paper"), ("electronic", "Online Resource"), ("mastersthesis", "Master’s Thesis"),
        ("phdthesis", "PhD Thesis"), ("techreport", "Technical Report"), ("www", "Online Resource"),
    ].map { CitationTypeName(entryType: $0.0, type: $0.1) }

    @MainActor
    static var saved: [CitationTypeName] {
        get {
            let changed = CollectionModel.media.citationTypeNames
            return defaults.map { CitationTypeName(entryType: $0.entryType, type: changed[$0.entryType] ?? $0.type) }
        }
        set {
            let changed = zip(defaults, newValue).filter { $0.type != $1.type }.map { ($1.entryType, $1.type) }
            try? CollectionModel.media.setCitationTypeNames(Dictionary(uniqueKeysWithValues: changed))
        }
    }

    @MainActor
    static func type(for entryType: String) -> String? {
        saved.first { $0.entryType == entryType.lowercased() }.map(\.type.trimmed).flatMap { $0.isEmpty ? nil : $0 }
    }
}

extension IRCitation.ReadError {
    var explanation: String {
        switch self {
        case .noEntry: "It doesn’t have a BibTeX reference."
        case .severalEntries(let count):
            "It has \(count) references. Choose a file with only this document’s reference."
        }
    }
}


/// The collection's alerts, one at a time (the Mac app's alerts modifier).
@MainActor
enum AlertQueue {
    private(set) static var showing = false

    static func show(_ alert: CollectionModel.AlertText, over window: Widget?, done: @escaping () -> Void) {
        showing = true
        Alert.show(alert.title, alert.message.isEmpty ? nil : alert.message, over: window) {
            showing = false
            done()
        }
    }
}
