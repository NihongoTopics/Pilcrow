#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto  // Linux: swift-crypto, which has CryptoKit's SHA256
#endif
import Foundation
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif
import Synchronization

/// A card of one of IR2's note types, all of which point into a document.
public struct IRCard: Sendable {
    /// The note type, by name.
    public enum Kind: String, Sendable, CaseIterable {
        case paragraph = "IR2 Paragraph"
        case cloze = "IR2 Cloze"
        case basic = "IR2 Basic"
        case trueOrFalse = "IR2 True or False"
        case multipleChoice = "IR2 Multiple Choice"
        case enumeration = "IR2 Enumeration"

        /// Basic, True or False, Multiple Choice and Enumeration (quiz cards)
        /// are made from a paragraph with fields the user writes,
        /// by this name in the card's page and the add-on (core.QUIZ).
        public var quizKey: String? {
            switch self {
            case .paragraph, .cloze: nil
            case .basic: "basic"
            case .trueOrFalse: "tf"
            case .multipleChoice: "mc"
            case .enumeration: "enum"
            }
        }

        public init?(quizKey: String) {
            guard let kind = Self.allCases.first(where: { $0.quizKey == quizKey }) else { return nil }
            self = kind
        }

        /// The fields the user writes, in the add-on's order.
        public var userFields: [String] {
            switch self {
            case .paragraph, .cloze: []
            case .basic: ["Question", "Answer"]
            case .trueOrFalse: ["True", "False"]
            case .multipleChoice: ["Question", "Choices"]
            case .enumeration: ["Question", "Items"]
            }
        }

        /// The name the menus and messages use: Basic, True or False, …
        public var title: String { String(rawValue.dropFirst(4)) }
    }

    public let kind: Kind
    public let noteID: Int64
    public let docID: String
    /// `p12` for a paragraph (and the cards made from it), `p12.c1` for a cloze in it.
    public let anchor: String
    /// The note's fields by name.
    public let fields: [String: String]
    /// Which of the note's cards this is: Enumeration has one per item.
    public let ordinal: Int
    /// The card's deck (outside any filtered deck), where notes made from it
    /// (clozes, extracted paragraphs, Basic and the others) go.
    public var deckID: Int64

    public init(
        kind: Kind, noteID: Int64, docID: String, anchor: String, fields: [String: String], ordinal: Int,
        deckID: Int64
    ) {
        (self.kind, self.noteID, self.docID, self.anchor) = (kind, noteID, docID, anchor)
        (self.fields, self.ordinal, self.deckID) = (fields, ordinal, deckID)
    }

    /// The paragraph the card is in: `p12` for `p12.c1`.
    public var paragraph: String { Self.paragraph(of: anchor) }
    /// The paragraph's HTML, copied from the document; a cloze's has `{{c1::…}}`.
    public var text: String { fields["Text"] ?? "" }

    public static func paragraph(of anchor: String) -> String { String(anchor.prefix { $0 != "." }) }

    /// The IR2 card an Anki card is, from its note and note type; nil for another note type.
    init?(_ card: Anki_Cards_Card, note: Anki_Notes_Note, notetype: Anki_Notetypes_Notetype) {
        guard let kind = Kind(rawValue: notetype.name) else { return nil }
        let fields = Dictionary(zip(notetype.fields.map(\.name), note.fields)) { first, _ in first }
        self.init(
            kind: kind, noteID: note.id, docID: fields["DocId"] ?? "", anchor: fields["AnchorId"] ?? "",
            fields: fields, ordinal: Int(card.templateIdx),
            deckID: card.originalDeckID != 0 ? card.originalDeckID : card.deckID)
    }
}

/// A change to a document, made in the card's page and sent to be saved:
/// the whole new document, and what the notes need to follow it.
///
/// New paragraphs and clozes don't have IDs yet. The page names them with
/// placeholders, which the store replaces (`IRStore.save`): `ir-new-1`,
/// `ir-new-2`, … for new paragraphs, in document order; `<paragraph>.ir-new`
/// for a new cloze; `<paragraph>.ir-m1`, `.ir-m2`, … for clozes that moved
/// into a paragraph (Extract and Merge), numbered after the clozes it has.
public struct IRChange: Sendable, Decodable {
    public enum Kind: String, Sendable, Decodable { case paragraph, cloze }
    public struct Addition: Sendable, Decodable {
        public let kind: Kind
        public let anchor: String
    }

    public var html: String
    /// The new Text of each paragraph and cloze the page changed, by ID.
    public var texts: [String: String] = [:]
    /// Per paragraph, its Text without cloze marks: the Text of a cloze note
    /// of the paragraph whose mark is gone.
    public var plain: [String: String] = [:]
    /// Notes to add, in this order (their cards queue up in this order).
    public var add: [Addition] = []
    /// Cloze notes to point at another ID: old ID → new one.
    public var moved: [String: String] = [:]
    /// Merge: the paragraph taken into `into`. Its paragraph notes are
    /// deleted, and its other notes point at `into`.
    public var merged: String?
    public var into: String?

    public init(html: String, texts: [String: String] = [:], plain: [String: String] = [:]) {
        (self.html, self.texts, self.plain) = (html, texts, plain)
    }

    enum CodingKeys: String, CodingKey { case html, texts, plain, add, moved, merged, into }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        html = try c.decode(String.self, forKey: .html)
        texts = try c.decodeIfPresent([String: String].self, forKey: .texts) ?? [:]
        plain = try c.decodeIfPresent([String: String].self, forKey: .plain) ?? [:]
        add = try c.decodeIfPresent([Addition].self, forKey: .add) ?? []
        moved = try c.decodeIfPresent([String: String].self, forKey: .moved) ?? [:]
        merged = try c.decodeIfPresent(String.self, forKey: .merged)
        into = try c.decodeIfPresent(String.self, forKey: .into)
    }
}

/// A note of a document, as the cleanup after rating needs it (IRStore.tidyNotes).
public struct IRNoteSummary: Sendable, Codable {
    public let id: Int64
    public let kind: String
    public let anchor: String
    /// For a cloze note: whether its Text has cloze 1, as Anki counts clozes.
    public let hasCloze: Bool
}

/// IR2's documents and notes, in the add-on's own format,
/// so the add-on and this app can work on the same collection:
///
/// - each document is two files in the media folder: `_ir2_<id>.orig.html`,
///   the original, written once at import and never changed, and
///   `_ir2_<id>.html`, the document, which edits go into;
/// - each paragraph is a `<div data-ir="pN">` in it, with an
///   "IR2 Paragraph" note; each cloze is a `<span data-cloze="pN.cM">` with
///   an "IR2 Cloze" note. Notes point into the document with DocId and
///   AnchorId; their Text is a copy, rewritten whenever the document changes.
///   Basic, True or False, Multiple Choice and Enumeration notes point at a
///   paragraph and keep what the user wrote in their own fields.
/// - the document's source URL is a comment at its start, `<!-- ir:source URL -->`.
/// - a document can have a PDF, `_ir2_<id>.pdf`, which Pilcrow adds and
///   removes and the add-on leaves as it is.
///
/// Calls block, so run them off the main actor.
public final class IRStore: Sendable {
    public static let paragraphType = IRCard.Kind.paragraph.rawValue
    public static let clozeType = IRCard.Kind.cloze.rawValue

    let backend: Backend
    public let media: IRMediaFolder
    /// Field name → index, per note type.
    private let fieldIndexes = Mutex<[Int64: [String: Int]]>([:])
    /// The kind of IR2 card each note type is, if any.
    private let kinds = Mutex<[Int64: IRCard.Kind?]>([:])
    /// What the browser lists of each original read so far, by its document's ID.
    let originals = Mutex<[String: IROriginal]>([:])

    public init(backend: Backend, media: IRMediaFolder) {
        self.backend = backend
        self.media = media
    }

    // MARK: - Documents

    public func document(_ docID: String) throws -> String {
        try String(contentsOf: media.documentURL(docID), encoding: .utf8)
    }

    /// Written to a temporary file and moved into place, so the media folder's
    /// time changes and Anki's media sync notices the change (the add-on's
    /// core.write_doc does the same).
    private func write(_ html: String, _ docID: String, original: Bool = false) throws {
        try html.write(to: media.documentURL(docID, original: original), atomically: true, encoding: .utf8)
    }

    /// `html` with each picture written into it (a pasted screenshot or image
    /// file, as a `data:` address) stored as a file of the document in the
    /// media folder and named in its place, as import names its images:
    /// `_ir2_<id>_` and the start of the picture's SHA-256, so a picture
    /// saved again is the same file, and Delete from Collection, Copy PBIR
    /// Decks and Check Media treat it as the document's. PNG, JPEG, GIF, WebP
    /// and SVG are kept as they are; any other picture (WebKit pastes TIFF) is
    /// written as PNG. One that can't be read stays as it is (the add-on's
    /// core.store_pasted_images).
    func storingImages(_ html: String, of docID: String) throws -> String {
        guard html.contains("data:image/") else { return html }
        var result = html
        for match in html.matches(of: /src="(data:image\/([\w.+-]+);base64,([^"]*))"/) {
            let address = String(match.1)
            guard result.contains(address),
                let data = Data(base64Encoded: String(match.3).filter { !$0.isWhitespace }), !data.isEmpty,
                let (file, ext) = Self.storable(data, subtype: String(match.2).lowercased())
            else { continue }
            let digest = SHA256.hash(data: file).prefix(8).map { String(format: "%02x", $0) }.joined()
            let name = "_ir2_\(docID)_\(digest).\(ext)"
            let url = media.url.appending(path: name)
            if !FileManager.default.fileExists(atPath: url.path) { try file.write(to: url, options: .atomic) }
            result = result.replacing(address, with: name)
        }
        return result
    }

    /// A picture as it is stored, with its file extension: as it is if it is
    /// in a format web pages use, else as PNG; nil if ImageIO can't read it.
    private static func storable(_ data: Data, subtype: String) -> (Data, String)? {
        let kept = ["png": "png", "jpeg": "jpg", "jpg": "jpg", "gif": "gif", "webp": "webp", "svg+xml": "svg"]
        if let ext = kept[subtype] { return (data, ext) }
        #if os(Windows)
        // Windows: WIC in place of ImageIO (WindowsImage.swift), turned as its orientation says.
        return WindowsImage.png(data).map { ($0, "png") }
        #elseif !canImport(ImageIO)
        // Linux: gdk-pixbuf in place of ImageIO (LinuxImage.swift), turned as its orientation says.
        return LinuxImage.png(data).map { ($0, "png") }
        #else
        let png = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        // With the picture's resolution and orientation.
        CGImageDestinationAddImage(destination, image, CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        return CGImageDestinationFinalize(destination) ? (png as Data, "png") : nil
        #endif
    }

    /// The comment that holds a document's source URL.
    private static var sourceComment: Regex<(Substring, Substring)> { /^\s*<!-- ir:source (.*?) -->\n?/ }

    /// The document's source URL, or "" if it has none (or can't be read).
    public func source(_ docID: String) -> String {
        (try? document(docID)).flatMap(Self.source(in:)) ?? ""
    }

    /// The source URL in a document's text, or its start.
    static func source(in html: String) -> String? {
        html.firstMatch(of: sourceComment).map { String($0.1) }
    }

    /// Get Info's Source: the document's source comment, or
    /// none if `url` is empty. White space around the URL, and "-->" that
    /// would end the comment, are left out, as at import. The original and
    /// the notes don't change. Returns whether the document changed.
    @discardableResult
    public func setSource(_ docID: String, _ url: String) throws -> Bool {
        let html = try document(docID)
        let body = html.firstMatch(of: Self.sourceComment).map { String(html[$0.range.upperBound...]) } ?? html
        let new = Self.withSource(body, url)
        if new != html { try write(new, docID) }
        return new != html
    }

    // MARK: - Attachments

    public func has(_ attachment: IRAttachment, _ docID: String) -> Bool {
        FileManager.default.fileExists(atPath: media.url(of: attachment, docID).path)
    }

    /// Adds a copy of a file to the document, in place of the one it had, if
    /// any. Written to a temporary file and moved into place, as the document
    /// is (write), so Anki's media sync notices the change.
    public func set(_ attachment: IRAttachment, _ docID: String, from file: URL) throws {
        try Data(contentsOf: file).write(to: media.url(of: attachment, docID), options: .atomic)
    }

    /// Removes the document's file into Anki's media trash, as Delete from
    /// Collection removes a document's files, so a copy to Anki or a media
    /// sync removes it there too.
    public func remove(_ attachment: IRAttachment, _ docID: String) throws {
        guard has(attachment, docID) else { return }
        try backend.trashMediaFiles(.with { $0.fnames = [media.url(of: attachment, docID).lastPathComponent] })
    }

    private static func withSource(_ body: String, _ url: String) -> String {
        let url = url.replacing("-->", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (url.isEmpty ? "" : "<!-- ir:source \(url) -->\n") + body
    }

    /// Adds a document whose paragraphs are already wrapped and numbered, and
    /// one note per paragraph in document order, so the new cards queue up in
    /// reading order. Returns the document's ID.
    ///
    /// `images` are the article's images, embedded or fetched from the web,
    /// which the document and paragraphs name by their placeholders: each is
    /// written to the media folder as `_ir2_<docid>_0001.png` and so on, and
    /// named by that, as the add-on does (core.store_images). The underscore
    /// keeps Check Media from counting them as unused.
    public func importDocument(
        html body: String, paragraphs: [(id: String, html: String)],
        images: [(placeholder: String, data: Data, ext: String)] = [], source: String, deckID: Int64
    ) throws -> String {
        let docID = String(Int64(Date.now.timeIntervalSince1970 * 1000), radix: 16)
        var body = body, paragraphs = paragraphs
        for (index, image) in images.enumerated() {
            let name = "_ir2_\(docID)_\(String(format: "%04d", index + 1)).\(image.ext)"
            try image.data.write(to: media.url.appending(path: name), options: .atomic)
            body = body.replacing(image.placeholder, with: name)
            paragraphs = paragraphs.map { ($0.id, $0.html.replacing(image.placeholder, with: name)) }
        }
        let html = Self.withSource(body, source)
        try write(html, docID, original: true)
        try write(html, docID)
        let notetype = try notetypeID(Self.paragraphType)
        let requests = try paragraphs.map { paragraph in
            let note = try newNote(notetype, ["DocId": docID, "AnchorId": paragraph.id, "Text": paragraph.html])
            return Anki_Notes_AddNoteRequest.with {
                $0.note = note
                $0.deckID = deckID
            }
        }
        _ = try backend.addNotes(.with { $0.requests = requests })
        return docID
    }

    /// Writes the document and brings the notes in line with it
    /// (IRChange). Returns the IDs given to the change's placeholders.
    @discardableResult
    public func save(docID: String, change: IRChange, deckID: Int64) throws -> [String: String] {
        // Pictures pasted or dropped into the paragraph become files.
        var change = change
        change.html = try storingImages(change.html, of: docID)
        change.texts = try change.texts.mapValues { try storingImages($0, of: docID) }
        change.plain = try change.plain.mapValues { try storingImages($0, of: docID) }
        let placeholders = Set(change.add.map(\.anchor) + change.moved.values)
        // Only the notes of the paragraphs that changed, unless a new ID has
        // to be found: a document can have thousands of notes.
        var paragraphs = Set((Array(change.texts.keys) + Array(change.plain.keys) + Array(change.moved.keys)).map(IRCard.paragraph(of:)))
        if let merged = change.merged { paragraphs.insert(merged) }
        if let into = change.into { paragraphs.insert(into) }
        let notes = try notes(of: docID, paragraphs: placeholders.isEmpty ? paragraphs.filter { !Self.isPlaceholder($0) } : nil)
        let anchors = notes.map { anchor(of: $0) }

        var ids: [String: String] = [:]
        // New paragraphs: after the highest number the document or its notes use.
        let newParagraphs = placeholders.map(IRCard.paragraph(of:)).filter(Self.isPlaceholder)
        if !newParagraphs.isEmpty {
            var highest = (change.html.matches(of: /data-ir="p(\d+)"/).map { $0.1 } + anchors.compactMap {
                IRCard.paragraph(of: $0).wholeMatch(of: /p(\d+)/)?.1
            }).compactMap { Int($0) }.max() ?? 0
            for placeholder in Set(newParagraphs).sorted(by: Self.inOrder) {
                highest += 1
                ids[placeholder] = "p\(highest)"
            }
        }
        let resolve = { (id: String) in
            let para = IRCard.paragraph(of: id)
            return (ids[para] ?? para) + id.dropFirst(para.count)
        }
        let marks = change.html.matches(of: /data-cloze="([^"]*)"/).map { String($0.1) }
        let clozeAnchors = Set(marks + notes.filter { kind(of: $0) == .cloze }.map { anchor(of: $0) })
        // A new cloze: the paragraph's first number that no mark or note uses.
        for placeholder in placeholders where placeholder.hasSuffix(".ir-new") {
            let para = resolve(IRCard.paragraph(of: placeholder))
            var n = 1
            while clozeAnchors.contains("\(para).c\(n)") { n += 1 }
            ids[placeholder] = "\(para).c\(n)"
        }
        // Clozes that moved: after the highest number the paragraph's marks and notes use.
        var next: [String: Int] = [:]
        func nextCloze(_ para: String) -> String {
            if next[para] == nil {
                next[para] = clozeAnchors.filter { IRCard.paragraph(of: $0) == para }.compactMap {
                    $0.firstMatch(of: /\.c(\d+)$/).flatMap { Int($0.1) }
                }.max() ?? 0
            }
            next[para]! += 1
            return "\(para).c\(next[para]!)"
        }
        for placeholder in Set(change.moved.values).sorted(by: Self.inOrder) where ids[placeholder] == nil {
            ids[placeholder] = nextCloze(resolve(IRCard.paragraph(of: placeholder)))
        }

        var html = change.html
        var texts = change.texts, plain = change.plain
        for (placeholder, id) in ids {
            html = html.replacing("\"\(placeholder)\"", with: "\"\(id)\"")
            texts = Dictionary(texts.map { key, text in
                (key == placeholder ? id : key, text.replacing("\"\(placeholder)\"", with: "\"\(id)\""))
            }) { first, _ in first }
            plain = Dictionary(plain.map { ($0 == placeholder ? id : $0, $1) }) { first, _ in first }
        }
        try write(html, docID)

        // Text is copied from the document, which Anki's undo doesn't cover,
        // so rewriting it isn't an undo step either.
        var removed: [Int64] = []
        var changed: [Anki_Notes_Note] = []
        // In anchor order, so a merged paragraph's clozes keep their order.
        for var note in notes.sorted(by: { Self.inOrder(anchor(of: $0), anchor(of: $1)) }) {
            let old = anchor(of: note)
            var anchor = old
            switch kind(of: note) {
            case .cloze:
                if let placeholder = change.moved[old] {
                    anchor = ids[placeholder] ?? placeholder
                } else if let merged = change.merged, let into = change.into, IRCard.paragraph(of: old) == merged {
                    // A cloze note of the merged paragraph whose mark is gone
                    // doesn't stay pointing at a paragraph that no longer exists.
                    anchor = nextCloze(into)
                }
            case .paragraph where old == change.merged:
                removed.append(note.id)
                continue
            case nil:
                continue
            default:
                if old == change.merged, let into = change.into { anchor = into }
            }
            let text = kind(of: note) == .cloze ? texts[anchor] ?? plain[IRCard.paragraph(of: anchor)] : texts[anchor]
            guard anchor != old || text != nil else { continue }
            let original = note
            if anchor != old { try setField(&note, "AnchorId", anchor) }
            if let text { try setField(&note, "Text", text) }
            if note != original { changed.append(note) }
        }
        if !changed.isEmpty {
            _ = try backend.updateNotes(.with {
                $0.notes = changed
                $0.skipUndoEntry = true
            })
        }
        try removeNotes(removed)
        for addition in change.add {
            let anchor = ids[addition.anchor] ?? addition.anchor
            let type = addition.kind == .paragraph ? Self.paragraphType : Self.clozeType
            let note = try newNote(try notetypeID(type), [
                "DocId": docID, "AnchorId": anchor, "Text": texts[anchor] ?? "",
            ])
            _ = try backend.addNote(.with {
                $0.note = note
                $0.deckID = deckID
            })
        }
        return ids
    }

    /// Moves the cards of all the document's IR2 notes to a deck, as Anki's
    /// Change Deck does: a card in a filtered deck comes out of it, and a card
    /// whose own deck is already that deck isn't touched. The document doesn't
    /// change. Returns how many cards moved.
    public func move(docID: String, to deckID: Int64) throws -> Int {
        // did: matches a card's own deck as well as a filtered deck it is in.
        let cards = try backend.cardIDs(matching: Self.search(forCardsOf: docID) + " -did:\(deckID)")
        if !cards.isEmpty {
            _ = try backend.setDeck(.with {
                $0.cardIds = cards
                $0.deckID = deckID
            })
        }
        return cards.count
    }

    /// File ▸ Postpone Document: the document's cards start over, as Anki's
    /// Reset does them (Forget, with its repetition and lapse counts reset
    /// and no position restored), at the end of the new card queue: its
    /// paragraph cards in its order, then the cards made from its
    /// paragraphs, by their paragraph in its order and then in the order they
    /// were made, so it is read again from the start once the other new cards
    /// have been. Mature cards that aren't overdue, which Comprehension counts,
    /// keep their schedule. Cards whose paragraph is gone from the document
    /// come after the others of their kind. A card in a filtered deck comes
    /// out of it; the review log keeps the card's reviews, and the reset, as
    /// Anki's does. A suspended card, such as a leech, is new again too, and
    /// its note loses the tag `leech` that Anki gives a leech's note (the
    /// scheduler's add_leech_tag), which, with its lapses gone, it no longer
    /// is; Anki tags it again if it becomes one again. The cards it reset are
    /// then buried, as Anki's Bury Card does (a suspended card is no longer
    /// suspended by then), so none comes up again the day the document is set
    /// aside, however few new cards there are; Anki unburies them when the
    /// next day starts. Returns how many cards it reset.
    @discardableResult
    public func postpone(docID: String) throws -> Int {
        let timing = try backend.schedTimingToday()
        let cards = try irCards(backend.cards(matching: Self.search(forCardsOf: docID)))
            .filter { !$0.1.isMature || $0.1.isOverdue(timing) }
        let positions = Dictionary(Self.anchors(in: (try? document(docID)) ?? "").enumerated().map { ($1, $0) }) { a, _ in a }
        // Card IDs are creation times.
        func key(_ card: (IRCard, Anki_Cards_Card)) -> (Int, Int, Int64) {
            (card.0.kind == .paragraph ? 0 : 1, positions[card.0.paragraph] ?? .max, card.1.id)
        }
        let postponed = cards.sorted { key($0) < key($1) }.map(\.1)
        guard !postponed.isEmpty else { return 0 }
        _ = try backend.scheduleCardsAsNew(.with {
            $0.cardIds = postponed.map(\.id)
            $0.log = true
            $0.resetCounts = true
        })
        _ = try backend.removeNoteTags(.with {
            $0.noteIds = Array(Set(postponed.map(\.noteID)))
            $0.tags = "leech"
        })
        _ = try backend.buryOrSuspendCards(.with {
            $0.cardIds = postponed.map(\.id)
            $0.mode = .buryUser
        })
        return postponed.count
    }

    /// File ▸ Unbury Cards: the documents' buried cards, those Postpone
    /// Document buried and those Anki buried after a card of their note was
    /// studied, come back the same day, as Anki's Unbury brings a deck's
    /// back. Suspended cards stay suspended. Returns how many cards it unburied.
    @discardableResult
    public func unbury(docIDs: [String]) throws -> Int {
        let cards = try backend.cardIDs(matching: Self.search(forCardsOf: docIDs) + " is:buried")
        guard !cards.isEmpty else { return 0 }
        _ = try backend.restoreBuriedAndSuspendedCards(.with { $0.cids = cards })
        return cards.count
    }

    /// A document's Progress, Comprehension, Health and leeches now, from its own cards.
    public func progress(of docID: String) throws -> IRDocumentProgress {
        let document = try listedDocument(docID)
        let cards = try cards(of: [document], onlyTheirCards: true)[docID] ?? []
        return IRDocumentProgress(
            cards.map { ($0.card.kind, $0.anki) }, originalCards: document.originalCards, timing: try backend.schedTimingToday())
    }

    /// Postpone Automatically (IRAutoPostpone): the document is postponed
    /// (postpone(docID:)) and moves to the Tier after the one it is in, as
    /// Tiers has it (deck(of:)), with all its cards (move(docID:to:)). A
    /// document in Tier 8, or in a deck that isn't a Tier, stays in its deck.
    public func postponeToNextTier(docID: String) throws {
        let deck = Self.deck(of: try cards(of: [listedDocument(docID)], onlyTheirCards: true)[docID] ?? [])
        try postpone(docID: docID)
        let tiers = try IRDecks.tierIDs(backend)
        guard let deck, let tier = tiers.firstIndex(of: deck), tier + 1 < tiers.count, let next = tiers[tier + 1] else { return }
        _ = try move(docID: docID, to: next)
    }

    /// The interval File ▸ Set Reminder… gives a card: two days under the 61
    /// from which a card is mature (Anki_Cards_Card.matureInterval).
    public static let reminderInterval: UInt32 = 59

    /// The cards File ▸ Set Reminder… gives due dates: the document's cards
    /// never studied and not suspended (new cards, and cards it gave one
    /// before), in the order they have in Anki's new card order (their
    /// position, which a card no longer new keeps, then a note's cards in theirs).
    public func unstudiedCards(of docID: String) throws -> [Anki_Cards_Card] {
        try backend.cards(matching: Self.search(forCardsOf: docID)).filter(\.isUnstudied).sorted { $0.isNewBefore($1) }
    }

    /// File ▸ Set Reminder…: the document's unstudied cards fall due on the
    /// days from `first` through `last`, as evenly as they go, in their order
    /// (unstudiedCards), each day's with Anki's Set Due Date, and each gets an
    /// interval of reminderInterval days. Days are Anki's, as its Set Due
    /// Date counts them from today. Cards studied stay as they are. Returns
    /// how many cards it gave a due date.
    @discardableResult
    public func setReminder(docID: String, from first: Date, through last: Date) throws -> Int {
        let cards = try unstudiedCards(of: docID)
        guard !cards.isEmpty else { return 0 }
        let timing = try backend.schedTimingToday()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: timing.todayStart)
        func offset(_ date: Date) -> Int {
            max(0, calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0)
        }
        let start = offset(first), days = max(offset(last) - start + 1, 1)
        // Card i of n on day start + ⌊i × days / n⌋.
        let byDay = Dictionary(grouping: cards.indices) { start + $0 * days / cards.count }
        for (day, indices) in byDay {
            _ = try backend.setDueDate(.with {
                $0.cardIds = indices.map { cards[$0].id }
                $0.days = String(day)
            })
        }
        _ = try backend.updateCards(.with {
            $0.cards = try cards.map { card in
                var card = try backend.card(card.id)
                card.interval = Self.reminderInterval
                return card
            }
        })
        return cards.count
    }

    /// The documents that have a reminder: a card with a due date, never
    /// studied: a card no longer new with no answers (reps), as Reminders lists them. One
    /// search of the collection's cards, then those cards read.
    public func reminderDocumentIDs() throws -> Set<String> {
        Set(try browserCards(backend.cards(matching: "\(Self.notesSearch) -is:new prop:reps=0")).map(\.card.docID))
    }

    /// File ▸ Study Next: the documents' new cards become the first new cards
    /// there are, so each document's are the first of its Tier, in the order
    /// they have among themselves in Anki's new card order (their position,
    /// then a note's cards in theirs). It is Anki's Reposition, from position
    /// 0 with Shift Position of Existing Cards: every other new card moves
    /// back by as many places, so none comes between them, and Anki keeps
    /// those two choices as its own Reposition's last. A note's cards share a
    /// position, as they do when Anki adds them. Suspended and buried new
    /// cards move with the others, though Anki studies none of them until
    /// they are back; cards that aren't new stay as they are.
    /// Returns how many cards it moved.
    @discardableResult
    public func studyNext(docIDs: [String]) throws -> Int {
        let cards = try backend.cards(matching: Self.search(forCardsOf: docIDs) + " is:new").sorted { $0.isNewBefore($1) }
        guard !cards.isEmpty else { return 0 }
        return Int(try backend.sortCards(.with {
            $0.cardIds = cards.map(\.id)
            $0.startingFrom = 0
            $0.stepSize = 1
            $0.shiftExisting = true
        }).count)
    }

    /// File ▸ Mark as Read: every card of a completely new document, the
    /// paragraph cards and those made from its paragraphs, is rated Good, in
    /// their order in Anki's new card order, as if each had been studied now
    /// (ReviewSession.rateGood), outside the day's limits; not while a list is
    /// studied. A document that isn't completely new, as it may no longer be
    /// since the browser read it, stays as it is. Returns how many cards it rated.
    @discardableResult
    public func markAsRead(docID: String) throws -> Int {
        let cards = try backend.cards(matching: Self.search(forCardsOf: docID)).sorted { $0.isNewBefore($1) }
        guard cards.areAllNewToStudy else { return 0 }
        try ReviewSession(backend: backend).rateGood(cards.map(\.id))
        return cards.count
    }

    /// File ▸ Make Missing Paragraph Cards: a new paragraph note, with a new
    /// card, for each of `paragraphs` (the document's paragraphs that would be
    /// cards, as import makes them: their IDs and HTML, in its order) that has
    /// no paragraph note, as import makes one, so the new cards queue up in
    /// the document's order, in `deckID`. Notes the document has stay as they
    /// are. Returns how many notes it made.
    @discardableResult
    public func makeMissingParagraphNotes(
        _ docID: String, paragraphs: [(id: String, html: String)], deckID: Int64
    ) throws -> Int {
        let have = Set(try notes(of: docID).filter { kind(of: $0) == .paragraph }.map { anchor(of: $0) })
        let missing = paragraphs.filter { !have.contains($0.id) }
        guard !missing.isEmpty else { return 0 }
        let notetype = try notetypeID(Self.paragraphType)
        let requests = try missing.map { paragraph in
            let note = try newNote(notetype, ["DocId": docID, "AnchorId": paragraph.id, "Text": paragraph.html])
            return Anki_Notes_AddNoteRequest.with {
                $0.note = note
                $0.deckID = deckID
            }
        }
        _ = try backend.addNotes(.with { $0.requests = requests })
        return missing.count
    }

    // MARK: - Cards made from a paragraph

    /// Makes a Basic, True or False, Multiple Choice or Enumeration note from
    /// the fields written on a paragraph card's back (Study ▸ Create,
    /// the add-on's core.create_quiz): a new note of
    /// `kind` for its paragraph, with `text` (the paragraph's HTML) as its
    /// Text. Empty fields are saved as they are. If the paragraph's note has
    /// been deleted since, nothing happens and it returns false. The document
    /// doesn't change.
    public func createQuiz(
        kind: IRCard.Kind, on card: IRCard, values: [String: String], text: String, deckID: Int64
    ) throws -> Bool {
        guard card.kind == .paragraph, let note = try? backend.getNote(.with { $0.nid = card.noteID }),
            try field(note, "DocId") == card.docID, try field(note, "AnchorId") == card.anchor
        else { return false }
        // Pictures pasted or dropped into the fields become files, as in the paragraph.
        let values = try values.filter { kind.userFields.contains($0.key) }.mapValues { try storingImages($0, of: card.docID) }
        _ = try backend.addNote(.with {
            $0.note = try newNote(try notetypeID(kind.rawValue), values.merging([
                "DocId": card.docID, "AnchorId": card.paragraph, "Text": try storingImages(text, of: card.docID),
            ]) { $1 })
            $0.deckID = deckID
        })
        return true
    }

    // MARK: - Cleanup after rating

    /// The IR2 notes of a document, for the cleanup after rating (in the
    /// card's page, irTidy), which decides what to remove from them.
    public func tidyNotes(_ docID: String) throws -> [IRNoteSummary] {
        try notes(of: docID).compactMap { note in
            guard let kind = kind(of: note) else { return nil }
            let hasCloze = kind == .cloze ? try backend.clozeNumbersInNote(note).numbers.contains(1) : false
            return IRNoteSummary(id: note.id, kind: kind.rawValue, anchor: anchor(of: note), hasCloze: hasCloze)
        }
    }

    /// Deletes notes, as Anki's Delete Note does, keeping their cards'
    /// documents for the statistics (keepDeletedCards). Returns the number of
    /// cards deleted.
    @discardableResult
    public func removeNotes(_ ids: [Int64]) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        try keepDeletedCards(ofNotes: ids)
        return Int(try backend.removeNotes(.with { $0.noteIds = ids }).count)
    }

    /// Deletes a document (the browser's Delete from Collection): the notes
    /// of its IR2 note types, as Anki's Delete Note does (removeNotes, which
    /// keeps their cards for the statistics); then its files, the current copy,
    /// the original, its PDF and citation and the images import made of it (`_ir2_<id>_0001.png` …),
    /// which go to Anki's media trash (media.trash, beside the media folder)
    /// as Anki's Check Media moves unused files there, so the next media sync
    /// deletes them elsewhere too; then its place in the dossiers and in Favorites,
    /// and its info (Get Info's). Media files of other names that it shows stay. Returns
    /// the number of cards deleted.
    @discardableResult
    public func deleteDocument(_ docID: String) throws -> Int {
        let deleted = try removeNotes(try backend.noteIDs(matching: Self.search(forCardsOf: docID)))
        // Anki stops at the first file that isn't there, so only those that are.
        let images = (try? FileManager.default.contentsOfDirectory(atPath: media.url.path))?
            .filter { $0.hasPrefix("_ir2_\(docID)_") }.sorted() ?? []
        let urls = [media.documentURL(docID), media.documentURL(docID, original: true)]
            + IRAttachment.allCases.map { media.url(of: $0, docID) }
        let files = urls
            .filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent) + images
        if !files.isEmpty { try backend.trashMediaFiles(.with { $0.fnames = files }) }
        var dossiers = try dossiers()
        if dossiers.contains(where: { $0.documents.contains(docID) }) {
            for index in dossiers.indices { dossiers[index].documents.removeAll { $0 == docID } }
            try save(dossiers)
        }
        var favorites = try favorites()
        if favorites.contains(where: { $0.isOrSearches(.document(docID)) }) {
            favorites.removeAll { $0.isOrSearches(.document(docID)) }
            try save(favorites)
        }
        var info = try documentInfo()
        if info.removeValue(forKey: docID) != nil { try save(info) }
        return deleted
    }

    // MARK: - Cards

    /// The IR2 card a card is, or nil for a card of any other note type.
    public func card(for card: Anki_Cards_Card) throws -> IRCard? {
        let note = try backend.getNote(.with { $0.nid = card.noteID })
        return IRCard(card, note: note, notetype: try backend.getNotetype(.with { $0.ntid = note.notetypeID }))
    }

    // MARK: - Notes

    private static func isPlaceholder(_ id: String) -> Bool { id.hasPrefix("ir-new") }
    /// p2 before p10, and p2.c2 before p2.c10.
    private static func inOrder(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }

    /// The notes of a document, or only those of the given paragraphs (the
    /// paragraph's own notes and its clozes').
    private func notes(of docID: String, paragraphs: Set<String>? = nil) throws -> [Anki_Notes_Note] {
        if paragraphs?.isEmpty == true { return [] }
        let only = paragraphs.map {
            " (" + $0.sorted().map { "\"AnchorId:\($0)\" OR \"AnchorId:\($0).*\"" }.joined(separator: " OR ") + ")"
        } ?? ""
        let ids = try backend.noteIDs(matching: "\"DocId:\(docID)\"" + only)
        return try ids.map { id in try backend.getNote(.with { $0.nid = id }) }
    }

    private func anchor(of note: Anki_Notes_Note) -> String {
        (try? field(note, "AnchorId")) ?? ""
    }

    private func kind(of note: Anki_Notes_Note) -> IRCard.Kind? {
        if let cached = kinds.withLock({ $0[note.notetypeID] }) { return cached }
        let kind = (try? backend.getNotetype(.with { $0.ntid = note.notetypeID })).flatMap { IRCard.Kind(rawValue: $0.name) }
        kinds.withLock { $0[note.notetypeID] = kind }
        return kind
    }

    private func field(_ note: Anki_Notes_Note, _ name: String) throws -> String? {
        try fieldIndex(note, name).map { note.fields[$0] }
    }

    private func setField(_ note: inout Anki_Notes_Note, _ name: String, _ value: String) throws {
        if let index = try fieldIndex(note, name) { note.fields[index] = value }
    }

    private func fieldIndex(_ note: Anki_Notes_Note, _ name: String) throws -> Int? {
        if let cached = fieldIndexes.withLock({ $0[note.notetypeID] }) { return cached[name] }
        let fields = try backend.getNotetype(.with { $0.ntid = note.notetypeID }).fields
        let indexes = Dictionary(fields.enumerated().map { ($1.name, $0) }) { first, _ in first }
        fieldIndexes.withLock { $0[note.notetypeID] = indexes }
        return indexes[name]
    }

    private func newNote(_ notetype: Int64, _ values: [String: String]) throws -> Anki_Notes_Note {
        var note = try backend.newNote(.with { $0.ntid = notetype })
        for (name, value) in values { try setField(&note, name, value) }
        return note
    }

    // MARK: - Note types

    /// IR2's note type, added the first time it's needed, with the add-on's
    /// fields in the add-on's order. The templates only show the fields: this
    /// app draws IR2 cards itself, and the add-on puts its own templates in
    /// place when Anki starts (update_models in core.py). IR2 Cloze and IR2
    /// Enumeration are cloze note types, the others standard ones.
    private func notetypeID(_ name: String) throws -> Int64 {
        if let id = try? backend.getNotetypeIdByName(.with { $0.val = name }).ntid { return id }
        guard let kind = IRCard.Kind(rawValue: name) else { throw BridgeError.panic("unknown note type \(name)") }
        let isCloze = kind == .cloze || kind == .enumeration
        let stock = try backend.getStockNotetypeLegacy(.with { $0.kind = isCloze ? .cloze : .basic }).json
        guard var notetype = try JSONSerialization.jsonObject(with: stock) as? [String: Any],
            let fields = notetype["flds"] as? [[String: Any]], var field = fields.first,
            let templates = notetype["tmpls"] as? [[String: Any]], var template = templates.first
        else { throw BridgeError.panic("unexpected stock note type") }
        let ids = ["DocId", "AnchorId", "Text"]
        let names = kind == .cloze ? ["Text", "DocId", "AnchorId"] : kind.userFields + ids
        field["id"] = nil
        notetype["flds"] = names.enumerated().map { ord, fieldName in
            var copy = field
            copy["name"] = fieldName
            copy["ord"] = ord
            return copy
        }
        // The add-on's template names (core._model_specs).
        template["id"] = nil
        template["name"] = kind == .paragraph ? "IR" : kind.title
        template["qfmt"] = switch kind {
        case .paragraph: "{{Text}}"
        case .cloze: "{{cloze:Text}}"
        case .enumeration: "{{Question}}<br>{{cloze:Items}}"
        default: "{{\(kind.userFields[0])}}"
        }
        template["afmt"] = kind == .basic || kind == .trueOrFalse ? "{{\(kind.userFields[0])}}<hr>{{\(kind.userFields[1])}}"
            : kind == .multipleChoice ? "{{Question}}<hr>{{Choices}}" : template["qfmt"]
        notetype["tmpls"] = [template]
        notetype["name"] = name
        notetype["sortf"] = 0
        let json = try JSONSerialization.data(withJSONObject: Self.searchingText(notetype) ?? notetype)
        return try backend.addNotetypeLegacy(.with { $0.json = json }).id
    }

    /// Gives every note type of the collection the settings Pilcrow's search relies on (searchingText),
    /// writing only those that differ. Run as the collection opens, which it also does after Copy PBIR
    /// Decks: note types copied from Anki, or made by an earlier Pilcrow, have Anki's own settings.
    public func setUpNotetypes() throws {
        for entry in try backend.getNotetypeNames().entries {
            let json = try backend.getNotetypeLegacy(.with { $0.ntid = entry.id }).json
            guard let notetype = try JSONSerialization.jsonObject(with: json) as? [String: Any],
                let changed = Self.searchingText(notetype)
            else { continue }
            _ = try backend.updateNotetypeLegacy(.with {
                $0.json = try JSONSerialization.data(withJSONObject: changed)
                // The templates stay as they are, whatever Anki's checks would say of them.
                $0.skipChecks = true
            })
        }
    }

    /// The note type with every field but Text left out of Anki's unqualified searches (Anki's Exclude
    /// from unqualified searches), and, for IR2 Paragraph, Text as its sort field, which Anki keeps
    /// and searches without its HTML, so a search finds H<sub>2</sub>O as H2O; nil if it is so already.
    private static func searchingText(_ notetype: [String: Any]) -> [String: Any]? {
        guard var fields = notetype["flds"] as? [[String: Any]] else { return nil }
        var (changed, differs) = (notetype, false)
        for index in fields.indices {
            let excluded = fields[index]["name"] as? String != "Text"
            guard fields[index]["excludeFromSearch"] as? Bool != excluded else { continue }
            (fields[index]["excludeFromSearch"], differs) = (excluded, true)
        }
        changed["flds"] = fields
        if notetype["name"] as? String == paragraphType, let text = fields.firstIndex(where: { $0["name"] as? String == "Text" }),
            notetype["sortf"] as? Int != text {
            (changed["sortf"], differs) = (text, true)
        }
        return differs ? changed : nil
    }
}

/// Settings ▸ General's Postpone Automatically: when you choose Not Yet on a
/// card of a document that already meets one of its conditions, the document
/// is postponed and moves to the next Tier (IRStore.postponeToNextTier). A
/// condition that is off is nil.
public struct IRAutoPostpone: Sendable, Equatable {
    /// The document's Health is below this percentage.
    public var healthBelow: Int?
    /// The document has at least this many leeches.
    public var leeches: Int?

    public init(healthBelow: Int?, leeches: Int?) {
        (self.healthBelow, self.leeches) = (healthBelow, leeches)
    }

    public var isOn: Bool { healthBelow != nil || leeches != nil }

    /// Whether a document with this Progress meets one of the conditions.
    public func applies(to progress: IRDocumentProgress) -> Bool {
        healthBelow.map { progress.health < $0 } == true || leeches.map { progress.leeches >= $0 } == true
    }
}
