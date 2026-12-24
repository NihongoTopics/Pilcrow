import Foundation

/// A deck's daily limits as its deck options give them: its own, or else its preset's.
public struct DailyLimits: Sendable {
    public let new: UInt32
    public let review: UInt32
}

/// A deck's cards left to study today, as Anki's deck list counts them: after
/// its limits, which give reviews their turn first and new cards what is left.
/// Review is every card that isn't new, those in learning or relearning steps
/// too, as Study ▸ Review takes them.
public struct DayCounts: Sendable, Equatable {
    public let new: UInt32
    public let review: UInt32
}

/// Pilcrow's study limit multiplier, the day's (`multiplier`). It scales the daily limits that the deck
/// options give each subdeck of the studied deck, rounding up, through Anki's
/// limits for today only (`decks/limits.rs`), so the deck options themselves
/// stay as they are. The studied deck's own limit for today is its subdecks'
/// total, so it caps nothing. Calls block, so run them off the main actor.
public final class StudyLimits: Sendable {
    private let backend: Backend
    private let parentID: Int64

    public init(backend: Backend, parentID: Int64) {
        self.backend = backend
        self.parentID = parentID
    }

    /// The subdecks' limits from their deck options.
    public func base() throws -> [Int64: DailyLimits] {
        let parent = try backend.getDeck(.with { $0.did = parentID }).name
        let names = try backend.deckNames()
        var limits: [Int64: DailyLimits] = [:]
        // Anki compares deck names without regard to case.
        for entry in names where entry.name.lowercased().hasPrefix(parent.lowercased() + "::") {
            let deck = try backend.getDeck(.with { $0.did = entry.id })
            guard case .normal(let normal)? = deck.kind else { continue }
            let preset = try backend.getDeckConfig(.with { $0.dcid = normal.configID }).config
            limits[entry.id] = DailyLimits(
                new: normal.hasNewLimit ? normal.newLimit : preset.newPerDay,
                review: normal.hasReviewLimit ? normal.reviewLimit : preset.reviewsPerDay)
        }
        return limits
    }

    /// A day's multiplier: α × H^β, with `base` α, `exponent` β and H the
    /// collection's Health as the day began, as people see it (a whole
    /// percentage: 97% is 0.97). To four decimal places, so the multiplier
    /// Settings shows is the one the limits are scaled by.
    public static func multiplier(base: Decimal, health: Int, exponent: Int) -> Decimal {
        var product = base * pow(Decimal(health) / 100, exponent), rounded = Decimal()
        NSDecimalRound(&rounded, &product, 4, .plain)
        return rounded
    }

    public static func scaled(_ limit: UInt32, by multiplier: Decimal) -> UInt32 {
        var product = Decimal(limit) * multiplier, rounded = Decimal()
        NSDecimalRound(&rounded, &product, 0, .up)
        return UInt32(clamping: NSDecimalNumber(decimal: rounded).int64Value)
    }

    /// What the subdecks allow per day in all, with the multiplier.
    public static func total(_ base: [Int64: DailyLimits], by multiplier: Decimal) -> DailyLimits {
        DailyLimits(
            new: base.values.reduce(0) { $0 + scaled($1.new, by: multiplier) },
            review: base.values.reduce(0) { $0 + scaled($1.review, by: multiplier) })
    }

    /// The subdecks' cards left to study today (DayCounts).
    public func today() throws -> [Int64: DayCounts] {
        var counts: [Int64: DayCounts] = [:]
        func add(_ node: Anki_Decks_DeckTreeNode) {
            counts[node.deckID] = DayCounts(new: node.newCount, review: node.learnCount + node.reviewCount)
            node.children.forEach(add)
        }
        add(try backend.deckTree(.with { $0.now = Int64(Date.now.timeIntervalSince1970) }))
        return counts
    }

    /// Writes today's limits. Decks already right are left alone.
    public func apply(_ multiplier: Decimal) throws {
        let base = try base()
        let today = try backend.schedTimingToday().daysElapsed
        let scaled = base.mapValues {
            DailyLimits(new: Self.scaled($0.new, by: multiplier), review: Self.scaled($0.review, by: multiplier))
        }
        let all = scaled.merging([parentID: Self.total(base, by: multiplier)]) { subdeck, _ in subdeck }
        for (deckID, limits) in all {
            var deck = try backend.getDeck(.with { $0.did = deckID })
            guard case .normal(var normal)? = deck.kind else { continue }
            let new = Anki_Decks_Deck.Normal.DayLimit.with { $0.limit = limits.new; $0.today = today }
            let review = Anki_Decks_Deck.Normal.DayLimit.with { $0.limit = limits.review; $0.today = today }
            guard normal.newLimitToday != new || normal.reviewLimitToday != review else { continue }
            normal.newLimitToday = new
            normal.reviewLimitToday = review
            deck.kind = .normal(normal)
            _ = try backend.updateDeck(deck)
        }
    }
}

/// Settings ▸ General, Sidebar and Import: the study limit multiplier's base α and Health
/// exponent β (StudyLimits.multiplier), Postpone Automatically's two
/// conditions, each on or off with its number (IRAutoPostpone), the days
/// Recently Studied covers, today the first, and the Tier imported documents
/// go into, by its name (IRDecks.tierNames). The
/// collection's, kept beside the documents (IRStore.studySettings), as Anki
/// keeps its scheduling preferences in the collection: they decide how much
/// of the collection is studied each day and what is postponed, so they go
/// where the documents go (Copy PBIR Decks, Anki's media sync), and every Mac
/// studies the collection alike. A setting the file doesn't have is its default.
public struct IRStudySettings: Codable, Equatable, Sendable {
    public var baseMultiplier: Decimal = 1
    public var healthExponent = 0
    public var postponesBelowHealth = false
    public var postponeHealth = 70
    public var postponesWithLeeches = false
    public var postponeLeeches = 1
    public var recentDays = 2
    public var defaultTier = "Tier 8"

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = IRStudySettings()
        baseMultiplier = try values.decodeIfPresent(Decimal.self, forKey: .baseMultiplier) ?? defaults.baseMultiplier
        healthExponent = try values.decodeIfPresent(Int.self, forKey: .healthExponent) ?? defaults.healthExponent
        postponesBelowHealth = try values.decodeIfPresent(Bool.self, forKey: .postponesBelowHealth) ?? defaults.postponesBelowHealth
        postponeHealth = try values.decodeIfPresent(Int.self, forKey: .postponeHealth) ?? defaults.postponeHealth
        postponesWithLeeches = try values.decodeIfPresent(Bool.self, forKey: .postponesWithLeeches) ?? defaults.postponesWithLeeches
        postponeLeeches = try values.decodeIfPresent(Int.self, forKey: .postponeLeeches) ?? defaults.postponeLeeches
        recentDays = try values.decodeIfPresent(Int.self, forKey: .recentDays) ?? defaults.recentDays
        defaultTier = try values.decodeIfPresent(String.self, forKey: .defaultTier) ?? defaults.defaultTier
    }

    /// The conditions that are on.
    public var autoPostpone: IRAutoPostpone {
        IRAutoPostpone(
            healthBelow: postponesBelowHealth ? postponeHealth : nil, leeches: postponesWithLeeches ? postponeLeeches : nil)
    }
}

extension IRMediaFolder {
    static let studySettingsFile = "_ir2_study.json"

    /// The collection's study settings; the defaults where it has none.
    public var studySettings: IRStudySettings {
        (try? json(Self.studySettingsFile)) ?? IRStudySettings()
    }

    public func setStudySettings(_ settings: IRStudySettings) throws {
        try writeJSON(Self.studySettingsFile, settings)
    }
}
