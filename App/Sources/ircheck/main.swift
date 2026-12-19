// Exercises IR2's storage without the UI, in a new collection in a temporary
// folder: import a document, show its first card, save an edit, add clozes,
// extract and merge paragraphs, make cards from a paragraph and change the source, checking the files and
// notes after each step;
// read the document back as the browser lists it; bookmark cards; then add Pilcrow's decks, move the document between them, list the
// Tiers' documents and each document's deck, move a document in Tiers as the browser's Change Tier does, delete a document from the collection, and scale the study limits of a parent deck's subdecks; Get Info's info, and the byline import
// writes under a web page's title; a document's statistics, from its cards and the review log; Recently Studied; Postpone Document; Study Next; Postpone Automatically; Set Reminder and Reminders; Mark as Read; and Copy PBIR Decks from an "Anki" collection to a new Pilcrow one and back.
//
// Usage: ircheck

import AnkiCore
import Foundation
#if canImport(ImageIO)
import ImageIO
#elseif os(Windows)
import CWindowsImage
#else
import CGdkPixbuf
#endif
import SQLite3

func check(_ condition: Bool, _ message: String) {
    print(condition ? "ok    \(message)" : "FAIL  \(message)")
    if !condition { exit(1) }
}

func pauseForTimestamp() {
    Thread.sleep(forTimeInterval: 0.002)
}

let folder = FileManager.default.temporaryDirectory.appending(path: "ircheck-\(UUID().uuidString)")
let media = folder.appending(path: "collection.media")
try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
let backend = try Backend(preferredLanguages: ["en"])
try backend.openCollection(at: folder.appending(path: "collection.anki2"))
let store = IRStore(backend: backend, media: IRMediaFolder(media))
let session = ReviewSession(backend: backend)
/// The deck the checks study, as the study window names the deck it reads.
var studiedDeck: Int64 = 1

func texts(_ docID: String) throws -> [String: String] {
    let ids = try backend.searchNotes(.with { $0.search = "\"DocId:\(docID)\"" }).ids
    var result: [String: String] = [:]
    for id in ids {
        let note = try backend.getNote(.with { $0.nid = id })
        let type = try backend.getNotetype(.with { $0.ntid = note.notetypeID }).name
        guard type == IRStore.clozeType || type == IRStore.paragraphType else { continue }
        let (anchor, text) = type == IRStore.clozeType ? (note.fields[2], note.fields[0]) : (note.fields[1], note.fields[2])
        result[anchor] = text
    }
    return result
}

let p1 = "<p>Reading is fun.</p>", p2 = "<p>Second part. Third part.</p>"
let body = "<h1>Title</h1><div data-ir=\"p1\">\(p1)</div><div data-ir=\"p2\">\(p2)</div>"
let docID = try store.importDocument(
    html: body, paragraphs: [("p1", p1), ("p2", p2)], source: "https://example.com/a", deckID: 1)
check(try String(contentsOf: store.media.documentURL(docID, original: true), encoding: .utf8).hasSuffix(body), "original written")
check(try store.document(docID).hasPrefix("<!-- ir:source https://example.com/a -->\n"), "document has the source")
check(try texts(docID) == ["p1": p1, "p2": p2], "one note per paragraph")

let first = try session.nextCard(in: studiedDeck)!
let other0 = try store.importDocument(html: "<div data-ir=\"p1\"><p>y</p></div>", paragraphs: [("p1", "<p>y</p>")],
    source: " https://example.com/a ", deckID: 1)
// A picture pasted into a paragraph, as WebKit writes a screenshot in (TIFF), is saved as a PNG file
// of the document, named in its place in the document and the Text; saved again, it is the same file.
#if canImport(ImageIO)
let tiff = NSMutableData()
let pixels = CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let tiffDestination = CGImageDestinationCreateWithData(tiff, "public.tiff" as CFString, 1, nil)!
CGImageDestinationAddImage(tiffDestination, pixels.makeImage()!, nil)
check(CGImageDestinationFinalize(tiffDestination), "test picture made")
let tiffData = tiff as Data
#elseif os(Windows)
// Windows: the test picture is made with WIC.
let tiffData = windowsTIFF(width: 4, height: 2)
check(!tiffData.isEmpty, "test picture made")
#else
// Linux: the test picture is made with gdk-pixbuf.
let tiffData = linuxTIFF(width: 4, height: 2)
check(!tiffData.isEmpty, "test picture made")
#endif
let pasted = "<p>y<img src=\"data:image/tiff;base64,\(tiffData.base64EncodedString())\"></p>"
let unpasted = try store.document(other0)
let pastedChange = IRChange(html: unpasted.replacing("<p>y</p>", with: pasted), texts: ["p1": pasted])
try store.save(docID: other0, change: pastedChange, deckID: 1)
let pastedFiles = try FileManager.default.contentsOfDirectory(atPath: media.path).filter { $0.hasPrefix("_ir2_\(other0)_") }
check(pastedFiles.count == 1 && pastedFiles[0].hasSuffix(".png"), "pasted picture saved as a PNG file")
check(try store.document(other0) == unpasted.replacing("<p>y</p>", with: "<p>y<img src=\"\(pastedFiles[0])\"></p>"),
    "the document names the picture's file")
check(try texts(other0)["p1"] == "<p>y<img src=\"\(pastedFiles[0])\"></p>", "the Text names the picture's file")
let pngData = try Data(contentsOf: media.appending(path: pastedFiles[0]))
#if canImport(ImageIO)
check(CGImageSourceCreateWithData(pngData as CFData, nil).flatMap(CGImageSourceGetType) as String? == "public.png", "the file is a PNG")
#elseif os(Windows)
check(WindowsImage.fileExtension(pngData) == "png" && WindowsImage.size(of: pngData) == [4, 2], "the file is a PNG")
#else
check(LinuxImage.fileExtension(pngData) == "png" && LinuxImage.size(of: pngData) == [4, 2], "the file is a PNG")
#endif
try store.save(docID: other0, change: pastedChange, deckID: 1)
check(try FileManager.default.contentsOfDirectory(atPath: media.path).filter { $0.hasPrefix("_ir2_\(other0)_") } == pastedFiles,
    "saved again, the same file")

let card = try store.card(for: first.card)
check(card?.anchor == "p1" && card?.kind == .paragraph && card?.deckID == 1, "first card is p1")

let edited = body.replacing("fun.", with: "fun. Reading is <mark>useful</mark>.")
try store.save(docID: docID, change: IRChange(html: edited, texts: ["p1": "<p>Reading is fun. Reading is <mark>useful</mark>.</p>"]),
    deckID: 1)
check(try store.document(docID) == edited, "edit saved to the document")
check(try texts(docID)["p1"] == "<p>Reading is fun. Reading is <mark>useful</mark>.</p>", "edit updated Text")

func change(_ json: String) throws -> IRChange { try JSONDecoder().decode(IRChange.self, from: Data(json.utf8)) }
func quoted(_ s: String) -> String { String(decoding: try! JSONEncoder().encode(s), as: UTF8.self) }

let withCloze = edited.replacing("Reading is fun", with: "<span data-cloze=\"p1.ir-new\">Reading</span> is fun")
let clozeText = "<p>{{c1::Reading}} is fun. {{c1::Reading}} is useful.</p>"
var ids = try store.save(docID: docID, change: change("""
    {"html": \(quoted(withCloze)), "texts": {"p1": \(quoted("<p><span data-cloze=\"p1.ir-new\">Reading</span> is fun.</p>")),
     "p1.ir-new": \(quoted(clozeText))}, "add": [{"kind": "cloze", "anchor": "p1.ir-new"}]}
    """), deckID: 1)
check(try ids == ["p1.ir-new": "p1.c1"] && store.document(docID).contains("data-cloze=\"p1.c1\""), "cloze mark got its ID")
check(try texts(docID)["p1.c1"] == clozeText, "cloze note added")
check(try texts(docID)["p1"] == "<p><span data-cloze=\"p1.c1\">Reading</span> is fun.</p>", "paragraph Text has the ID too")

// Extract: the part before and after the selection become new paragraphs; the second has a cloze that moves with it.
let p2Parts = ("<p>Second part.</p>", "<p>Third <span data-cloze=\"ir-new-1.ir-m1\">part</span>.</p>")
let extractHTML = withCloze.replacing("<p>Second part. Third part.</p>",
    with: "\(p2Parts.0)</div>\n<div data-ir=\"ir-new-1\">\(p2Parts.1)")
// The cloze in the part that moves already has a note, as p2.c1.
_ = try store.save(docID: docID, change: change("""
    {"html": \(quoted(withCloze.replacing("Third part", with: "Third <span data-cloze=\"p2.ir-new\">part</span>"))),
     "texts": {"p2.ir-new": "<p>Second {{c1::part}}. Third {{c1::part}}.</p>"}, "add": [{"kind": "cloze", "anchor": "p2.ir-new"}]}
    """), deckID: 1)
ids = try store.save(docID: docID, change: change("""
    {"html": \(quoted(extractHTML)), "texts": {"p2": \(quoted(p2Parts.0)), "ir-new-1": \(quoted(p2Parts.1)),
     "ir-new-1.ir-m1": "<p>Third {{c1::part}}.</p>"}, "plain": {"p2": \(quoted(p2Parts.0))},
     "add": [{"kind": "paragraph", "anchor": "ir-new-1"}], "moved": {"p2.c1": "ir-new-1.ir-m1"}}
    """), deckID: 1)
check(ids == ["ir-new-1": "p3", "ir-new-1.ir-m1": "p3.c1"], "new paragraph p3, its cloze p3.c1")
check(try store.document(docID).contains("<div data-ir=\"p3\"><p>Third <span data-cloze=\"p3.c1\">part</span>.</p>"),
    "the document has their IDs")
check(try texts(docID)["p3"] == "<p>Third <span data-cloze=\"p3.c1\">part</span>.</p>" && texts(docID)["p2"] == p2Parts.0
    && texts(docID)["p3.c1"] == "<p>Third {{c1::part}}.</p>" && texts(docID)["p2.c1"] == nil, "the cloze note follows its mark")

// Merge Next on p2: p3 comes into p2; its cloze becomes p2.c1, its paragraph note goes, a Basic note of it follows.
let basic = try backend.searchNotes(.with { $0.search = "\"DocId:\(docID)\" AnchorId:p3 \"note:IR2 Paragraph\"" }).ids
let p3Card = try store.card(for: try backend.getCard(.with { $0.cid = try backend.cardsOfNote(.with { $0.nid = basic[0] }).cids[0] }))!
check(try store.createQuiz(kind: .basic, on: p3Card, values: ["Question": "Q?", "Answer": "A."], text: p2Parts.1, deckID: 1),
    "a Basic card made from p3")
let mergedHTML = extractHTML.replacing("\(p2Parts.0)</div>\n<div data-ir=\"ir-new-1\">", with: p2Parts.0)
    .replacing("ir-new-1.ir-m1", with: "p2.ir-m1")
let mergedText = "\(p2Parts.0)<p>Third <span data-cloze=\"p2.ir-m1\">part</span>.</p>"
ids = try store.save(docID: docID, change: change("""
    {"html": \(quoted(mergedHTML)), "texts": {"p2": \(quoted(mergedText)), "p2.ir-m1": "<p>Second part.</p><p>Third {{c1::part}}.</p>"},
     "plain": {"p2": "<p>Second part.</p><p>Third part.</p>"}, "moved": {"p3.c1": "p2.ir-m1"}, "merged": "p3", "into": "p2"}
    """), deckID: 1)
check(try ids == ["p2.ir-m1": "p2.c1"] && store.document(docID).contains("<span data-cloze=\"p2.c1\">part</span>"), "moved cloze renumbered")
let afterMerge = try texts(docID)
check(afterMerge["p3"] == nil && afterMerge["p3.c1"] == nil && afterMerge["p2.c1"] == "<p>Second part.</p><p>Third {{c1::part}}.</p>",
    "p3's paragraph note is gone and its cloze note is p2.c1")
let basicNote = try backend.getNote(.with { $0.nid = try backend.searchNotes(.with { $0.search = "\"note:IR2 Basic\"" }).ids[0] })
check(basicNote.fields[0] == "Q?" && basicNote.fields[3] == "p2" && basicNote.fields[4] == "<p>Second part.</p><p>Third <span data-cloze=\"p2.c1\">part</span>.</p>",
    "the Basic note follows to p2, with p2's Text")

// An Enumeration made from p1; nothing is made from a card that isn't a paragraph card (cards aren't edited or
// recreated), or from a deleted paragraph note.
let p1Card = try store.card(for: first.card)!
check(try store.createQuiz(kind: .enumeration, on: p1Card, values: ["Question": "List", "Items": "{{c2::a}}<br>{{c1::b}}"],
    text: "<p>x</p>", deckID: 1), "an Enumeration made from p1")
let enumNote = try backend.searchNotes(.with { $0.search = "\"note:IR2 Enumeration\"" }).ids[0]
check(try backend.cardsOfNote(.with { $0.nid = enumNote }).cids.count == 2, "one card per item")
let enumCard = try store.card(for: try backend.getCard(.with { $0.cid = try backend.cardsOfNote(.with { $0.nid = enumNote }).cids[0] }))!
let basicCard = try store.card(for: try backend.getCard(.with { $0.cid = try backend.cardsOfNote(.with { $0.nid = basicNote.id }).cids[0] }))!
let notesBefore = try backend.searchNotes(.with { $0.search = "" }).ids.count
check(try !store.createQuiz(kind: .basic, on: basicCard, values: ["Question": "Q2?", "Answer": ""], text: "", deckID: 1)
    && !store.createQuiz(kind: .enumeration, on: enumCard, values: ["Question": "List", "Items": "{{c1::a}}"], text: "", deckID: 1)
    && backend.searchNotes(.with { $0.search = "" }).ids.count == notesBefore
    && backend.getNote(.with { $0.nid = basicNote.id }).fields[0] == "Q?", "nothing made or changed from a Basic or Enumeration card")
let goneCard = IRCard(kind: .paragraph, noteID: 0, docID: docID, anchor: "p1", fields: [:], ordinal: 0, deckID: 1)
check(try !store.createQuiz(kind: .basic, on: goneCard, values: [:], text: "", deckID: 1), "a deleted note: nothing")

// Source URL.
// (The saves above sent HTML without the source comment.)
check(store.source(docID) == "" && store.source(other0) == "https://example.com/a", "source read")
check(try store.setSource(docID, "  https://example.com/b--> ") && store.source(docID) == "https://example.com/b"
    && store.document(docID).hasPrefix("<!-- ir:source https://example.com/b -->\n<h1>"), "source added")
check(try store.setSource(docID, "https://example.com/c") && store.source(docID) == "https://example.com/c"
    && !store.document(docID).contains("example.com/b"), "source changed")
check(try !store.setSource(docID, "https://example.com/c"), "same source: unchanged")
check(try store.setSource(docID, "https://example.com/d -->") && store.source(docID) == "https://example.com/d",
    "no space left where \"-->\" was")
check(try store.setSource(docID, "") && store.source(docID) == "" && !store.document(docID).contains("ir:source"), "source removed")
// The website the browser lists a document under: its source's domain, without www.
check(try store.setSource(docID, "https://www.example.org/e") && store.listedDocument(docID).values(of: .website) == ["example.org"]
    && store.listedDocument(other0).website == "example.com", "a document's website is its source's domain")
try store.setSource(docID, "")
check(try store.tidyNotes(docID).filter { $0.kind == IRStore.clozeType }.allSatisfy(\.hasCloze), "cloze notes have cloze 1")

// A collection from before the add-on dropped the Source field: as in the add-on, the field stays and isn't read.
// (The note type gets the field back here, with a value in one note.)
let paragraphType = try backend.getNotetypeIdByName(.with { $0.val = IRStore.paragraphType }).ntid
var legacy = try JSONSerialization.jsonObject(with: backend.getNotetypeLegacy(.with { $0.ntid = paragraphType }).json) as! [String: Any]
var flds = legacy["flds"] as! [[String: Any]]
var sourceField = flds[0]
sourceField["name"] = "Source"
sourceField["ord"] = NSNull()
sourceField["id"] = NSNull()
flds.append(sourceField)
legacy["flds"] = flds
_ = try backend.updateNotetypeLegacy(.with { $0.json = try! JSONSerialization.data(withJSONObject: legacy); $0.skipChecks = true })
let p2Note = try backend.searchNotes(.with { $0.search = "\"DocId:\(docID)\" AnchorId:p2 \"note:IR2 Paragraph\"" }).ids[0]
var withSource = try backend.getNote(.with { $0.nid = p2Note })
check(withSource.fields.count == 4, "the old Source field is back")
withSource.fields[3] = "https://example.com/old"
_ = try backend.updateNotes(.with { $0.notes = [withSource] })
let textBefore = try texts(docID)
_ = try store.tidyNotes(docID)
check(try texts(docID) == textBefore && backend.getNote(.with { $0.nid = p2Note }).fields == withSource.fields, "the old Source field kept, and Text")
check(store.source(docID) == "" && store.source(other0) == "https://example.com/a", "the old Source field isn't read")

let listed = try store.documents()
check(listed.map(\.id) == [docID, other0] && listed.first?.title == "Title", "browser lists the documents, by their heading")
let noCards = media.appending(path: "_ir2_zzzzzzzzzzzz.orig.html")
try "<h1>No Cards</h1>".write(to: noCards, atomically: true, encoding: .utf8)
let withNoCards = try store.documents()
check(try withNoCards.map(\.id) == [docID, other0, "zzzzzzzzzzzz"] && withNoCards.last?.title == "No Cards"
    && store.contents(of: "zzzzzzzzzzzz").paragraphs.isEmpty, "a document with no cards is listed too")
// A document's Progress, Comprehension and Health, as its row in a list has them.
let progressOf = { (id: String) throws -> IRDocumentProgress in
    try store.list(of: store.documents().filter { $0.id == id }).progress[id]!
}
let noProgress = try progressOf("zzzzzzzzzzzz")
check(noProgress.progress == 100 && noProgress.comprehension == 100, "a document with no cards: Progress and Comprehension 100%")
try FileManager.default.removeItem(at: noCards)

// Bookmarks: Anki's Mark Note (the note tag "marked"), the paragraph card's own or a card's made from its paragraph.
let marked = try store.contents(of: docID)
let p1Marked = marked.paragraphs.first { $0.anchor == "p1" }!, p2Marked = marked.paragraphs.first { $0.anchor == "p2" }!
check(try store.bookmarks().cards.isEmpty, "no bookmarks to begin with")
try store.setBookmark(true, noteID: p2Marked.card.card.noteID)
try store.setBookmark(true, noteID: enumNote)
var bookmarks = try store.bookmarks()
check(try backend.getNote(.with { $0.nid = p2Marked.card.card.noteID }).tags == ["marked"]
    && store.isBookmarked(noteID: p2Marked.card.card.noteID), "a bookmark is the tag marked")
check(bookmarks.state(ofParagraph: p2Marked.card) == .itself && bookmarks.state(ofParagraph: p1Marked.card) == .madeCard,
    "p2 bookmarked itself, p1 by a card made from it")
check(bookmarks.cards.count == 3 && p1Marked.cards.filter(bookmarks.contains).count == 2,
    "an Enumeration's cards are bookmarked together")
let bookmarkedList = try store.list(of: listed, onlyTheirCards: true).bookmarked(bookmarks)
check(Set(bookmarkedList.paragraphs.map(\.anchor)) == ["p1", "p2"] && bookmarkedList.cards.count == 3
    && bookmarkedList.numbers[bookmarkedList.paragraphs[0].id] != nil, "Bookmarks lists p1 and p2, for the bookmarked cards")
// Search: the paragraph cards whose Text has each word, in any order, its case ignored, with or without its HTML,
// a quote, a backslash, a colon, a minus sign or an "or" taken as it is; another document's, a cloze's and the DocId's
// don't count.
let searchedTexts = [
    ("p1", "<p>The Blue sky.</p>"), ("p2", "<p>Say \"hi\" \\ there.</p>"), ("p3", "<p>H<sub>2</sub>O or R&amp;D at 10:30, -5°</p>"),
]
let searched = try store.importDocument(
    html: searchedTexts.map { "<div data-ir=\"\($0)\">\($1)</div>" }.joined(), paragraphs: searchedTexts, source: "", deckID: 1)
let searchedList = try store.list(of: store.documents().filter { $0.id == searched }, onlyTheirCards: true)
func found(_ text: String, inDocument: String? = searched) throws -> [String] {
    let notes = try store.paragraphNotes(matching: store.search(forText: text, inDocuments: inDocument.map { [$0] }))
    return searchedList.filtered(toNotes: notes).paragraphs.map(\.anchor).sorted()
}
check(try found("blue") == ["p1"] && found("BLUE SKY") == ["p1"] && found("sky  the") == ["p1"] && found("blue rain") == [],
    "a search finds every word, in any order and any case")
check(try found("\"hi\"") == ["p2"] && found("\\ there") == ["p2"] && found("p1") == [], "quotes and backslashes are text; AnchorId isn't searched")
check(try found("h2o") == ["p3"] && found("R&D") == ["p3"] && found("10:30") == ["p3"] && found("-5°") == ["p3"]
    && found("H2O or") == ["p3"] && found("blue or") == [] && found("blue -sky") == [] && found("DocId:\(searched)") == [],
    "a word partly formatted is found; a colon, a minus sign and \"or\" are text")
check(try found(String(searched.prefix(6))) == [] && found("reading", inDocument: nil) == [], "DocId isn't searched; other documents' cards aren't in the list")
check(try store.paragraphNotes(matching: store.search(forText: "Reading", inDocuments: [searched])).isEmpty
    && !store.paragraphNotes(matching: store.search(forText: "Reading")).isEmpty
    && store.paragraphNotes(matching: store.search(forText: "blue", inDocuments: [docID, searched])).count == 1,
    "a search of documents finds only their paragraph cards")
check(try store.search(forText: "blue") == "\"note:IR2 Paragraph\" blue"
    && store.search(forText: "sky blue", inDocuments: ["d1"]) == "\"note:IR2 Paragraph\" sky blue DocId:d1"
    && store.search(forText: "blue", inDocuments: ["d1", "d2"]) == "\"note:IR2 Paragraph\" blue (DocId:d1 OR DocId:d2)",
    "a search is written as Anki's browser shows it")
// The note types' settings the search relies on: those Pilcrow makes have them; those of an earlier Pilcrow or of
// Anki get them as the collection opens, and are then left alone.
func searchSettings(_ backend: Backend) throws -> [String: (sort: String, searched: [String], modified: Int)] {
    var settings: [String: (sort: String, searched: [String], modified: Int)] = [:]
    for entry in try backend.getNotetypeNames().entries {
        let type = try JSONSerialization.jsonObject(with: backend.getNotetypeLegacy(.with { $0.ntid = entry.id }).json) as! [String: Any]
        let fields = type["flds"] as! [[String: Any]]
        settings[entry.name] = (
            fields[type["sortf"] as! Int]["name"] as! String,
            fields.filter { $0["excludeFromSearch"] as? Bool != true }.map { $0["name"] as! String }, type["mod"] as! Int)
    }
    return settings
}
func onlyTextIsSearched(_ backend: Backend) throws -> Bool {
    let settings = try searchSettings(backend)
    return settings[IRStore.paragraphType]?.sort == "Text" && settings.values.allSatisfy { $0.searched == ["Text"] || $0.searched.isEmpty }
}
let madeTypes = try searchSettings(backend)
check(madeTypes[IRStore.paragraphType]!.sort == "Text" && madeTypes.filter { $0.key.hasPrefix("IR2 ") }.allSatisfy { $0.value.searched == ["Text"] }
    && madeTypes[IRCard.Kind.basic.rawValue]!.sort == "Question", "the note types Pilcrow makes search only Text")
let paragraphNotetype = try backend.getNotetypeIdByName(.with { $0.val = IRStore.paragraphType }).ntid
var asInAnki = try JSONSerialization.jsonObject(with: backend.getNotetypeLegacy(.with { $0.ntid = paragraphNotetype }).json) as! [String: Any]
asInAnki["sortf"] = 0
asInAnki["flds"] = (asInAnki["flds"] as! [[String: Any]]).map { $0.merging(["excludeFromSearch": false]) { $1 } }
_ = try backend.updateNotetypeLegacy(.with { $0.json = try! JSONSerialization.data(withJSONObject: asInAnki); $0.skipChecks = true })
check(try found("h2o") == [] && found("p1") == ["p1"], "with Anki's settings, a search misses H2O and finds AnchorIds")
let noteTextsBefore = try texts(searched)
try store.setUpNotetypes()
check(try onlyTextIsSearched(backend) && found("h2o") == ["p3"] && found("p1") == [] && texts(searched) == noteTextsBefore,
    "every note type is set to search only Text, and the notes keep their fields")
let settled = try searchSettings(backend).mapValues(\.modified)
try await Task.sleep(for: .seconds(1.1))  // Anki's modified time is in seconds.
try store.setUpNotetypes()
check(try searchSettings(backend).mapValues(\.modified) == settled, "note types already set up aren't written again")
let filteredList = searchedList.filtered(toNotes: try store.paragraphNotes(matching: store.search(forText: "blue")))
check(filteredList.cards.allSatisfy { $0.card.paragraph == "p1" } && !filteredList.cards.isEmpty
    && filteredList.numbers[filteredList.paragraphs[0].id] == 1, "a filtered list keeps its paragraph cards' cards and numbers")
let favoritesBefore = try store.favorites()
let elsewhere = IRFavorite.search(IRSearch(query: "blue", scope: .collection))
try store.save(favoritesBefore + [.document(searched), .search(IRSearch(query: "blue", scope: .favorite(.document(searched)))), elsewhere])
try store.deleteDocument(searched)
check(try store.favorites() == favoritesBefore + [elsewhere], "deleting a document takes it and its searches out of Favorites")
try store.save(favoritesBefore)
// Saving the paragraph keeps its bookmark (the note is updated, not made anew).
let p2Text = try texts(docID)["p2"]!
for text in [p2Text + "<p>More.</p>", p2Text] {
    try store.save(docID: docID, change: IRChange(html: store.document(docID), texts: ["p2": text]), deckID: 1)
}
check(try store.isBookmarked(noteID: p2Marked.card.card.noteID), "an edit keeps the bookmark")
try store.setBookmark(false, noteID: enumNote)
try store.setBookmark(false, noteID: p2Marked.card.card.noteID)
bookmarks = try store.bookmarks()
check(try bookmarks.cards.isEmpty && bookmarks.state(ofParagraph: p1Marked.card) == .none
    && store.list(of: listed, onlyTheirCards: true).bookmarked(bookmarks).paragraphs.isEmpty, "bookmarks removed")
try Data(count: 10).write(to: media.appending(path: "small.png"))
try Data(count: 20).write(to: media.appending(path: "large file.png"))
let pictured = try store.importDocument(
    html: "<div data-ir=\"p1\"><img src=\"small.png\"><img src='large%20file.png'><img src=\"https://example.com/huge.png\"></div>",
    paragraphs: [("p1", "<p>x</p>")], source: "", deckID: 1)
// Import names a document by the millisecond.
pauseForTimestamp()
let fromWeb = try store.importDocument(
    html: "<base href=\"https://example.com/a/page.html\"><div data-ir=\"p1\"><img src=\"pic.png\"><img src=\"//cdn.example.com/x.jpg\"></div>",
    paragraphs: [("p1", "<p>x</p>")], source: "", deckID: 1)

let images = try store.documents()
let pictures = images.first { $0.id == pictured }?.images ?? []
check(pictures.map(\.lastPathComponent) == ["small.png", "large file.png", "huge.png"] && pictures[0].isFileURL
    && pictures[2].absoluteString == "https://example.com/huge.png" && images.first { $0.id == docID }?.images == [],
    "a document's images: files in the media folder and addresses on the web")
check(images.first { $0.id == fromWeb }?.images.map(\.absoluteString) == ["https://example.com/a/pic.png", "https://cdn.example.com/x.jpg"],
    "a web page's images, its relative ones from the web")
check(await IRStore.largestImage(Array(pictures.prefix(2))) == pictures[1], "the largest by file size")
pauseForTimestamp()
let scanned = try store.importDocument(
    html: "<base href=\"https://example.com/\"><div data-ir=\"p1\"><IMG SRC=\"a.png\"><imgx src=\"no.png\"><img\nsrc=\"b.png\"><span data-ir=\"p1\"></span></div><div data-ir=\"p2\"><img src=\"c.png\"",
    paragraphs: [("p1", "<p>x</p>"), ("p2", "<p>y</p>")], source: "", deckID: 1)
let scannedDocument = try store.listedDocument(scanned)
check(scannedDocument.images.map(\.lastPathComponent) == ["a.png", "b.png"] && scannedDocument.originalCards == 2,
    "an original's images, in any case, and its paragraphs, each once")
let revision = try store.revision()
_ = try store.documents()
_ = try store.list(of: store.documents())
_ = try store.tiers(of: store.documents())
_ = try store.today(deckID: 1)
_ = try store.bookmarks()
_ = try store.recentlyStudied()
check(try store.revision() == revision, "reading the lists changes nothing they are read from")
pauseForTimestamp()
try store.save(docID: scanned, change: IRChange(html: try store.document(scanned) + " ", texts: [:]), deckID: 1)
let afterDocument = try store.revision()
check(afterDocument != revision, "editing a document is a new revision")
pauseForTimestamp()
try store.setBookmark(true, noteID: store.card(for: try session.nextCard(in: studiedDeck)!.card)!.noteID)
let afterBookmark = try store.revision()
check(afterBookmark != afterDocument, "a change to a note is a new revision")
try store.setBookmark(false, noteID: store.card(for: try session.nextCard(in: studiedDeck)!.card)!.noteID)
// Progress and Comprehension: four paragraph cards, one each of review far ahead (interval 100 days), review soon
// (10 days), overdue review (90 days) and relearning (100 days, after its steps).
// Import names a document by the millisecond.
pauseForTimestamp()
let progressed = try store.importDocument(
    html: (1...4).map { "<div data-ir=\"p\($0)\"><p>\($0)</p></div>" }.joined(),
    paragraphs: (1...4).map { ("p\($0)", "<p>\($0)</p>") }, source: "", deckID: 1)
let progressedIDs = try store.contents(of: progressed).paragraphs.map(\.card.id)
let day = Int32(try backend.schedTimingToday().daysElapsed)
let states: [(ctype: UInt32, queue: Int32, due: Int32, interval: UInt32)] = [
    (2, 2, day + 50, 100), (2, 2, day + 5, 10), (2, 2, day - 2, 90), (3, 1, Int32(Date.now.timeIntervalSince1970) + 600, 100),
]
_ = try backend.updateCards(.with {
    $0.cards = try zip(progressedIDs, states).map { id, state in
        var card = try backend.getCard(.with { $0.cid = id })
        (card.ctype, card.queue, card.due, card.interval) = state
        card.reps = 1  // studied: R counts only cards that have been
        return card
    }
    $0.skipUndoEntry = true
})
// And a Basic card made from p1, in review with an interval of 100 days: Comprehension counts it, the divisor doesn't.
let progressedP1 = try store.contents(of: progressed).paragraphs[0].card.card
check(try store.createQuiz(kind: .basic, on: progressedP1, values: ["Question": "Q?", "Answer": "A."], text: progressedP1.text, deckID: 1),
    "a Basic card made from a paragraph")
let basicID = try store.contents(of: progressed).paragraphs[0].cards[0].id
_ = try backend.updateCards(.with {
    var card = try backend.getCard(.with { $0.cid = basicID })
    (card.ctype, card.queue, card.due, card.interval, card.reps) = (2, 2, day + 50, 100, 1)
    $0.cards = [card]
    $0.skipUndoEntry = true
})
let progress = try progressOf(progressed)
check(progress.paragraphCards == 4 && progress.originalCards == 4 && progress.studied == 2 && progress.comprehended == 2
    && progress.progress == 50 && progress.comprehension == 50,
    "Progress: paragraph cards studied, not in steps or overdue; Comprehension: all cards that are mature "
        + "(\(Anki_Cards_Card.matureInterval) days or more) and not overdue; both out of paragraph cards")
check(progress.fewerCards == -1 && progress.healthCount == progress.comprehended + 1,
    "Health counts at least one for the cards fewer than import made, also when a Basic card makes one more")
check(IRDocumentProgress(combining: [progress, progress]).healthCount == progress.comprehended * 2 + 1,
    "documents together add the 1 only once")
let discarded = try store.removeNotes([try backend.getCard(.with { $0.cid = progressedIDs[3] }).noteID])
check(discarded == 1, "deleting a paragraph card's note (Discard) deletes one card")
let fewer = try progressOf(progressed)
check(fewer.base == 3 && fewer.progress == 66 && fewer.comprehension == 66,
    "a deleted paragraph card: out of the paragraph cards now, rounded down")
let documentsNow = try store.documents()
// Collection: every paragraph card, in Anki's new card order (the position a card no longer new keeps).
let allDocuments = try store.list(of: documentsNow.reversed())
var everyParagraph: Set<String> = []
for document in documentsNow {
    everyParagraph.formUnion(try store.contents(of: document.id).paragraphs.map { "\(document.id) \($0.anchor)" })
}
let positions = try allDocuments.paragraphs.map { paragraph in
    let card = try backend.getCard(.with { $0.cid = paragraph.card.id })
    return card.ctype == 0 ? Int(card.due) : Int(card.originalPosition)
}
check(Set(allDocuments.paragraphs.map(\.id)) == everyParagraph && positions == positions.sorted(),
    "Collection: every paragraph card, in the new card order")
// The browser's columns: each paragraph card's number in its document, as its page numbers them; when a card is
// due (none while new, a day for a review, a time for a step of less than a day); when it and its document were made.
check(try documentsNow.allSatisfy { document in
    try store.contents(of: document.id).paragraphs.enumerated().allSatisfy { index, paragraph in
        allDocuments.numbers["\(document.id) \(paragraph.anchor)"] == index + 1
    }
} && allDocuments.numbers.count == allDocuments.paragraphs.count, "Paragraph Number: a paragraph card's number in its document")
let dueCards = try store.contents(of: progressed).paragraphs.map(\.card)
let startOfToday = Calendar.current.startOfDay(for: .now)
let newCards = try store.contents(of: docID).paragraphs.map(\.card)
check(dueCards.count == 3 && dueCards[0].due == Calendar.current.date(byAdding: .day, value: 50, to: startOfToday)
    && dueCards[2].due == Calendar.current.date(byAdding: .day, value: -2, to: startOfToday)
    && newCards.allSatisfy { $0.isNew && $0.due == nil },
    "Due Date: a review card's day; none for a new card")
let imported = documentsNow.first { $0.id == progressed }!.created!
check(abs(imported.timeIntervalSince(dueCards[0].created)) < 5 && abs(imported.timeIntervalSinceNow) < 600,
    "Date Created: a document's import and a card's making, from their IDs")
// A dossier: kept in the collection's config, and its list is its documents' cards only.
check(try store.dossiers().isEmpty, "no dossiers to begin with")
var dossier = IRDossier(name: "Reading")
dossier.documents = [progressed]
try store.save([dossier])
check(try store.dossiers() == [dossier], "a dossier kept in the collection's config")
// A Smart Dossier keeps its search among them, one of a search of another dossier too; a dossier kept by an
// earlier Pilcrow, without a search, reads as it was.
let smartDossiers = [
    IRDossier(name: "“blue” in Collection", search: IRSearch(query: "blue", scope: .collection)),
    IRDossier(name: "“blue” in Reading", search: IRSearch(query: "blue", scope: .favorite(.dossier(dossier.id)))),
]
try store.save([dossier] + smartDossiers)
check(try store.dossiers() == [dossier] + smartDossiers, "Smart Dossiers kept with their searches, beside a dossier")
let earlierDossier = Data(#"{"id":"1","name":"Earlier","documents":["d1"]}"#.utf8)
let readEarlier = try JSONDecoder().decode(IRDossier.self, from: earlierDossier)
check(readEarlier.documents == ["d1"] && readEarlier.search == nil, "a dossier from before Smart Dossiers has no search")
try store.save([dossier])
let dossierList = try store.list(of: documentsNow.filter { $0.id == progressed }, onlyTheirCards: true)
check(dossierList.paragraphs.count == 3 && Set(dossierList.cards.map(\.card.docID)) == [progressed]
    && dossierList.progress[progressed]?.progress == 66, "a dossier's list: its documents' cards only")
// Get Info: a document's title, author, date, subject, classification, type, and comments, kept in _ir2_info.json beside the documents.
let infoDocument = documentsNow.first { $0.id == progressed }!
check(infoDocument.title == infoDocument.importedTitle && infoDocument.info == nil, "no info to begin with")
try store.setInfo(
    IRDocumentInfo(title: "Renamed", author: "A. Writer", date: "1999-04-01", subject: "Syntax",
        classification: "Linguistics", type: "Squib",
        comments: "@article{w99,\n  author = {Writer, A.},\n  year = {1999}\n}"),
    of: progressed)
let withInfo = try store.documents().first { $0.id == progressed }!
check(withInfo.title == "Renamed" && withInfo.importedTitle == infoDocument.importedTitle && withInfo.author == "A. Writer"
    && withInfo.date == "1999-04-01" && withInfo.classification == "Linguistics"
    && withInfo.subject == "Syntax" && withInfo.type == "Squib"
    && withInfo.info?.comments == "@article{w99,\n  author = {Writer, A.},\n  year = {1999}\n}",
    "Get Info's title, author, date, subject, classification, type, and comments, line breaks and all")
check(try store.documents().filter { $0.id != progressed }.allSatisfy { $0.info == nil }, "the other documents have no info")
try store.setInfo(IRDocumentInfo(), of: progressed)
let cleared = try store.documents().first { $0.id == progressed }!
check(cleared.info == IRDocumentInfo() && cleared.title == infoDocument.importedTitle,
    "cleared info is kept, empty, and the original's title shows again")
check(["2026", "2026-10-13", "2024-02-29"].allSatisfy(IRDocumentInfo.isDate)
    && !["26", "2026-10", "2026-02-30", "2026-13-01", "2026/10/13", "Oct 13, 2026"].contains(where: IRDocumentInfo.isDate),
    "a date is a day that exists, or a year alone")


let contents = try store.contents(of: docID)
check(contents.paragraphs.map(\.anchor) == ["p1", "p2"], "paragraph cards in document order")
let made = contents.paragraphs[0].cards
check(made.map(\.card.kind) == [.cloze, .enumeration, .enumeration] && made[0].title == "[…] is fun. […] is useful." && made[0].status == "New",
    "the cloze card is under its paragraph, with its blank")
check(contents.paragraphs[1].card.title == "Second part. Third part.", "paragraph text as one line")

// Create ▸ Cloze on a cloze: the page takes its mark away, keeping the text, and saves the paragraph. The cloze
// note's Text then has no cloze, so the clean-up after rating removes it.
let p1Mark = "<span data-cloze=\"p1.c1\">Reading</span>"
let p1Unclozed = try texts(docID)["p1"]!.replacing(p1Mark, with: "Reading")
try store.save(docID: docID, change: IRChange(html: store.document(docID).replacing(p1Mark, with: "Reading"),
    texts: ["p1": p1Unclozed], plain: ["p1": p1Unclozed]), deckID: 1)
check(try !store.document(docID).contains("p1.c1") && texts(docID)["p1"] == p1Unclozed && texts(docID)["p1.c1"] == p1Unclozed,
    "a removed cloze mark: its note's Text is the paragraph's, with no cloze")
check(try store.tidyNotes(docID).first { $0.anchor == "p1.c1" }?.hasCloze == false, "so the clean-up removes it")

let decks = try IRDecks.ensure(backend)
check(try IRDecks.ensure(backend) == decks && ([IRDecks.root] + IRDecks.tiers).allSatisfy { decks[$0] != nil },
    "Pilcrow's decks added once")
// Anki compares deck names without regard to case: decks named "ir2" and "ir2::tier 3" are IR2 and its Tier 3.
do {
    let other = try Backend(preferredLanguages: ["en"])
    try FileManager.default.createDirectory(at: folder.appending(path: "case/collection.media"), withIntermediateDirectories: true)
    try other.openCollection(at: folder.appending(path: "case/collection.anki2"))
    var lower = try other.newDeck()
    lower.name = "ir2::tier 3"
    let lowerID = try other.addDeck(lower).id
    let found = try IRDecks.ensure(other)
    let names = try other.deckNames().map(\.name)
    check(found[IRDecks.tiers[2]] == lowerID && found[IRDecks.root] != nil
        && names.allSatisfy { !$0.contains("+") } && names.count == 10,
        "decks named in another case are Pilcrow's, not added again")
    // Mature from 61 days in the statistics (Anki's is 21): Card Counts has a review card of 60 days as young and one
    // of 61 as mature.
    let otherStore = IRStore(backend: other, media: IRMediaFolder(folder.appending(path: "case/collection.media")))
    let twoCards = try otherStore.importDocument(
        html: "<div data-ir=\"p1\"><p>a</p></div><div data-ir=\"p2\"><p>b</p></div>",
        paragraphs: [("p1", "<p>a</p>"), ("p2", "<p>b</p>")], source: "", deckID: lowerID)
    let reviewCards = try other.cardIDs(matching: "\"DocId:\(twoCards)\"").sorted()
        .map { id in try other.getCard(.with { $0.cid = id }) }
    _ = try other.updateCards(.with {
        $0.cards = zip(reviewCards, [60, 61]).map { card, interval in
            var card = card
            (card.ctype, card.queue, card.interval, card.due, card.reps) = (2, 2, UInt32(interval), 1000, 1)
            return card
        }
        $0.skipUndoEntry = true
    })
    let counts = try otherStore.statistics(of: .document(twoCards))?.cards
    check(counts == [.paragraph: [.young: 1, .mature: 1]], "a review card of 60 days is young, of 61 days mature")
    try other.closeCollection(.init())
}
// The PBIR preset, with the add-on's values as Anki reads them, on every one of the decks; one preset, however often.
let presets = try backend.getDeckConfigsForUpdate(.with { $0.did = decks[IRDecks.root]! }).allConfig.map(\.config)
let pbir = presets.filter { $0.name == IRDecks.presetName }
check(pbir.count == 1, "one PBIR preset")
let options = pbir[0].config
check(options.learnSteps == [10080] && options.relearnSteps == [10080, 15840, 18720] && options.initialEase == 1.5
    && options.easyMultiplier == 2 && options.hardMultiplier == 0.99 && options.intervalMultiplier == 0.8
    && options.graduatingIntervalGood == 47 && options.graduatingIntervalEasy == 337 && options.minimumLapseInterval == 17
    && options.lapseMultiplier == 0 && options.leechThreshold == 3 && options.leechAction == .suspend
    && options.newPerDay == 256 && options.reviewsPerDay == 512 && options.capAnswerTimeToSecs == 600 && options.showTimer
    && options.buryNew && options.buryReviews && options.buryInterdayLearning,
    "the PBIR preset has the add-on's values")
// The preset is how Pilcrow schedules, not a setting: an option changed in it is Pilcrow's again the next time Pilcrow
// opens the collection, and an unchanged preset isn't written again.
var presetJSON = try JSONSerialization.jsonObject(with: backend.getDeckConfigLegacy(.with { $0.dcid = pbir[0].id }).json)
    as! [String: Any]
var newOptions = presetJSON["new"] as! [String: Any]
newOptions["ints"] = [3, 4, 0]
presetJSON["new"] = newOptions
_ = try backend.addOrUpdateDeckConfigLegacy(.with { $0.json = try! JSONSerialization.data(withJSONObject: presetJSON) })
check(try backend.getDeckConfig(.with { $0.dcid = pbir[0].id }).config.graduatingIntervalGood == 3, "an option changed")
_ = try IRDecks.ensure(backend)
let restored = try backend.getDeckConfig(.with { $0.dcid = pbir[0].id })
check(restored.config.graduatingIntervalGood == 47 && restored.config.graduatingIntervalEasy == 337, "it is Pilcrow's again")
_ = try IRDecks.ensure(backend)
check(try backend.getDeckConfig(.with { $0.dcid = pbir[0].id }).mtimeSecs == restored.mtimeSecs, "and isn't written again")
let irDecks = try ([IRDecks.root] + IRDecks.tiers).map { name in try backend.getDeck(.with { $0.did = decks[name]! }).normal }
check(irDecks.allSatisfy { $0.configID == pbir[0].id }, "IR2 and its Tiers use it")
check(irDecks[0].newLimit == 255 && irDecks[0].reviewLimit == 1024
    && zip(irDecks.dropFirst(), [128, 64, 32, 16, 8, 4, 2, 1]).allSatisfy { $0.newLimit == $1 && $0.reviewLimit == 128 },
    "IR2's own limits are the Tiers' total, which never caps them; each Tier has the add-on's")
// A Tier's limits are Pilcrow's, as the preset is: changed, they are the add-on's again the next time Pilcrow opens the
// collection, and an unchanged deck isn't written again.
var tier2 = try backend.getDeck(.with { $0.did = decks[IRDecks.tiers[1]]! })
tier2.normal.newLimit = 5
tier2.normal.reviewLimit = 9
_ = try backend.updateDeck(tier2)
_ = try IRDecks.ensure(backend)
let tier2Again = try backend.getDeck(.with { $0.did = decks[IRDecks.tiers[1]]! })
check(tier2Again.normal.newLimit == 64 && tier2Again.normal.reviewLimit == 128, "a changed Tier's limits are the add-on's again")
try await Task.sleep(for: .seconds(1.1))  // Anki's modified time is in seconds.
_ = try IRDecks.ensure(backend)
check(try backend.getDeck(.with { $0.did = decks[IRDecks.tiers[1]]! }).mtimeSecs == tier2Again.mtimeSecs,
    "and the Tier isn't written again")
let other = try store.importDocument(html: "<div data-ir=\"p1\"><p>x</p></div>", paragraphs: [("p1", "<p>x</p>")], source: "", deckID: 1)
let docCards = try backend.searchCards(.with { $0.search = "\"DocId:\(docID)\"" }).ids.count
let tier3 = decks[IRDecks.tiers[2]]!
let documentBefore = try store.document(docID)
check(try store.move(docID: docID, to: tier3) == docCards && docCards == 7, "the document's cards moved")
check(try backend.searchCards(.with { $0.search = "\"DocId:\(docID)\" -did:\(tier3)" }).ids.isEmpty
    && backend.searchCards(.with { $0.search = "\"DocId:\(other)\" did:1" }).ids.count == 1, "only that document's")
check(try store.move(docID: docID, to: tier3) == 0 && store.document(docID) == documentBefore, "moving again changes nothing")
// Tiers: each Tier's documents, those with new cards first in the order of their first new card (not the order they
// were imported in), then those with none; a document whose cards are in no Tier is in none.
_ = try store.move(docID: progressed, to: tier3)
pauseForTimestamp()
let later = try store.importDocument(html: "<div data-ir=\"p1\"><p>z</p></div>", paragraphs: [("p1", "<p>z</p>")], source: "", deckID: tier3)
_ = try backend.updateCards(.with {
    var card = try backend.getCard(.with { $0.cid = try store.contents(of: later).paragraphs[0].card.id })
    card.due = 0
    $0.cards = [card]
    $0.skipUndoEntry = true
})
let tiers = try store.tiers(of: store.documents())
check(try !backend.searchCards(.with { $0.search = "\"DocId:\(docID)\" is:new" }).ids.isEmpty
    && backend.searchCards(.with { $0.search = "\"DocId:\(progressed)\" is:new" }).ids.isEmpty
    && tiers.documents[2] == [later, docID, progressed], "Tiers: a Tier's documents by their first new card, none last")
check(tiers.documents.count == 8 && tiers.documents.enumerated().allSatisfy { $0.offset == 2 || $0.element.isEmpty }
    && tiers.progress[progressed]?.progress == 66, "only in their Tier, with their Progress and Comprehension")
check(try tiers.decks[docID] == tier3 && tiers.decks[other] == 1 && tiers.decks["zzzzzzzzzzzz"] == nil
    && store.list(of: store.documents()).decks == tiers.decks, "each document's deck, none with no cards, in Tiers and lists")
check(try [docID, other, progressed].allSatisfy { id in
    let page = try store.contents(of: id), listed = tiers.progress[id]
    return page.deckID == tiers.decks[id] && page.progress.progress == listed?.progress
        && page.progress.newCards == listed?.newCards && page.progress.unstudiedCards == listed?.unstudiedCards
        && page.progress.buriedCards == listed?.buriedCards && page.progress.leeches == listed?.leeches
}, "a document's page counts its deck and cards as the lists do")
// Change Tier in the browser: Tiers changed in place match Tiers read again, out of a Tier and back into its place.
var movedTiers = tiers
let tier5 = decks[IRDecks.tiers[4]]!
_ = try store.move(docID: docID, to: tier5)
movedTiers.move(docID, toTier: 4, deck: tier5)
let reread = try store.tiers(of: store.documents())
check(movedTiers.documents == reread.documents && movedTiers.documents[4] == [docID] && movedTiers.decks == reread.decks,
    "a document moved in Tiers is in its new Tier, as Tiers read again has it")
_ = try store.move(docID: docID, to: tier3)
movedTiers.move(docID, toTier: 2, deck: tier3)
check(movedTiers.documents == tiers.documents && movedTiers.decks == tiers.decks, "and back in its place in its Tier")
// Delete from Collection: the document's IR2 notes, kept for the statistics; its two files and its images, into Anki's
// media trash; its place in the dossiers and its info.
let doomed = try store.importDocument(
    html: "<div data-ir=\"p1\"><p>gone</p><img src=\"IMG1\"></div><div data-ir=\"p2\"><p>soon</p></div>",
    paragraphs: [("p1", "<p>gone</p><img src=\"IMG1\">"), ("p2", "<p>soon</p>")],
    images: [("IMG1", Data([0x89, 0x50, 0x4E, 0x47]), "png")], source: "", deckID: tier3)
// A PDF, added as Get Info adds one, and replaced.
let pdfFile = folder.appending(path: "chosen.pdf")
try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: pdfFile)
check(!store.has(.pdf, doomed), "a document has no PDF to begin with")
try store.set(.pdf, doomed, from: pdfFile)
try store.set(.pdf, doomed, from: pdfFile)
check(try store.has(.pdf, doomed) && Data(contentsOf: store.media.url(of: .pdf, doomed)) == Data(contentsOf: pdfFile)
    && FileManager.default.fileExists(atPath: pdfFile.path)
    && store.documents().first { $0.id == doomed }?.attachments == [.pdf],
    "Add PDF… copies the file beside the document's files, also in place of the PDF it had")
// A citation, added as Get Info adds one: a BibTeX file, kept as it is, beside the PDF.
let citationFile = folder.appending(path: "chosen.bib")
try Data("@book{nespor2007prosodic,\n  title={Prosodic Phonology}\n}\n".utf8).write(to: citationFile)
try store.set(.citation, doomed, from: citationFile)
check(try store.media.url(of: .citation, doomed).lastPathComponent == "_ir2_\(doomed).bib"
    && Data(contentsOf: store.media.url(of: .citation, doomed)) == Data(contentsOf: citationFile)
    && store.documents().first { $0.id == doomed }?.attachments == [.pdf, .citation],
    "Add Citation File… copies the BibTeX file beside the document's files, as it is")
let doomedFiles = [store.media.documentURL(doomed), store.media.documentURL(doomed, original: true),
    media.appending(path: "_ir2_\(doomed)_0001.png"), store.media.url(of: .pdf, doomed), store.media.url(of: .citation, doomed)]
var keptDossier = IRDossier(name: "Kept")
keptDossier.documents = [docID, doomed]
try store.save([keptDossier])
try store.setInfo(IRDocumentInfo(title: "Doomed", author: nil, date: nil, classification: "Gone", type: nil, comments: nil), of: doomed)
check(doomedFiles.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "a document with an image, to delete")
let doomedCards = try backend.cardIDs(matching: IRStore.search(forCardsOf: doomed))
let otherCards = try backend.cardIDs(matching: "-\"DocId:\(doomed)\"").count
check(try store.deleteDocument(doomed) == 2 && doomedCards.count == 2, "Delete from Collection deletes the document's cards")
check(try backend.searchNotes(.with { $0.search = "\"DocId:\(doomed)\"" }).ids.isEmpty
    && backend.cardIDs(matching: "-\"DocId:\(doomed)\"").count == otherCards, "its notes, and no others")
let trash = folder.appending(path: "media.trash")
check(try doomedFiles.allSatisfy { !FileManager.default.fileExists(atPath: $0.path)
    && FileManager.default.fileExists(atPath: trash.appending(path: $0.lastPathComponent).path) }
    && !store.documents().contains { $0.id == doomed }, "its two files, its image and its PDF are in Anki's media trash, and it isn't listed")
check(try store.dossiers().first?.documents == [docID] && store.documentInfo()[doomed] == nil,
    "it is out of its dossier, which keeps the others, and its info is gone")
check(try doomedCards.allSatisfy { try store.deletedCards()[$0]?.document == doomed }, "its cards are kept for the statistics")
check(try store.deleteDocument(doomed) == 0, "deleting it again changes nothing")

// Make Missing Paragraph Cards: a paragraph whose card was discarded gets a new paragraph card; the others stay.
pauseForTimestamp()
let mended = try store.importDocument(
    html: (1...3).map { "<div data-ir=\"p\($0)\"><p>Part \($0).</p></div>" }.joined(),
    paragraphs: (1...3).map { ("p\($0)", "<p>Part \($0).</p>") }, source: "", deckID: tier3)
let mendedNotes = { try backend.searchNotes(.with { $0.search = "\"DocId:\(mended)\" \"note:IR2 Paragraph\"" }).ids }
let discardedNote = try mendedNotes().first { id in try backend.getNote(.with { $0.nid = id }).fields[1] == "p2" }!
try store.removeNotes([discardedNote])
check(try store.contents(of: mended).missingParagraphs == ["p2"], "a paragraph whose card was discarded is missing its card")
let kept = Set(try mendedNotes())
let paragraphsOfMended = (1...3).map { (id: "p\($0)", html: "<p>Part \($0).</p>") }
check(try store.makeMissingParagraphNotes(mended, paragraphs: paragraphsOfMended, deckID: tier3) == 1,
    "Make Missing Paragraph Cards makes one card")
let madeNotes = try Set(mendedNotes()).subtracting(kept)
let madeNote = try backend.getNote(.with { $0.nid = madeNotes.first! })
let madeCardID = try backend.cardIDs(matching: "nid:\(madeNotes.first!)").first!
let madeCard = try backend.getCard(.with { $0.cid = madeCardID })
let mendedNow = Set(try mendedNotes())
check(madeNotes.count == 1 && kept.isSubset(of: mendedNow) && madeNote.fields[1] == "p2"
    && madeNote.fields[2] == "<p>Part 2.</p>" && madeCard.deckID == tier3 && madeCard.ctype == 0,
    "it is a new card of that paragraph, in the document's Tier, and the other notes stay")
check(try store.contents(of: mended).missingParagraphs.isEmpty
    && store.makeMissingParagraphNotes(mended, paragraphs: paragraphsOfMended, deckID: tier3) == 0,
    "then none is missing, and doing it again makes none")
try store.deleteDocument(mended)  // so the checks below study the cards they had

check(StudyLimits.scaled(100, by: Decimal(string: "1.1")!) == 110, "100 × 1.1 is 110, not rounded up past it")
check(StudyLimits.scaled(128, by: Decimal(string: "1.1")!) == 141 && StudyLimits.scaled(5, by: 0) == 0, "limits round up")
check(StudyLimits.multiplier(base: Decimal(string: "1.5")!, health: 0, exponent: 0) == Decimal(string: "1.5")!
    && StudyLimits.multiplier(base: 1, health: 97, exponent: 1) == Decimal(string: "0.97")!,
    "the multiplier is α × H^β, H Health as a percentage, β 0 leaving α as it is")
check(StudyLimits.multiplier(base: 1, health: 97, exponent: 20) == Decimal(string: "0.5438")!
    && StudyLimits.multiplier(base: 2, health: 90, exponent: 20) == Decimal(string: "0.2432")!,
    "the multiplier is to four decimal places")
func addDeck(_ name: String, new: UInt32? = nil, review: UInt32? = nil) throws -> Int64 {
    var deck = try backend.newDeck()
    deck.name = name
    if let new { deck.normal.newLimit = new }
    if let review { deck.normal.reviewLimit = review }
    return try backend.addDeck(deck).id
}
let parent = try addDeck("Parent"), own = try addDeck("Parent::Own", new: 128, review: 128)
let preset = try addDeck("Parent::Preset")
let limits = StudyLimits(backend: backend, parentID: parent)
let presetConfig = try backend.getDeckConfig(.with { $0.dcid = 1 }).config
check(try limits.base()[own]?.new == 128 && limits.base()[preset]?.new == presetConfig.newPerDay, "base limits from deck options")
try limits.apply(Decimal(string: "1.5")!)
let today = try backend.schedTimingToday().daysElapsed
func todayLimits(_ id: Int64) throws -> (UInt32, UInt32, UInt32) {
    guard case .normal(let normal)? = try backend.getDeck(.with { $0.did = id }).kind else { return (0, 0, 0) }
    return (normal.newLimitToday.limit, normal.reviewLimitToday.limit, normal.newLimitToday.today)
}
let ownToday = try todayLimits(own), presetToday = try todayLimits(preset), parentToday = try todayLimits(parent)
check(ownToday == (192, 192, today), "own limits scaled for today")
check(presetToday.0 == StudyLimits.scaled(presetConfig.newPerDay, by: 1.5)
    && presetToday.1 == StudyLimits.scaled(presetConfig.reviewsPerDay, by: 1.5), "preset limits scaled for today")
check(parentToday.0 == ownToday.0 + presetToday.0 && parentToday.1 == ownToday.1 + presetToday.1, "parent's limit is the total")
check(try backend.getDeck(.with { $0.did = own }).normal.newLimit == 128, "deck options unchanged")
let undoBefore = try backend.getUndoStatus().lastStep
try limits.apply(Decimal(string: "1.5")!)
check(try backend.getUndoStatus().lastStep == undoBefore, "applying again changes nothing")

/// A document's reviews today, of a group's cards or of all its cards, in its statistics: how many, and how long
/// they took.
func reviewsToday(_ docID: String, _ group: IRCardGroup? = nil) throws -> [Int] {
    let statistics = try store.statistics(of: .document(docID))!
    let today = statistics.reviews.filter { $0.date == statistics.today && (group == nil || $0.group == group) }
    return [today.map(\.count).reduce(0, +), today.map(\.milliseconds).reduce(0, +)]
}

/// A card's document, and its group in the statistics: a paragraph card, or a quiz card (every other kind).
func documentAndGroup(_ card: Anki_Cards_Card) throws -> (String, IRCardGroup) {
    let irCard = try store.card(for: card)!
    return (irCard.docID, irCard.kind == .paragraph ? .paragraph : .quiz)
}

// Statistics: a new card's first answer is a review of its document, in its card's group.
studiedDeck = 1
let answered = try session.nextCard(in: studiedDeck)!
let (answeredDoc, answeredGroup) = try documentAndGroup(answered.card)
check(answered.card.ctype == 0, "a new card to answer")
let groupBefore = try reviewsToday(answeredDoc, answeredGroup)
try session.answer(answered, rating: .good, millisecondsTaken: 1000)
check(try reviewsToday(answeredDoc, answeredGroup) == [groupBefore[0] + 1, groupBefore[1] + 1000],
    "Reviews: an answer counts, with its time, in its card's group")

// Delete: the time the card was shown goes in the review log first, as an answer's would, up to the preset's Maximum
// Answer Seconds, with no button; it stays there once the card's note is deleted, and its document's Reviews count it.
let deletedCard = try session.nextCard(in: studiedDeck)!
let deletedDoc = try store.card(for: deletedCard.card)!.docID
let reviewsBefore = try reviewsToday(deletedDoc)
let maxSecs = try backend.getDeckConfig(.with {
    $0.dcid = try backend.getDeck(.with { $0.did = deletedCard.card.deckID }).normal.configID
}).config.capAnswerTimeToSecs
check(deletedCard.card.ctype == 0 && maxSecs > 0, "a new card to delete")
try session.logShownTime(deletedCard, millisecondsTaken: Int(maxSecs + 5) * 1000)
check(try store.removeNotes([deletedCard.card.noteID]) == 1, "its note deleted")
let deletedLog = try backend.getReviewLogs(.with { $0.cid = deletedCard.card.id }).entries
check(deletedLog.count == 1 && deletedLog[0].buttonChosen == 0 && deletedLog[0].reviewKind == .learning
    && deletedLog[0].takenSecs == Float(maxSecs),
    "the review log keeps the time it was shown: a Learning entry, no button, at most \(maxSecs) seconds")
check(try reviewsToday(deletedDoc) == [reviewsBefore[0] + 1, reviewsBefore[1] + Int(maxSecs) * 1000],
    "its document's Reviews count it, though the card is gone")
// (Anki's text isolates each number with U+2068 and U+2069.)
let studiedText = try backend.studiedToday().val.filter { $0 != "\u{2068}" && $0 != "\u{2069}" }
check(studiedText.contains("Studied 2 cards") && studiedText.contains("in 1.02 minutes"), "and so does Studied Today")
// And a card in its learning steps, discarded: in its group too, though its card is gone.
let learner = try session.nextCard(in: studiedDeck)!
let (learnerDoc, learnerGroup) = try documentAndGroup(learner.card)
try session.answer(learner, rating: .good, millisecondsTaken: 1000)
studiedDeck = try session.customStudy(cardIDs: [learner.card.id])
let learning = try session.nextCard(in: studiedDeck)!
check(learning.card.id == learner.card.id && learning.card.ctype == 1, "a card in its learning steps to discard")
let learnerBefore = try reviewsToday(learnerDoc, learnerGroup)
try session.logShownTime(learning, millisecondsTaken: 1000)
try store.removeNotes([learning.card.noteID])
try session.emptyCustomStudy()
studiedDeck = 1
check(try reviewsToday(learnerDoc, learnerGroup) == [learnerBefore[0] + 1, learnerBefore[1] + 1000],
    "Reviews: a discarded card's time counts in its group")

// Collection's Review: the cards of every document that aren't new, as Collection's list has them, studied in the
// Custom Study Session by their due date.
let reviewDoc = try store.importDocument(
    html: (1...4).map { "<div data-ir=\"p\($0)\"><p>r\($0)</p></div>" }.joined(),
    paragraphs: (1...4).map { ("p\($0)", "<p>r\($0)</p>") }, source: "", deckID: 1)
let reviewCards = try backend.searchCards(.with { $0.search = "\"DocId:\(reviewDoc)\"" }).ids
let studied = try backend.searchCards(.with { $0.search = "-is:new" }).ids
check(reviewCards.count == 4, "four cards to review")
for (cards, days) in [(reviewCards[0], "4"), (reviewCards[1], "1"), (reviewCards[2], "2"), (reviewCards[3], "9")]
    .map({ ([$0.0], $0.1) }) + [(studied, "20")] {
    _ = try backend.setDueDate(.with { $0.cardIds = cards; $0.days = days })
}
let collectionReview = try store.collectionReviewCardIDs()
check(try collectionReview == store.list(of: store.documents()).cards.filter { !$0.isNew }.map(\.id)
    && Set(reviewCards).isSubset(of: collectionReview),
    "Collection's Review takes the cards of Collection's list that aren't new")
studiedDeck = try session.customStudy(cardIDs: collectionReview)
let firstReview = try session.nextCard(in: studiedDeck)!
check(firstReview.card.id == reviewCards[1], "Collection's Review: the card due first comes first")
try session.emptyCustomStudy()
studiedDeck = 1

// The line import puts under a web page's title: its byline and date.
func bylineOf(_ line: String?) throws -> (author: String?, date: String?)? {
    let top = line.map { "<h1>A Title</h1>\n<div>\($0)</div>\n" } ?? "<h1>A Title</h1>\n"
    let id = try store.importDocument(
        html: top + "<div data-ir=\"p1\"><p>Text.</p></div>", paragraphs: [("p1", "<p>Text.</p>")],
        source: "https://example.com/a", deckID: 1)
    Thread.sleep(forTimeInterval: 0.002)  // import names a document by the millisecond
    return store.byline(id)
}
let both = try bylineOf("Felix Rieseberg, 2026-10-13")
check(both?.author == "Felix Rieseberg" && both?.date == "2026-10-13", "a byline and a date")
let onlyDate = try bylineOf("2009-01-21")
check(onlyDate?.author == nil && onlyDate?.date == "2009-01-21", "a date alone")
let onlyAuthor = try bylineOf("Smith, Jones &amp; Brown")
check(onlyAuthor?.author == "Smith, Jones & Brown" && onlyAuthor?.date == nil, "a byline alone, commas and all")
let noDate = try bylineOf("Free ReadingAug 27, 2026")
check(noDate?.author == "Free ReadingAug 27, 2026" && noDate?.date == nil, "a line without import's date is the byline")
check(try bylineOf(nil) == nil, "no line, no byline")

// A document's statistics, from its cards and the review log: three paragraph cards answered days ago (Anki logs an
// answer at the time given), into the states given here. p1 into a learning step of 7 days 10 days ago (logged as
// 7 days, as a review's interval is), then into review with an interval of 70 days 3 days ago; p2 into review with
// 5 days 20 days ago, and overdue since; p3 into review with 30 days 8 days ago, and deleted today.
pauseForTimestamp()
let historied = try store.importDocument(
    html: (1...3).map { "<div data-ir=\"p\($0)\"><p>\($0)</p></div>" }.joined(),
    paragraphs: (1...3).map { ("p\($0)", "<p>\($0)</p>") }, source: "", deckID: 1)
let historyIDs = try store.contents(of: historied).paragraphs.map(\.card.id)
let answeredNow = Int64(Date.now.timeIntervalSince1970 * 1000)
func answer(_ id: Int64, daysAgo: Int64, _ state: Anki_Scheduler_SchedulingState) throws {
    _ = try backend.answerCard(.with {
        $0.cardID = id
        $0.currentState = try backend.getSchedulingStates(.with { $0.cid = id }).current
        $0.newState = state
        $0.rating = .good
        $0.answeredAtMillis = answeredNow - daysAgo * 86_400_000
    })
}
func review(_ days: UInt32) -> Anki_Scheduler_SchedulingState {
    .with { $0.normal.review = .with { ($0.scheduledDays, $0.easeFactor) = (days, 2.5) } }
}
try answer(historyIDs[0], daysAgo: 10, .with {
    $0.normal.learning = .with { ($0.remainingSteps, $0.scheduledSecs) = (1, 7 * 86_400) }
})
try answer(historyIDs[0], daysAgo: 3, review(70))
try answer(historyIDs[1], daysAgo: 20, review(5))
try answer(historyIDs[2], daysAgo: 8, review(30))
let historyDay = Int32(try backend.schedTimingToday().daysElapsed)
_ = try backend.updateCards(.with {
    var card = try backend.getCard(.with { $0.cid = historyIDs[1] })
    card.due = historyDay - 15
    $0.cards = [card]
    $0.skipUndoEntry = true
})
try store.removeNotes([try backend.getCard(.with { $0.cid = historyIDs[2] }).noteID])
let deletedP3 = try store.deletedCards()[historyIDs[2]]
check(deletedP3?.document == historied && deletedP3?.kind == IRCard.Kind.paragraph.rawValue && deletedP3?.type == 2
    && deletedP3?.interval == 30, "a deleted card is kept with its document, its kind and its scheduling")
let historyStatistics = try store.statistics(of: .document(historied))!
let historyNow = try progressOf(historied)
let shownNow = historyStatistics.progress
check((shownNow.paragraphCards, shownNow.studied, shownNow.comprehended, shownNow.progress)
    == (historyNow.paragraphCards, historyNow.studied, historyNow.comprehended, 50)
    && (shownNow.fewerCards, shownNow.inStepsOrOverdue, shownNow.health) == (historyNow.fewerCards, historyNow.inStepsOrOverdue, historyNow.health),
    "Progress, Comprehension and Health: the browser's")
// Health: the cards fewer than import made (3 − 2 = 1) and p1, mature and not overdue, against p2, overdue: 2 of 3.
check((historyNow.fewerCards, historyNow.comprehended, historyNow.inStepsOrOverdue, historyNow.health) == (1, 1, 1, 66),
    "Health: fewer cards and mature ones against those in steps or overdue")
// Reviews: the four answers, each on its day, all of paragraph cards, the deleted card's among them. Card Counts:
// p1 mature, p2 young; p3 is gone.
let historyToday = historyStatistics.today
let reviewDays = historyStatistics.reviews.map {
    (Int(($0.date.timeIntervalSince(historyToday) / 86_400).rounded()), $0.group, $0.count)
}
check(reviewDays.count == 4 && zip(reviewDays, [-20, -10, -8, -3]).allSatisfy { $0 == ($1, IRCardGroup.paragraph, 1) },
    "Reviews: each answer on its day, the deleted card's too")
check(historyStatistics.cards == [.paragraph: [.mature: 1, .young: 1]], "Card Counts: the cards there are, by state")

// A dossier's statistics, and Collection's: their documents' added up, the percentages as the browser's list
// headers count them; none for a dossier deleted.
let dossiersBefore = try store.dossiers()
var statisticsDossier = IRDossier(name: "Statistics")
statisticsDossier.documents = [historied, docID]
try store.save(dossiersBefore + [statisticsDossier])
/// The numbers a Statistics window shows, as one value to compare: the cards by group and state, the paragraph cards
/// import made, the reviews by group, and the counts the percentages come from.
func totals(_ statistics: IRStatistics) -> [String: Int] {
    var totals = ["original": statistics.originalCards, "studied": statistics.progress.studied,
                  "base": statistics.progress.base, "comprehended": statistics.progress.comprehended,
                  "fewerCards": statistics.progress.fewerCards, "inStepsOrOverdue": statistics.progress.inStepsOrOverdue]
    for (group, states) in statistics.cards { for (state, count) in states { totals["\(group) \(state)", default: 0] += count } }
    for review in statistics.reviews {
        totals["\(review.group) reviews", default: 0] += review.count
        totals["\(review.group) milliseconds", default: 0] += review.milliseconds
    }
    return totals
}
func added(_ subjects: [IRStatisticsSubject]) throws -> [String: Int] {
    try subjects.map { totals(try store.statistics(of: $0)!) }.reduce(into: [:]) { sum, next in sum.merge(next, uniquingKeysWith: +) }
}
let dossierStatistics = try store.statistics(of: .dossier(statisticsDossier.id))!
let dossierAdded = try added([.document(historied), .document(docID)])
check(dossierStatistics.name == "Statistics" && totals(dossierStatistics) == dossierAdded,
    "a dossier's statistics: its documents' added up")
let everyDocument = try store.documents()
let collectionStatistics = try store.statistics(of: .collection)!
let collectionAdded = try added(everyDocument.map { .document($0.id) })
check(collectionStatistics.name == nil && totals(collectionStatistics) == collectionAdded,
    "Collection's: all the documents' added up")
let listProgress = try store.list(of: everyDocument).progress
let rowsProgress = IRDocumentProgress(combining: everyDocument.compactMap { listProgress[$0.id] })
check((collectionStatistics.progress.progress, collectionStatistics.progress.comprehension, collectionStatistics.progress.health)
    == (rowsProgress.progress, rowsProgress.comprehension, rowsProgress.health),
    "Collection's percentages are its documents' rows' together")
let collectionCards = collectionStatistics.cards.values.flatMap(\.values).reduce(0, +)
check(listProgress.values.contains { $0.fewerCards > 0 } && listProgress.values.contains { $0.fewerCards < 0 }
    && rowsProgress.fewerCards == collectionStatistics.originalCards - collectionCards,
    "Health takes documents with fewer and more cards than import made as one: all their cards at import, less all their cards now")
check(try store.collectionProgress().health == collectionStatistics.progress.health,
    "the multiplier reads the Health Collection's statistics show")
try store.save(dossiersBefore)
check(try store.statistics(of: .dossier(statisticsDossier.id)) == nil, "a deleted dossier has none")
// A classification's, a subject's and a type's: the documents whose info has it, added up; none for one no document
// has.
try store.setInfo(IRDocumentInfo(subject: "Both", classification: "Statistics", type: "First"), of: historied)
try store.setInfo(IRDocumentInfo(subject: "Both", classification: "Statistics"), of: docID)
let classificationStatistics = try store.statistics(of: .info(.classification, "Statistics"))!
let subjectStatistics = try store.statistics(of: .info(.subject, "Both"))!
let typeStatistics = try store.statistics(of: .info(.type, "First"))!
let typeAdded = try added([.document(historied)])
check(classificationStatistics.name == "Statistics" && totals(classificationStatistics) == dossierAdded
    && totals(subjectStatistics) == dossierAdded && totals(typeStatistics) == typeAdded,
    "a classification's, a subject's and a type's statistics: their documents' added up")
check(try store.statistics(of: .info(.classification, "Nobody's")) == nil, "none for a classification no document has")
// Authors: the names commas part, each once, in the order written; an author's statistics are those of the documents
// that have the name among theirs.
check(IRDocumentInfo(author: "Zoë Belk, Heather Newell ,, Zoë Belk,").authors == ["Zoë Belk", "Heather Newell"]
    && IRDocumentInfo(author: "Smith & Jones").authors == ["Smith & Jones"] && IRDocumentInfo().authors.isEmpty,
    "a document's authors are the names its commas part")
try store.setInfo(IRDocumentInfo(author: "Zoë Belk, Heather Newell"), of: historied)
try store.setInfo(IRDocumentInfo(author: "Heather Newell"), of: docID)
check(totals(try store.statistics(of: .info(.author, "Heather Newell"))!) == dossierAdded
    && totals(try store.statistics(of: .info(.author, "Zoë Belk"))!) == typeAdded
    && (try store.statistics(of: .info(.author, "Zoë Belk, Heather Newell"))) == nil,
    "an author's statistics: those of the documents with the author among theirs")
try store.setInfo(IRDocumentInfo(), of: historied)
try store.setInfo(IRDocumentInfo(), of: docID)

// Recently Studied: the cards studied today and yesterday, the most recent first, and their paragraph cards, each once,
// where the last studied of its paragraph's cards comes. Answered an hour from now, a minute apart, so they come
// before all the rest; Set Due Date isn't studying.
let recentContents = try store.contents(of: docID)
let recentP1 = recentContents.paragraphs.first { $0.anchor == "p1" }!, recentP2 = recentContents.paragraphs.first { $0.anchor == "p2" }!
let recentCloze = recentP1.cards.first { $0.card.kind == .cloze }!
for (minutes, id) in [(1, recentP2.card.id), (2, recentCloze.id), (3, recentP2.card.id)] {
    _ = try backend.answerCard(.with {
        $0.cardID = id
        $0.currentState = try backend.getSchedulingStates(.with { $0.cid = id }).current
        $0.newState = review(5)
        $0.rating = .good
        $0.answeredAtMillis = Int64(Date.now.timeIntervalSince1970 * 1000) + 3_600_000 + Int64(minutes) * 60_000
    })
}
pauseForTimestamp()
let yesterdays = try store.importDocument(
    html: (1...2).map { "<div data-ir=\"p\($0)\"><p>\($0)</p></div>" }.joined(),
    paragraphs: (1...2).map { ("p\($0)", "<p>\($0)</p>") }, source: "", deckID: 1)
let yesterdaysCards = try store.contents(of: yesterdays).paragraphs.map(\.card.id)
try answer(yesterdaysCards[0], daysAgo: 1, review(5))
try answer(yesterdaysCards[1], daysAgo: 2, review(5))
let recent = try store.recentlyStudied()
check(recent.paragraphs.prefix(2).map(\.card.id) == [recentP2.card.id, recentP1.card.id]
    && recent.cards.prefix(2).map(\.id) == [recentP2.card.id, recentCloze.id]
    && Set(recent.paragraphs.map(\.id)).count == recent.paragraphs.count && Set(recent.cards.map(\.id)).count == recent.cards.count,
    "Recently Studied: the cards studied last first, each once, a paragraph card where a card made from its paragraph was studied")
check(recent.cards.contains { $0.id == yesterdaysCards[0] } && !recent.cards.contains { $0.id == yesterdaysCards[1] }
    && !recent.cards.contains { historyIDs.contains($0.id) },
    "Recently Studied holds a card studied yesterday, and none last studied before")
let recentTimes = recent.paragraphs.prefix(2).compactMap { recent.lastStudied[$0.id] }
let recentPage = try store.contents(of: docID).paragraphs
let recentListed = try store.list(of: [listed[0]], onlyTheirCards: true)
let listedP1 = recentListed.paragraphs.first { $0.anchor == "p1" }!
check(recentTimes.count == 2 && recentTimes[0] > recentTimes[1]
    && recentPage.first { $0.anchor == "p1" }?.lastStudied == recentTimes[1]
    && recentPage.first { $0.anchor == "p2" }?.lastStudied == recentTimes[0]
    && recentListed.lastStudied[listedP1.id] == recentTimes[1],
    "Last Studied: a paragraph card's is its cards' last, the same in Recently Studied, a list and its page")
check(recent.cards.prefix(2).map { recent.cardLastStudied[$0.id] } == recentTimes
    && recent.documentLastStudied[docID] == recentTimes[0]
    && recentListed.cardLastStudied[recentCloze.id] == recentTimes[1]
    && recentListed.cardLastStudied[recentP1.card.id] != recentTimes[1],
    "Last Studied: a card's is its own last, the same in Recently Studied and a list")
pauseForTimestamp()
let rescheduled = try store.importDocument(
    html: "<div data-ir=\"p1\"><p>z</p></div>", paragraphs: [("p1", "<p>z</p>")], source: "", deckID: 1)
let rescheduledCard = try store.contents(of: rescheduled).paragraphs[0].card.id
_ = try backend.setDueDate(.with {
    $0.cardIds = [rescheduledCard]
    $0.days = "0"
})
check(try backend.getReviewLogs(.with { $0.cid = rescheduledCard }).entries.count == 1
    && !store.recentlyStudied().cards.contains { $0.id == rescheduledCard },
    "a card given a due date isn't studied")

// Postpone Document: in a document whose paragraphs are p1, p3, p2 in its order, p1 is mature and on time, p3 mature and
// overdue, p2 young and a leech, suspended and tagged as Anki tags it, as is p1; p1 and p2 each have a new Basic card. All
// but p1 start over as new cards after every other new card: the paragraph cards in the document's order (p3, p2), then
// the Basic cards by their paragraph (p1's, p2's). p2's note loses the leech tag; p1's, not reset, keeps it.
pauseForTimestamp()
let postponedDoc = try store.importDocument(
    html: ["p1", "p3", "p2"].map { "<div data-ir=\"\($0)\"><p>\($0)</p></div>" }.joined(),
    paragraphs: ["p1", "p3", "p2"].map { ($0, "<p>\($0)</p>") }, source: "", deckID: 1)
let postponedParagraphs = Dictionary(try store.contents(of: postponedDoc).paragraphs.map { ($0.anchor, $0.card) }) { a, _ in a }
for anchor in ["p2", "p1"] {
    let card = postponedParagraphs[anchor]!.card
    check(try store.createQuiz(kind: .basic, on: card, values: ["Question": "\(anchor)?", "Answer": "A."], text: card.text, deckID: 1),
        "a Basic card of \(anchor), to postpone")
}
try answer(postponedParagraphs["p1"]!.id, daysAgo: 3, review(70))
try answer(postponedParagraphs["p3"]!.id, daysAgo: 3, review(70))
try answer(postponedParagraphs["p2"]!.id, daysAgo: 1, review(30))
_ = try backend.updateCards(.with {
    var overdue = try backend.getCard(.with { $0.cid = postponedParagraphs["p3"]!.id })
    overdue.due = Int32(try backend.schedTimingToday().daysElapsed) - 1
    var leech = try backend.getCard(.with { $0.cid = postponedParagraphs["p2"]!.id })
    (leech.queue, leech.lapses) = (-1, 3)
    $0.cards = [overdue, leech]
    $0.skipUndoEntry = true
})
let leechNote = { (anchor: String) in try backend.getCard(.with { $0.cid = postponedParagraphs[anchor]!.id }).noteID }
let isLeech = { (anchor: String) in try backend.getNote(.with { $0.nid = try leechNote(anchor) }).tags.contains("leech") }
_ = try backend.addNoteTags(.with { $0.noteIds = [try leechNote("p1"), try leechNote("p2")]; $0.tags = "leech" })
let basics = try store.contents(of: postponedDoc).paragraphs.flatMap(\.cards)
let basicOf = { (anchor: String) in basics.first { $0.card.paragraph == anchor }!.id }
let lastNewBefore = try backend.cardIDs(matching: "is:new").map { id in try backend.getCard(.with { $0.cid = id }).due }.max()!
let keptBefore = try backend.getCard(.with { $0.cid = postponedParagraphs["p1"]!.id })
// Postpone Automatically's conditions, before it: p2, with three lapses, is the document's one leech.
let beforePostpone = try store.progress(of: postponedDoc)
check(beforePostpone.leeches == 1, "a card with three lapses is a leech")
check(try store.list(of: [try store.listedDocument(postponedDoc)], onlyTheirCards: true).leeches == ["\(postponedDoc) p2": 1]
    && store.contents(of: postponedDoc).progress.leeches == 1
    && store.contents(of: postponedDoc).paragraphs.map(\.leeches) == [0, 0, 1],
    "the leech is its paragraph card's, in a list and on its document's page, and its document's")
check(IRAutoPostpone(healthBelow: nil, leeches: 1).applies(to: beforePostpone)
    && !IRAutoPostpone(healthBelow: nil, leeches: 2).applies(to: beforePostpone),
    "the leech condition: at least that many leeches")
check(IRAutoPostpone(healthBelow: beforePostpone.health + 1, leeches: nil).applies(to: beforePostpone)
    && !IRAutoPostpone(healthBelow: beforePostpone.health, leeches: nil).applies(to: beforePostpone)
    && !IRAutoPostpone(healthBelow: nil, leeches: nil).isOn,
    "the Health condition: below that percentage; with neither, it is off")
check(try beforePostpone.buriedCards == 0 && store.unbury(docIDs: [postponedDoc]) == 0
    && backend.getCard(.with { $0.cid = postponedParagraphs["p2"]!.id }).queue == -1,
    "Unbury Cards leaves a suspended leech as it is")
check(try store.postpone(docID: postponedDoc) == 4, "Postpone Document resets all but the mature card on time")
check(try store.progress(of: postponedDoc).leeches == 0, "Postpone Document leaves no leech")
let buriedProgress = try store.progress(of: postponedDoc)
check(buriedProgress.buriedCards == 4 && buriedProgress.newCards == 0,
    "its buried cards are counted, and none of them as a new card to study next")
let buriedList = try store.list(of: [try store.listedDocument(postponedDoc)], onlyTheirCards: true)
check(try buriedList.studiable == ["\(postponedDoc) p1"]
    && store.contents(of: postponedDoc).paragraphs.map(\.isStudiable) == [true, false, false],
    "only the paragraph whose mature card kept its schedule has a card to study")
let expected = [postponedParagraphs["p3"]!.id, postponedParagraphs["p2"]!.id, basicOf("p1"), basicOf("p2")]
let after = try expected.map { id in try backend.getCard(.with { $0.cid = id }) }
check(after.allSatisfy { $0.ctype == 0 && $0.queue == -3 && $0.reps == 0 && $0.lapses == 0 && $0.interval == 0 },
    "they are new cards, with no repetitions or lapses, buried for the day, the leech no longer suspended")
check(try !isLeech("p2") && isLeech("p1"), "the leech's note loses its leech tag; the note of the card not reset keeps it")
check(after.map(\.due) == (0..<4).map { Int32($0) + after[0].due } && after[0].due > lastNewBefore,
    "after every other new card: the paragraph cards in the document's order, then the Basic cards by their paragraph")
check(try backend.getCard(.with { $0.cid = keptBefore.id }) == keptBefore, "the mature card on time keeps its schedule")
let postponedLog = try backend.getReviewLogs(.with { $0.cid = postponedParagraphs["p3"]!.id }).entries.map(\.reviewKind)
check(postponedLog.count == 2 && postponedLog.filter { $0 == .manual }.count == 1,
    "the review log keeps the card's answer, and the reset, as Anki's Reset logs it")
// Unbury Cards: the postponed cards are new cards to study again; a suspended card of the document stays suspended.
_ = try backend.buryOrSuspendCards(.with { $0.cardIds = [keptBefore.id]; $0.mode = .suspend })
check(try store.unbury(docIDs: [postponedDoc]) == 4 && store.unbury(docIDs: [postponedDoc]) == 0,
    "Unbury Cards brings back the buried cards, once")
let unburied = try store.progress(of: postponedDoc)
check(try unburied.buriedCards == 0 && unburied.newCards == 4 && backend.getCard(.with { $0.cid = keptBefore.id }).queue == -1,
    "they are new cards to study again; the suspended card stays suspended")
_ = try backend.restoreBuriedAndSuspendedCards(.with { $0.cids = [keptBefore.id] })

// Study Next: of two documents imported one after the other, the second's new cards become the first new cards there
// are, in their order, and every other new card keeps its order after them; a card of it that isn't new stays as it is.
// Both documents then keep the order they have among themselves, whichever is named first.
pauseForTimestamp()
let laterDoc = try store.importDocument(
    html: ["p1", "p2"].map { "<div data-ir=\"\($0)\"><p>\($0)</p></div>" }.joined(),
    paragraphs: ["p1", "p2"].map { ($0, "<p>\($0)</p>") }, source: "", deckID: 1)
pauseForTimestamp()
let nextDoc = try store.importDocument(
    html: ["p1", "p2", "p3"].map { "<div data-ir=\"\($0)\"><p>\($0)</p></div>" }.joined(),
    paragraphs: ["p1", "p2", "p3"].map { ($0, "<p>\($0)</p>") }, source: "", deckID: 1)
let paragraphIDs = { (doc: String) in try store.contents(of: doc).paragraphs.map(\.card.id) }
let (laterCards, nextCards) = (try paragraphIDs(laterDoc), try paragraphIDs(nextDoc))
try answer(nextCards[2], daysAgo: 1, review(30))
let studiedBefore = try backend.getCard(.with { $0.cid = nextCards[2] })
let newOrder = {
    try backend.cardIDs(matching: "is:new").map { id in try backend.getCard(.with { $0.cid = id }) }
        .sorted { ($0.due, $0.templateIdx, $0.id) < ($1.due, $1.templateIdx, $1.id) }.map(\.id)
}
let othersBefore = try newOrder().filter { !nextCards.contains($0) }
check(try store.studyNext(docIDs: [nextDoc]) == 2, "Study Next moves the document's new cards")
check(try newOrder() == Array(nextCards.prefix(2)) + othersBefore,
    "they are the first new cards, in their order, and the others keep theirs after them")
check(try nextCards.prefix(2).map { id in try backend.getCard(.with { $0.cid = id }).due } == [0, 1],
    "from position 0, as Anki's Reposition numbers them")
check(try backend.getCard(.with { $0.cid = nextCards[2] }) == studiedBefore, "its card that isn't new stays as it is")
let othersAfter = try newOrder().filter { !nextCards.contains($0) && !laterCards.contains($0) }
check(try store.studyNext(docIDs: [laterDoc, nextDoc]) == 4
    && newOrder() == Array(nextCards.prefix(2)) + laterCards + othersAfter,
    "several documents keep the order their new cards have among themselves")
check(try store.studyNext(docIDs: [postponedDoc]) == 4 && store.studyNext(docIDs: ["none"]) == 0
    && newOrder().prefix(4).elementsEqual(expected),
    "a postponed document comes first again, its cards in the order Postpone Document gave them")

// Postpone Automatically: a document in Tier 3 is postponed and moves to Tier 4 with all its cards; one in Tier 8 is
// postponed and stays in Tier 8.
for (from, to) in [(2, 3), (7, 7)] {
    pauseForTimestamp()
    let doc = try store.importDocument(
        html: ["p1", "p2"].map { "<div data-ir=\"\($0)\"><p>\($0)</p></div>" }.joined(),
        paragraphs: ["p1", "p2"].map { ($0, "<p>\($0)</p>") }, source: "", deckID: decks[IRDecks.tiers[from]]!)
    let cards = try paragraphIDs(doc)
    try answer(cards[0], daysAgo: 1, review(30))
    try store.postponeToNextTier(docID: doc)
    check(try cards.map { id in try backend.getCard(.with { $0.cid = id }) }
        .allSatisfy { $0.deckID == decks[IRDecks.tiers[to]]! && $0.ctype == 0 && $0.reps == 0 }
        && backend.getCard(.with { $0.cid = cards[0] }).queue == -3,
        "Postpone Automatically: a \(IRDecks.tierNames[from]) document is postponed and is in \(IRDecks.tierNames[to])")
}

// Set Reminder: of a document whose paragraphs are p1 to p4, p1 studied, the three never studied fall due from
// tomorrow through the day after, in their order, as evenly as they go (two, then one), each with an interval of 59
// days; p1 stays as it is. They are review cards never studied: not in R, so Progress counts p1 alone, out of the
// four paragraph cards, and Reminders lists the document. Setting it again keeps their order.
pauseForTimestamp()
let reminderDoc = try store.importDocument(
    html: ["p1", "p2", "p3", "p4"].map { "<div data-ir=\"\($0)\"><p>\($0)</p></div>" }.joined(),
    paragraphs: ["p1", "p2", "p3", "p4"].map { ($0, "<p>\($0)</p>") }, source: "", deckID: 1)
let reminderCards = try paragraphIDs(reminderDoc)
try answer(reminderCards[0], daysAgo: 1, review(30))
let studiedReminder = try backend.getCard(.with { $0.cid = reminderCards[0] })
let reminderToday = Int32(try backend.schedTimingToday().daysElapsed)
// From Anki's today, which lasts until its next day starts (4 a.m.), not the calendar's.
let ankiToday = Date(timeIntervalSince1970: Double(try backend.schedTimingToday().nextDayAt - 86_400))
let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: ankiToday)!
let dayAfter = Calendar.current.date(byAdding: .day, value: 2, to: ankiToday)!
check(try store.unstudiedCards(of: reminderDoc).map(\.id) == Array(reminderCards.dropFirst()),
    "Set Reminder takes the cards never studied, in their order")
check(try store.setReminder(docID: reminderDoc, from: tomorrow, through: dayAfter) == 3, "Set Reminder gives them due dates")
let reminded = try reminderCards.dropFirst().map { id in try backend.getCard(.with { $0.cid = id }) }
check(reminded.map(\.due) == [reminderToday + 1, reminderToday + 1, reminderToday + 2],
    "from tomorrow through the day after, evenly, in their order")
check(reminded.allSatisfy { $0.ctype == 2 && $0.reps == 0 && $0.interval == IRStore.reminderInterval },
    "review cards never studied, each with an interval of 59 days")
check(try backend.getCard(.with { $0.cid = reminderCards[0] }) == studiedReminder, "the card studied stays as it is")
let reminderProgress = try store.list(of: [IRDocument](try store.documents().filter { $0.id == reminderDoc }), onlyTheirCards: true)
    .progress[reminderDoc]!
check(reminderProgress.studied == 1 && reminderProgress.base == 4 && reminderProgress.unstudiedCards == 3,
    "R leaves out the cards never studied, which Set Reminder can take again; Progress is out of the paragraph cards, at most as many as import made")
check(try store.reminderDocumentIDs().isSuperset(of: [reminderDoc, rescheduled]) && !store.reminderDocumentIDs().contains(nextDoc),
    "Reminders lists the documents with a card given a due date and never studied")
check(try store.setReminder(docID: reminderDoc, from: dayAfter, through: dayAfter) == 3
    && reminderCards.dropFirst().map { id in try backend.getCard(.with { $0.cid = id }).due } == [reminderToday + 2, reminderToday + 2, reminderToday + 2]
    && store.unstudiedCards(of: reminderDoc).map(\.id) == Array(reminderCards.dropFirst()),
    "set again, its cards keep their order")

// Mark as Read: every card of a completely new document, with its clozes and quiz cards, is rated Good: a review card
// due in about 47 days (43 to 51), the cards spread over those days, few on a day that already has many reviews, and
// none of a note buried for another. They are studied today, but today's limits stay as they were.
func newDocument(_ paragraphs: Int, in deckID: Int64) throws -> String {
    pauseForTimestamp()
    return try store.importDocument(
        html: (1...paragraphs).map { "<div data-ir=\"p\($0)\"><p>\($0)</p></div>" }.joined(),
        paragraphs: (1...paragraphs).map { ("p\($0)", "<p>\($0)</p>") }, source: "", deckID: deckID)
}
let tier8 = decks[IRDecks.tiers[7]]!
let busyDay = try newDocument(100, in: tier8)
let busyCards = try paragraphIDs(busyDay)
_ = try backend.setDueDate(.with { ($0.cardIds, $0.days) = (busyCards, "47") })
let readDoc = try newDocument(60, in: tier8)
let readFirst = try store.contents(of: readDoc).paragraphs[0].card.card
check(try store.createQuiz(
    kind: .enumeration, on: readFirst, values: ["Question": "Which?", "Items": "{{c1::One}}<br>{{c2::Two}}"], text: readFirst.text, deckID: tier8),
    "an Enumeration card, whose note has several cards, to mark as read")
let studiedToday = { try [tier8, decks[IRDecks.root]!].map { id in try backend.countsForDeckToday(.with { $0.did = id }) } }
let (studiedBeforeReading, readCards) = (try studiedToday(), try backend.cardIDs(matching: "\"DocId:\(readDoc)\""))
check(try readCards.count == 62 && store.progress(of: readDoc).isNew, "a document just imported is completely new, with a card made from it too")
check(try store.markAsRead(docID: readDoc) == readCards.count, "Mark as Read rates all its cards")
let markedCards = try readCards.map { id in try backend.getCard(.with { $0.cid = id }) }
check(markedCards.allSatisfy { $0.ctype == 2 && $0.queue == 2 && $0.reps == 1 && (43...51).contains($0.interval) && $0.deckID == tier8 && $0.originalDeckID == 0 },
    "each is a review card in its Tier due in about 47 days, as Good makes it, and none is buried")
let byInterval = Dictionary(grouping: markedCards, by: \.interval).mapValues(\.count)
check(byInterval.count >= 7 && byInterval[47, default: 0] <= 1, "spread over the days, off the day with many reviews")
check(try readCards.allSatisfy { id in
    try backend.getReviewLogs(.with { $0.cid = id }).entries.map(\.buttonChosen) == [3]
}, "the review log has one answer for each, Good")
check(try studiedToday() == studiedBeforeReading, "today's limits stay as they were, its Tier's and IR2's")
let readProgress = try store.progress(of: readDoc)
check(!readProgress.isNew && readProgress.progress == 100 && readProgress.comprehension < 100, "its Progress is 100%, and it isn't new")
check(try Set(store.recentlyStudied().cards.map(\.id)).isSuperset(of: readCards), "Recently Studied has its cards")
check(try store.markAsRead(docID: readDoc) == 0, "marked once, it isn't marked again")
// Postpone Document takes it back, once its cards are no longer buried.
try store.postpone(docID: readDoc)
check(try !store.progress(of: readDoc).isNew && store.markAsRead(docID: readDoc) == 0, "a document with buried cards isn't completely new")
try store.unbury(docIDs: [readDoc])
check(try store.progress(of: readDoc).isNew, "postponed, its cards are all new again")
// One card studied, suspended, buried or with a due date, and the document stays as it is.
for (name, change) in [
    ("studied", { id in try answer(id, daysAgo: 0, review(5)) }),
    ("suspended", { id in _ = try backend.buryOrSuspendCards(.with { ($0.cardIds, $0.mode) = ([id], .suspend) }) }),
    ("buried", { id in _ = try backend.buryOrSuspendCards(.with { ($0.cardIds, $0.mode) = ([id], .buryUser) }) }),
    ("given a due date", { id in _ = try backend.setDueDate(.with { ($0.cardIds, $0.days) = ([id], "3") }) }),
] as [(String, (Int64) throws -> Void)] {
    let doc = try newDocument(2, in: tier8)
    let cards = try paragraphIDs(doc)
    try change(cards[0])
    let before = try backend.getCard(.with { $0.cid = cards[1] })
    check(try !store.progress(of: doc).isNew && store.markAsRead(docID: doc) == 0 && backend.getCard(.with { $0.cid = cards[1] }) == before,
        "a document with a card \(name) isn't marked")
}
check(try store.markAsRead(docID: "none") == 0, "nor one with no cards")

// A day's reviews mix documents: the preset's Review Sort Order is a new preset's, Due date, then random, so a
// reminder's cards of one day come in random order among them.
check(try backend.getDeckConfig(.with { $0.dcid = try backend.getDeck(.with { $0.did = decks[IRDecks.root]! }).normal.configID })
    .config.reviewOrder == .day, "the preset's Review Sort Order is Due date, then random")

try backend.closeCollection(.init())

// Copy PBIR Decks there and back, between an "Anki" collection (PBIR with Tier 2–8, the add-on's note types,
// True or False among them with no note) and a new Pilcrow collection.
// Anki's profiles: the folders with a collection, in Finder's order, and the one changed last.
do {
    let anki2 = folder.appending(path: "Anki2")
    let files = FileManager.default
    for (name, minutesAgo) in [("User 10", 30.0), ("User 2", 5.0), ("Kim", 60.0)] {
        try files.createDirectory(at: anki2.appending(path: name), withIntermediateDirectories: true)
        let collection = anki2.appending(path: "\(name)/collection.anki2")
        try Data().write(to: collection)
        try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-minutesAgo * 60)], ofItemAtPath: collection.path)
    }
    try files.createDirectory(at: anki2.appending(path: "addons21"), withIntermediateDirectories: true)
    let (names, latest) = DeckCopy.profiles(in: anki2)
    check(names == ["Kim", "User 2", "User 10"], "Anki's profiles, in Finder's order, without addons21")
    check(latest == "User 2", "the profile Anki had open last")
    check(DeckCopy.profiles(in: folder.appending(path: "None")) == ([], nil), "no Anki folder, no profiles")
}

let ankiPlace = DeckCopy.Place(name: "Anki", collection: folder.appending(path: "Anki/collection.anki2"), root: "PBIR")
let pilcrowPlace = DeckCopy.Place(
    name: "Pilcrow", collection: folder.appending(path: "Pilcrow/collection.anki2"), root: IRDecks.root)
let backups = folder.appending(path: "Backups")
for place in [ankiPlace, pilcrowPlace] {
    try FileManager.default.createDirectory(at: place.media, withIntermediateDirectories: true)
}
/// Opens a collection, runs `body` on it and closes it.
func with<T>(_ place: DeckCopy.Place, _ body: (Backend, IRStore) throws -> T) throws -> T {
    let backend = try Backend(preferredLanguages: ["en"])
    try backend.openCollection(at: place.collection)
    defer { try? backend.closeCollection(.init()) }
    return try body(backend, IRStore(backend: backend, media: IRMediaFolder(place.media)))
}
func cardsOf(_ docID: String, _ backend: Backend) throws -> [Anki_Cards_Card] {
    try backend.searchCards(.with { $0.search = "\"DocId:\(docID)\"" }).ids.map { id in try backend.getCard(.with { $0.cid = id }) }
}
func nextPosition(_ backend: Backend) throws -> Int {
    try JSONDecoder().decode(Int.self, from: backend.getConfigJson(.with { $0.val = "nextPos" }).json)
}
let (copied, ankiTF, ankiBookmark) = try with(ankiPlace) { backend, store in
    var tier8: Int64 = 0
    for name in ["PBIR"] + (2...8).map({ "PBIR::Tier \($0)" }) {
        var deck = try backend.newDeck()
        deck.name = name
        tier8 = try backend.addDeck(deck).id
    }
    let doc = try store.importDocument(
        html: (1...3).map { "<div data-ir=\"p\($0)\"><p>Part \($0).</p></div>" }.joined(),
        paragraphs: (1...3).map { ("p\($0)", "<p>Part \($0).</p>") }, source: "", deckID: tier8)
    let p1 = try store.card(for: cardsOf(doc, backend)[0])!
    _ = try store.createQuiz(kind: .trueOrFalse, on: p1, values: ["True": "T", "False": "F"], text: p1.text, deckID: tier8)
    let tf = try backend.getNotetypeIdByName(.with { $0.val = IRCard.Kind.trueOrFalse.rawValue }).ntid
    try store.removeNotes(try backend.searchNotes(.with { $0.search = "mid:\(tf)" }).ids)
    try backend.setConfigJsonNoUndo(.with {
        $0.key = "nextPos"
        $0.valueJson = Data("5000".utf8)
    })
    // A bookmark put in Anki (its Mark Note).
    let bookmarked = try cardsOf(doc, backend)[2].noteID
    try store.setBookmark(true, noteID: bookmarked)
    return (doc, tf, bookmarked)
}
// Anki's collection started 100 days before Pilcrow's, as the user's did years before, so the copy moves due days.
var ankiFile: OpaquePointer?
check(sqlite3_open(ankiPlace.collection.path, &ankiFile) == SQLITE_OK
    && sqlite3_exec(ankiFile, "update col set crt = crt - 100 * 86400", nil, nil, nil) == SQLITE_OK
    && sqlite3_close(ankiFile) == SQLITE_OK, "Anki's collection starts 100 days earlier")
_ = try with(pilcrowPlace) { backend, _ in try IRDecks.ensure(backend) }
let fromAnki = try DeckCopy.run(from: ankiPlace, to: pilcrowPlace, backups: backups)
// As Pilcrow does, opening its collection again after the copy.
try with(pilcrowPlace) { backend, store in
    try store.setUpNotetypes()
    check(try onlyTextIsSearched(backend), "after a copy from Anki, Pilcrow's note types search only Text")
}
check(fromAnki.copied == (2...8).map { "Tier \($0)" } && fromAnki.emptied == ["Tier 1"] && fromAnki.cards == 3,
    "from Anki: Tier 2–8 copied, Tier 1 emptied")
// In Pilcrow: a True or False card (Pilcrow makes the note type), an answer, and a Discard.
let (discardedCard, suspended, pilcrowToday, pilcrowBookmark) = try with(pilcrowPlace) { backend, store in
    check(try nextPosition(backend) >= 5000, "Pilcrow numbers new cards after Anki's")
    // Anki's decks have Anki's own preset; the copy leaves Pilcrow's preset as it was.
    let root = try backend.deckNames().first { $0.name == IRDecks.root }!.id
    let preset = try backend.getDeckConfig(.with { $0.dcid = try backend.getDeck(.with { $0.did = root }).normal.configID })
    check(preset.name == IRDecks.presetName, "after a copy from Anki, Pilcrow's decks keep Pilcrow's preset")
    check(try store.isBookmarked(noteID: ankiBookmark), "a bookmark put in Anki reaches Pilcrow")
    let paragraphs = try cardsOf(copied, backend)
    let p1 = try store.card(for: paragraphs[0])!
    _ = try store.createQuiz(kind: .trueOrFalse, on: p1, values: ["True": "T", "False": "F"], text: p1.text, deckID: p1.deckID)
    let tf = try backend.getNotetypeIdByName(.with { $0.val = IRCard.Kind.trueOrFalse.rawValue }).ntid
    check(tf != ankiTF, "Pilcrow’s True or False note type isn’t Anki’s")
    let quiz = try cardsOf(copied, backend).first { $0.noteID != p1.noteID && !paragraphs.map(\.id).contains($0.id) }!
    check(quiz.due >= 5000, "the new card queues after Anki’s new cards")
    try store.setBookmark(true, noteID: quiz.noteID)
    let session = ReviewSession(backend: backend)
    studiedDeck = try IRDecks.ensure(backend)[IRDecks.root]!
    let shown = try session.nextCard(in: studiedDeck)!
    try session.logShownTime(shown, millisecondsTaken: 3000)
    try store.removeNotes([shown.card.noteID])
    try store.setSource(copied, "https://example.com/pilcrow")
    // A card in a learning step that is then suspended, as PBIR suspends a leech: its due is a day, as in the steps.
    let failed = try session.nextCard(in: studiedDeck)!
    try session.answer(failed, rating: .again, millisecondsTaken: 3000)
    _ = try backend.buryOrSuspendCards(.with {
        $0.cardIds = [failed.card.id]
        $0.mode = .suspend
    })
    let suspended = try backend.getCard(.with { $0.cid = failed.card.id })
    check(suspended.ctype == 1 && suspended.queue == -1, "a learning card suspended in Pilcrow")
    return (shown.card.id, suspended, try backend.schedTimingToday().daysElapsed, quiz.noteID)
}
let toAnki = try DeckCopy.run(from: pilcrowPlace, to: ankiPlace, backups: backups)
check(toAnki.copied == IRDecks.tierNames && toAnki.emptied.isEmpty && toAnki.cards == 3, "to Anki: Tier 1–8 copied")
try with(ankiPlace) { backend, store in
    check(store.source(copied) == "https://example.com/pilcrow", "the document changed in Pilcrow reaches Anki")
    check(try store.isBookmarked(noteID: pilcrowBookmark), "a bookmark put in Pilcrow reaches Anki")
    let names = try backend.deckNames().map(\.name)
    check(names.contains("PBIR::Tier 1"), "Anki gets Tier 1, empty, as PBIR ▸ New Deck makes it")
    let types = try backend.getNotetypeNamesAndCounts().entries
    check(!types.contains { $0.name.hasSuffix("+") }, "no second True or False note type in Anki")
    check(types.first { $0.id == ankiTF }?.useCount == 1, "the True or False note is of Anki’s note type")
    let logged = try backend.getReviewLogs(.with { $0.cid = discardedCard }).entries
    check(logged.count == 1 && logged[0].buttonChosen == 0 && logged[0].takenSecs == 3,
        "Discard’s review-log entry reaches Anki")
    check(try nextPosition(backend) >= 5001, "Anki numbers new cards after Pilcrow’s")
    let moved = try backend.getCard(.with { $0.cid = suspended.id })
    let ankiToday = try backend.schedTimingToday().daysElapsed
    check(moved.queue == -1 && ankiToday == pilcrowToday + 100 && moved.due == suspended.due + 100,
        "the suspended learning card is due on the same day in Anki")
}

// Deleted documents: one deleted in Pilcrow and one moved to Anki's Trash deck stay deleted in the other app, and
// one whose cards were all discarded is copied as a document.
func exists(_ name: String, in folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: name).path) }
let (gone, finished, trashedInAnki) = try with(pilcrowPlace) { backend, store in
    let tier8 = try IRDecks.ensure(backend)[IRDecks.tiers[7]]!
    func document(_ text: String) throws -> String {
        pauseForTimestamp()  // Import names a document by the time in milliseconds.
        return try store.importDocument(
            html: "<div data-ir=\"p1\"><p>\(text)</p></div>", paragraphs: [("p1", "<p>\(text)</p>")], source: "", deckID: tier8)
    }
    let documents = (try document("Deleted in Pilcrow."), try document("All discarded."), try document("Moved to Trash."))
    try store.removeNotes(try cardsOf(documents.1, backend).map(\.noteID))
    try store.set(.pdf, documents.1, from: pdfFile)
    try store.set(.citation, documents.1, from: citationFile)
    return documents
}
try IRMediaFolder(pilcrowPlace.media).setCitationTypeNames(["article": "Journal Article"])
var studySettings = IRStudySettings()
(studySettings.healthExponent, studySettings.postponesWithLeeches) = (8, true)
try IRMediaFolder(pilcrowPlace.media).setStudySettings(studySettings)
check(IRMediaFolder(ankiPlace.media).studySettings == IRStudySettings()
    && IRMediaFolder(pilcrowPlace.media).studySettings.autoPostpone == IRAutoPostpone(healthBelow: nil, leeches: 1),
    "study settings: the defaults where the collection has none, and those written")
_ = try DeckCopy.run(from: pilcrowPlace, to: ankiPlace, backups: backups)
check(IRMediaFolder(ankiPlace.media).citationTypeNames == ["article": "Journal Article"]
    && IRMediaFolder(ankiPlace.media).studySettings == studySettings,
    "to Anki: the names Settings ▸ Citations gives entry types and the study settings, the collection's")
check([gone, finished, trashedInAnki].allSatisfy { exists("_ir2_\($0).orig.html", in: ankiPlace.media) }
    && exists("_ir2_\(finished).pdf", in: ankiPlace.media) && exists("_ir2_\(finished).bib", in: ankiPlace.media),
    "to Anki: the documents, with one whose cards were all discarded, and its PDF and citation")
try with(pilcrowPlace) { _, store in
    _ = try store.deleteDocument(gone)
    try store.remove(.pdf, finished)
    try store.remove(.citation, finished)
}
_ = try DeckCopy.run(from: pilcrowPlace, to: ankiPlace, backups: backups)
check(!exists("_ir2_\(gone).orig.html", in: ankiPlace.media)
    && exists("_ir2_\(gone).orig.html", in: ankiPlace.folder.appending(path: "media.trash"))
    && exists("_ir2_\(finished).orig.html", in: ankiPlace.media),
    "a document deleted in Pilcrow goes to Anki's media trash; one whose cards were all discarded stays")
check(!exists("_ir2_\(finished).pdf", in: ankiPlace.media)
    && exists("_ir2_\(finished).pdf", in: ankiPlace.folder.appending(path: "media.trash"))
    && !exists("_ir2_\(finished).bib", in: ankiPlace.media)
    && exists("_ir2_\(finished).bib", in: ankiPlace.folder.appending(path: "media.trash")),
    "a PDF and citation removed in Pilcrow go to Anki's media trash")
try with(ankiPlace) { backend, _ in
    var deck = try backend.newDeck()
    deck.name = "PBIR::Trash"
    let trashDeck = try backend.addDeck(deck).id
    let cards = try cardsOf(trashedInAnki, backend).map(\.id)
    _ = try backend.setDeck(.with {
        $0.cardIds = cards
        $0.deckID = trashDeck
    })
}
_ = try DeckCopy.run(from: ankiPlace, to: pilcrowPlace, backups: backups)
try with(pilcrowPlace) { backend, store in
    let listed = Set(try store.documents().map(\.id))
    check(!listed.contains(gone) && !exists("_ir2_\(gone).orig.html", in: pilcrowPlace.media),
        "a document deleted in Pilcrow doesn't come back from Anki")
    check(try !listed.contains(trashedInAnki) && cardsOf(trashedInAnki, backend).isEmpty
        && exists("_ir2_\(trashedInAnki).orig.html", in: pilcrowPlace.folder.appending(path: "media.trash")),
        "one moved to Anki's Trash deck goes to Pilcrow's media trash")
    check(listed.contains(finished), "one whose cards were all discarded stays a document")
    check(!store.has(.pdf, finished) && !store.has(.citation, finished),
        "a PDF and citation removed in Pilcrow don't come back from Anki")
}

// Get Info reads a citation's entry type, key, title, authors and date, LaTeX's accents and symbols as characters.
let read = try IRCitation(bibtex: """
    % From a publisher's site.
    @string{dg = "Walter de Gruyter"}
    @Book{nespor2007prosodic,
      title = {Prosodic Phonology: {W}ith a New Foreword},
      author = {Nespor, Marina and Vogel, Irene and Sch{\\"o}nfeld, {\\AA}sa and M\\'{\\i}guez, Jr., José and {World Health Organization} and others},
      year = 2007, month = may,
      publisher = dg # " GmbH",
    }
    """)
check(read.entryType == "book" && read.key == "nespor2007prosodic" && read.title == "Prosodic Phonology: With a New Foreword"
    && read.authors == ["Marina Nespor", "Irene Vogel", "Åsa Schönfeld", "José Míguez Jr.", "World Health Organization"]
    && read.date == "2007",
    "a citation's entry type, key, title, authors (given names first, without “others”) and year")
check(try IRCitation(bibtex: "@article(k, title = \"A {\\em Very} --- Good \\& Fine Title\", date = {2021-03-04/2021-03-05})")
        == IRCitation(entryType: "article", key: "k", title: "A Very — Good & Fine Title", authors: [], date: "2021-03-04"),
    "parentheses, quotes, styled words, dashes, symbols, and BibLaTeX's date, the first of a range")
check(try IRCitation(bibtex: "@misc{k, year = {2020}, month = {12}, day = {31}}").date == "2020-12-31"
    && IRCitation(bibtex: "@misc{k, date = {2020-02}}").date == "2020",
    "a day from year, month and day; a month alone gives the year")
check((try? IRCitation(bibtex: "@comment{only a comment}")) == nil
    && (try? IRCitation(bibtex: "@book{a, title={A}}\n@book{b, title={B}}")) == nil,
    "a file without a reference, or with two, isn't one citation")

try FileManager.default.removeItem(at: folder)
print("all checks passed")

#if os(Windows)
/// Windows: a small TIFF picture, made with WIC, for the paste check.
func windowsTIFF(width: Int32, height: Int32) -> Data {
    var tiff = PilcrowImageBytes(bytes: nil, length: 0)
    guard pilcrow_image_solid_tiff(width, height, 0xff33_6699, &tiff) != 0 else { return Data() }
    defer { pilcrow_image_free(tiff) }
    return Data(bytes: tiff.bytes, count: tiff.length)
}
#elseif !canImport(ImageIO)
/// Linux: a small TIFF picture, made with gdk-pixbuf, for the paste check.
func linuxTIFF(width: Int32, height: Int32) -> Data {
    guard let image = gdk_pixbuf_new(GDK_COLORSPACE_RGB, 1, 8, width, height) else { return Data() }
    defer { g_object_unref(UnsafeMutableRawPointer(image)) }
    gdk_pixbuf_fill(image, 0x3366_99ff)
    var buffer: UnsafeMutablePointer<gchar>?
    var size: gsize = 0
    guard gdk_pixbuf_save_to_bufferv(image, &buffer, &size, "tiff", nil, nil, nil) != 0, let buffer else { return Data() }
    defer { g_free(buffer) }
    return Data(bytes: buffer, count: Int(size))
}
#endif
