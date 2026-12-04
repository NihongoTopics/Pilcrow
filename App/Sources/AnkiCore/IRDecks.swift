import Foundation

/// Pilcrow's decks. People see Tiers, not decks: Pilcrow studies IR2 as a
/// whole, as if it were selected in Anki, so its cards come from every Tier.
public enum IRDecks {
    public static let root = "IR2"
    /// The Tier decks' names under the parent, as the add-on names them (core.PBIR_LIMITS).
    public static let tierNames = (1...8).map { "Tier \($0)" }
    public static let tiers = tierNames.map { "\(root)::\($0)" }

    /// Each Tier deck's own daily limits (the deck options' "This deck"), new
    /// cards and reviews, as the add-on gives them (core.PBIR_LIMITS, which
    /// PBIR ▸ New Deck sets).
    public static let limits: [String: DailyLimits] = Dictionary(uniqueKeysWithValues: zip(tiers, [
        DailyLimits(new: 128, review: 128), DailyLimits(new: 64, review: 128), DailyLimits(new: 32, review: 128),
        DailyLimits(new: 16, review: 128), DailyLimits(new: 8, review: 128), DailyLimits(new: 4, review: 128),
        DailyLimits(new: 2, review: 128), DailyLimits(new: 1, review: 128),
    ]))

    /// Pilcrow's preset: how it schedules, which is part of the app, not a
    /// setting. It has the add-on's name for it (core.PBIR_PRESET).
    public static let presetName = "PBIR"

    /// The preset's Maximum Answer Seconds (core.PBIR_PRESET_VALUES' maxTaken):
    /// the longest an answer counts, where the answer timer stops.
    public static let maxAnswerSeconds = 600

    /// The preset's Leech Threshold (core.PBIR_PRESET_VALUES' leechFails): at
    /// its third lapse a card becomes a leech, and Anki suspends it.
    public static let leechThreshold = 3

    /// Pilcrow's scheduling, where it differs from a new preset's options: the
    /// add-on's (core.PBIR_PRESET_VALUES), in Anki's own keys for its options
    /// (Anki's deck config, as Python add-ons see it). Review Sort Order is a
    /// new preset's, Due date, then random, so a day's reviews mix documents;
    /// a reminder's cards of one day come in random order with them.
    static var presetValues: [String: Any] {
        [
            "maxTaken": maxAnswerSeconds, "timer": 1,
            "new": ["bury": true, "delays": [10080.0], "initialFactor": 1500, "ints": [47, 337, 0], "perDay": 256],
            "rev": ["bury": true, "ease4": 2.0, "hardFactor": 0.99, "ivlFct": 0.8, "perDay": 512],
            "lapse": ["delays": [10080.0, 15840.0, 18720.0], "leechAction": 0, "leechFails": leechThreshold, "minInt": 17],
            "newSortOrder": 1, "buryInterdayLearning": true,
        ]
    }

    /// Every deck's ID by its name in lowercase, as Anki compares deck names without regard to case.
    private static func ids(_ backend: Backend) throws -> [String: Int64] {
        Dictionary(try backend.deckNames().map { ($0.name.lowercased(), $0.id) }) { first, _ in first }
    }

    /// The Tier decks' IDs, Tier 1's first; none for a Tier the collection doesn't have.
    static func tierIDs(_ backend: Backend) throws -> [Int64?] {
        let ids = try ids(backend)
        return tiers.map { ids[$0.lowercased()] }
    }

    /// Adds whichever of the decks is missing, gives them all the PBIR preset
    /// and each Tier deck its limits, as the add-on's PBIR ▸ New Deck does
    /// (core.create_pbir_deck), and returns every deck's ID by name. Like the
    /// preset, the limits are Pilcrow's whatever the decks had, and a deck is
    /// written only when they differ. IR2 has no limits of its own in Pilcrow,
    /// so it doesn't take the preset's: its own ("This deck") are the Tiers'
    /// total, which never caps them. Anki compares deck names without regard
    /// to case, so a deck "ir2::tier 1" is Tier 1, and its ID is returned
    /// under Pilcrow's name too.
    public static func ensure(_ backend: Backend) throws -> [String: Int64] {
        let existing = try ids(backend)
        for name in [root] + tiers where existing[name.lowercased()] == nil {
            var deck = try backend.newDeck()
            deck.name = name
            _ = try backend.addDeck(deck)
        }
        let byLowercasedName = try ids(backend)
        let ours = try ([root] + tiers).map { name in
            guard let id = byLowercasedName[name.lowercased()] else { throw BridgeError.panic("no deck \(name)") }
            return (name, id)
        }
        let decks = Dictionary(try backend.deckNames().map { ($0.name, $0.id) } + ours) { _, ours in ours }
        let preset = try preset(backend)
        let total = (new: limits.values.reduce(0) { $0 + $1.new }, review: limits.values.reduce(0) { $0 + $1.review })
        for (name, id) in ours {
            var deck = try backend.getDeck(.with { $0.did = id })
            guard case .normal(var normal)? = deck.kind else { continue }
            let before = normal
            normal.configID = preset
            let own = limits[name] ?? DailyLimits(new: total.new, review: total.review)
            normal.newLimit = own.new
            normal.reviewLimit = own.review
            guard normal != before else { continue }
            deck.kind = .normal(normal)
            _ = try backend.updateDeck(deck)
        }
        return decks
    }

    /// Pilcrow's preset, with exactly Pilcrow's scheduling: a new preset's
    /// options (Anki's add_config) with `presetValues` over them. It is the
    /// preset named PBIR (of several, the one with the lowest ID, as the
    /// add-on's pbir_preset finds it), made if there is none. Whatever options
    /// it had become these, so how Pilcrow schedules doesn't depend on the
    /// collection; it is written only when they differ.
    static func preset(_ backend: Backend) throws -> Int64 {
        guard var preset = try JSONSerialization.jsonObject(with: backend.newDeckConfigLegacy().json) as? [String: Any]
        else { throw BridgeError.panic("unexpected new preset") }
        for (key, value) in presetValues {
            if let values = value as? [String: Any], var options = preset[key] as? [String: Any] {
                options.merge(values) { $1 }
                preset[key] = options
            } else {
                preset[key] = value
            }
        }
        let presets = try JSONSerialization.jsonObject(with: backend.allDeckConfigLegacy().json) as? [[String: Any]] ?? []
        let existing = presets.filter { $0["name"] as? String == presetName }
            .min { (($0["id"] as? NSNumber)?.int64Value ?? 0) < (($1["id"] as? NSNumber)?.int64Value ?? 0) }
        preset["name"] = presetName
        if let existing {
            for key in ["id", "mod", "usn"] { preset[key] = existing[key] }
            if same(preset, existing), let id = (existing["id"] as? NSNumber)?.int64Value { return id }
        }
        return try backend.addOrUpdateDeckConfigLegacy(.with {
            $0.json = try JSONSerialization.data(withJSONObject: preset)
        }).dcid
    }

    /// Whether two of Anki's JSON values are the same; numbers within a
    /// millionth, as Anki keeps some options (0.99) in single precision.
    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (let a as [String: Any], let b as [String: Any]):
            return Set(a.keys) == Set(b.keys) && a.allSatisfy { same($0.value, b[$0.key]) }
        case (let a as [Any], let b as [Any]):
            return a.count == b.count && zip(a, b).allSatisfy { same($0, $1) }
        case (let a as NSNumber, let b as NSNumber):
            return abs(a.doubleValue - b.doubleValue) < 1e-6
        case (let a as String, let b as String):
            return a == b
        case (is NSNull, is NSNull), (nil, nil):
            return true
        default:
            return false
        }
    }
}
