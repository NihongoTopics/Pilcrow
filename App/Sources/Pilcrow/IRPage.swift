import AnkiCore
import Foundation
#if canImport(WebKit)
import WebKit
#endif

/// What the card view shows: the card's document, and what the page needs
/// to know about the card (irShow in IRPageScript.swift). A new `id` means
/// new content.
struct CardDisplay: Equatable {
    let id: Int
    /// The card's document, or nil if it can't be read or isn't wanted.
    let html: String?
    /// The card, as JSON (PageCard).
    let card: String
}

/// How IR2 cards are drawn, for every IR2 note type alike: the card shows its whole document (`_ir2_<id>.html`),
/// with the card's paragraph in full contrast and the rest dimmed. A cloze
/// card puts the note's Text, with the blank, in the paragraph's place; IR2
/// Basic, True or False, Multiple Choice and Enumeration put the question in
/// its place, and on the back the question and answer above it. Without the
/// document, or with the paragraph gone from it, the card shows its Text.
///
/// The page holds the document, so edits are made to it there and the whole
/// document is sent back to be saved (IRPage.script).
enum IRPage {
    /// The change to save from one the study window's page made: into the
    /// file as it is now, the change's paragraphs (irRebase), and with
    /// `merge` (prev or next) the paragraph next to it in the file taken in,
    /// as the add-on merges; a merge the file doesn't allow is left out.
    /// Nil if the file no longer has the paragraph. In a page of its own, with
    /// no view, as import uses, so a save made as the study window closes still has one.
    @MainActor static func rebase(_ file: String, _ change: IRChange, para: String, merge: String?) async throws -> IRChange? {
        struct Rebased: Decodable {
            let html: String
            var texts: [String: String]?, plain: [String: String]?, moved: [String: String]?
            var merged: String?, into: String?
        }
        let added = change.add.filter { $0.kind == .paragraph }.map(\.anchor)
        guard let json = try await WebPage().callJavaScript(
            BundledScript.importer + script + "\nconst r = irRebase(file, html, para, added, merge); return r && JSON.stringify(r);",
            arguments: ["file": file, "html": change.html, "para": para, "added": added, "merge": merge ?? ""],
            contentWorld: .page) as? String
        else { return nil }
        let rebased = try JSONDecoder().decode(Rebased.self, from: Data(json.utf8))
        var change = change
        change.html = rebased.html
        if let merged = rebased.merged {
            change.texts = rebased.texts ?? [:]
            change.plain = rebased.plain ?? [:]
            change.moved = rebased.moved ?? [:]
            change.merged = merged
            change.into = rebased.into
        }
        return change
    }

    /// A document's paragraphs that would be cards, as import makes them:
    /// their IDs and HTML, in its order (irParagraphs). In a page of its own,
    /// as rebase uses.
    @MainActor static func paragraphs(_ html: String) async throws -> [(id: String, html: String)] {
        struct Paragraph: Decodable { let id: String, html: String }
        guard let json = try await WebPage().callJavaScript(
            BundledScript.importer + script + "\nreturn JSON.stringify(irParagraphs(html));",
            arguments: ["html": html], contentWorld: .page) as? String
        else { return [] }
        return try JSONDecoder().decode([Paragraph].self, from: Data(json.utf8)).map { ($0.id, $0.html) }
    }

    /// What the page's script is told about a card.
    private struct PageCard: Encodable {
        let doc: String
        /// paragraph, cloze, or a quiz card's key (basic, tf, mc, enum).
        let kind: String
        let quiz: Bool
        let anchor: String
        let para: String
        let fields: [String: String]
        let ordinal: Int
        /// q (the front) or a (the back).
        let side: String
        let pick: Int
        let source: Bool
        /// Shown in the browser: nothing can be edited, and no document is a choice, not a failure.
        let preview: Bool
    }

    /// `pick` chooses, the same on both sides of a card, which statement a
    /// True or False card shows and which wrong choice a Multiple Choice card
    /// offers. `sourceText` shows a paragraph card's paragraph as its HTML source.
    static func display(
        id: Int, card: IRCard, document: String?, answerSide: Bool, pick: Int, sourceText: Bool = false,
        preview: Bool = false
    ) -> CardDisplay {
        let info = PageCard(
            doc: card.docID, kind: card.kind.quizKey ?? (card.kind == .cloze ? "cloze" : "paragraph"),
            quiz: card.kind.quizKey != nil, anchor: card.anchor, para: card.paragraph, fields: card.fields,
            ordinal: card.ordinal, side: answerSide ? "a" : "q", pick: pick, source: sourceText, preview: preview)
        let json = (try? JSONEncoder().encode(info)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return CardDisplay(id: id, html: document, card: json)
    }

    /// The page cards are shown in, loaded once; irShow swaps its content.
    static let page = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="color-scheme" content="light dark">
        <style>\(css)</style>
        <script>\(BundledScript.importer)</script>
        <script>\(script)</script>
        </head>
        <body><div id="qa"></div></body>
        </html>
        """

    /// The colours of the dimming, highlights and clozes, by appearance. The
    /// cleanup before saving takes these out of styles the browser writes into
    /// the text while editing (irCleanStyles), as the add-on does with its own.
    static let colors: [(name: String, light: String, dark: String)] = [
        ("fg", "#111111", "#e9e9e9"), ("dim", "#9b9b9b", "#6a6a6a"), ("mark", "#ffe08a", "#7a6420"),
        ("cloze", "#cfe6ff", "#1f4e70"),
    ]

    /// The page's text: its size, its column's width in ems, and the body's
    /// padding on either side of the column, in CSS pixels.
    static let fontSize = 17, columnEms = 46, bodyPadding = 20
    /// The body's width at its widest, the column and its padding, in points
    /// (a CSS pixel is a point while the page isn't magnified): the window's
    /// margins are what is left on either side.
    static let bodyWidth = CGFloat(fontSize * columnEms + 2 * bodyPadding)

    /// The body's bottom margin is 64 points: the 20 of its top margin, past
    /// the 44 the answer buttons and Flip cover at the bottom of the window
    /// (ReviewView, BrowserView), so the end of the document scrolls clear of them.
    static let css = """
        body { font-family: -apple-system, sans-serif; font-size: \(fontSize)px; line-height: 1.5; text-align: justify;
                max-width: \(columnEms)em; margin: 20px auto 64px; padding: 0 \(bodyPadding)px; overflow-wrap: break-word; }
        img { max-width: 100%; max-height: 95vh; }
        li { text-align: start; }
        hr { background-color: #8e8e93; margin: 1em 0; border: none; height: 1px; }
        #ir-doc { \(colors.map { "--ir-\($0.name): \($0.light);" }.joined(separator: " ")) }
        @media (prefers-color-scheme: dark) {
            #ir-doc { \(colors.map { "--ir-\($0.name): \($0.dark);" }.joined(separator: " ")) }
        }
        /* The whole document is dim and the card's paragraph (.ir-focus) is not. Blocks that
           aren't cards right next to it (headings, figures: .ir-near) aren't dimmed either. */
        #ir-doc, #ir-doc * { color: var(--ir-dim); }
        /* A colour the article gives an element is stronger than the rule above, so outside the
           paragraph and its neighbours it is dimmed with !important. Inside, it shows as it is. */
        #ir-doc :not(.ir-focus):not(.ir-focus *):not(.ir-near):not(.ir-near *) { color: var(--ir-dim) !important; }
        #ir-doc .ir-focus, #ir-doc .ir-focus *, #ir-doc .ir-near, #ir-doc .ir-near * { color: var(--ir-fg); }
        #ir-doc :is(img, svg, canvas, video) { opacity: .3; }
        #ir-doc :is(.ir-focus, .ir-near) :is(img, svg, canvas, video) { opacity: 1; }
        #ir-doc :is(h1, h2, h3, h4, h5, h6) { text-align: start; }
        #ir-doc pre { white-space: pre-wrap; overflow-wrap: anywhere; text-align: left; }
        /* A note (a footnote or endnote, which the pdf-to-ir-html skill marks with data-pdf-footnote) is its
           own card right after its paragraph. To tell it from the text, it's in the size of the HIG's
           Footnote text style to Body (13 to 17) and indented, as in the add-on's card.css. */
        #ir-doc [data-pdf-footnote] { font-size: calc(13em / 17); margin-inline-start: 1.5em; }
        /* .cloze is a drawn cloze (cloze and Enumeration cards); [data-cloze] the document's mark. */
        #ir-doc :is(mark, [data-cloze], .cloze) { background: transparent; border-radius: 2px; }
        #ir-doc .ir-focus mark { background: var(--ir-mark); }
        #ir-doc .ir-focus :is([data-cloze], .cloze) { background: var(--ir-cloze); }
        /* A paragraph card's front doesn't colour its clozes (the script adds .ir-hide-cloze); the back does. */
        #ir-doc.ir-hide-cloze .ir-focus [data-cloze] { background: transparent; }
        /* The cloze word's other occurrences, coloured as the mark. The script adds them as
           a CSS Custom Highlight, not to the document. */
        #ir-doc ::highlight(ir-cloze) { background-color: var(--ir-cloze); }
        /* Source Text: the paragraph's HTML as text. */
        #ir-doc .ir-source { white-space: pre-wrap; font-family: ui-monospace, Menlo, monospace; font-size: 13px;
                overflow-wrap: anywhere; text-align: left; }
        /* What the user writes on Basic, True or False, Multiple Choice and Enumeration cards:
           a little larger, each line centred, to tell it from the paragraph. */
        .ir-qa { font-size: 1.15em; text-align: center; white-space: normal; margin: .2em 0 .8em; }
        .ir-qa hr { border: 0; border-top: 1px solid currentColor; opacity: .3; margin: .5em 0; }
        .ir-qa [contenteditable] { min-height: 1.4em; }
        .ir-qa [contenteditable]:empty::before { content: attr(data-placeholder); opacity: .4; }
        #ir-doc .ir-qa :is(.ir-qa-dim, .ir-qa-dim *) { color: var(--ir-dim); }
        #ir-doc .ir-qa .ir-qa-dim :is(img, svg, canvas, video) { opacity: .3; }
        .ir-warn { margin: 0 0 1em; padding: .5em .8em; border-radius: 6px; font-size: 14px;
                background: #fde2e1; color: #7a1c16; }
        @media (prefers-color-scheme: dark) { .ir-warn { background: #5a2320; color: #f5d0cd; } }
        """
}

/// Scripts the app has as files in its Resources, where scripts/build-app.sh
/// copies them: Mozilla Readability and its test for a page that has an
/// article (vendor/Readability), and the add-on's import.js (vendor/PBIR),
/// which makes an article an IR2 document (DocumentImport) and has the
/// constants and helpers the card page's script uses too (IRPage.script).
enum BundledScript {
    static let readability = load("Readability.js")
    static let readerable = load("Readability-readerable.js")
    static let importer = load("import.js")

    private static func load(_ name: String) -> String {
        #if os(Windows)
        guard let url = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: name),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { fatalError("\(name) isn’t beside Pilcrow.exe: build the app with scripts/build-app-windows.ps1.") }
        #else
        guard let url = Bundle.main.resourceURL?.appending(path: name),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { fatalError("\(name) isn’t in the app’s Resources: build the app with scripts/build-app.sh.") }
        #endif
        return text
    }
}
