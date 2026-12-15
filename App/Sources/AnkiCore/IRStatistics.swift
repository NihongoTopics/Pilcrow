import Foundation

/// An IR2 card Pilcrow deleted, as it was then: its document, its kind, when
/// it was deleted, and its scheduling. Anki keeps a deleted card's review
/// history (its revlog entries) but not its note, so without this the
/// review log couldn't say which document the card was in, or whether it was
/// a paragraph card. Like the dossiers, these are kept in the collection's
/// config, one JSON value for them all. Cards deleted elsewhere (in Anki)
/// aren't in it.
public struct IRDeletedCard: Codable, Sendable, Hashable {
    public let document: String
    /// Its note type's name (IRCard.Kind's raw value): "IR2 Paragraph".
    public let kind: String
    /// When it was deleted, in milliseconds.
    public let deleted: Int64
    /// Its scheduling then: its type (ctype), interval and due day outside
    /// any filtered deck (homeDue). The statistics don't read it now; it is
    /// kept all the same, as nothing can find it again once the card is gone.
    public let type: UInt32
    public let interval: UInt32
    public let due: Int32
}

/// What a Statistics window is for: a document; or documents together, a
/// dossier's, those Get Info gave an author, a classification, a subject, a
/// type or a website (IRInfoField), or all of them, Collection's.
public enum IRStatisticsSubject: Codable, Hashable, Sendable {
    case document(String)
    case dossier(String)
    case info(IRInfoField, String)
    case collection
}

/// Statistics, as a Statistics window shows them: of a document, or of
/// documents together, from their cards as they are now, the cards of them
/// that Pilcrow deleted (IRStore.deletedCards), and the review log of both.
public struct IRStatistics: Sendable {
    /// The document's title, or the dossier's, author's, classification's, subject's or type's name, as it is
    /// now; none for Collection.
    public let name: String?
    /// The paragraph cards import made, all the documents' together.
    public let originalCards: Int
    /// When today began: Anki's day, which starts at its Next Day Starts At hour.
    /// Every date here is the start of such a day.
    public let today: Date
    /// Progress, Comprehension and Health now, as the browser has them: a list's its documents' together.
    public let progress: IRDocumentProgress
    /// The cards now, paragraph cards and quiz cards, each by state; a state with none isn't here.
    public let cards: [IRCardGroup: [IRCardState: Int]]
    /// The reviews, by day and group; a day and group with none isn't here.
    public let reviews: [IRReviewCount]
}

/// Paragraph cards, and the cards made from their paragraphs: clozes, Basic,
/// True or False, Multiple Choice and Enumeration cards, the quiz cards here.
public enum IRCardGroup: Sendable, CaseIterable {
    case paragraph, quiz
}

/// What a card is now, by its type: young and mature cards are review cards,
/// by their interval. A suspended or buried card is what its type says.
public enum IRCardState: Sendable, CaseIterable {
    case new, learning, relearning, young, mature
}

/// A day's reviews of a group's cards: how many, and how long they took.
/// Every entry in the review log is a review, a discarded card's among them
/// (ReviewSession.logShownTime), but not Set Due Date's or Forget's.
public struct IRReviewCount: Sendable {
    public let date: Date
    public let group: IRCardGroup
    public let count: Int
    public let milliseconds: Int
}

extension IRStore {
    /// The config key the deleted cards are kept under.
    static let deletedCardsKey = "ankiir_deleted_cards"

    /// The IR2 cards Pilcrow deleted, by their ID; none if it never deleted one.
    public func deletedCards() throws -> [Int64: IRDeletedCard] {
        let byID: [String: IRDeletedCard] = try backend.config(Self.deletedCardsKey) ?? [:]
        return Dictionary(uniqueKeysWithValues: byID.compactMap { id, card in Int64(id).map { ($0, card) } })
    }

    /// Keeps the IR2 cards of notes about to be deleted (deletedCards). They
    /// are kept first, so a failed deletion leaves a card both here and in
    /// the collection, and the statistics take the collection's.
    func keepDeletedCards(ofNotes ids: [Int64]) throws {
        let cards = try backend.cards(matching: "nid:" + ids.map(String.init).joined(separator: ","))
        let deleted = Int64(Date.now.timeIntervalSince1970 * 1000)
        let kept = try irCards(cards).map { irCard, card in
            (card.id, IRDeletedCard(
                document: irCard.docID, kind: irCard.kind.rawValue, deleted: deleted, type: card.ctype,
                interval: card.interval, due: card.homeDue))
        }
        guard !kept.isEmpty else { return }
        let all = try deletedCards().merging(kept) { $1 }
        try backend.setConfig(Self.deletedCardsKey, Dictionary(uniqueKeysWithValues: all.map { (String($0.key), $0.value) }))
    }

    /// A subject's statistics; nil for a document or a dossier that isn't in the collection any more, or an
    /// author, subject, classification or type that no document has. A Smart Dossier's documents are the
    /// browser's to find (BrowserModel.statistics(of:)).
    public func statistics(of subject: IRStatisticsSubject) throws -> IRStatistics? {
        switch subject {
        case .document(let id):
            guard isInCollection(id) else { return nil }
            let document = try listedDocument(id)
            return try statistics(of: [document], name: document.title, onlyTheirCards: true)
        case .dossier(let id):
            guard let dossier = try dossiers().first(where: { $0.id == id }) else { return nil }
            // Its own documents, each once, not every document's file read to find them.
            var seen = Set<String>()
            let documents = try dossier.documents.filter { isInCollection($0) && seen.insert($0).inserted }.map(listedDocument)
            return try statistics(of: documents, name: dossier.name, onlyTheirCards: true)
        case .info(let field, let name):
            // The documents that have it, as the browser lists them.
            let documents = try self.documents().filter { $0.values(of: field).contains(name) }
            guard !documents.isEmpty else { return nil }
            return try statistics(of: documents, name: name, onlyTheirCards: true)
        case .collection:
            return try statistics(of: try documents(), name: nil, onlyTheirCards: false)
        }
    }

    /// The collection's Progress, Comprehension and Health now, as its statistics have them (Collection), without
    /// the rest: for the study limit multiplier, which reads Health as each day begins.
    public func collectionProgress() throws -> IRDocumentProgress {
        let documents = try documents(), timing = try backend.schedTimingToday()
        let byDocument = try cards(of: documents, onlyTheirCards: false)
        return Self.together(documents.map { document in
            IRDocumentProgress(
                (byDocument[document.id] ?? []).map { ($0.card.kind, $0.anki) }, originalCards: document.originalCards,
                timing: timing)
        })
    }

    /// Documents' Progress, Comprehension and Health together; one document's as its own.
    private static func together(_ progress: [IRDocumentProgress]) -> IRDocumentProgress {
        progress.count == 1 ? progress[0] : IRDocumentProgress(combining: progress)
    }

    /// Whether a document is in the collection: its original is, as documents() lists them.
    private func isInCollection(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: media.documentURL(id, original: true).path)
    }

    /// Documents' statistics together: their own cards read, or with
    /// `onlyTheirCards` false all of IR2's in one pass (Collection), as the browser reads a list's.
    public func statistics(of documents: [IRDocument], name: String?, onlyTheirCards: Bool) throws -> IRStatistics {
        let timing = try backend.schedTimingToday()
        let byDocument = onlyTheirCards && documents.isEmpty ? [:] : try cards(of: documents, onlyTheirCards: onlyTheirCards)
        var states: [IRCardGroup: [IRCardState: Int]] = [:]
        var groups: [Int64: IRCardGroup] = [:]
        var progress: [IRDocumentProgress] = []
        for document in documents {
            let cards = byDocument[document.id] ?? []
            progress.append(IRDocumentProgress(
                cards.map { ($0.card.kind, $0.anki) }, originalCards: document.originalCards, timing: timing))
            for card in cards {
                let group = IRCardGroup(card.card.kind.rawValue)
                states[group, default: [:]][card.anki.state, default: 0] += 1
                groups[card.id] = group
            }
        }
        let ids = Set(documents.map(\.id))
        for (cardID, card) in try deletedCards() where groups[cardID] == nil && ids.contains(card.document) {
            groups[cardID] = IRCardGroup(card.kind)
        }
        return IRStatistics(
            name: name, originalCards: documents.map(\.originalCards).reduce(0, +),
            today: AnkiDays(timing).date(Int(timing.daysElapsed)),
            progress: Self.together(progress),
            cards: states, reviews: try reviews(of: groups, AnkiDays(timing)))
    }

    /// The cards' entries in the review log by day and group, as Anki's
    /// Reviews counts them (rslib/src/stats/graphs/reviews.rs): not Set Due
    /// Date's or Forget's (Manual 4, Rescheduled 5).
    private func reviews(of groups: [Int64: IRCardGroup], _ days: AnkiDays) throws -> [IRReviewCount] {
        guard !groups.isEmpty else { return [] }
        let ids = groups.keys.map(String.init).joined(separator: ",")
        var totals: [Int: [IRCardGroup: (count: Int, milliseconds: Int)]] = [:]
        for row in try backend.query("select id, cid, time from revlog where cid in (\(ids)) and type not in (4, 5)") {
            let values = row.map { ($0 as? NSNumber)?.int64Value ?? 0 }
            guard values.count == 3, let group = groups[values[1]] else { continue }
            let day = days.day(values[0])
            let total = totals[day, default: [:]][group, default: (0, 0)]
            totals[day, default: [:]][group] = (total.count + 1, total.milliseconds + Int(values[2]))
        }
        return totals.sorted { $0.key < $1.key }.flatMap { day, groups in
            IRCardGroup.allCases.compactMap { group in
                groups[group].map { IRReviewCount(date: days.date(day), group: group, count: $0.count, milliseconds: $0.milliseconds) }
            }
        }
    }
}

extension IRCardGroup {
    /// A card's group, by its note type's name (IRCard.Kind's raw value).
    init(_ kind: String) {
        self = kind == IRCard.Kind.paragraph.rawValue ? .paragraph : .quiz
    }
}

extension Anki_Scheduler_SchedTimingTodayResponse {
    /// When Anki's today started.
    var todayStart: Date { Date(timeIntervalSince1970: Double(nextDayAt - 86_400)) }
}

/// Anki's days, which start at its Next Day Starts At hour, numbered as Anki
/// numbers them: today is the number of days since the collection was made.
private struct AnkiDays {
    let today: Int
    /// When tomorrow starts, in seconds.
    let nextDayAt: Int64

    init(_ timing: Anki_Scheduler_SchedTimingTodayResponse) {
        (today, nextDayAt) = (Int(timing.daysElapsed), timing.nextDayAt)
    }

    /// The day a time in milliseconds falls in: the days before tomorrow's start, counted back from today.
    func day(_ millis: Int64) -> Int {
        let back = nextDayAt * 1000 - 1 - millis
        return today - Int(back >= 0 ? back / 86_400_000 : (back - 86_399_999) / 86_400_000)
    }

    /// When a day starts.
    func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(nextDayAt - Int64(today - day + 1) * 86_400))
    }
}

extension Anki_Cards_Card {
    /// What it is now, for Card Counts, by its type: 0 new, 1 learning, 2 review, 3 relearning.
    var state: IRCardState {
        switch ctype {
        case 0: .new
        case 1: .learning
        case 3: .relearning
        default: isMature ? .mature : .young
        }
    }
}
