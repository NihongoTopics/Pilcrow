import Foundation

/// The next card to study, with what the answer buttons need.
public struct ReviewCard: Sendable {
    public let card: Anki_Cards_Card
    public let states: Anki_Scheduler_SchedulingStates
    /// Next intervals for Again, Hard, Good and Easy, e.g. "<10m", "3d".
    public let intervals: [String]
}

public enum Rating: Int, CaseIterable, Sendable {
    case again = 1, hard, good, easy
}

/// Studying one deck. Calls block, so run them off the main actor.
public final class ReviewSession: Sendable {
    private let backend: Backend

    public init(backend: Backend) {
        self.backend = backend
    }

    /// The next card of a deck, or nil when its cards have run out.
    public func nextCard(in deckID: Int64) throws -> ReviewCard? {
        guard let first = try backend.queuedCards(of: deckID, limit: 1).cards.first else { return nil }
        return ReviewCard(
            card: first.card, states: first.states,
            intervals: try backend.describeNextStates(first.states).vals)
    }

    /// Anki's Custom Study Session, as Custom Study makes it
    /// (rslib/src/scheduler/filtered/custom_study.rs, create_custom_study_deck):
    /// a filtered deck of that name, reused if there is one, with these cards
    /// in Anki's Due order (each card's answers reschedule it). Anki's queue
    /// then takes the cards no longer new by their due date and the new cards
    /// by their new card position, a new card's due, and puts the new cards in
    /// among the others (Mix with reviews, as a filtered deck has no options of
    /// its own). Its ID is returned. Anki
    /// leaves out cards that are suspended, buried or in another filtered deck.
    public func customStudy(cardIDs: [Int64]) throws -> Int64 {
        var deck = try backend.getOrCreateFilteredDeck(.with { $0.did = try customStudyDeck()?.id ?? 0 })
        deck.name = Self.customStudyName
        deck.allowEmpty = true
        deck.config = .with {
            $0.reschedule = true
            $0.searchTerms = [.with {
                $0.search = "cid:" + (cardIDs.isEmpty ? [0] : cardIDs).map(String.init).joined(separator: ",")
                $0.limit = 99_999
                $0.order = .due
            }]
            $0.previewDelay = 10
            $0.previewAgainSecs = 60
            $0.previewHardSecs = 600
        }
        return try backend.addOrUpdateFilteredDeck(deck).id
    }

    /// Anki's name for it (custom-study-custom-study-session).
    public static let customStudyName = "Custom Study Session"

    /// The Custom Study Session, if there is one; Anki compares deck names without regard to case.
    private func customStudyDeck() throws -> Anki_Decks_DeckNameId? {
        try backend.deckNames(includingFiltered: true).first { $0.name.lowercased() == Self.customStudyName.lowercased() }
    }

    /// Returns the Custom Study Session's cards to their decks (Anki's Empty).
    public func emptyCustomStudy() throws {
        guard let deck = try customStudyDeck(), !(try backend.cardIDs(matching: "did:\(deck.id)").isEmpty) else { return }
        _ = try backend.emptyFilteredDeck(.with { $0.did = deck.id })
    }

    /// Rates cards Good without showing them, as Anki's Grade Now does: each gets
    /// the interval Good gives it, made a little longer or shorter, to a day with
    /// fewer reviews. They are rated in the Custom Study Session, as a list's cards
    /// are studied, so they don't use up the day's limits of their decks: Anki
    /// counts a card for the deck it is in. There is one such session, so not while
    /// a list is studied, whose cards it would send back. Anki weighs the days (its
    /// load balancer) with what it keeps beside its queue, so the queue is made first.
    func rateGood(_ cardIDs: [Int64]) throws {
        // Each card goes back to its deck as it is rated; all of them, if rating them fails.
        defer { try? emptyCustomStudy() }
        _ = try customStudy(cardIDs: cardIDs)
        try backend.queueLock.withLock {
            _ = try backend.getQueuedCards(.with { $0.fetchLimit = 0 })
            _ = try backend.gradeNow(.with {
                $0.cardIds = cardIDs
                $0.rating = .good
            })
        }
    }

    public func answer(_ card: ReviewCard, rating: Rating, millisecondsTaken: Int) throws {
        let newState = switch rating {
        case .again: card.states.again
        case .hard: card.states.hard
        case .good: card.states.good
        case .easy: card.states.easy
        }
        _ = try backend.answerCard(.with {
            $0.cardID = card.card.id
            $0.currentState = card.states.current
            $0.newState = newState
            $0.rating = switch rating {
            case .again: .again
            case .hard: .hard
            case .good: .good
            case .easy: .easy
            }
            $0.answeredAtMillis = Int64(Date.now.timeIntervalSince1970 * 1000)
            $0.millisecondsTaken = UInt32(clamping: millisecondsTaken)
        })
    }

    /// The time a card was shown, in Anki's review log, for a card that leaves
    /// without an answer (Delete), so that Anki's statistics count it as
    /// studied. The entry is the one Anki writes for a card it reschedules
    /// without an answer (rslib/src/revlog/mod.rs, log_scheduled_review): no
    /// button, the card's interval and ease as they are. Its kind and time are
    /// an answer's (rslib/src/scheduler/answering): the kind of the card's
    /// state, the time up to the preset's Maximum Answer Seconds. Anki's
    /// database proxy adds it with Anki's own statement
    /// (rslib/src/storage/revlog/add.sql), as an add-on would.
    public func logShownTime(_ card: ReviewCard, millisecondsTaken: Int) throws {
        let shown = card.card
        let maxSecs = try timerOptions(shown).maxSecs
        let easeFactor = shown.hasMemoryState
            ? Int(UInt16(((shown.memoryState.difficulty - 1) / 9 + 0.1) * 1000))
            : Int(shown.easeFactor)
        let interval = Int(Int32(clamping: shown.interval))
        let values: [Any] = [
            1, Int(Date.now.timeIntervalSince1970 * 1000), shown.id, -1, 0, interval, interval, easeFactor,
            min(max(millisecondsTaken, 0), maxSecs * 1000), Self.revlogKind(card.states.current),
        ]
        try backend.execute(Self.addRevlogSQL, [values])
    }

    /// The options of a card's preset that time it: those of its home deck's
    /// preset (the deck it is in, or came from into a filtered deck), as Anki's
    /// reviewer reads them (pylib/anki/cards.py: should_show_timer, time_limit;
    /// qt/aqt/reviewer.py: stopTimerOnAnswer).
    public struct TimerOptions: Equatable, Sendable {
        /// Show Answer Timer.
        public let shows: Bool
        /// Maximum Answer Seconds: the longest an answer counts, where the timer stops.
        public let maxSecs: Int
        /// Stop Timer on Answer: the timer stops when the answer is shown.
        public let stopsOnAnswer: Bool
    }

    public func timerOptions(_ card: Anki_Cards_Card) throws -> TimerOptions {
        let homeDeckID = card.originalDeckID != 0 ? card.originalDeckID : card.deckID
        let configID = try backend.getDeck(.with { $0.did = homeDeckID }).normal.configID
        let config = try backend.getDeckConfig(.with { $0.dcid = configID }).config
        return TimerOptions(
            shows: config.showTimer, maxSecs: Int(config.capAnswerTimeToSecs), stopsOnAnswer: config.stopTimerOnAnswer)
    }

    /// Anki's statement for a new review-log entry (rslib/src/storage/revlog/add.sql):
    /// with ?1, an ID already taken becomes the largest ID plus one.
    static let addRevlogSQL = """
        INSERT OR IGNORE INTO revlog (id, cid, usn, ease, ivl, lastIvl, factor, time, type)
        VALUES ((CASE WHEN ?1 AND ?2 IN (SELECT id FROM revlog) THEN (SELECT max(id) + 1 FROM revlog) ELSE ?2 END),
            ?, ?, ?, ?, ?, ?, ?, ?)
        """

    /// The kind of entry an answer in this state makes (RevlogReviewKind, and
    /// revlog_kind in rslib/src/scheduler/states): Learning 0, Review 1,
    /// Relearning 2, Filtered 3 (a review before its due day, or a preview).
    static func revlogKind(_ state: Anki_Scheduler_SchedulingState) -> Int {
        func normalKind(_ normal: Anki_Scheduler_SchedulingState.Normal) -> Int {
            switch normal.kind {
            case .review(let review)?: Int(review.elapsedDays) < Int(review.scheduledDays) ? 3 : 1
            case .relearning?: 2
            case .new?, .learning?, nil: 0
            }
        }
        switch state.kind {
        case .filtered(let filtered)?:
            if case .rescheduling(let rescheduling)? = filtered.kind {
                return normalKind(rescheduling.originalState)
            }
            return 3
        case .normal(let normal)?: return normalKind(normal)
        case nil: return 0
        }
    }
}

extension Backend {
    /// The cards Anki's queue gives a deck, the first `limit` of them. Anki
    /// builds its queue only for the current deck, so the deck is made current
    /// and read in one step, under one lock. The study window and the browser's
    /// Today page each name the deck they read, and neither reads the other's.
    func queuedCards(of deckID: Int64, limit: UInt32) throws -> Anki_Scheduler_QueuedCards {
        try queueLock.withLock {
            _ = try setCurrentDeck(.with { $0.did = deckID })
            return try getQueuedCards(.with { $0.fetchLimit = limit })
        }
    }
}
