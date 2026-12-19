import Foundation
#if os(Windows)
import WinSDK
#endif

/// Copies the Tier decks from one collection to another: Anki's PBIR deck to
/// Pilcrow's IR2, or back (File ▸ Copy PBIR Decks from Anki… and to Anki…).
/// The target's collection file is replaced only once the copy has succeeded,
/// and the document files it was given are put back if it fails, so a failure
/// leaves both collections as they were.
///
/// 1. Both collections and their media folders are backed up first, as they
///    are, into a folder of their own under `backups`.
/// 2. In a throwaway copy of the source, only the Tier decks are kept, with
///    their cards, those cards' notes, and IR2's note types; everything else
///    goes, the parent's own cards and its other subdecks (the add-on's Trash)
///    too. Cards in filtered decks go home first. An IR2 note type the target
///    has under another ID (one that Pilcrow made, as it makes a note type the
///    first time it needs it) gives its notes to the target's, which has the
///    same fields; otherwise Anki's importer would add a second note type with
///    the name and a "+", which the add-on wouldn't know. The parent takes the
///    target's name, and the copy is exported with Anki's .apkg exporter, with
///    scheduling and review history, without presets.
/// 3. The document files (`_ir2_<id>.html`, `.orig.html`, `.pdf`, `.bib`, and every file in
///    the media folder that a document shows), and the files of the dossiers, the
///    favorites, Get Info's info, the names Settings ▸ Citations gives entry types and
///    Settings ▸ General's study settings (`_ir2_dossiers.json`, `_ir2_favorites.json`,
///    `_ir2_info.json`, `_ir2_citation_types.json`, `_ir2_study.json`), are copied to the
///    target's media folder where they are missing or different, whether the
///    document has cards or not: a document whose cards were all discarded is
///    still one. Anki and the add-on only keep those five files, so Anki's
///    media sync carries them from one Mac to another.
///    A document deleted in the source isn't copied, and once the package is
///    imported, its files go to the target's media trash (media.trash, beside
///    the media folder), as Anki's media sync deletes a file deleted
///    elsewhere, unless a note of the target still has a card of it outside
///    the Trash deck. Deleted in the source means deleted by Pilcrow's Delete
///    from Collection (its files are in the source's media trash and not in
///    its media folder) or moved to the Trash deck, the parent's subdeck that
///    PBIR ▸ New Deck makes and PBIR ▸ Move Document deletes a document into
///    (every card of its notes is there). A PDF removed from a document in the
///    source (in its media trash and not in its media folder) goes to the
///    target's media trash too.
/// 4. In a copy of the target, the Tier decks' cards are removed (Anki removes
///    notes left without cards), and the package is imported with Anki's
///    importer, which keeps the notes' and cards' IDs when they are free, and
///    moves due days to the target's count of days; those of suspended and
///    buried learning cards, which it leaves, are moved after it. The removed
///    cards and notes get graves of their own to sync, and those the package
///    brings back get none, as Anki's undo leaves a restored card. A
///    Tier deck the source doesn't have is left empty. The importer would
///    write the source's deck settings into the target's decks, so the parent
///    and the Tier decks get their own back: the add-on's limits and presets
///    in Anki, which Pilcrow doesn't have, stay as they were. A Tier deck
///    missing from the target is added first, as the add-on's PBIR ▸ New Deck
///    makes one (the parent's preset and the add-on's limits, `IRDecks.limits`).
/// 5. The parent and the Tier decks take the source's counts of what was
///    studied today, which the package doesn't carry, so the daily limits
///    leave the target as much to study today as the source.
/// 6. The package carries the review history of the cards it has; the cards
///    the source deleted (Discard, the cleanup after rating) bring theirs too,
///    as Anki keeps a deleted card's history: those the target's Tier decks
///    had, and, from a source that has nothing but the Tier decks (Pilcrow),
///    every one the target doesn't have.
/// 7. The target numbers its next new card after the source's last one,
///    whichever is later (Anki's importer leaves the number as it was), so a
///    card made after the copy queues where the source would put it: after
///    the new cards the source had.
/// 8. The copy replaces the target's collection file.
///
/// Calls block, so run them off the main actor.
public enum DeckCopy {
    /// One side of the copy.
    public struct Place: Sendable {
        /// "Anki" or "Pilcrow", for messages and the backup's folder.
        public let name: String
        public let collection: URL
        public let root: String

        public init(name: String, collection: URL, root: String) {
            self.name = name
            self.collection = collection
            self.root = root
        }

        public var folder: URL { collection.deletingLastPathComponent() }
        public var media: URL { folder.appending(path: "collection.media") }
        var mediaDB: URL { folder.appending(path: "collection.media.db2") }
    }

    public struct Summary: Sendable {
        /// The Tier decks the source has, by their name under the parent ("Tier 2").
        public let copied: [String]
        /// The Tier decks the source doesn't have, left empty in the target.
        public let emptied: [String]
        /// The cards now in the target's Tier decks.
        public let cards: Int
        /// The document files copied (new or changed).
        public let documentFiles: Int
        public let backup: URL
    }

    public enum Failure: Error, LocalizedError {
        case noCollection(Place)
        case notClosed(Place)
        case noRoot(Place)
        /// The target has an IR2 note type of this name with other fields, or its ID is another note type's in the source.
        case notetypeDiffers(String, source: Place, target: Place)

        public var errorDescription: String? {
            switch self {
            case .noCollection(let place): "\(place.name) has no collection at \(place.collection.path)."
            case .notClosed(let place):
                "\(place.name)’s collection has changes that aren’t in its file yet (in the -wal file beside it). Open and quit \(place.name) once, then try again."
            case .noRoot(let place): "\(place.name) has no \(place.root) deck."
            case .notetypeDiffers(let name, let source, let target):
                "The note type “\(name)” isn’t the same in \(source.name) and \(target.name), so its notes can’t be copied."
            }
        }
    }

    /// A failure after the backups were made.
    public struct BackedUp: Error, LocalizedError {
        public let reason: Error
        public let backup: URL

        public var errorDescription: String? {
            #if os(Linux) || os(Windows)
            return "\(reason.localizedDescription) Both collections were backed up first, in \(backup.path)."
            #else
            return "\(reason.localizedDescription) Both collections were backed up first, in \((backup.path as NSString).abbreviatingWithTildeInPath)."
            #endif
        }
    }

    public static func run(from source: Place, to target: Place, backups: URL) throws -> Summary {
        let files = FileManager.default
        for place in [source, target] {
            guard files.fileExists(atPath: place.collection.path) else { throw Failure.noCollection(place) }
            // SQLite empties the -wal file into the collection when the last connection closes.
            // The size is a UInt where Foundation isn't Apple's, so `as? Int` alone would find none.
            let walSize = try? files.attributesOfItem(atPath: place.collection.path + "-wal")[.size]
            let wal = (walSize as? Int) ?? (walSize as? UInt).map { Int($0) } ?? 0
            guard wal == 0 else { throw Failure.notClosed(place) }
        }

        // As screenshots are named: "2026-10-26 12.30.05".
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: .current))
        // A second copy within the same second gets a number, as Finder numbers a duplicate's name.
        let name = "\(stamp) \(source.name) to \(target.name)"
        var backup = backups.appending(path: name), number = 1
        while files.fileExists(atPath: backup.path) {
            number += 1
            backup = backups.appending(path: "\(name) \(number)")
        }
        for place in [source, target] {
            let folder = backup.appending(path: place.name)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            // On APFS, copies are clones: quick, and they take no room until a file changes.
            try files.copyItem(at: place.collection, to: folder.appending(path: "collection.anki2"))
            if files.fileExists(atPath: place.media.path) {
                try files.copyItem(at: place.media, to: folder.appending(path: "collection.media"))
            }
        }

        let staging = files.temporaryDirectory.appending(path: "DeckCopy-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        // The document files written to the target's media folder or moved to its media trash, put back
        // from the backup if the copy fails.
        var written: [String] = [], trashed: [String] = []
        let deleted = deletions(source)
        do {
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            let package = staging.appending(path: "Tier decks.apkg")
            // The copy of the target that takes the source's Tier decks, and then the target's place.
            let copy = staging.appending(path: "target.anki2")
            try files.copyItem(at: backup.appending(path: "\(target.name)/collection.anki2"), to: copy)
            let backend = try open(copy, media: target.media, mediaDB: target.mediaDB)
            let outcome = Result { () throws -> (Exported, Int) in
                let exported = try export(
                    Place(name: source.name, collection: backup.appending(path: "\(source.name)/collection.anki2"), root: source.root),
                    to: package, as: target, notetypes: try irNotetypes(backend), staging: staging)
                return (exported, try replace(
                    target, in: backend, with: package, exported, documentsFrom: source.media,
                    deleted: deleted.documents.union(exported.trashed), removedAttachments: deleted.attachments,
                    written: &written, trashed: &trashed))
            }
            let closed = Result { try backend.closeCollection(.init()) }
            let (exported, cards) = try outcome.get()
            try closed.get()
            // SQLite has emptied the copy's -wal file into it on closing; the target's own are empty (checked above).
            for suffix in ["-wal", "-shm"] { try? files.removeItem(atPath: target.collection.path + suffix) }
            #if os(Linux)
            // Linux: Foundation's replaceItemAt deleted the target and failed here; rename(2) replaces it in one step.
            if rename(copy.path, target.collection.path) != 0 {
                try? files.removeItem(at: target.collection)
                try files.moveItem(at: copy, to: target.collection)
            }
            #elseif os(Windows)
            // Windows: Foundation's replaceItemAt isn't implemented there (it stops the program); MoveFileExW replaces
            // the target in one step, as rename(2) does, copying if the staging folder is on another drive.
            let replaced = copy.path.withCString(encodedAs: UTF16.self) { from in
                target.collection.path.withCString(encodedAs: UTF16.self) { to in
                    MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED | MOVEFILE_WRITE_THROUGH))
                }
            }
            if !replaced {
                try? files.removeItem(at: target.collection)
                try files.moveItem(at: copy, to: target.collection)
            }
            #else
            _ = try files.replaceItemAt(target.collection, withItemAt: copy)
            #endif
            return Summary(
                copied: exported.tiers, emptied: IRDecks.tierNames.filter { !exported.tiers.contains($0) }, cards: cards,
                documentFiles: written.count, backup: backup)
        } catch {
            let media = backup.appending(path: "\(target.name)/collection.media")
            for name in written + trashed {
                try? files.removeItem(at: target.media.appending(path: name))
                try? files.copyItem(at: media.appending(path: name), to: target.media.appending(path: name))
            }
            throw BackedUp(reason: error, backup: backup)
        }
    }

    // MARK: - Anki's profiles

    /// Anki's profiles in Anki's folder (Anki2): the folders that have a
    /// collection, by name in Finder's order, and the one whose collection
    /// changed last. Anki writes a profile's collection when it closes the
    /// profile, so the collection changed last is the profile Anki had open
    /// last, which Anki opens next.
    public static func profiles(in folder: URL) -> (names: [String], latest: String?) {
        let files = FileManager.default
        var changed: [String: Date] = [:]
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let collection = folder.appending(path: "\(name)/collection.anki2").path
            guard files.fileExists(atPath: collection) else { continue }
            changed[name] = (try? files.attributesOfItem(atPath: collection)[.modificationDate] as? Date) ?? .distantPast
        }
        let names = changed.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return (names, names.max { changed[$0]! < changed[$1]! })
    }

    // MARK: - Documents

    /// Copies each document's files where the target has none or different
    /// ones, but not those of the documents `except` (deleted in the source),
    /// adding to `written` the name of each before it is written.
    static func copyDocumentFiles(
        from source: URL, to target: URL, except deleted: Set<String> = [], written: inout [String]
    ) throws {
        let files = FileManager.default
        let names = try files.contentsOfDirectory(atPath: source.path)
            .filter { name in name.hasPrefix("_ir2_") && !deleted.contains(documentID(ofFile: name) ?? "") }
        var wanted = Set(names)
        for name in names where name.hasSuffix(".html") {
            guard let html = try? String(contentsOf: source.appending(path: name), encoding: .utf8) else { continue }
            wanted.formUnion(localFiles(in: html).filter { files.fileExists(atPath: source.appending(path: $0).path) })
        }
        for name in wanted.sorted() {
            let from = source.appending(path: name), to = target.appending(path: name)
            let data = try Data(contentsOf: from)
            if let existing = try? Data(contentsOf: to), existing == data { continue }
            written.append(name)
            // A new file with the time of now, so Anki's media sync notices it (as IRStore writes documents).
            try data.write(to: to, options: .atomic)
        }
    }

    /// The document an IR2 file belongs to: `_ir2_<id>.html`, `_ir2_<id>.orig.html`,
    /// its PDF and citation, `_ir2_<id>.pdf` and `_ir2_<id>.bib`, and the images import stored,
    /// `_ir2_<id>_0001.png` and so on.
    static func documentID(ofFile name: String) -> String? {
        name.wholeMatch(of: /_ir2_([0-9a-z]+)(?:\.orig\.html|\.html|\.pdf|\.bib|_.+)/).map { String($0.1) }
    }

    /// What Pilcrow deleted in a place, by its media trash (media.trash, where
    /// Anki's trashMediaFiles moves files, beside the media folder): the
    /// documents deleted by Delete from Collection, whose files are there and
    /// not in the media folder, and the PDFs and citations removed from documents still there.
    static func deletions(_ place: Place) -> (documents: Set<String>, attachments: Set<String>) {
        let files = FileManager.default
        let trash = (try? files.contentsOfDirectory(atPath: place.folder.appending(path: "media.trash").path)) ?? []
        let present = Set((try? files.contentsOfDirectory(atPath: place.media.path)) ?? [])
        let documents = Set(trash.compactMap { (name: String) -> String? in
            guard name.hasSuffix(".html"), let id = documentID(ofFile: name),
                !present.contains("_ir2_\(id).html"), !present.contains("_ir2_\(id).orig.html")
            else { return nil }
            return id
        })
        let attachments = Set(trash.filter { name in
            IRAttachment.allCases.contains { name.hasSuffix(".\($0.rawValue)") } && !present.contains(name)
                && !documents.contains(documentID(ofFile: name) ?? "")
        })
        return (documents, attachments)
    }

    /// The parent's Trash deck, which PBIR ▸ New Deck makes: nil if it has none.
    private static func trashDeck(_ backend: Backend, root: Anki_Decks_DeckNameId) throws -> Int64? {
        try backend.deckNames().first { $0.name.lowercased() == "\(root.name)::Trash".lowercased() }?.id
    }

    /// Whether a note of the document has a card outside the Trash deck: in
    /// its home deck, for a card in a filtered deck.
    private static func keeps(_ docID: String, _ backend: Backend, trash: Int64?) throws -> Bool {
        let cards = try backend.cardIDs(matching: IRStore.search(forCardsOf: docID))
        guard let trash, !cards.isEmpty else { return !cards.isEmpty }
        let outside = try backend.query(
            "select count() from cards where id in (\(cards.map(String.init).joined(separator: ", ")))"
                + " and (case when odid != 0 then odid else did end) != ?", [trash])
        return ((outside.first?.first as? NSNumber)?.intValue ?? 0) > 0
    }

    /// The documents moved to the Trash deck to be deleted (PBIR ▸ Move
    /// Document): every card of their notes is there.
    private static func trashedDocuments(_ backend: Backend, root: Anki_Decks_DeckNameId) throws -> Set<String> {
        guard let trash = try trashDeck(backend, root: root) else { return [] }
        var docField: [Int64: Int] = [:]
        for notetype in try irNotetypes(backend).values {
            let names = (notetype["flds"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "" }
            docField[id(notetype)] = names.firstIndex(of: "DocId")
        }
        var documents = Set<String>()
        for nid in try backend.noteIDs(matching: "did:\(trash) \(IRStore.notesSearch)") {
            let note = try backend.getNote(.with { $0.nid = nid })
            guard let index = docField[note.notetypeID], index < note.fields.count else { continue }
            documents.insert(note.fields[index].trimmingCharacters(in: .whitespaces))
        }
        return try documents.filter { try !keeps($0, backend, trash: trash) }
    }

    /// The media files a document shows: the `src` of its elements, when it is
    /// a file name with no scheme or folder. A page with a <base> (a web page,
    /// imported with its address) takes even those from the web.
    static func localFiles(in html: String) -> Set<String> {
        guard html.firstMatch(of: /<base\b/.ignoresCase()) == nil else { return [] }
        var names = Set<String>()
        for match in html.matches(of: /\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/.ignoresCase()) {
            guard let quoted = match.1 ?? match.2 ?? match.3 else { continue }
            let source = IRStore.plainText(String(quoted))
            let path = source.firstMatch(of: /^[^?#]*/).map { String($0.0) } ?? source
            guard let name = path.removingPercentEncoding, !name.isEmpty, !name.contains("/"), !name.contains(":"),
                name != "." && name != ".."
            else { continue }
            names.insert(name)
        }
        return names
    }

    // MARK: - Studied today

    /// What a deck has studied today: Anki's counts for the daily limits (`Deck.Common`).
    struct Studied {
        var new: Int32 = 0
        var review: Int32 = 0
        var learning: Int32 = 0
        var milliseconds: Int32 = 0
    }

    /// The source's counts of the parent (under "") and the Tier decks (under
    /// their name under it); a deck with counts from another day has none.
    private static func studiedToday(_ backend: Backend, root: Int64, tiers: [String: Int64]) throws -> [String: Studied] {
        let today = try backend.schedTimingToday().daysElapsed
        var studied: [String: Studied] = [:]
        for (name, id) in tiers.merging(["": root], uniquingKeysWith: { tier, _ in tier }) {
            let common = try backend.getDeck(.with { $0.did = id }).common
            guard common.lastDayStudied == today else { continue }
            studied[name] = Studied(
                new: common.newStudied, review: common.reviewStudied, learning: common.learningStudied,
                milliseconds: common.millisecondsStudied)
        }
        return studied
    }

    // MARK: - Collections

    private static func open(_ collection: URL, media: URL, mediaDB: URL) throws -> Backend {
        let backend = try Backend(preferredLanguages: ["en"])
        try backend.openCollection(at: collection, mediaFolder: media, mediaDatabase: mediaDB)
        return backend
    }

    /// The parent and the Tier decks it has, by their name under it.
    private static func decks(_ backend: Backend, _ place: Place) throws -> (root: Anki_Decks_DeckNameId, tiers: [String: Int64]) {
        let names = try backend.deckNames()
        // Anki compares deck names without regard to case.
        guard let root = names.first(where: { $0.name.lowercased() == place.root.lowercased() }) else {
            throw Failure.noRoot(place)
        }
        var tiers: [String: Int64] = [:]
        for tier in IRDecks.tierNames {
            if let deck = names.first(where: { $0.name.lowercased() == "\(root.name)::\(tier)".lowercased() }) {
                tiers[tier] = deck.id
            }
        }
        return (root, tiers)
    }

    /// Cards whose home deck is one of `decks`, without their subdecks.
    private static func cards(in decks: some Collection<Int64>, _ backend: Backend) throws -> [Int64] {
        guard !decks.isEmpty else { return [] }
        return try backend.cardIDs(matching: decks.map { "did:\($0)" }.joined(separator: " OR "))
    }

    /// The IR2 note types of a collection, by name, as Anki's Python code
    /// sees them (legacy JSON), with their IDs and their fields' and templates'.
    private static func irNotetypes(_ backend: Backend) throws -> [String: [String: Any]] {
        var notetypes: [String: [String: Any]] = [:]
        for entry in try backend.getNotetypeNamesAndCounts().entries where entry.name.hasPrefix("IR2 ") {
            let json = try backend.getNotetypeLegacy(.with { $0.ntid = entry.id }).json
            notetypes[entry.name] = try JSONSerialization.jsonObject(with: json) as? [String: Any]
        }
        return notetypes
    }

    private static func id(_ notetype: [String: Any]) -> Int64 { (notetype["id"] as? NSNumber)?.int64Value ?? 0 }

    /// Whether two note types' notes fit either: the same kind (standard or
    /// cloze), field names in the same order, and as many templates.
    private static func fit(_ a: [String: Any], _ b: [String: Any]) -> Bool {
        func names(_ notetype: [String: Any]) -> [String] {
            (notetype["flds"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "" }
        }
        return (a["type"] as? Int) == (b["type"] as? Int) && names(a) == names(b)
            && (a["tmpls"] as? [Any])?.count == (b["tmpls"] as? [Any])?.count
    }

    /// The collection's number for its next new card (Anki's nextPos), if it has one.
    private static func nextPosition(_ backend: Backend) -> Int? {
        (try? backend.config("nextPos", as: Int.self)) ?? nil
    }

    /// What the export takes from the source for the target.
    struct Exported {
        /// The Tier decks the source has.
        let tiers: [String]
        /// What the parent and the Tier decks studied today.
        let studied: [String: Studied]
        /// The review history of the cards the source deleted: rows of
        /// id, cid, ease, ivl, lastIvl, factor, time and type.
        let deletedReviews: [[Any]]
        /// Whether the source has cards only in the Tier decks (as Pilcrow), so
        /// that every card it deleted was a Tier deck's.
        let onlyTiers: Bool
        let nextPosition: Int?
        /// The source's day (days since its start), from which the importer moves due days to the target's.
        let today: UInt32
        /// The documents moved to the source's Trash deck (trashedDocuments).
        let trashed: Set<String>
    }

    /// Exports the source's Tier decks, from a throwaway copy of its
    /// collection, under the parent named as the target's; notes of an IR2
    /// note type that `notetypes` (the target's) has under another ID take
    /// the target's.
    private static func export(
        _ source: Place, to package: URL, as target: Place, notetypes: [String: [String: Any]], staging: URL
    ) throws -> Exported {
        let collection = staging.appending(path: "collection.anki2")
        try FileManager.default.copyItem(at: source.collection, to: collection)
        // The backup's media folder, for the files the notes name; exporting only reads it.
        let backend = try open(
            collection, media: source.folder.appending(path: "collection.media"),
            mediaDB: staging.appending(path: "collection.media.db2"))
        defer { try? backend.closeCollection(.init()) }

        let (sourceRoot, tiers) = try decks(backend, source)
        let studied = try studiedToday(backend, root: sourceRoot.id, tiers: tiers)
        let deletedReviews = try backend.query(
            "select id, cid, ease, ivl, lastIvl, factor, time, type from revlog where cid not in (select id from cards)")
        let normal = Set(try backend.deckNames().map(\.id))
        for deck in try backend.deckNames(includingFiltered: true) where !normal.contains(deck.id) {
            _ = try backend.emptyFilteredDeck(.with { $0.did = deck.id })
        }
        // With every card in its home deck.
        let trashed = try trashedDocuments(backend, root: sourceRoot)
        let inTiers = Set(try cards(in: tiers.values, backend))
        let outside = try backend.cardIDs(matching: "").filter { !inTiers.contains($0) }
        _ = try backend.removeCards(.with { $0.cardIds = outside })
        let kept = Set([sourceRoot.id, 1] + tiers.values)
        _ = try backend.removeDecks(.with { $0.dids = try backend.deckNames(includingFiltered: true).map(\.id).filter { !kept.contains($0) } })
        for notetype in try backend.getNotetypeNamesAndCounts().entries where !notetype.name.hasPrefix("IR2 ") {
            _ = try backend.removeNotetype(.with { $0.ntid = notetype.id })
        }
        let ours = try irNotetypes(backend)
        for (name, theirs) in notetypes {
            guard let mine = ours[name], id(mine) != id(theirs) else { continue }
            guard fit(mine, theirs), !ours.values.contains(where: { id($0) == id(theirs) }) else {
                throw Failure.notetypeDiffers(name, source: source, target: target)
            }
            // The notes keep their fields, which are in the same order; the cards their templates.
            try backend.execute("update notes set mid = ? where mid = ?", [[id(theirs), id(mine)]])
            _ = try backend.removeNotetype(.with { $0.ntid = id(mine) })
            _ = try backend.addOrUpdateNotetype(.with {
                $0.json = try JSONSerialization.data(withJSONObject: theirs)
                // With its own ID, and its fields' and templates', by which the importer knows it.
                $0.preserveUsnAndMtime = true
            })
        }
        if sourceRoot.name != target.root {
            _ = try backend.renameDeck(.with {
                $0.deckID = sourceRoot.id
                $0.newName = target.root
            })
        }
        _ = try backend.exportAnkiPackage(.with {
            $0.outPath = package.corePath
            $0.options = .with {
                $0.withScheduling = true
                $0.withDeckConfigs = false
                // Media the notes name; the documents' files are copied already.
                $0.withMedia = true
                $0.legacy = false
            }
            $0.limit = .with { $0.wholeCollection = .init() }
        })
        return Exported(
            tiers: IRDecks.tierNames.filter { tiers[$0] != nil }, studied: studied,
            deletedReviews: deletedReviews, onlyTiers: outside.isEmpty, nextPosition: nextPosition(backend),
            today: try backend.schedTimingToday().daysElapsed, trashed: trashed)
    }

    /// Replaces the Tier decks' cards of the target's copy, open in `backend`
    /// (with the target's media folder), with the package's, once the target is known to have the parent, and
    /// copies the documents' files from `media` to the target's media folder
    /// first, but not those of the documents `deleted` in the source, naming them in `written`; then the rest
    /// of what `exported` brings; then moves the deleted documents' files to the target's media trash, naming
    /// them in `trashed`, unless the target still has a card of them outside its Trash deck, and the PDFs
    /// and citations `removedAttachments` in the source. Returns how many cards the Tier decks have then.
    private static func replace(
        _ target: Place, in backend: Backend, with package: URL, _ exported: Exported, documentsFrom media: URL,
        deleted: Set<String>, removedAttachments: Set<String>, written: inout [String], trashed: inout [String]
    ) throws -> Int {
        let (root, found) = try decks(backend, target)
        var tiers = found
        // Before the import, so the importer finds the documents' images already there and identical.
        try FileManager.default.createDirectory(at: target.media, withIntermediateDirectories: true)
        try copyDocumentFiles(from: media, to: target.media, except: deleted, written: &written)
        let rootDeck = try backend.getDeck(.with { $0.did = root.id })
        for tier in IRDecks.tierNames where tiers[tier] == nil {
            var deck = try backend.newDeck()
            deck.name = "\(root.name)::\(tier)"
            deck.normal.configID = rootDeck.normal.configID
            if let limits = IRDecks.limits["\(IRDecks.root)::\(tier)"] {
                deck.normal.newLimit = limits.new
                deck.normal.reviewLimit = limits.review
            }
            tiers[tier] = try backend.addDeck(deck).id
        }
        // On the target's day: each collection counts days from its own start.
        let today = try backend.schedTimingToday().daysElapsed
        let saved = try ([("", root.id)] + tiers.map { ($0.key, $0.value) }).map { name, id in
            var deck = try backend.getDeck(.with { $0.did = id })
            let counts = exported.studied[name] ?? Studied()
            deck.common.lastDayStudied = today
            deck.common.newStudied = counts.new
            deck.common.reviewStudied = counts.review
            deck.common.learningStudied = counts.learning
            deck.common.millisecondsStudied = counts.milliseconds
            return deck
        }

        // The importer keeps its options as the next import's in the collection's config
        // (rslib/src/import_export/package/apkg/import/mod.rs), so Anki's File ▸ Import would start from these.
        let importChoices = ["mergeNotetypes", "withScheduling", "withDeckConfigs", "updateNotes", "updateNotetypes"].map { key in
            (key, try? backend.getConfigJson(.with { $0.val = key }).json)
        }
        let before = try cards(in: tiers.values, backend)
        // Anki gives a removed card or note a grave only if it has none (storage/graves/add.sql, INSERT OR IGNORE),
        // and a sync sends only graves not yet synced. A card an earlier copy removed and imported again under its ID
        // keeps that removal's grave, synced already, so removing it now would leave AnkiWeb the card, and the sync's
        // count of cards would fail. Its old grave goes first, so the removal gives it one to sync.
        let removed = before.map(String.init).joined(separator: ", ")
        try backend.execute(
            "delete from graves where (type = 0 and oid in (\(removed)))"
                + " or (type = 1 and oid in (select nid from cards where id in (\(removed))))", [[]])
        _ = try backend.removeCards(.with { $0.cardIds = before })
        _ = try backend.importAnkiPackage(.with {
            $0.packagePath = package.corePath
            $0.options = .with {
                $0.mergeNotetypes = false
                // A note the target keeps (it has a card outside the Tier decks) takes the source's fields.
                $0.updateNotes = .always
                // The add-on writes its templates into Anki's note types; the importer leaves them as they are.
                $0.updateNotetypes = .never
                $0.withScheduling = true
                $0.withDeckConfigs = false
            }
        })
        // The importer moves a card's due day from the source's count of days to the target's only for a review
        // card or a card in its day's learning queue (rslib/src/import_export/package/apkg/import/cards.rs,
        // shift_collection_relative_dates). A learning or relearning card that is suspended or buried (a leech
        // that PBIR suspends) has a due day too, unless it is a time (scheduler/timing.rs,
        // is_unix_epoch_timestamp), so it is moved here the same way.
        // A card or note the package brought back under its ID has no grave, as Anki's undo takes away the grave of
        // a card it restores (card/undo.rs): Anki, or the add-on in it, could otherwise never sync its removal later.
        let tierCards = "select id from cards where did in (\(tiers.values.map(String.init).joined(separator: ", ")))"
        try backend.execute(
            "delete from graves where (type = 0 and oid in (\(tierCards)))"
                + " or (type = 1 and oid in (select nid from cards where id in (\(tierCards))))", [[]])
        let delta = Int(exported.today) - Int(today)
        if delta != 0, !tiers.isEmpty {
            try backend.execute(
                "update cards set due = due - ? where did in (\(tiers.values.map(String.init).joined(separator: ", ")))"
                    + " and type in (1, 3) and queue in (-1, -2, -3) and due <= 1000000000",
                [[delta]])
        }
        for (key, json) in importChoices {
            if let json {
                try backend.setConfigJsonNoUndo(.with {
                    $0.key = key
                    $0.valueJson = json
                })
            } else {
                _ = try backend.removeConfig(.with { $0.val = key })
            }
        }
        for deck in saved {
            let now = try backend.getDeck(.with { $0.did = deck.id })
            guard now.name != deck.name || now.kind != deck.kind || now.common != deck.common else { continue }
            _ = try backend.updateDeck(deck)
        }

        // The deleted cards' history, as the importer adds the history of the cards it adds: the entry's own ID,
        // unless the target has it, and to be synced (-1).
        let had = Set(before), present = Set(try backend.cardIDs(matching: ""))
        let deletedReviews = exported.deletedReviews.filter { row in
            guard let cid = (row[1] as? NSNumber)?.int64Value, !present.contains(cid) else { return false }
            return had.contains(cid) || exported.onlyTiers
        }
        try backend.execute(
            "insert or ignore into revlog (id, cid, usn, ease, ivl, lastIvl, factor, time, type) values (?, ?, -1, ?, ?, ?, ?, ?, ?)",
            deletedReviews)
        if let next = exported.nextPosition, next > nextPosition(backend) ?? 0 {
            try backend.setConfig("nextPos", next)
        }

        // The documents deleted in the source, unless a card of the target, outside its Trash deck, still
        // shows them, and the PDFs and citations removed in the source. Anki moves only the files that are there.
        let trash = try trashDeck(backend, root: root)
        let gone = try deleted.filter { try !keeps($0, backend, trash: trash) }
        let files = try FileManager.default.contentsOfDirectory(atPath: target.media.path)
            .filter { gone.contains(documentID(ofFile: $0) ?? "") || removedAttachments.contains($0) }.sorted()
        if !files.isEmpty {
            trashed += files
            try backend.trashMediaFiles(.with { $0.fnames = files })
        }
        return try cards(in: tiers.values, backend).count
    }
}
