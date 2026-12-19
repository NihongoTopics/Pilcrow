import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking  // Linux
#endif

/// An imported document, as the browser lists it.
public struct IRDocument: Sendable, Identifiable, Hashable {
    public let id: String
    /// The title Get Info gave it, else the original's (importedTitle).
    public var title: String { info?.title ?? importedTitle }
    /// The original's first heading (import puts the article's title there),
    /// else its <title>, else the start of its first paragraph.
    public let importedTitle: String
    /// The images the original's <img> elements show, each once, in its
    /// order: files in the media folder and addresses on the web. Images
    /// embedded in the page don't count.
    public let images: [URL]
    /// The original's paragraphs: the paragraph cards import made, one each.
    public let originalCards: Int
    /// What Get Info or import set: its title, authors, date, subject, classification, type and comments; nil if
    /// neither ever did.
    public let info: IRDocumentInfo?
    /// The files Get Info added to it: a PDF, a citation (IRMediaFolder.url(of:_:)).
    public let attachments: Set<IRAttachment>
    /// The address of the page it was imported from, which Get Info's Source changes; none for a file.
    public let source: URL?

    public var author: String? { info?.author }
    public var date: String? { info?.date }
    public var subject: String? { info?.subject }
    public var classification: String? { info?.classification }
    public var type: String? { info?.type }
    /// The website its source is on, its domain as Safari's address field shows one: "apple.com" for
    /// www.apple.com, "en.wikipedia.org" as it is.
    public var website: String? {
        guard let host = source?.host(percentEncoded: false), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The values it has for a field: its authors, its one subject, classification or type, or its website.
    public func values(of field: IRInfoField) -> [String] {
        switch field {
        case .author: info?.authors ?? []
        case .subject: [subject].compactMap(\.self)
        case .classification: [classification].compactMap(\.self)
        case .website: [website].compactMap(\.self)
        case .type: [type].compactMap(\.self)
        }
    }
    /// When it was imported: import names a document by the time in
    /// milliseconds, in hexadecimal (IRStore.importDocument).
    public var created: Date? { Int64(id, radix: 16).map { Date(timeIntervalSince1970: Double($0) / 1000) } }
}

/// One card in the browser: what its row and its preview need.
public struct IRBrowserCard: Sendable, Identifiable {
    public let id: Int64
    public let card: IRCard
    /// One line for the list: a paragraph's text, a cloze's sentence with the
    /// blank, the question of the other kinds.
    public let title: String
    /// "New", "Learning", "Due Oct 25", "Suspended" or "Buried".
    public let status: String
    /// Never studied. A card in learning steps isn't new.
    public let isNew: Bool
    /// Not suspended or buried: Anki would study it.
    public let isStudiable: Bool
    /// The day it is due, or for a learning step of less than a day, the
    /// time; none while it is new.
    public let due: Date?
    /// The card as Anki has it, for Progress and Comprehension.
    let anki: Anki_Cards_Card

    /// Its place in Anki's new card order (Anki's New #), kept once it is no longer new.
    public var newPosition: Int { anki.newPosition }
    /// When it was made: a card's ID is the time it was made, in milliseconds.
    public var created: Date { Date(timeIntervalSince1970: Double(id) / 1000) }
    /// A leech: it has lapsed as often as the leech threshold (IRDecks.leechThreshold) or more.
    public var isLeech: Bool { anki.isLeech }
    /// Buried, by Postpone Document or by Anki after a card of its note was studied: Anki
    /// doesn't study it until the next day, or until File ▸ Unbury Cards.
    public var isBuried: Bool { anki.isBuried }
}

/// A paragraph card and the cards made from its paragraph.
public struct IRBrowserParagraph: Sendable, Identifiable {
    public var id: String { anchor }
    public let anchor: String
    public let card: IRBrowserCard
    /// Clozes, Basic, True or False, Multiple Choice and Enumeration cards, in the order they were made.
    public let cards: [IRBrowserCard]
    /// When the last studied of its cards (the paragraph card or one made from it) was studied; none if none was.
    public let lastStudied: Date?

    /// The leeches among its cards: the paragraph card and the cards made from its paragraph.
    public var leeches: Int { ([card] + cards).filter(\.isLeech).count }
    /// Whether Anki would study one of its cards: the paragraph card or a card made from its paragraph.
    public var isStudiable: Bool { ([card] + cards).contains(where: \.isStudiable) }
}

/// A list of paragraph cards, with the cards they stand for: Today's, a
/// dossier's or all the documents'.
public struct IRList: Sendable {
    public let paragraphs: [IRListParagraph]
    /// The cards themselves: in Today, the cards to study today, in the
    /// queue's order; else all the documents' cards.
    public let cards: [IRBrowserCard]
    /// Each document's Progress and Comprehension, by its ID.
    public var progress: [String: IRDocumentProgress] = [:]
    /// Each document's deck (IRStore.deck(of:)), by its ID; none for a document with no cards.
    public var decks: [String: Int64] = [:]
    /// Each paragraph card's number in its document, from 1, as the
    /// document's page numbers them, by its ID (IRListParagraph.id).
    public var numbers: [String: Int] = [:]
    /// When the last studied of each paragraph card's cards (itself or one
    /// made from its paragraph) was studied, by its ID; none if none was.
    public var lastStudied: [String: Date] = [:]
    /// When each card was last studied, by its ID; none if it never was.
    public var cardLastStudied: [Int64: Date] = [:]
    /// When the last studied of each document's cards was studied, by its ID; none if none was.
    public var documentLastStudied: [String: Date] = [:]
    /// The leeches among each paragraph card's cards (itself and the cards made
    /// from its paragraph), by its ID; none for one with no leech.
    public var leeches: [String: Int] = [:]
    /// The paragraph cards with a card Anki would study (itself or one made
    /// from its paragraph, not suspended or buried), by their IDs, which Study studies.
    public var studiable: Set<String> = []
    /// Today's: when the day whose queue it is began, by Anki's clock (its
    /// next day starts at the hour the preferences set, not at midnight).
    public var day: Date?

    public init(paragraphs: [IRListParagraph], cards: [IRBrowserCard]) {
        self.paragraphs = paragraphs
        self.cards = cards
    }

    /// A card's paragraph's number in its document (numbers).
    public func number(of card: IRBrowserCard) -> Int? { numbers[IRListParagraph.id(card.card.docID, card.card.paragraph)] }

    /// The Progress and Comprehension, the numbers, the Last Studied, the leeches and the
    /// paragraph cards to study of another reading of the same documents' paragraph cards: Today's and
    /// Recently Studied's are read after their lists (BrowserModel).
    public mutating func takeCounts(of read: IRList) {
        progress = read.progress
        numbers = read.numbers
        lastStudied = read.lastStudied
        cardLastStudied = read.cardLastStudied
        documentLastStudied = read.documentLastStudied
        leeches = read.leeches
        studiable = read.studiable
    }
}

/// The documents of each Tier, as Tiers in the browser lists them.
public struct IRTiers: Sendable {
    /// Each Tier's documents' IDs, Tier 1's first: in the order of their first
    /// new card in Anki's new card order, those with no new cards last.
    public fileprivate(set) var documents: [[String]]
    /// Each document's Progress and Comprehension, by its ID.
    public let progress: [String: IRDocumentProgress]
    /// Each document's deck (IRStore.deck(of:)), by its ID; none for a document with no cards.
    public fileprivate(set) var decks: [String: Int64]
    /// When the last studied of each document's cards was studied, by its ID; none if none was.
    public let lastStudied: [String: Date]
    /// When Anki's today started.
    let today: Date
    /// Each document's first new card's position, and its place among the documents, for its place in its Tier.
    let firstNew: [String: Int]
    let order: [String: Int]
    /// Each Tier's new cards that aren't suspended, in Anki's new card order:
    /// their position, then a note's cards in theirs.
    fileprivate(set) var newCards: [[IRNewCard]]

    /// A document's place in a Tier's order.
    func key(_ id: String) -> (Int, Int, Int) {
        (firstNew[id] == nil ? 1 : 0, firstNew[id] ?? 0, order[id] ?? .max)
    }

    /// The document's cards moved to a Tier's deck (IRStore.move): it is in
    /// that Tier now, in its place there, as reading the Tiers again would put it,
    /// and so are its new cards.
    public mutating func move(_ id: String, toTier tier: Int, deck: Int64) {
        guard documents.indices.contains(tier), decks[id] != nil else { return }
        for index in documents.indices { documents[index].removeAll { $0 == id } }
        let key = key
        documents[tier].append(id)
        documents[tier].sort { key($0) < key($1) }
        decks[id] = deck
        let moving = newCards.flatMap { $0.filter { $0.docID == id } }
        for index in newCards.indices { newCards[index].removeAll { $0.docID == id } }
        newCards[tier] = (newCards[tier] + moving).sorted { $0.order.lexicographicallyPrecedes($1.order) }
    }

    /// When each Tier's new cards come, study day by study day, as Anki
    /// gathers them (Deck gather order): on day 0, today, the new cards of
    /// today's queue (`today`, their IDs); on each day after it, each Tier's
    /// first new cards, as many as its daily limit (`limits`, Tier 1's
    /// first), but one card of a note a day, as Anki buries a note's other
    /// new cards until the next day. Buried cards come back the next day;
    /// suspended ones never come. It counts study days, the days new cards
    /// are studied, as the queue moves on only then; and it can't foresee
    /// cards made later, or reviews that leave no room for new cards. Its
    /// dates (IRTierSchedule.date) are those of studying every day from today.
    public func schedule(today: Set<Int64>, limits: [Int]) -> IRTierSchedule {
        var documents: [[String]] = [], days: [[[Int]]] = []
        var spans: [String: IRTierSchedule.Span] = [:]
        for (tier, cards) in newCards.enumerated() {
            var order: [String] = [], places: [String: Int] = [:], tierDays: [[Int]] = []
            func put(_ card: IRNewCard, on day: Int) {
                let place = places[card.docID] ?? {
                    order.append(card.docID)
                    places[card.docID] = order.count - 1
                    return order.count - 1
                }()
                if day < IRTierSchedule.horizon {
                    while tierDays.count <= day { tierDays.append([]) }
                    tierDays[day].append(place)
                }
                var span = spans[card.docID] ?? .init(newCards: 0, first: day, last: day)
                span.newCards += 1
                span.first = min(span.first ?? day, day)
                span.last = max(span.last ?? day, day)
                spans[card.docID] = span
            }
            for card in cards where today.contains(card.id) { put(card, on: 0) }
            // The cards a day passed over, for a sibling of a card it took, come before the
            // others the next day: they are earlier in the order.
            var passed: [IRNewCard] = [], rest = cards.lazy.filter { !today.contains($0.id) }.makeIterator()
            var next = rest.next()
            let limit = limits.indices.contains(tier) ? limits[tier] : 0
            var day = 1
            while limit > 0, !passed.isEmpty || next != nil {
                var taken = 0, notes: Set<Int64> = [], passedOver: [IRNewCard] = []
                for card in passed {
                    if taken < limit, notes.insert(card.noteID).inserted {
                        put(card, on: day)
                        taken += 1
                    } else {
                        passedOver.append(card)
                    }
                }
                while taken < limit, let card = next {
                    next = rest.next()
                    if notes.insert(card.noteID).inserted {
                        put(card, on: day)
                        taken += 1
                    } else {
                        passedOver.append(card)
                    }
                }
                passed = passedOver
                day += 1
            }
            // Cards that never come, at no cards a day, count with no study days.
            for card in passed + [next].compactMap(\.self) + Array(IteratorSequence(rest)) {  // Linux
                spans[card.docID, default: .init(newCards: 0, first: nil, last: nil)].newCards += 1
            }
            documents.append(order)
            days.append(tierDays)
        }
        var places: [String: Int] = [:]
        for order in documents { for (place, id) in order.enumerated() where places[id] == nil { places[id] = place } }
        return IRTierSchedule(today: self.today, documents: documents, days: days, spans: spans, places: places)
    }
}

/// A new card in a Tier, as the Tiers' schedule takes it.
struct IRNewCard: Sendable {
    let id: Int64
    let noteID: Int64
    let docID: String
    /// Its place in Anki's new card order: its position, then its place among its note's cards, then its ID.
    let order: [Int64]
}

/// When each Tier's new cards come, by study day: the days new cards are
/// studied, today being day 0 (IRTiers.schedule).
public struct IRTierSchedule: Sendable {
    /// How many study days it keeps the cards of: a year's.
    public static let horizon = 365

    /// When Anki's today started.
    let today: Date
    /// The documents of each Tier's new cards, Tier 1's first, in the order their first new card comes.
    public let documents: [[String]]
    /// Each Tier's new cards on each study day, up to `horizon`, in the order
    /// they come: each card's document, as its place in the Tier's `documents`.
    public let days: [[[Int]]]
    /// Each document's new cards, and the study days the first and the last come on.
    public let spans: [String: Span]
    /// Each document's place in its Tier's `documents`.
    public let places: [String: Int]

    /// The date of a study day, if new cards are studied every day from today.
    public func date(_ day: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: day, to: today) ?? today
    }

    public struct Span: Sendable {
        public var newCards: Int
        /// None for cards that never come, at no new cards a day.
        public var first: Int?
        public var last: Int?
    }
}

/// A paragraph card in a list. In Today, it stands for one or more of its
/// paragraph's cards (itself, its clozes and the other cards made from it)
/// in today's queue.
public struct IRListParagraph: Sendable, Identifiable {
    public let id: String
    public let anchor: String
    /// The paragraph card.
    public let card: IRBrowserCard

    init(anchor: String, card: IRBrowserCard) {
        id = Self.id(card.card.docID, anchor)
        self.anchor = anchor
        self.card = card
    }

    /// The ID of a document's paragraph card in a list.
    static func id(_ docID: String, _ anchor: String) -> String { "\(docID) \(anchor)" }
}

/// A document's paragraph cards, in the document's order.
public struct IRDocumentContents: Sendable {
    public let docID: String
    public let paragraphs: [IRBrowserParagraph]
    /// Its deck, as a list has it (IRList.decks), so File ▸ Change Tier checks it; kept by
    /// the browser when Change Tier moves the document. None for a document with no cards.
    public var deckID: Int64?
    /// What its cards count, as a list counts them (IRList.progress), from all its cards just
    /// read: the leeches before its title, and the commands its page has, which don't depend
    /// on the list the page is over.
    public let progress: IRDocumentProgress
    /// The paragraphs of the document that have no paragraph card, in its order (File ▸ Make Missing
    /// Paragraph Cards): those whose card was discarded, or whose note was deleted in Anki.
    public let missingParagraphs: [String]
}

/// How far a document has been read: Progress and Comprehension. Both are
/// out of the paragraph cards the document has now or the paragraph cards
/// import made, whichever is fewer, so deleting paragraph cards can raise
/// them only up to 100%, and studying cards made later can take them past it.
/// Each counts 0.01 more than its cards, out of 0.01 more: too little to
/// change a percentage below 100%, and what puts a document with no
/// paragraph cards, where there would be nothing to divide by, at 100%.
///
/// And Health: its mature cards that aren't overdue, together with the cards
/// it has fewer than import made, and at least one, against its cards in
/// learning or relearning steps or overdue. New cards, and young cards that
/// aren't overdue, count on neither side. Documents together count as one
/// document: the cards they all had at import against the cards they all
/// have now, as a card makes reviews heavier whichever document it is in.
/// A list with no documents is at 100%.
public struct IRDocumentProgress: Sendable {
    /// The document's paragraph cards.
    public let paragraphCards: Int
    /// The paragraph cards import made, one per paragraph of the original.
    public let originalCards: Int
    /// Paragraph cards studied at least once, not in learning steps and not
    /// overdue: review cards on time that have been studied (wasStudied), not
    /// those Set Reminder gave a due date.
    public let studied: Int
    /// All the document's cards (paragraph cards and the cards made from
    /// them) that have been studied, are mature and are not overdue.
    public let comprehended: Int
    /// How many fewer cards, of every kind, the document has than import
    /// made (originalCards), and less than 0 if it has more.
    public let fewerCards: Int
    /// All the document's cards that are in learning or relearning steps, or overdue.
    public let inStepsOrOverdue: Int
    /// All the document's new cards that Anki would study (not suspended or buried), which
    /// File ▸ Study Next is for: it moves the others with them, but they wouldn't come next.
    public let newCards: Int
    /// Whether the document is completely new, which File ▸ Mark as Read is for: it has cards, and
    /// all of them are new cards that Anki would study, none studied, with a reminder, suspended or buried.
    public let isNew: Bool
    /// All the document's buried cards, which File ▸ Unbury Cards brings back.
    public let buriedCards: Int
    /// All the document's cards never studied and not suspended, which File ▸ Set Reminder… gives due dates.
    public let unstudiedCards: Int
    /// All the document's leeches (Anki_Cards_Card.isLeech), which Postpone
    /// Document takes away.
    public let leeches: Int

    /// What Progress and Comprehension are out of, and 0.01 more: the paragraph
    /// cards, and at most as many as import made.
    public var base: Int { min(paragraphCards, originalCards) }
    /// What Health counts: the cards comprehended, and the cards fewer than import made, or 1 if there are none fewer.
    public var healthCount: Int { max(fewerCards, 1) + comprehended }
    /// What Health is out of: what it counts, and the cards in steps or overdue.
    public var healthBase: Int { healthCount + inStepsOrOverdue }
    /// Percentages, rounded down, so 100% is reached only when the cards are all there.
    public var progress: Int { Self.percent(studied, of: base) }
    public var comprehension: Int { Self.percent(comprehended, of: base) }
    /// ⌊100 × (count + 0.01) / (base + 0.01)⌋, in hundredths of a card.
    private static func percent(_ count: Int, of base: Int) -> Int { (count * 100 + 1) * 100 / (base * 100 + 1) }
    public var health: Int { healthCount * 100 / healthBase }
}

extension IRDocumentProgress {
    /// Counts a document's cards, each with its kind and its scheduling.
    init(_ cards: [(kind: IRCard.Kind, anki: Anki_Cards_Card)], originalCards: Int,
         timing: Anki_Scheduler_SchedTimingTodayResponse) {
        // R: studied, past their steps and on time.
        let kept = cards.filter { $0.anki.isReview && $0.anki.wasStudied && !$0.anki.isOverdue(timing) }
        self.init(
            paragraphCards: cards.filter { $0.kind == .paragraph }.count, originalCards: originalCards,
            studied: kept.filter { $0.kind == .paragraph }.count,
            comprehended: kept.filter(\.anki.isMature).count, fewerCards: originalCards - cards.count,
            inStepsOrOverdue: cards.filter { $0.anki.isInSteps || $0.anki.isOverdue(timing) }.count,
            newCards: cards.filter(\.anki.isNewToStudy).count, isNew: cards.map(\.anki).areAllNewToStudy,
            buriedCards: cards.filter(\.anki.isBuried).count,
            unstudiedCards: cards.filter(\.anki.isUnstudied).count,
            leeches: cards.filter(\.anki.isLeech).count)
    }
}

extension IRDocumentProgress {
    /// Documents' Progress, Comprehension and Health together, as a dossier's:
    /// their counts added up, out of what each document's is out of, added up
    /// (as paragraph cards, which base takes as they are). Health's cards
    /// fewer than import made are added up too, so it is one document's.
    public init(combining documents: [IRDocumentProgress]) {
        let base = documents.map(\.base).reduce(0, +)
        self.init(
            paragraphCards: base, originalCards: base, studied: documents.map(\.studied).reduce(0, +),
            comprehended: documents.map(\.comprehended).reduce(0, +),
            fewerCards: documents.map(\.fewerCards).reduce(0, +), inStepsOrOverdue: documents.map(\.inStepsOrOverdue).reduce(0, +),
            newCards: documents.map(\.newCards).reduce(0, +), isNew: !documents.isEmpty && documents.allSatisfy(\.isNew),
            buriedCards: documents.map(\.buriedCards).reduce(0, +),
            unstudiedCards: documents.map(\.unstudiedCards).reduce(0, +),
            leeches: documents.map(\.leeches).reduce(0, +))
    }
}

/// What Pilcrow reads from a card's scheduling. Its type (ctype) is 0 new,
/// 1 learning, 2 review or 3 relearning.
extension Anki_Cards_Card {
    /// The interval, in days, from which a review card is mature, for
    /// Comprehension and the statistics (Anki's own is 21).
    public static let matureInterval: UInt32 = 61

    var isReview: Bool { ctype == 2 }
    /// Answered at least once since it was last new: Anki counts every answer
    /// in reps, and its Set Due Date leaves them as they are, while Forget
    /// (and Postpone Document) starts them over. A card Set Reminder gave a
    /// due date is a review card that hasn't been.
    var wasStudied: Bool { reps > 0 }
    /// A new card that Anki would study: not suspended or buried.
    var isNewToStudy: Bool { ctype == 0 && queue >= 0 }
    /// Never studied and not suspended: a new card, or one with a reminder.
    var isUnstudied: Bool { !wasStudied && queue != -1 }
    /// In learning or relearning steps.
    var isInSteps: Bool { ctype == 1 || ctype == 3 }
    /// A card relearning has the interval it gets after its steps, but isn't mature until it is a review card again.
    var isMature: Bool { isReview && interval >= Self.matureInterval }
    /// A leech: it has lapsed as often as the leech threshold or more. Anki suspends it at that
    /// lapse (IRDecks), and Postpone Document, which starts its lapses over, makes it a new card.
    var isLeech: Bool { lapses >= IRDecks.leechThreshold }
    /// Buried by Anki's scheduler (a sibling, queue -2) or by hand (-3), until the next day.
    var isBuried: Bool { queue == -2 || queue == -3 }

    /// When it is due, outside any filtered deck, which keeps that in originalDue.
    var homeDue: Int32 { originalDeckID != 0 && originalDue != 0 ? originalDue : due }
    /// Its place in Anki's new card order: a new card's due is its position,
    /// and a card no longer new keeps the position it had.
    var newPosition: Int { ctype == 0 ? Int(homeDue) : Int(originalPosition) }
    /// Whether it comes before another in Anki's new card order: by position, then a note's cards in theirs.
    func isNewBefore(_ other: Self) -> Bool {
        (newPosition, templateIdx, id) < (other.newPosition, other.templateIdx, other.id)
    }

    /// Due before today. A new card never is. Learning steps of less than a
    /// day are due at a time, not on a day (Anki stores those as seconds).
    func isOverdue(_ timing: Anki_Scheduler_SchedTimingTodayResponse) -> Bool {
        guard ctype != 0 else { return false }
        return homeDue > 1_000_000_000
            ? Int64(homeDue) < timing.nextDayAt - 86_400 : Int(homeDue) < Int(timing.daysElapsed)
    }
}

extension [Anki_Cards_Card] {
    /// Whether a document with these cards is completely new (IRDocumentProgress.isNew).
    var areAllNewToStudy: Bool { !isEmpty && allSatisfy(\.isNewToStudy) }
}

/// What the browser's lists are read from, at one moment: while it stays the same, what was read
/// from them still holds. Every change to a card, a note or a deck stamps the collection (Anki's
/// transact, rslib/src/collection/transact.rs); every file Pilcrow writes in the media folder is moved
/// into place, which changes the folder's time; and a new day makes cards overdue.
public struct IRRevision: Sendable, Equatable {
    let collection: Int64
    let media: Date?
    let day: UInt32
}

/// What the browser lists of a document's original. An original is written once, at import, and
/// Copy PBIR Decks, which can replace it, closes the store first, so it is read once.
struct IROriginal {
    let title: String
    let images: [URL]
    let paragraphs: Int
}

extension IRStore {
    /// What the browser's lists are read from, as it is now.
    public func revision() throws -> IRRevision {
        let stamp = try backend.query("select mod from col").first?.first as? NSNumber
        return IRRevision(
            collection: stamp?.int64Value ?? 0,
            media: try FileManager.default.attributesOfItem(atPath: media.url.path)[.modificationDate] as? Date,
            day: try backend.schedTimingToday().daysElapsed)
    }

    /// The documents in the media folder, with cards or not, oldest import first.
    public func documents() throws -> [IRDocument] {
        let names = try FileManager.default.contentsOfDirectory(atPath: media.url.path)
        let ids = names.compactMap { $0.wholeMatch(of: /_ir2_([0-9a-z]+)\.orig\.html/).map { String($0.1) } }
        let info = try documentInfo()
        // Import names a document by the time in milliseconds, in hexadecimal.
        return ids.sorted { ($0.count, $0) < ($1.count, $1) }.map { listed($0, info: info[$0]) }
    }

    /// One document, as documents() lists it (Get Info in the study window).
    public func listedDocument(_ id: String) throws -> IRDocument {
        listed(id, info: try documentInfo()[id])
    }

    private func listed(_ id: String, info: IRDocumentInfo?) -> IRDocument {
        let original = original(id)
        return IRDocument(
            id: id, importedTitle: original.title, images: original.images,
            originalCards: original.paragraphs, info: info,
            attachments: Set(IRAttachment.allCases.filter { has($0, id) }), source: listedSource(id))
    }

    /// The document's source, from the comment at its start, without reading the whole document.
    private func listedSource(_ id: String) -> URL? {
        guard let file = try? FileHandle(forReadingFrom: media.documentURL(id)) else { return nil }
        defer { try? file.close() }
        let start = String(decoding: (try? file.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
        return Self.source(in: start).flatMap(URL.init(string:))
    }

    /// What the browser lists of the document's original; if it has none, of the document as it is now.
    private func original(_ id: String) -> IROriginal {
        if let known = originals.withLock({ $0[id] }) { return known }
        guard let html = try? String(contentsOf: media.documentURL(id, original: true), encoding: .utf8) else {
            return read(original: (try? document(id)) ?? "")
        }
        let original = read(original: html)
        originals.withLock { $0[id] = original }
        return original
    }

    private func read(original html: String) -> IROriginal {
        IROriginal(title: title(in: html), images: images(in: html), paragraphs: Self.anchors(in: html).count)
    }

    /// The documents' paragraph cards in Anki's new card order, their
    /// position (a card no longer new keeps the one it had); with all their
    /// cards, and each document's Progress and Comprehension. From one pass
    /// over IR2's cards (Collection), or with `onlyTheirCards`, over the
    /// documents' own cards, for a few of them (a dossier's).
    public func list(of documents: [IRDocument], onlyTheirCards: Bool = false) throws -> IRList {
        if onlyTheirCards, documents.isEmpty { return IRList(paragraphs: [], cards: []) }
        let byDocument = try cards(of: documents, onlyTheirCards: onlyTheirCards)
        let timing = try backend.schedTimingToday()
        let studied = try lastStudies()
        var lastStudied: [String: Date] = [:], leeches: [String: Int] = [:], studiable: Set<String> = []
        let paragraphs = documents.flatMap { document in
            Self.paragraphs(byDocument[document.id] ?? [], in: (try? self.document(document.id)) ?? "", studied: studied)
                .map { paragraph in
                    let listed = IRListParagraph(anchor: paragraph.anchor, card: paragraph.card)
                    lastStudied[listed.id] = paragraph.lastStudied
                    if paragraph.leeches > 0 { leeches[listed.id] = paragraph.leeches }
                    if paragraph.isStudiable { studiable.insert(listed.id) }
                    return listed
                }
        }
        // Each document's in its order here, as its page has them.
        var numbers: [String: Int] = [:]
        var counts: [String: Int] = [:]
        for paragraph in paragraphs {
            counts[paragraph.card.card.docID, default: 0] += 1
            numbers[paragraph.id] = counts[paragraph.card.card.docID]
        }
        var list = IRList(
            paragraphs: paragraphs.enumerated().sorted { a, b in
                (a.element.card.anki.newPosition, a.offset) < (b.element.card.anki.newPosition, b.offset)
            }.map(\.element),
            cards: documents.flatMap { byDocument[$0.id] ?? [] })
        list.numbers = numbers
        list.lastStudied = lastStudied
        list.cardLastStudied = studied
        list.leeches = leeches
        list.studiable = studiable
        list.documentLastStudied = Self.documentLastStudied(byDocument, studied)
        for document in documents {
            let cards = (byDocument[document.id] ?? []).map { ($0.card.kind, $0.anki) }
            list.progress[document.id] = IRDocumentProgress(cards, originalCards: document.originalCards, timing: timing)
            list.decks[document.id] = Self.deck(of: byDocument[document.id] ?? [])
        }
        return list
    }

    /// Collection's Review: the cards of every document that aren't new, those
    /// in learning or relearning steps too, as Collection's list has them.
    public func collectionReviewCardIDs() throws -> [Int64] {
        let all = try documents()
        let byDocument = try cards(of: all, onlyTheirCards: false)
        return all.flatMap { byDocument[$0.id] ?? [] }.filter { !$0.isNew }.map(\.id)
    }

    /// Each Tier's documents, as Tiers in the browser lists them, with each
    /// document's Progress and Comprehension, from one pass over IR2's cards.
    /// A document is in the Tier most of its paragraph cards are in (all its
    /// cards, if it has no paragraph cards), as its page has it (IRDocumentContents);
    /// a document with no cards is in none. A Tier's documents come in the
    /// order of their first new card in Anki's new card order (its position),
    /// and those with no new cards after them, in the order of `documents`.
    public func tiers(of documents: [IRDocument]) throws -> IRTiers {
        let byDocument = try cards(of: documents, onlyTheirCards: false)
        let timing = try backend.schedTimingToday()
        let tierOf = Dictionary(try IRDecks.tierIDs(backend).enumerated().compactMap { index, id in id.map { ($0, index) } }) {
            first, _ in first
        }
        var tiers: [[String]] = IRDecks.tiers.map { _ in [] }
        var progress: [String: IRDocumentProgress] = [:]
        var decks: [String: Int64] = [:]
        var firstNew: [String: Int] = [:]
        var newCards: [[IRNewCard]] = IRDecks.tiers.map { _ in [] }
        for document in documents {
            guard let cards = byDocument[document.id], let deck = Self.deck(of: cards) else { continue }
            progress[document.id] = IRDocumentProgress(
                cards.map { ($0.card.kind, $0.anki) }, originalCards: document.originalCards, timing: timing)
            decks[document.id] = deck
            firstNew[document.id] = cards.filter(\.isNew).map(\.anki.newPosition).min()
            if let tier = tierOf[deck] { tiers[tier].append(document.id) }
            for card in cards where card.isNew && card.anki.queue != -1 {
                guard let tier = tierOf[card.card.deckID] else { continue }
                newCards[tier].append(IRNewCard(
                    id: card.id, noteID: card.card.noteID, docID: document.id,
                    order: [Int64(card.anki.newPosition), Int64(card.anki.templateIdx), card.id]))
            }
        }
        var result = IRTiers(
            documents: tiers, progress: progress, decks: decks,
            lastStudied: Self.documentLastStudied(byDocument, try lastStudies()), today: timing.todayStart,
            firstNew: firstNew,
            order: Dictionary(documents.enumerated().map { ($1.id, $0) }) { first, _ in first },
            newCards: newCards.map { $0.sorted { $0.order.lexicographicallyPrecedes($1.order) } })
        result.documents = tiers.map { tier in tier.sorted { result.key($0) < result.key($1) } }
        return result
    }

    /// The deck a document is in, as Tiers has it: the one most of its
    /// paragraph cards are in (all its cards, if it has no paragraph cards),
    /// their own deck while they are in a Custom Study Session; none with no cards.
    static func deck(of cards: [IRBrowserCard]) -> Int64? {
        let paragraphCards = cards.filter { $0.card.kind == .paragraph }
        var decks: [Int64: Int] = [:]
        for card in paragraphCards.isEmpty ? cards : paragraphCards { decks[card.card.deckID, default: 0] += 1 }
        return decks.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key
    }

    /// IR2's cards by their document, each document's in the order they were
    /// made: all of them, or with `onlyTheirCards`, the documents' own.
    func cards(of documents: [IRDocument], onlyTheirCards: Bool) throws -> [String: [IRBrowserCard]] {
        let search = onlyTheirCards ? Self.search(forCardsOf: documents.map(\.id)) : Self.notesSearch
        var byDocument: [String: [IRBrowserCard]] = [:]
        for card in try browserCards(backend.cards(matching: search)) {
            byDocument[card.card.docID, default: []].append(card)
        }
        return byDocument
    }

    private func title(in html: String) -> String {
        for pattern in [/<h1\b[^>]*>(.*?)<\/h1>/, /<title\b[^>]*>(.*?)<\/title>/, /<div data-ir="[^"]*"[^>]*>(.*?)<\/div>/] {
            if let match = html.firstMatch(of: pattern.dotMatchesNewlines().ignoresCase()) {
                let text = Self.plainText(String(match.1), lineBreak: ": ")
                if !text.isEmpty { return String(text.prefix(200)) }
            }
        }
        return "Untitled"
    }

    /// The images a page's <img> elements show. A page with a <base> (a web
    /// page, imported with its address) shows even its relative sources from
    /// the web; without one, they are files in the media folder, as
    /// MediaSchemeHandler serves them.
    private func images(in html: String) -> [URL] {
        let folder = media.url.standardizedFileURL
        let base = html.firstMatch(of: /<base\b[^>]*\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/.ignoresCase())
            .flatMap { $0.1 ?? $0.2 ?? $0.3 }.flatMap { URL(address: Self.plainText(String($0))) }
        var images: [URL] = []
        for tag in Self.imageTags(in: html) {
            guard let match = tag.firstMatch(of: /\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/.ignoresCase()),
                let quoted = match.1 ?? match.2 ?? match.3
            else { continue }
            let source = Self.plainText(String(quoted))
            var image: URL?
            if base != nil || source.firstMatch(of: /^([a-zA-Z][a-zA-Z0-9+.-]*:|\/\/)/) != nil {
                // An address with no scheme ("//host/...") is on the web, as a page loaded with https would take it.
                image = URL(address: source, relativeTo: base ?? URL(string: "https:"))?.absoluteURL
                guard ["http", "https"].contains(image?.scheme?.lowercased()) else { continue }
            } else if let path = (source.firstMatch(of: /^[^?#]*/).map { String($0.0) } ?? source).removingPercentEncoding,
                !path.isEmpty {
                // Inside the media folder only.
                let file = folder.appending(path: String(path.trimmingPrefix("/"))).standardizedFileURL
                guard file.path.hasPrefix(folder.path + "/"), FileManager.default.fileExists(atPath: file.path) else { continue }
                image = file
            }
            if let image, !images.contains(image) { images.append(image) }
        }
        return images
    }

    /// A page's <img> tags, scanning the UTF-8, as plainText does: Swift's Regex
    /// took most of the time of listing the documents.
    private static func imageTags(in html: String) -> [String] {
        var html = html
        return html.withUTF8 { text in
            let isWordByte = { (byte: UInt8) in
                byte == UInt8(ascii: "_") || (byte >= 0x30 && byte <= 0x39) || (byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A) }
            var tags: [String] = []
            var start = 0
            while let open = text[start...].firstIndex(of: UInt8(ascii: "<")) {
                start = open + 1
                guard open + 4 < text.count, text[open + 1] | 0x20 == UInt8(ascii: "i"), text[open + 2] | 0x20 == UInt8(ascii: "m"),
                    text[open + 3] | 0x20 == UInt8(ascii: "g"), !isWordByte(text[open + 4]),
                    let close = text[open...].firstIndex(of: UInt8(ascii: ">"))
                else { continue }
                tags.append(String(decoding: text[open...close], as: UTF8.self))
                start = close + 1
            }
            return tags
        }
    }

    /// The largest of a document's images by file size: a file's own size,
    /// and for an image on the web the size its server gives, or if it gives
    /// none, the image downloaded. Of images of the same size, the first.
    /// Images that can't be read, or aren't images, don't count.
    public static func largestImage(_ images: [URL]) async -> URL? {
        await withTaskGroup(of: (index: Int, size: Int?).self) { group in
            for (index, image) in images.enumerated() {
                group.addTask { (index, await fileSize(image)) }
            }
            var largest: (index: Int, size: Int)?
            for await (index, size) in group {
                guard let size, size > 0 else { continue }
                if largest == nil || size > largest!.size || (size == largest!.size && index < largest!.index) {
                    largest = (index, size)
                }
            }
            return largest.map { images[$0.index] }
        }
    }

    private static func fileSize(_ image: URL) async -> Int? {
        if image.isFileURL { return try? image.resourceValues(forKeys: [.fileSizeKey]).fileSize }
        var request = URLRequest(url: image, timeoutInterval: 15)
        request.setValue(webUserAgent, forHTTPHeaderField: "User-Agent")
        request.httpMethod = "HEAD"
        if let (_, response) = try? await URLSession.shared.data(for: request), isImage(response),
            response.expectedContentLength > 0 {
            return Int(response.expectedContentLength)
        }
        request.httpMethod = "GET"
        guard let (data, response) = try? await URLSession.shared.data(for: request), isImage(response) else { return nil }
        return data.count
    }

    /// Whether a server answered with an image, not an error page.
    public static func isImage(_ response: URLResponse) -> Bool {
        (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } != false
            && response.mimeType?.lowercased().hasPrefix("image/") == true
    }

    /// What Pilcrow calls itself on the web, as import does.
    public static let webUserAgent = "Mozilla/5.0 (Pilcrow)"

    /// An Anki search for the notes of IR2's note types, and their cards.
    static let notesSearch = "(" + IRCard.Kind.allCases.map { "\"note:\($0.rawValue)\"" }.joined(separator: " OR ") + ")"

    /// An Anki search for a document's IR2 notes and their cards.
    public static func search(forCardsOf docID: String) -> String {
        search(forCardsOf: [docID])
    }

    /// An Anki search for the documents' IR2 notes and their cards.
    static func search(forCardsOf docIDs: [String]) -> String {
        "(" + docIDs.map { "\"DocId:\($0)\"" }.joined(separator: " OR ") + ") \(notesSearch)"
    }

    /// A document's cards, gathered under their paragraphs. Paragraphs come
    /// in the document's order; paragraph cards whose paragraph is gone from
    /// it come last.
    public func contents(of docID: String) throws -> IRDocumentContents {
        let cards = try browserCards(backend.cards(matching: Self.search(forCardsOf: docID)))
        let html = (try? document(docID)) ?? ""
        let paragraphs = Self.paragraphs(cards, in: html, studied: try lastStudies())
        let carded = Set(paragraphs.map(\.anchor))
        return IRDocumentContents(
            docID: docID, paragraphs: paragraphs,
            deckID: Self.deck(of: cards),
            progress: IRDocumentProgress(
                cards.map { ($0.card.kind, $0.anki) }, originalCards: original(docID).paragraphs,
                timing: try backend.schedTimingToday()),
            missingParagraphs: Self.anchors(in: html).filter { !carded.contains($0) })
    }

    /// A document's paragraphs (`data-ir="p12"`), each once, in its order, scanning the UTF-8.
    static func anchors(in html: String) -> [String] {
        let prefix = Array(#"data-ir="p"#.utf8)
        var html = html
        return html.withUTF8 { text in
            var seen = Set<String>(), anchors: [String] = []
            func afterPrefix(from start: Int) -> Int? {
                guard start <= text.count - prefix.count else { return nil }
                // The Windows C runtime has no memmem.
                #if os(Windows)
                for index in start...(text.count - prefix.count) where text[index] == prefix[0] {
                    let end = index + prefix.count
                    if text[index..<end].elementsEqual(prefix) { return end }
                }
                return nil
                #else
                guard let base = text.baseAddress,
                      let found = memmem(base + start, text.count - start, prefix, prefix.count) else { return nil }
                return UnsafeRawPointer(found) - UnsafeRawPointer(base) + prefix.count
                #endif
            }
            var start = 0
            while let digits = afterPrefix(from: start) {
                var end = digits
                while end < text.count, text[end] >= 0x30, text[end] <= 0x39 { end += 1 }
                if end > digits, end < text.count, text[end] == UInt8(ascii: "\"") {
                    let anchor = "p" + String(decoding: text[digits..<end], as: UTF8.self)
                    if seen.insert(anchor).inserted { anchors.append(anchor) }
                }
                start = end
            }
            return anchors
        }
    }

    /// A document's cards, in the order they were made, gathered under their
    /// paragraphs: the paragraphs in the document's order (its HTML), and
    /// paragraph cards whose paragraph is gone from it last; each with when
    /// the last studied of its cards was studied, from `studied` (lastStudies).
    private static func paragraphs(
        _ cards: [IRBrowserCard], in html: String, studied: [Int64: Date]
    ) -> [IRBrowserParagraph] {
        var made: [String: [IRBrowserCard]] = [:]
        var paragraphCards: [String: IRBrowserCard] = [:]
        for card in cards {
            if card.card.kind == .paragraph {
                paragraphCards[card.card.anchor] = paragraphCards[card.card.anchor] ?? card
            } else {
                made[card.card.paragraph, default: []].append(card)
            }
        }
        var order = anchors(in: html)
        var seen = Set(order)
        for card in cards where card.card.kind == .paragraph && !seen.contains(card.card.anchor) {
            order.append(card.card.anchor)
            seen.insert(card.card.anchor)
        }
        return order.compactMap { anchor in
            paragraphCards[anchor].map { card in
                let cards = made[anchor] ?? []
                return IRBrowserParagraph(
                    anchor: anchor, card: card, cards: cards, lastStudied: ([card] + cards).compactMap { studied[$0.id] }.max())
            }
        }
    }

    /// Cards as the browser lists them; cards of other note types are left out.
    func browserCards(_ ankiCards: [Anki_Cards_Card]) throws -> [IRBrowserCard] {
        let today = Int(try backend.schedTimingToday().daysElapsed)
        return try irCards(ankiCards).map { irCard, card in
            IRBrowserCard(
                id: card.id, card: irCard, title: Self.title(of: irCard), status: Self.status(of: card, today: today),
                isNew: card.ctype == 0, isStudiable: card.queue >= 0, due: Self.due(of: card, today: today), anki: card)
        }
    }

    /// The IR2 cards Anki's cards are, each with its Anki card; cards of other
    /// note types are left out. A note and a note type are read once each.
    func irCards(_ ankiCards: [Anki_Cards_Card]) throws -> [(IRCard, Anki_Cards_Card)] {
        var notes: [Int64: Anki_Notes_Note] = [:]
        var notetypes: [Int64: Anki_Notetypes_Notetype] = [:]
        return try ankiCards.compactMap { card in
            if notes[card.noteID] == nil { notes[card.noteID] = try backend.getNote(.with { $0.nid = card.noteID }) }
            let note = notes[card.noteID]!
            if notetypes[note.notetypeID] == nil {
                notetypes[note.notetypeID] = try backend.getNotetype(.with { $0.ntid = note.notetypeID })
            }
            return IRCard(card, note: note, notetype: notetypes[note.notetypeID]!).map { ($0, card) }
        }
    }

    /// The paragraph cards of the cards to study today, in the order the
    /// study window shows those cards: Anki's queue for IR2, within the deck
    /// options' limits (Anki's get_queued_cards, with no limit on how many it
    /// gives). A paragraph card comes where the first of its paragraph's
    /// cards does, due itself or not; a card whose paragraph card is gone
    /// has none to list.
    public func today(deckID: Int64) throws -> IRList {
        let queued = try browserCards(try backend.queuedCards(of: deckID, limit: .max).cards.map(\.card))
        var paragraphs: [IRListParagraph] = []
        var seen: Set<String> = []
        for card in queued {
            let anchor = card.card.paragraph
            guard seen.insert("\(card.card.docID) \(anchor)").inserted else { continue }
            if let paragraphCard = try paragraphCard(of: card) {
                paragraphs.append(IRListParagraph(anchor: anchor, card: paragraphCard))
            }
        }
        var list = IRList(paragraphs: paragraphs, cards: queued)
        list.day = Date(timeIntervalSince1970: Double(try backend.schedTimingToday().nextDayAt - 86_400))
        return list
    }

    /// The cards studied today and yesterday, by Anki's days (its search rated:2, which finds
    /// answers, not a due date given), the last studied first; and the paragraph cards they stand
    /// for, each where the first of its cards comes, with when that was. A card whose paragraph
    /// card is gone has none to list.
    public func recentlyStudied() throws -> IRList {
        let times = try lastStudies()
        let studied = try browserCards(backend.cards(matching: "rated:2 \(Self.notesSearch)"))
            .compactMap { card in times[card.id].map { (card, $0) } }.sorted { $0.1 > $1.1 }
        var paragraphs: [IRListParagraph] = []
        var cards: [IRBrowserCard] = []
        var lastStudied: [String: Date] = [:], cardLastStudied: [Int64: Date] = [:]
        var documentLastStudied: [String: Date] = [:]
        // The first card of a paragraph, or of a document, is its last studied.
        for (card, date) in studied {
            let id = IRListParagraph.id(card.card.docID, card.card.paragraph)
            if lastStudied[id] == nil {
                guard let paragraphCard = try paragraphCard(of: card) else { continue }
                paragraphs.append(IRListParagraph(anchor: card.card.paragraph, card: paragraphCard))
                lastStudied[id] = date
            }
            cards.append(card)
            cardLastStudied[card.id] = date
            if documentLastStudied[card.card.docID] == nil { documentLastStudied[card.card.docID] = date }
        }
        var list = IRList(paragraphs: paragraphs, cards: cards)
        (list.lastStudied, list.cardLastStudied) = (lastStudied, cardLastStudied)
        list.documentLastStudied = documentLastStudied
        return list
    }

    /// When the last studied of each document's cards was studied, by its ID.
    static func documentLastStudied(_ byDocument: [String: [IRBrowserCard]], _ studied: [Int64: Date]) -> [String: Date] {
        byDocument.compactMapValues { cards in cards.compactMap { studied[$0.id] }.max() }
    }

    /// When each card was last studied, by its ID: its last entry in Anki's
    /// review log that isn't a manual one (Forget, Set Due Date) or a
    /// reschedule, as Anki counts Studied Today
    /// (rslib/src/storage/revlog/studied_today.sql). A card never studied, or deleted, has none.
    func lastStudies() throws -> [Int64: Date] {
        var studied: [Int64: Date] = [:]
        for row in try backend.query("""
            select cid, max(id) from revlog where type not in (4, 5) and cid in (select id from cards) group by cid
            """) {
            let values = row.map { ($0 as? NSNumber)?.int64Value ?? 0 }
            guard values.count == 2 else { continue }
            studied[values[0]] = Date(timeIntervalSince1970: Double(values[1]) / 1000)
        }
        return studied
    }

    /// The paragraph card of a card's paragraph: itself, if it is one; else
    /// the first made, as a document lists it (contents(of:)); none if it is gone.
    private func paragraphCard(of card: IRBrowserCard) throws -> IRBrowserCard? {
        guard card.card.kind != .paragraph else { return card }
        let ids = try backend.cardIDs(
            matching: "\"note:\(IRCard.Kind.paragraph.rawValue)\" \"DocId:\(card.card.docID)\" \"AnchorId:\(card.card.paragraph)\"")
        return try ids.min().flatMap { id in try browserCards([try backend.card(id)]).first }
    }

    private static func title(of card: IRCard) -> String {
        let field = { (name: String) in plainText(card.fields[name] ?? "") }
        switch card.kind {
        case .paragraph:
            return plainText(card.text)
        case .cloze:
            // This card's blank; the note's other clozes, if any, show their answers.
            let own = "c\(card.ordinal + 1)"
            let text = plainText(card.text.replacing(/\{\{(c\d+)::(.*?)(::.*?)?\}\}/.dotMatchesNewlines()) {
                $0.1 == own ? "\u{1}" : String($0.2)
            })
            guard let blank = text.firstIndex(of: "\u{1}") else { return text }
            // From a word boundary a little before the blank, so the blank shows in a narrow row.
            var start = text.index(blank, offsetBy: -34, limitedBy: text.startIndex) ?? text.startIndex
            if start > text.startIndex, let space = text[start...].firstIndex(of: " "), space < blank {
                start = text.index(after: space)
            }
            let excerpt = text[start...].replacing("\u{1}", with: "[…]")
            return (start > text.startIndex ? "…" : "") + excerpt
        case .basic, .multipleChoice, .enumeration:
            return field("Question")
        case .trueOrFalse:
            return field("True")
        }
    }

    /// When a card is due: a day, which Anki counts from the collection's
    /// start (today being `today`), or for a learning step of less than a
    /// day, a time in seconds.
    private static func due(of card: Anki_Cards_Card, today: Int) -> Date? {
        guard card.ctype != 0 else { return nil }
        if card.homeDue > 1_000_000_000 { return Date(timeIntervalSince1970: Double(card.homeDue)) }
        return Calendar.current.date(byAdding: .day, value: Int(card.homeDue) - today, to: Calendar.current.startOfDay(for: .now))
    }

    private static func status(of card: Anki_Cards_Card, today: Int) -> String {
        switch card.queue {
        case -1: return "Suspended"
        case -2, -3: return "Buried"
        default: break
        }
        switch card.ctype {
        case 0: return "New"
        case 2:
            let date = Calendar.current.date(byAdding: .day, value: Int(card.homeDue) - today, to: .now) ?? .now
            return "Due " + date.formatted(.dateTime.month(.abbreviated).day())
        default: return "Learning"
        }
    }

    /// HTML as one line of text, for lists: line breaks (<br>) are
    /// `lineBreak`, the ends of blocks a space (two lines of a paragraph,
    /// after Merge, or a list's items, don't run together), other tags
    /// nothing, character references what they stand for, and whitespace
    /// one space. One pass for the tags and one for the references, scanning
    /// the UTF-8: Swift's Regex took most of Collection's reading time.
    static func plainText(_ html: String, lineBreak: String = " ") -> String {
        var text = ""
        var rest = html[...]
        while let open = rest.utf8.firstIndex(of: UInt8(ascii: "<")),
              let close = rest[open...].utf8.firstIndex(of: UInt8(ascii: ">")) {
            text += rest[..<open]
            let tag = rest[rest.index(after: open)..<close]
            if tag.utf8.count <= 12 {
                let name = tag.lowercased()
                if name.hasPrefix("br"), ["", "/"].contains(name.dropFirst(2).drop(while: \.isWhitespace)) {
                    text += lineBreak
                } else if blockEnds.contains(name) {
                    text += " "
                }
            }
            rest = rest[rest.index(after: close)...]
        }
        text += rest
        return decodingReferences(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let blockEnds: Set<String> = [
        "/p", "/li", "/dd", "/dt", "/div", "/h1", "/h2", "/h3", "/h4", "/h5", "/h6", "/blockquote", "/pre",
    ]

    /// Character references (&amp;, &#233;, &#xE9;) as the characters they
    /// stand for; a name not among the few HTML text uses, or a number that
    /// is no character, stays as it is.
    private static func decodingReferences(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "&")) else { return text }
        var result = ""
        var rest = text[...]
        while let amp = rest.utf8.firstIndex(of: UInt8(ascii: "&")) {
            result += rest[..<amp]
            let body = rest[rest.index(after: amp)...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "#") }
            rest = rest[body.endIndex...]
            guard rest.first == ";", let character = character(for: body) else {
                result += "&" + body
                continue
            }
            result += character
            rest = rest.dropFirst()
        }
        return result + rest
    }

    /// What a character reference's body (between & and ;) stands for: #233, #xE9 or a name.
    private static func character(for body: Substring) -> String? {
        if body.hasPrefix("#x") || body.hasPrefix("#X") {
            let digits = body.dropFirst(2)
            guard !digits.isEmpty, digits.allSatisfy(\.isHexDigit) else { return nil }
            return UInt32(digits, radix: 16).flatMap(Unicode.Scalar.init).map { String($0) } ?? "&\(body);"
        }
        if body.hasPrefix("#") {
            let digits = body.dropFirst()
            guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
            return UInt32(digits).flatMap(Unicode.Scalar.init).map { String($0) } ?? "&\(body);"
        }
        guard !body.isEmpty, body.allSatisfy(\.isLetter) else { return nil }
        return ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "][String(body)] ?? "&\(body);"
    }
}
