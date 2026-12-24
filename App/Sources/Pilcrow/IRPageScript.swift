import Foundation

extension IRPage {
    /// The colours irCleanStyles takes out, as JSON.
    private static let palette = "[" + colors.flatMap { [$0.light, $0.dark] }.map { "\"\($0)\"" }.joined(separator: ",") + "]"

    /// The page's script, a port of the add-on's card script (card.js)
    /// to this page, where the app shows a card with irShow, gives commands
    /// with irCommand, and reads the pending save with irLeave and the cleanup
    /// after rating with irTidy. The page answers with JSON messages
    /// (ReviewModel.handle). It runs after the add-on's import.js
    /// (BundledScript.importer), whose constants and helpers it uses: the
    /// blocks (IR_BLOCKS), what counts as content (irHasContent), and what
    /// could run code (irSanitize).
    static let script = #"""
        "use strict";
        const IR_FORMATS = ["bold", "italic", "underline", "superscript", "subscript"];
        const IR_QUIZ = ["basic", "tf", "mc", "enum"];
        const IR_PALETTE = new Set(\#(palette).map((c) => irRGBA(c)));

        const IR = {
            card: null,       // the card irShow was given (IRPage.PageCard)
            target: null,     // its paragraph's element in the page
            editable: false,  // the paragraph can be edited: a paragraph card's front
            commands: false,  // the paragraph commands apply (a paragraph card shown from its document)
            quiz: null,       // the question and answer shown (irOpenQA): a quiz card's, or Create's fields
            source: false,    // Source Text
            saved: "",        // the document as last saved, so only changes are sent
            left: false,      // the card is being left or replaced: nothing more is saved
            busy: false,      // a change was sent that replaces the card when saved
            lastFont: null,
            back: [],         // where the reader was before each link followed (irFollow), for Back
            forward: [],      // where Back was chosen from, for Forward
        };

        function irPost(message) { window.webkit.messageHandlers.ir.postMessage(JSON.stringify(message)); }
        function irDoc() { return document.getElementById("ir-doc"); }
        function irUnwrap(node) { node.replaceWith(...node.childNodes); }
        function irFromHTML(html) { const div = document.createElement("div"); div.innerHTML = html; return div; }
        function irParaOf(id) { return id.split(".")[0]; }

        function irWarnBox(text) {
            const box = document.createElement("div");
            box.className = "ir-warn";
            box.textContent = text;
            return box;
        }

        // ---- Showing a card

        function irShow(html, card, sizes = {}) {
            // The same card shown again (after Cloze, Extract and Merge, which change the document in
            // place) stays where the reader has scrolled it; another card, or its other side, is centered.
            const again = IR.card !== null && ["doc", "anchor", "ordinal", "side"].every((key) => IR.card[key] === card[key]);
            const scrolled = scrollY;
            IR.left = true;  // the paragraph being replaced isn't saved again
            IR.card = card;
            IR.target = null;
            IR.quiz = null;
            IR.busy = false;
            IR.lastFont = null;
            IR.back = [];
            IR.forward = [];
            if (window.CSS && CSS.highlights) { CSS.highlights.delete("ir-cloze"); }
            const doc = document.createElement("div");
            doc.id = "ir-doc";
            const warnings = [];
            let target = null;
            if (html !== null) {
                doc.innerHTML = html;
                target = doc.querySelector(`[data-ir="${CSS.escape(card.para)}"]`);
                if (!target) { warnings.push(`The document could not be shown (paragraph ${card.para} was not found in it).`); }
            } else if (!card.preview) {
                warnings.push("The document could not be shown (it could not be read).");
            }
            const fromDocument = target !== null;
            if (!target) {
                // The note's Text alone (a cloze's is drawn below).
                doc.replaceChildren();
                target = document.createElement("div");
                target.dataset.ir = card.para;
                target.innerHTML = card.fields.Text || "";
                doc.append(target);
            }
            target.classList.add("ir-focus");
            // A paragraph card's front colours neither the cloze marks (CSS) nor the word's other occurrences (irWatchClozes).
            if (card.kind === "paragraph" && card.side === "q") { doc.classList.add("ir-hide-cloze"); }
            // Blocks that aren't cards right before and after the paragraph (a heading, a figure) aren't dimmed.
            for (const step of ["previousElementSibling", "nextElementSibling"]) {
                for (let el = target[step]; el && !el.hasAttribute("data-ir"); el = el[step]) { el.classList.add("ir-near"); }
            }
            if (card.kind === "cloze") {
                const drawn = irDrawCloze(card.fields.Text || "", card.ordinal + 1, card.side);
                if (drawn === null) {
                    warnings.push("This cloze card has no cloze in its Text field. It is removed after you answer it.");
                } else {
                    target.innerHTML = drawn;
                }
            } else if (card.quiz) {
                // The front hides the paragraph and asks the question in its place;
                // the back puts the question and answer before the paragraph.
                if (card.side === "q") { target.replaceChildren(); }
                IR.quiz = irOpenQA(target, card.kind, card.side, card.fields);
            }
            const box = document.getElementById("qa");
            box.replaceChildren(...warnings.map(irWarnBox), irImageSizes(doc, sizes), doc);
            IR.target = target;
            IR.commands = fromDocument && !card.preview && card.kind === "paragraph";
            IR.editable = IR.commands && card.side === "q";
            IR.source = IR.commands && !!card.source;
            if (IR.source) { irShowSource(target, target.innerHTML); }
            IR.saved = IR.editable ? irSerialize().html : "";
            if (again) { scrollTo(scrollX, scrolled); } else { target.scrollIntoView({ block: "center" }); }
            if (IR.commands && card.side === "a") { irWatchClozes(target); }
            if (IR.editable) {
                // The caret goes to the start of the paragraph: keys type into it until the
                // paragraph is left (a click elsewhere, or Esc).
                target.contentEditable = IR.source ? "plaintext-only" : "true";
                target.focus({ preventScroll: true });
                const walker = document.createTreeWalker(target, NodeFilter.SHOW_TEXT);
                while (walker.nextNode() && !/\S/.test(walker.currentNode.data)) {}
                if (walker.currentNode !== target) { getSelection().collapse(walker.currentNode, 0); } else { getSelection().collapse(target, 0); }
            } else if (document.activeElement && document.activeElement !== document.body) {
                document.activeElement.blur();
            }
            IR.left = false;
            irFocusChanged();
            irState();
            irPushFont();
        }

        // A cloze card's Text as Anki draws it: its cloze as a blank on the front ([...],
        // or [hint]), as the answer on the back; other clozes as their text. Null if it has no cloze.
        function irDrawCloze(text, number, side) {
            let found = false;
            const drawn = text.replace(/\{\{c(\d+)::([\s\S]*?)(?:::([\s\S]*?))?\}\}/g, (all, n, answer, hint) => {
                if (Number(n) !== number) { return answer; }
                found = true;
                return `<span class="cloze" data-ordinal="${n}">${side === "q" ? `[${hint || "..."}]` : answer}</span>`;
            });
            return found ? drawn : null;
        }

        // The state the menus follow (ReviewModel.PageState).
        function irState() {
            const target = IR.target;
            irPost({
                cmd: "state",
                commands: IR.commands,
                creating: IR.commands && !!IR.quiz,
                source: IR.source,
                prev: !!(IR.commands && irAdjacentPara(target, "prev")),
                next: !!(IR.commands && irAdjacentPara(target, "next")),
                back: IR.back.length > 0,
                forward: IR.forward.length > 0,
            });
        }

        // Whether the caret is in something editable, where keys type.
        let irFocusPosted = null;
        function irFocusChanged() {
            const element = document.activeElement;
            const on = !!(element && element.isContentEditable);
            if (on !== irFocusPosted) { irFocusPosted = on; irPost({ cmd: "focus", on }); }
        }
        document.addEventListener("focusin", irFocusChanged);
        document.addEventListener("focusout", (event) => {
            setTimeout(irFocusChanged, 0);
            // Leaving the paragraph saves it, also when the whole page loses focus (a menu, another
            // window). Editing goes on.
            if (event.target === IR.target && IR.editable && !IR.busy) { irSave(); }
        });

        // The images have their sizes before they load, so the page is laid out once, as it stays,
        // and the paragraph is centred where it stays. An image's size is its width and height
        // attributes (import writes them), or else its file's (CardPage reads them). It is drawn as
        // a loaded image is (IRPage.css): at that width, within the column and 95% of the window's
        // height, its height from the ratio. Width and height attributes alone would keep the
        // height when the width is cut down (HTML, presentational hints). A width or height of its
        // own, from its style or a lone attribute, stays, and the ratio gives the rest. Once the
        // image has loaded, its own ratio is used, as the attributes' is (auto). The rules are a
        // style sheet beside the document, so nothing of them is saved.
        function irImageSizes(doc, sizes) {
            const rules = new Set();
            const number = (value) => /^\s*\d+(\.\d+)?\s*$/.test(value || "") ? parseFloat(value) : null;
            const own = (value) => value !== "" && value !== "auto";
            const attribute = (img, name) => img.hasAttribute(name) ? `[${name}="${CSS.escape(img.getAttribute(name))}"]` : `:not([${name}])`;
            for (const img of doc.querySelectorAll("img[src]")) {
                const width = number(img.getAttribute("width")), height = number(img.getAttribute("height"));
                let size = width && height ? [width, height] : null;
                if (!size) {
                    try {
                        const url = new URL(img.src);
                        size = url.protocol === "ankimedia:" && sizes[decodeURIComponent(url.pathname).slice(1)];
                    } catch { continue; }
                }
                if (!size) { continue; }
                const [w, h] = size, style = img.getAttribute("style");
                const image = `#ir-doc img[src="${CSS.escape(img.getAttribute("src"))}"]`
                    + (style === null ? ":not([style])" : `[style="${CSS.escape(style)}"]`)
                    + attribute(img, "width") + attribute(img, "height");
                const ownWidth = own(img.style.width) || (img.hasAttribute("width") && !img.hasAttribute("height"));
                const ownHeight = own(img.style.height) || (img.hasAttribute("height") && !img.hasAttribute("width"));
                // Not the width attribute's width with a height of its own, nor the other way round.
                const fit = ownWidth ? (ownHeight ? "" : " height: auto;")
                    : ownHeight ? " width: auto;"
                    : ` height: auto; width: min(${w}px, 100%, calc(95vh * ${w} / ${h}));`;
                rules.add(`${image} { aspect-ratio: auto ${w} / ${h};${fit} }`);
            }
            const style = document.createElement("style");
            style.textContent = Array.from(rules).join("\n");
            return style;
        }

        // Esc leaves the paragraph or field being edited. The study window's other keys
        // (Study ▸ Flip's ⌘Return, 1–5) reach the Study menu.
        document.addEventListener("keydown", (event) => {
            if (event.isComposing || event.metaKey || event.ctrlKey || event.altKey) { return; }
            const element = document.activeElement;
            if (element && element.isContentEditable && event.key === "Escape") {
                event.preventDefault();
                element.blur();
            }
        });

        // ---- Links within the document
        //
        // A link to a place in the document (href="#…", to an element's id or an a's name) takes the
        // reader there, in the paragraph being edited too, as a link in Notes or TextEdit is followed
        // where the text is edited. The page does it itself: WebKit keeps no history for a page loaded
        // from a string, so its own navigation couldn't go back. Go ▸ Back returns to where the
        // reader was, and Forward to where Back was chosen, as in Safari; a card drawn anew starts over
        // (irShow). The block the link leads to is shown as the card's paragraph is, not dimmed
        // (.ir-near), since the reader went there to read it. Other links leave the page
        // (CardPage.Navigation).

        function irLinkPlace(link) {
            const href = link.getAttribute("href");
            if (!href.startsWith("#") || href.length < 2) { return null; }
            let id = href.slice(1);
            try { id = decodeURIComponent(id); } catch { /* as written */ }
            return irDoc().querySelector(`[id="${CSS.escape(id)}"], a[name="${CSS.escape(id)}"]`);
        }

        document.addEventListener("click", (event) => {
            if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return; }
            const doc = irDoc(), link = event.target.closest("a[href]");
            const place = doc && link && doc.contains(link) ? irLinkPlace(link) : null;
            if (!place) { return; }
            event.preventDefault();
            IR.back.push(scrollY);
            IR.forward = [];
            let block = place;
            while (block.parentElement !== doc && !block.hasAttribute("data-ir")) { block = block.parentElement; }
            if (!block.contains(IR.target)) { block.classList.add("ir-near"); }
            place.scrollIntoView();
            irState();
        });

        // Go ▸ Back and Forward: `to` is back or forward.
        function irGo(to) {
            const from = to === "back" ? "forward" : "back";
            if (!IR[to].length) { return; }
            IR[from].push(scrollY);
            scrollTo(scrollX, IR[to].pop());
            irState();
        }

        // ---- Commands (the menus, through ReviewModel)

        function irCommand(cmd, arg) {
            const card = IR.card;
            if (!card || IR.busy) { return; }
            // Quiz cards are shown only.
            if (!IR.commands || IR.quiz) { return; }
            if (cmd === "source") { irSetSource(!!arg); return; }
            // The rest work on the drawn paragraph: Create on the back, the others on the front.
            const create = cmd === "cloze" || IR_QUIZ.includes(cmd);
            if (IR.source || create === IR.editable) { return; }
            irTrimSelection(IR.target);
            if (cmd === "cloze") { irMakeCloze(IR.target); }
            else if (create) { irOpenCreate(IR.target, cmd); }
            else if (cmd === "highlight") { irToggleHighlight(IR.target); }
            else if (cmd === "extract") { irExtract(IR.target); }
            else if (cmd === "merge") { irMerge(IR.target, arg); }
            else if (IR_FORMATS.includes(cmd)) { irFormat(IR.target, cmd); }
        }

        // ---- Saving

        // The document as it would be saved: a copy of the page's, without what the page added
        // (classes, contenteditable, the question and answer), and the paragraph cleaned up.
        function irSerialize() {
            const copy = irDoc().cloneNode(true);
            for (const element of copy.querySelectorAll("[contenteditable]")) { element.removeAttribute("contenteditable"); }
            for (const element of copy.querySelectorAll(".ir-qa")) { element.remove(); }
            for (const element of copy.querySelectorAll(".ir-focus, .ir-near, .ir-source")) {
                element.classList.remove("ir-focus", "ir-near", "ir-source");
                if (!element.classList.length) { element.removeAttribute("class"); }
            }
            const para = copy.querySelector(`[data-ir="${CSS.escape(IR.card.para)}"]`);
            if (para) {
                if (IR.source) { para.replaceChildren(irParseSafe(para.textContent)); }
                irCleanPara(para);
            }
            return { html: copy.innerHTML, copy };
        }

        // The document to save, the add-on's way (core.save_edit, extract_paragraph and merge_paragraph
        // read the file and change only their paragraphs): `file`, the document as it is now, with the
        // paragraph `para` taken from `html`, the page's copy with the change, together with the paragraphs
        // `added` that Extract put next to it there. With `merge` (prev or next), the paragraph before or
        // after it in the file is then taken into it (irMergeInto). Whatever else changed in the file since
        // the page read it, such as its source, stays. Returns the document, and for a merge what it
        // changed; null if either has no paragraph `para`.
        function irRebase(file, html, para, added, merge) {
            const doc = irFromHTML(file), copy = irFromHTML(html);
            const target = doc.querySelector(`[data-ir="${CSS.escape(para)}"]`);
            const own = copy.querySelector(`[data-ir="${CSS.escape(para)}"]`);
            if (!target || !own) { return null; }
            const isAdded = (n) => n.nodeType === 1 && added.includes(n.dataset.ir);
            const isBlank = (n) => n.nodeType === 3 && !/\S/.test(n.data);
            let first = own, last = own;
            for (let n = own.previousSibling; n && (isBlank(n) || isAdded(n)); n = n.previousSibling) { if (isAdded(n)) { first = n; } }
            for (let n = own.nextSibling; n && (isBlank(n) || isAdded(n)); n = n.nextSibling) { if (isAdded(n)) { last = n; } }
            const nodes = [];
            for (let n = first; ; n = n.nextSibling) {
                nodes.push(n);
                if (n === last) { break; }
            }
            target.replaceWith(...nodes);
            const merged = merge ? irMergeInto(doc, own, merge) : null;
            return { html: doc.innerHTML, ...merged };
        }

        // Merge Previous and Merge Next, on the file (core.merge_paragraph): the paragraph right before
        // (prev) or after (next) `para` in `doc`, with only white space and comments between, is taken
        // in as it is (its blocks, attributes and text), and goes; its clozes are numbered for `para`.
        // An empty side's content goes. Returns the new Text of `para` and its clozes, the clozes moved
        // (old ID → placeholder), and the paragraph taken in; null, and `doc` as it was, if there is
        // no such paragraph or a cloze can't be moved.
        function irMergeInto(doc, para, direction) {
            const other = irAdjacentPara(para, direction);
            if (!other) { return null; }
            let moved;
            try {
                moved = irRenumberClozes(other, para.dataset.ir);
            } catch {
                return null;
            }
            for (const x of [para, other]) { if (!irHasContent(x)) { x.replaceChildren(); } }
            if (direction === "prev") { para.prepend(...other.childNodes); } else { para.append(...other.childNodes); }
            const merged = other.dataset.ir;
            other.remove();
            return { ...irTexts(doc, [para.dataset.ir]), moved, merged, into: para.dataset.ir };
        }

        // Sends the paragraph, if it changed since the last save, with the new Text of its notes.
        function irSave(send = irPost) {
            if (!IR.editable || IR.left || !IR.target) { return; }
            if (!IR.source) { irDropGuards(IR.target); irMarksFromStyles(IR.target); }
            const { html, copy } = irSerialize();
            if (html === IR.saved) { return; }
            IR.saved = html;
            send({ cmd: "save", op: "save", doc: IR.card.doc, para: IR.card.para, change: { html, ...irTexts(copy, [IR.card.para]) } });
        }

        // The card is being left (Flip, a rating, another session, closing the window): returns
        // the pending save as JSON, if any, instead of sending it, and saves nothing after that.
        function irLeave() {
            let message = null;
            irSave((m) => { message = m; });
            IR.left = true;
            return message && JSON.stringify(message);
        }

        // The Text of each paragraph and of each cloze in them, and per paragraph its Text without cloze marks.
        function irTexts(root, paras) {
            const texts = {}, plain = {};
            for (const id of paras) {
                const para = root.querySelector(`[data-ir="${CSS.escape(id)}"]`);
                if (!para) { continue; }
                texts[id] = para.innerHTML;
                for (const mark of para.querySelectorAll("[data-cloze]")) { texts[mark.dataset.cloze] = irClozeText(para, mark); }
                plain[id] = irClozeText(para, null);
            }
            return { texts, plain };
        }

        // A cloze note's Text: the paragraph with every occurrence of the marked word as {{c1::…}},
        // so one card hides them all (the add-on's core.cloze_text). Without `mark`, the paragraph
        // with no marks. Case is ignored and runs of white space match any white space; a match inside
        // a longer word doesn't count, except in kana and kanji, which have no word breaks; only
        // matches within one text node count, and none in formulas.
        function irClozeText(para, mark) {
            const copy = para.cloneNode(true);
            const own = mark && copy.querySelector(`[data-cloze="${CSS.escape(mark.dataset.cloze)}"]`);
            for (const other of copy.querySelectorAll("[data-cloze]")) { if (other !== own) { irUnwrap(other); } }
            copy.normalize();
            if (!own) { return copy.innerHTML; }
            const words = own.textContent.split(/\s+/).filter(Boolean);
            if (words.length) {
                const pattern = irWordPattern(words);
                const walker = document.createTreeWalker(copy, NodeFilter.SHOW_TEXT), nodes = [];
                while (walker.nextNode()) { nodes.push(walker.currentNode); }
                for (const node of nodes) {
                    if (own.contains(node) || node.parentElement.closest("math")) { continue; }
                    const text = node.data;
                    let out = "", position = 0;
                    for (const match of text.matchAll(pattern)) {
                        const start = match.index, end = start + match[0].length;
                        if (irBreaksWord(text, start, end)) { continue; }
                        out += text.slice(position, start) + "{{c1::" + match[0] + "}}";
                        position = end;
                    }
                    if (position > 0) { node.data = out + text.slice(position); }
                }
            }
            own.before("{{c1::");
            own.after("}}");
            irUnwrap(own);
            return copy.innerHTML;
        }
        function irWordPattern(words) {
            return new RegExp(words.map((w) => w.replace(/[.*+?^$()|[\]\\\/{}]/g, "\\$&")).join("\\s+"), "giu");
        }
        // Kana and kanji have no word breaks, so a match inside them counts.
        const IR_UNSPACED = /[぀-ヿ㐀-䶿一-鿿豈-﫿ｦ-ﾟ\u{20000}-\u{3ffff}]/u;
        function irJoins(a, b) { return [a, b].every((c) => /^[\p{L}\p{N}]$/u.test(c) && !IR_UNSPACED.test(c)); }
        function irCharBefore(s, i) {
            const c = s.charCodeAt(i - 1);
            return c >= 0xdc00 && c <= 0xdfff && i >= 2 ? s.slice(i - 2, i) : s.charAt(i - 1);
        }
        function irCharAt(s, i) { return String.fromCodePoint(s.codePointAt(i)); }
        // Whether text[start, end) is part of a longer word.
        function irBreaksWord(text, start, end) {
            return (start > 0 && irJoins(irCharBefore(text, start), irCharAt(text, start)))
                || (end < text.length && irJoins(irCharBefore(text, end), irCharAt(text, end)));
        }

        // ---- Cleaning up before saving (core._with_para)

        // Cleans the copy of a paragraph about to be saved.
        function irCleanPara(para) {
            irDropGuards(para);
            irTidyClozes(para);
            irCleanStyles(para);
            irSanitize(para);
            for (const inner of para.querySelectorAll("[data-ir]")) { inner.removeAttribute("data-ir"); }
        }

        // HTML parsed where nothing in it runs or loads, made safe, as a fragment for this page.
        function irParseSafe(html) {
            const template = document.createElement("template");
            template.innerHTML = html;
            irSanitize(template.content);
            for (const inner of template.content.querySelectorAll("[data-ir]")) { inner.removeAttribute("data-ir"); }
            return document.importNode(template.content, true);
        }

        // Editing (Return inside a cloze, pasting a copy of one) can leave two marks with one ID.
        // Next to each other, they become one; otherwise only the first stays (core.tidy_clozes).
        function irTidyClozes(para) {
            const ids = Array.from(para.querySelectorAll("[data-cloze]"), (s) => s.dataset.cloze);
            const twice = new Set(ids.filter((id, i) => ids.indexOf(id) !== i && !id.includes("ir-")));
            if (!twice.size) { return; }
            for (let again = true; again;) {
                again = false;
                for (const span of para.querySelectorAll("[data-cloze]")) {
                    const next = span.nextSibling;
                    if (twice.has(span.dataset.cloze) && next && next.nodeType === 1
                        && next.getAttribute("data-cloze") === span.dataset.cloze) {
                        span.append(...next.childNodes);
                        next.remove();
                        again = true;
                        break;
                    }
                }
            }
            const seen = new Set();
            for (const span of Array.from(para.querySelectorAll("[data-cloze]"))) {
                if (!twice.has(span.dataset.cloze)) { continue; }
                if (seen.has(span.dataset.cloze)) {
                    irUnwrap(span);
                } else {
                    seen.add(span.dataset.cloze);
                }
            }
        }

        // While editing, the browser may write the colours it computed into the text as styles
        // (the dimmed colour, the paragraph's colour), which would then stay. Declarations whose
        // colour is one of the page's own are taken out; the article's own colours stay
        // (core.strip_injected_styles).
        function irRGBA(value) {
            const v = (value || "").trim().toLowerCase();
            if (v === "transparent") { return "0,0,0,0"; }
            let m = /^#([0-9a-f]{3}|[0-9a-f]{6})$/.exec(v);
            if (m) {
                const h = m[1].length === 3 ? m[1].replace(/./g, "$&$&") : m[1];
                return [0, 2, 4].map((i) => parseInt(h.substr(i, 2), 16)).join(",") + ",1";
            }
            m = /^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)$/.exec(v);
            if (m) { return [m[1], m[2], m[3]].join(",") + "," + (m[4] === undefined ? 1 : parseFloat(m[4])); }
            return null;
        }
        const IR_COLOR_PROPS = ["color", "-webkit-text-fill-color", "caret-color", "text-decoration-color"];
        const IR_BG_DEFAULTS = new Set(["none", "0%", "/", "auto", "repeat", "scroll", "padding-box", "border-box", "initial"]);
        function irInjected(prop, value) {
            if (IR_COLOR_PROPS.includes(prop)) { return IR_PALETTE.has(irRGBA(value)); }
            if (prop === "background") {
                const colors = value.match(/rgba?\([^)]*\)|#[0-9a-fA-F]{3,8}\b|\btransparent\b/g) || [];
                const rest = value.replace(/rgba?\([^)]*\)|#[0-9a-fA-F]{3,8}\b|\btransparent\b/g, " ").split(/\s+/).filter(Boolean);
                if (colors.length !== 1 || rest.some((t) => !IR_BG_DEFAULTS.has(t.toLowerCase()))) { return false; }
                value = colors[0];
                prop = "background-color";
            }
            if (prop === "background-color") {
                const c = irRGBA(value);
                return IR_PALETTE.has(c) || (c !== null && c.endsWith(",0"));
            }
            return false;
        }
        function irCleanStyles(root) {
            for (const element of Array.from(root.querySelectorAll("[style]"))) {
                const declarations = element.getAttribute("style").split(";").filter((d) => d.trim());
                const keep = declarations.filter((d) => {
                    const at = d.indexOf(":");
                    return at < 0 || !irInjected(d.slice(0, at).trim().toLowerCase(), d.slice(at + 1));
                });
                if (keep.length === declarations.length) { continue; }
                if (keep.length) {
                    element.setAttribute("style", keep.map((d) => d.trim()).join("; ") + ";");
                } else {
                    element.removeAttribute("style");
                    if (element.localName === "span" && !element.attributes.length) { irUnwrap(element); }
                }
            }
        }

        // While editing, the browser may write a mark as a span with the mark's colour as its
        // background, which looks the same but isn't a mark. As in the add-on, such spans become
        // marks again, keeping their other styles, before saving, highlighting, cloze, Extract and
        // Merge. The selection stays where it was.
        function irMarksFromStyles(para) {
            const color = irRGBA(getComputedStyle(irDoc()).getPropertyValue("--ir-mark"));
            const spans = Array.from(para.querySelectorAll("span[style]"))
                .filter((span) => color && irRGBA(span.style.backgroundColor) === color);
            if (!spans.length) { return; }
            const selection = getSelection();
            let at = null;
            if (selection.rangeCount) {
                const r = selection.getRangeAt(0);
                at = [r.startContainer, r.startOffset, r.endContainer, r.endOffset];
            }
            for (const span of spans) {
                const mark = document.createElement("mark");
                span.before(mark);
                mark.append(span);
                span.style.removeProperty("background-color");
                if (!span.style.length) { span.removeAttribute("style"); }
                if (!span.attributes.length) {
                    mark.append(...span.childNodes);
                    span.remove();
                    if (at && at[0] === span) { at[0] = mark; }
                    if (at && at[2] === span) { at[2] = mark; }
                }
            }
            for (const inner of para.querySelectorAll("mark mark")) {
                const parent = inner.parentNode, index = Array.from(parent.childNodes).indexOf(inner);
                const count = inner.childNodes.length;
                for (let end = 0; at && end < 4; end += 2) {
                    if (at[end] === parent && at[end + 1] > index) { at[end + 1] += count - 1; }
                    else if (at[end] === inner) { at[end] = parent; at[end + 1] += index; }
                }
                irUnwrap(inner);
            }
            if (at && document.contains(at[0]) && document.contains(at[2])) {
                const r = document.createRange();
                r.setStart(at[0], at[1]);
                r.setEnd(at[2], at[3]);
                selection.removeAllRanges();
                selection.addRange(r);
            }
        }

        // Joining two lines (Backspace at the start of a line, or Delete at the end of the line
        // before) drops, in WebKit, an element that holds all of the line that moves, such as a
        // mark or a cloze, unless WebKit takes it for a style as it does b and i (2026-10-19). With
        // a character before that element in the line, WebKit keeps it. So a noncharacter, which
        // text never uses, goes there just before the join, and comes out of the paragraph right
        // after it (and after any change, since Undo can bring it back).
        const IR_GUARD = "﷐";
        document.addEventListener("beforeinput", (event) => {
            const backward = event.inputType === "deleteContentBackward";
            if (!IR.editable || IR.source || (!backward && event.inputType !== "deleteContentForward")) { return; }
            const para = IR.target, selection = getSelection();
            if (!selection.rangeCount || !selection.isCollapsed) { return; }
            const caret = selection.getRangeAt(0), node = caret.startContainer;
            const block = (node.nodeType === 1 ? node : node.parentElement).closest(IR_BLOCK_SELECTOR);
            if (!block || block === para || !para.contains(block)) { return; }
            const side = document.createRange();
            if (backward) {
                side.setStart(block, 0);
                side.setEnd(caret.startContainer, caret.startOffset);
            } else {
                side.setStart(caret.startContainer, caret.startOffset);
                side.setEnd(block, block.childNodes.length);
            }
            if (irHasContent(side.cloneContents())) { return; }
            const moved = backward ? block : irNextLine(block, para);
            const first = moved && Array.from(moved.childNodes).find((child) => irHasContent(child));
            if (!first || first.nodeType !== 1 || irIsBlock(first)) { return; }
            moved.prepend(IR_GUARD);
            if (backward) { selection.collapse(moved, 0); }
            // If WebKit joins nothing, there is no input event.
            requestAnimationFrame(() => irDropGuards(para));
        });
        document.addEventListener("input", (event) => {
            if (IR.editable && IR.target && IR.target.contains(event.target)) { irDropGuards(IR.target); }
        });
        function irDropGuards(para) {
            const walker = document.createTreeWalker(para, NodeFilter.SHOW_TEXT);
            while (walker.nextNode()) {
                const text = walker.currentNode;
                for (let i = text.data.indexOf(IR_GUARD); i >= 0; i = text.data.indexOf(IR_GUARD)) { text.deleteData(i, 1); }
            }
        }
        // The first line after `block` in the paragraph: the first block after it that doesn't start with a block.
        function irNextLine(block, para) {
            for (const candidate of para.querySelectorAll(IR_BLOCK_SELECTOR)) {
                if (block.contains(candidate) || !(block.compareDocumentPosition(candidate) & Node.DOCUMENT_POSITION_FOLLOWING)) {
                    continue;
                }
                const first = Array.from(candidate.childNodes).find((child) => irHasContent(child));
                if (first && !(first.nodeType === 1 && irIsBlock(first))) { return candidate; }
            }
            return null;
        }

        // ---- Pasting and dropping (the add-on's onPaste and onDrop)

        // What a paste, or a drop from outside the page, brings into the paragraph or a field: what a
        // paragraph you read can hold, from the richest version on offer (Human Interface Guidelines,
        // Drag and drop: "pick the richest version of dropped content your app can accept", "Extract
        // only the relevant portion"). Text copied with formatting keeps its words, formatting, links
        // and pictures. A picture on its own (a screenshot, an image file) goes in as it is, and saving
        // makes it a file in the media folder (IRStore.storingImages). Anything else adds nothing, as
        // TextEdit's plain text adds nothing for a picture, with no alert. Both apps decide all of it
        // here, not their browser engines, which differ (WebKit pastes a screenshot as TIFF, Chromium
        // as PNG). In Source Text, the paragraph is text, and the browser pastes and drops text.
        document.addEventListener("paste", (event) => {
            const field = irTransferField(event.target);
            if (!field || !event.clipboardData) { return; }
            event.preventDefault();
            const selection = getSelection();
            if (selection.rangeCount) { irInsertTransfer(event.clipboardData, selection.getRangeAt(0)); }
        });
        // A drag begun in the paragraph or a field (moving words in it) is the browser's, as it is
        // in any text; one from elsewhere, the dimmed document included, comes in as a paste does.
        // One from outside shows that the paragraph can't take it ("not allowed") when it has
        // nothing the paragraph can hold; WebKit doesn't tell a file's type until the drop.
        let irDragInField = false;
        document.addEventListener("dragstart", (event) => { irDragInField = !!irTransferField(event.target); });
        document.addEventListener("dragend", () => { irDragInField = false; });
        document.addEventListener("dragover", (event) => {
            if (irDragInField || !irTransferField(event.target) || irCanHold(event.dataTransfer)) { return; }
            event.preventDefault();
            event.dataTransfer.dropEffect = "none";
        });
        document.addEventListener("drop", (event) => {
            const field = irTransferField(event.target);
            if (irDragInField || !field) { return; }
            event.preventDefault();
            const range = document.caretRangeFromPoint(event.clientX, event.clientY);
            if (range && field.contains(range.startContainer)) { irInsertTransfer(event.dataTransfer, range); }
        });
        // The paragraph or field a paste or drop goes into, if it can be edited and isn't Source Text.
        function irTransferField(node) {
            const element = node && (node.nodeType === 1 ? node : node.parentElement);
            return element && element.isContentEditable && !IR.source ? element : null;
        }
        function irCanHold(data) {
            const types = Array.from(data.types);
            return types.includes("text/html") || types.includes("text/plain")
                || Array.from(data.items).some((item) => item.kind === "file" && (!item.type || item.type.startsWith("image/")));
        }
        // Puts what `data` has that a paragraph can hold at `range`: its pictures alone if its text
        // has no words (an image copied in Safari comes with an <img> of its web address too), else
        // its HTML, else its plain text.
        function irInsertTransfer(data, range) {
            const html = data.getData("text/html");
            const kept = html ? irCleanPasted(html) : "";
            const words = /\S/.test(irFromHTML(kept).textContent);
            const images = Array.from(data.files).filter((file) => file.type.startsWith("image/"));
            const insert = (command, value) => {
                const selection = getSelection();
                selection.removeAllRanges();
                selection.addRange(range);
                document.execCommand(command, false, value);
            };
            if (images.length && !words) {
                Promise.all(images.map(irImageTag)).then((tags) => insert("insertHTML", tags.join("")));
            } else if (irHasContent(irFromHTML(kept))) {
                insert("insertHTML", kept);
            } else if (data.getData("text/plain")) {
                insert("insertText", data.getData("text/plain"));
            }
        }
        function irImageTag(file) {
            return new Promise((resolve) => {
                const reader = new FileReader();
                // From an element, as the add-on must: Anki rewrites what looks like an image's tag in a card.
                reader.onload = () => {
                    const img = document.createElement("img");
                    img.setAttribute("src", reader.result);
                    resolve(img.outerHTML);
                };
                reader.onerror = () => resolve("");
                reader.readAsDataURL(file);
            });
        }
        // What a paragraph can't hold: what could run code, and what plays, draws or takes input
        // rather than being read (video, audio, canvas, form controls).
        const IR_NOT_HELD = IR_UNSAFE.concat("title", "template", "dialog", "video", "audio", "source", "track",
            "canvas", "input", "textarea", "select", "button", "datalist", "output", "progress", "meter");
        // Pasted HTML as the paragraph keeps it. The browser writes the copied text's computed look
        // (colours, fonts) into it as styles, so text copied from the dimmed document would stay dim:
        // styles, classes, IDs and IR2's marks are taken out, with what a paragraph can't hold, and a
        // picture whose address is no file or page (a browser's own blob:, a mail's cid:). Blocks
        // become line breaks, since the paste usually goes into a p.
        function irCleanPasted(html) {
            const template = document.createElement("template");
            template.innerHTML = html;
            for (const junk of template.content.querySelectorAll(IR_NOT_HELD.join(", "))) { junk.remove(); }
            for (const img of template.content.querySelectorAll("img")) {
                if (!/^(https?:|data:image\/)/i.test(img.getAttribute("src") || "")) { img.remove(); }
            }
            for (const element of template.content.querySelectorAll("*")) {
                for (const name of ["style", "class", "id", "data-ir", "data-cloze", "contenteditable", "srcset", "sizes"]) {
                    element.removeAttribute(name);
                }
            }
            for (const picture of template.content.querySelectorAll("picture, form, fieldset, label")) { irUnwrap(picture); }
            irSanitize(template.content);
            const blocks = template.content.querySelectorAll(IR_BLOCK_SELECTOR);
            for (let i = blocks.length - 1; i >= 0; i--) {
                const block = blocks[i];
                if (block.nextSibling && /\S/.test(block.textContent)) { block.after(document.createElement("br")); }
                irUnwrap(block);
            }
            for (const span of template.content.querySelectorAll("span")) { if (!span.attributes.length) { irUnwrap(span); } }
            return template.innerHTML;
        }

        // ---- Source Text

        function irShowSource(target, html) {
            target.classList.add("ir-source");
            target.textContent = html;
        }

        // Shows the paragraph's HTML as text, or back as HTML. On the front, where it can be edited,
        // what is shown is saved first, and the paragraph is then shown as it was saved.
        function irSetSource(on) {
            if (on === IR.source) { irState(); return; }
            const target = IR.target;
            if (IR.editable) {
                irSave();
                const { copy } = irSerialize();
                const saved = copy.querySelector(`[data-ir="${CSS.escape(IR.card.para)}"]`).innerHTML;
                IR.source = on;
                target.classList.toggle("ir-source", on);
                if (on) { target.textContent = saved; } else { target.innerHTML = saved; }
                target.contentEditable = on ? "plaintext-only" : "true";
                target.focus();
                IR.saved = irSerialize().html;
            } else {
                IR.source = on;
                target.classList.toggle("ir-source", on);
                if (on) { target.textContent = target.innerHTML; } else { target.replaceChildren(irParseSafe(target.textContent)); }
            }
            irState();
            irPushFont();
        }

        // ---- The selection

        // The paragraph commands work on the current selection. If it runs out of the paragraph and
        // nothing with content is selected there (a triple-click on the last line, or dragging past
        // its end), it is cut down to the paragraph. A selection inside the paragraph, or an insertion
        // point, is left as it is: setting it again would drop the style that Bold, Italic, Underline,
        // Superscript or Subscript gave the insertion point for the text typed next, so choosing one of them a
        // second time would give the style again instead of taking it away.
        function irTrimSelection(target) {
            const selection = getSelection(), range = selection.rangeCount && selection.getRangeAt(0);
            const r = range && irCardRange(range, target);
            if (r && r !== range) { selection.removeAllRanges(); selection.addRange(r); }
        }
        function irCardRange(range, target) {
            if (target.contains(range.commonAncestorContainer)) { return range; }
            const empty = (r) => !irHasContent(r.cloneContents());
            const r = range.cloneRange(), outer = document.createRange();
            outer.selectNodeContents(target);
            if (r.compareBoundaryPoints(Range.START_TO_START, outer) < 0) {
                const a = document.createRange();
                a.setStart(r.startContainer, r.startOffset);
                a.setEnd(target, 0);
                if (!empty(a)) { return null; }
                r.setStart(target, 0);
            }
            if (r.compareBoundaryPoints(Range.END_TO_END, outer) > 0) {
                const a = document.createRange();
                a.setStart(target, target.childNodes.length);
                a.setEnd(r.endContainer, r.endOffset);
                if (!empty(a)) { return null; }
                r.setEnd(target, target.childNodes.length);
            }
            return r.collapsed ? null : r;
        }
        function irSelectionProblem(target) {
            const selection = getSelection();
            if (!selection.rangeCount || selection.isCollapsed) { return "nothing selected"; }
            if (!target.contains(selection.getRangeAt(0).commonAncestorContainer)) {
                return "selection is outside the current paragraph";
            }
            return null;
        }
        // The selection split into its parts inside each block (p, li and so on) that holds no
        // block, in document order, leaving out parts with no content. A mark then goes on each
        // part without holding a block, and a selection that ends at the start of the next line
        // (a triple-click) leaves that line out.
        function irBlockParts(range, target) {
            const parts = [];
            const hasBlock = (node) => node.nodeType === 1 && (irIsBlock(node) || !!node.querySelector(IR_BLOCK_SELECTOR));
            const add = (first, last) => {
                const r = document.createRange();
                r.setStartBefore(first);
                r.setEndAfter(last);
                if (range.compareBoundaryPoints(Range.START_TO_START, r) > 0) { r.setStart(range.startContainer, range.startOffset); }
                if (range.compareBoundaryPoints(Range.END_TO_END, r) < 0) { r.setEnd(range.endContainer, range.endOffset); }
                if (irHasContent(r.cloneContents())) { parts.push(r); }
            };
            (function walk(node) {
                let first = null, last = null;
                for (let child = node.firstChild; child; child = child.nextSibling) {
                    if (!range.intersectsNode(child)) { continue; }
                    if (hasBlock(child)) {
                        if (first) { add(first, last); }
                        first = last = null;
                        walk(child);
                    } else {
                        first = first || child;
                        last = child;
                    }
                }
                if (first) { add(first, last); }
            })(target);
            return parts;
        }
        // How the selection lies against an element: disjoint, contains (all of it), inside, or
        // crossing (wrapping would split the element).
        function irRelate(range, node) {
            if (!range.intersectsNode(node)) { return "disjoint"; }
            const outer = document.createRange();
            outer.selectNode(node);
            if (range.compareBoundaryPoints(Range.START_TO_START, outer) <= 0
                && range.compareBoundaryPoints(Range.END_TO_END, outer) >= 0) { return "contains"; }
            const inner = document.createRange();
            inner.selectNodeContents(node);
            if (range.compareBoundaryPoints(Range.START_TO_START, inner) >= 0
                && range.compareBoundaryPoints(Range.END_TO_END, inner) <= 0) { return "inside"; }
            return "crossing";
        }
        // A mark can't cross a cloze's edge: the cloze would split into two with one ID. A cloze
        // can't go in or around another either: each cloze is one note with cloze 1.
        function irClozeConflict(range, target, op) {
            for (const cloze of target.querySelectorAll("[data-cloze]")) {
                const relation = irRelate(range, cloze);
                if (relation === "disjoint") { continue; }
                if (relation === "crossing") { return "selection crosses the edge of an existing cloze"; }
                if (op === "cloze") { return "clozes cannot be nested"; }
            }
            return null;
        }
        // An end of the selection inside a formula would put HTML inside MathML or split the formula.
        function irMathConflict(range) {
            for (const end of [range.startContainer, range.endContainer]) {
                const element = end.nodeType === 1 ? end : end.parentNode;
                if (element && element.closest && element.closest("math")) {
                    return "the selection starts or ends inside a formula (select the whole formula, or only text outside it)";
                }
            }
            return null;
        }
        // Wraps the selection, one element per part (irBlockParts). Returns "ok" or why not.
        function irWrapSelection(target, build, options) {
            const problem = irSelectionProblem(target);
            if (problem) { return problem; }
            const selection = getSelection(), range = selection.getRangeAt(0), op = options.op;
            const parts = irBlockParts(range, target);
            if (!parts.length) { return "nothing selected"; }
            if (parts.length > 1 && op === "cloze") { return "selection spans more than one paragraph or list item"; }
            const conflict = irMathConflict(range) || irClozeConflict(range, target, op);
            if (conflict) { return conflict; }
            const before = target.innerHTML, wrapped = [];
            try {
                // From the last, so that wrapping a part doesn't move the bounds of those before it.
                for (let i = parts.length - 1; i >= 0; i--) {
                    const element = build();
                    element.append(parts[i].extractContents());
                    parts[i].insertNode(element);
                    wrapped.unshift(element);
                }
            } catch (error) {
                target.innerHTML = before;
                return `could not wrap the selection (${error.name})`;
            }
            if (wrapped.some((element) => element.querySelector(IR_BLOCK_SELECTOR))) {
                target.innerHTML = before;
                return "could not wrap the selection without putting a paragraph or list item inside the mark";
            }
            if (options.unnestMarks) {
                for (const element of wrapped) { element.querySelectorAll("mark").forEach(irUnwrap); }
                irRemoveEmptyMarks(target);
            }
            target.normalize();
            selection.removeAllRanges();
            if (options.keepSelection) {
                const r = document.createRange();
                r.setStart(wrapped[0], 0);
                r.setEnd(wrapped[wrapped.length - 1], wrapped[wrapped.length - 1].childNodes.length);
                selection.addRange(r);
            }
            return "ok";
        }

        // ---- Format: Bold, Italic, Underline, Highlight, Superscript, Subscript

        // Fingerprints of the clozes and formulas, to see whether formatting split or moved them.
        function irClozeSig(target) {
            return Array.from(target.querySelectorAll("[data-cloze]"), (c) => c.dataset.cloze + "\u0000" + c.textContent).sort().join("\u0001");
        }
        function irMathSig(target) { return Array.from(target.querySelectorAll("math"), (m) => m.outerHTML).join("\u0001"); }

        // Bold, Italic, Underline, Superscript and Subscript are the browser's own (on or off as it decides).
        // If that splits a cloze or changes a formula, it is undone and refused.
        function irFormat(target, cmd) {
            const before = target.innerHTML, clozes = irClozeSig(target), math = irMathSig(target);
            document.execCommand(cmd, false, null);
            const why = irClozeSig(target) !== clozes ? "it would split an existing cloze"
                : irMathSig(target) !== math ? "it would put formatting inside a formula (select only text outside formulas)"
                : null;
            if (why) { target.innerHTML = before; }
            irPushFont();
        }

        function irRemoveEmptyMarks(target) {
            for (const mark of target.querySelectorAll("mark")) {
                if (!mark.textContent && !mark.querySelector(IR_MEDIA + ", br")) { mark.remove(); }
            }
        }
        function irInMark(node, target) {
            for (let n = node; n && n !== target; n = n.parentNode) { if (n.nodeName === "MARK") { return true; } }
            return false;
        }
        // Whether all the selected text (leaving out white space) is highlighted.
        function irFullyMarked(range, target) {
            const walker = document.createTreeWalker(target, NodeFilter.SHOW_TEXT);
            let any = false;
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (!range.intersectsNode(node)) { continue; }
                const start = node === range.startContainer ? range.startOffset : 0;
                const end = node === range.endContainer ? range.endOffset : node.length;
                if (!/\S/.test(node.data.slice(start, end))) { continue; }
                any = true;
                if (!irInMark(node, target)) { return false; }
            }
            return any;
        }
        // Removes the highlight from the selection; parts of a mark outside it stay highlighted.
        function irUnmarkSelection(range, target) {
            const S = document.createElement("span"), E = document.createElement("span");
            const endRange = range.cloneRange();
            endRange.collapse(false);
            endRange.insertNode(E);
            const startRange = range.cloneRange();
            startRange.collapse(true);
            startRange.insertNode(S);
            const r = document.createRange();
            r.setStartAfter(S);
            r.setEndBefore(E);
            const marks = Array.from(target.querySelectorAll("mark")).filter((m) => r.intersectsNode(m));
            const keepOutside = (mark, outside, at) => {
                const kept = document.createElement("mark");
                kept.append(outside.extractContents());
                if (kept.textContent) { mark.parentNode.insertBefore(kept, at); }
            };
            for (const mark of marks) {
                if (!mark.parentNode) { continue; }
                if (mark.contains(S)) {
                    const outside = document.createRange();
                    outside.setStart(mark, 0);
                    outside.setEndBefore(S);
                    keepOutside(mark, outside, mark);
                }
                if (mark.contains(E)) {
                    const outside = document.createRange();
                    outside.setStartAfter(E);
                    outside.setEnd(mark, mark.childNodes.length);
                    keepOutside(mark, outside, mark.nextSibling);
                }
                irUnwrap(mark);
            }
            const selected = document.createRange();
            selected.setStartAfter(S);
            selected.setEndBefore(E);
            S.remove();
            E.remove();
            irRemoveEmptyMarks(target);
            target.normalize();
            const selection = getSelection();
            selection.removeAllRanges();
            selection.addRange(selected);
        }
        // Highlight: removes it if all the selected text has it, adds it otherwise, one mark per
        // line. The selection stays, so choosing it again undoes it. Saved at once.
        function irToggleHighlight(target) {
            const selection = getSelection(), problem = irSelectionProblem(target);
            if (problem) { return; }
            if (irMathConflict(selection.getRangeAt(0))) { return; }
            irMarksFromStyles(target);
            const range = selection.getRangeAt(0);
            const before = target.innerHTML, clozes = irClozeSig(target);
            let result = "ok";
            if (irFullyMarked(range, target)) {
                try { irUnmarkSelection(range, target); } catch (error) { result = `could not remove the highlight (${error.name})`; }
            } else {
                result = irWrapSelection(target, () => document.createElement("mark"),
                    { op: "mark", unnestMarks: true, keepSelection: true });
            }
            if (result === "ok" && irClozeSig(target) !== clozes) {
                target.innerHTML = before;
                result = "it would split an existing cloze";
            }
            if (result === "ok") { irSave(); }
            irPushFont();
        }

        // The Format menu's checkmarks follow the selection in the paragraph, as in a text editor:
        // Highlight if all the selected text is highlighted (or the caret is in a highlight), the
        // others as the browser reports them. None while nothing in the paragraph is selected.
        // Create ▸ Cloze too, on the back: checked if all the selected text is in clozes (irMakeCloze
        // then removes them). The back can't be edited and shows no caret, so a caret alone doesn't count.
        function irPushFont() {
            const state = { highlight: false, bold: false, italic: false, underline: false, subscript: false, superscript: false, cloze: false };
            const selection = getSelection(), target = IR.target;
            const range = IR.commands && !IR.source && !IR.quiz && target && selection.rangeCount
                && irCardRange(selection.getRangeAt(0), target);
            if (range) {
                state.highlight = selection.isCollapsed ? irInMark(range.startContainer, target) : irFullyMarked(range, target);
                for (const format of IR_FORMATS) { state[format] = document.queryCommandState(format); }
                state.cloze = IR.card.side === "a" && !selection.isCollapsed && !!irClozesInSelection(range, target);
            }
            const json = JSON.stringify(state);
            if (json === IR.lastFont) { return; }
            IR.lastFont = json;
            irPost({ cmd: "font", ...state });
        }
        document.addEventListener("selectionchange", () => { if (IR.target) { irPushFont(); } });

        // ---- Cloze

        // The word's other occurrences in the paragraph get the cloze's colour, as a highlight
        // that isn't written into the document, counted as for the cloze note's Text.
        function irTextRuns(root, own) {
            const runs = [];
            let current = [];
            const flush = () => { if (current.length) { runs.push(current); } current = []; };
            (function walk(node) {
                for (let n = node.firstChild; n; n = n.nextSibling) {
                    if (n.nodeType === 3) { current.push(n); }
                    else if (n.nodeType !== 1 || n === own || n.localName === "math" || n.classList.contains("ir-qa")) { flush(); }
                    else if (n.hasAttribute("data-cloze")) { walk(n); }
                    else { flush(); walk(n); flush(); }
                }
            })(root);
            flush();
            return runs;
        }
        function irRangeIn(run, a, b) {
            const r = document.createRange();
            let position = 0, started = false;
            for (const t of run) {
                const end = position + t.data.length;
                if (!started && a < end) { r.setStart(t, a - position); started = true; }
                if (started && b <= end) { r.setEnd(t, b - position); break; }
                position = end;
            }
            return r;
        }
        // Per cloze mark, the ranges of its word's other occurrences: [{mark, word, ranges}], with
        // `word` as compared (white space runs as one space, lower case).
        function irClozeHits(target) {
            const hits = [];
            for (const mark of target.querySelectorAll("[data-cloze]")) {
                const words = mark.textContent.split(/\s+/).filter(Boolean);
                if (!words.length) { continue; }
                const pattern = irWordPattern(words), ranges = [];
                for (const run of irTextRuns(target, mark)) {
                    const s = run.map((t) => t.data).join("");
                    for (const match of s.matchAll(pattern)) {
                        const a = match.index, b = a + match[0].length;
                        if (!irBreaksWord(s, a, b)) { ranges.push(irRangeIn(run, a, b)); }
                    }
                }
                hits.push({ mark, word: words.join(" ").toLowerCase(), ranges });
            }
            return hits;
        }
        function irShowClozes(target) {
            if (!window.CSS || !CSS.highlights || typeof Highlight === "undefined" || !document.body.contains(target)) { return; }
            CSS.highlights.set("ir-cloze", new Highlight(...irClozeHits(target).flatMap((hit) => hit.ranges)));
        }
        // If all the selected text (leaving out white space) is in clozes (a mark, or its word's
        // other occurrences), those clozes' marks and the other marks of the same words; else null.
        // Checked as irFullyMarked does.
        function irClozesInSelection(range, target) {
            const hits = irClozeHits(target), found = new Set();
            const at = (node, i) => {
                let inAny = false;
                for (const hit of hits) {
                    if (hit.mark.contains(node) || hit.ranges.some((r) => r.isPointInRange(node, i) && r.isPointInRange(node, i + 1))) {
                        inAny = true;
                        found.add(hit.word);
                    }
                }
                return inAny;
            };
            const walker = document.createTreeWalker(target, NodeFilter.SHOW_TEXT);
            let any = false;
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (!range.intersectsNode(node)) { continue; }
                const start = node === range.startContainer ? range.startOffset : 0;
                const end = node === range.endContainer ? range.endOffset : node.length;
                for (let i = start; i < end; i++) {
                    if (!/\S/.test(node.data.charAt(i))) { continue; }
                    any = true;
                    if (!at(node, i)) { return null; }
                }
            }
            return any ? hits.filter((hit) => found.has(hit.word)).map((hit) => hit.mark) : null;
        }
        function irWatchClozes(target) {
            let queued = false;
            new MutationObserver(() => {
                if (queued) { return; }
                queued = true;
                setTimeout(() => { queued = false; if (target === IR.target) { irShowClozes(target); } }, 0);
            }).observe(target, { childList: true, characterData: true, subtree: true, attributes: true, attributeFilter: ["data-cloze"] });
            irShowClozes(target);
        }

        // Create ▸ Cloze: if all the selected text is in clozes, removes them (irRemoveClozes).
        // Otherwise one mark around the selection and one cloze note, whose Text hides every
        // occurrence of the word in the paragraph.
        function irMakeCloze(target) {
            const marks = !irSelectionProblem(target) && irClozesInSelection(getSelection().getRangeAt(0), target);
            if (marks) { irRemoveClozes(target, marks); return; }
            irMarksFromStyles(target);
            const placeholder = IR.card.para + ".ir-new";
            const result = irWrapSelection(target, () => {
                const span = document.createElement("span");
                span.dataset.cloze = placeholder;
                return span;
            }, { op: "cloze" });
            if (result !== "ok") { return; }
            const mark = target.querySelector(`[data-cloze="${CSS.escape(placeholder)}"]`);
            const word = mark.textContent.split(/\s+/).filter(Boolean).join(" ");
            if (!word) {
                irUnwrap(mark);
                target.normalize();
                return;
            }
            const { html, copy } = irSerialize();
            const { texts, plain } = irTexts(copy, [IR.card.para]);
            IR.busy = true;
            irPost({
                cmd: "save", op: "cloze", doc: IR.card.doc, para: IR.card.para,
                change: { html, texts, plain, add: [{ kind: "cloze", anchor: placeholder }] },
            });
        }
        // Takes the marks away, keeping their text, and saves the paragraph. Their notes' Text
        // then has no cloze, so they go in the clean-up after the card is rated.
        function irRemoveClozes(target, marks) {
            marks.forEach(irUnwrap);
            target.normalize();
            irMarksFromStyles(target);
            const { html, copy } = irSerialize();
            irPost({ cmd: "save", op: "uncloze", doc: IR.card.doc, para: IR.card.para, change: { html, ...irTexts(copy, [IR.card.para]) } });
            irPushFont();
        }

        // ---- Extract and Merge

        // Extract: the selected part stays the paragraph (its card and notes); the part before and
        // the part after become new paragraphs with new cards (core.extract_paragraph). The
        // selection's ends are marked in the page, and the document is cut in a copy.
        function irExtract(target) {
            const problem = irSelectionProblem(target);
            if (problem) { return; }
            irMarksFromStyles(target);
            const range = getSelection().getRangeAt(0);
            // The end first: marking the end doesn't move the start.
            const ends = ["end", "start"].map((position) => {
                const mark = document.createElement("span"), at = range.cloneRange();
                mark.setAttribute("data-ir-split", position);
                at.collapse(position === "start");
                at.insertNode(mark);
                return mark;
            });
            const { copy } = irSerialize();
            ends.forEach((mark) => mark.remove());
            target.normalize();
            const para = copy.querySelector(`[data-ir="${CSS.escape(IR.card.para)}"]`);
            const start = para.querySelector('[data-ir-split="start"]'), end = para.querySelector('[data-ir-split="end"]');
            if (!start || !end) { return null; }
            try {
                for (const mark of [start, end]) {
                    if (irAncestorsBelow(mark, para).some((a) => a.localName === "math")) {
                        throw new Error("the selection starts or ends inside a formula");
                    }
                    irMoveMarkOutOfCloze(mark, para);
                }
                const [before, selected, after] = irContentParts(para, [start, end]);
                if (!selected) { throw new Error("the selection has no text"); }
                if (!before && !after) { throw new Error("select only part of the paragraph"); }
                const add = [], moved = {};
                let n = 0;
                for (const [has, mark, direction] of [[before, start, "prev"], [after, end, "next"]]) {
                    if (!has) { continue; }
                    const id = `ir-new-${++n}`;
                    Object.assign(moved, irCut(para, mark, direction, id));
                    add.push({ kind: "paragraph", anchor: id });
                }
                for (const mark of [start, end]) { mark.remove(); }
                IR.busy = true;
                irPost({
                    cmd: "save", op: "extract", doc: IR.card.doc, para: IR.card.para,
                    change: { html: copy.innerHTML, ...irTexts(copy, [IR.card.para, ...add.map((a) => a.anchor)]), add, moved },
                });
            } catch {
                // Not extracted: the paragraph is left as it was.
            }
        }

        function irAncestorsBelow(node, para) {
            const out = [];
            for (let p = node.parentNode; p !== para; p = p.parentNode) {
                if (!p) { throw new Error("the selection is outside the paragraph"); }
                out.push(p);
            }
            return out;
        }
        // For each part of `element` between the marks (in document order): whether it has content
        // (text, or with `media` an image or the like).
        function irContentParts(element, marks, media = true) {
            const parts = new Array(marks.length + 1).fill(false);
            let i = 0;
            const walker = document.createTreeWalker(element, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (i < marks.length && node === marks[i]) { i++; }
                else if ((node.nodeType === 3 && /\S/.test(node.data))
                    || (media && node.nodeType === 1 && node.matches(IR_MEDIA))) { parts[i] = true; }
            }
            return parts;
        }
        // If nothing of `box` is before (or after) the mark, the mark moves out before (or after) it.
        function irLiftMark(mark, box, media = true) {
            const [before, after] = irContentParts(box, [mark], media);
            if (!before) { box.before(mark); }
            else if (!after) { box.after(mark); }
            else { return false; }
            return true;
        }
        // An end at a cloze's edge moves out of it; one inside it is refused, since the cloze
        // would split into two with one ID.
        function irMoveMarkOutOfCloze(mark, para) {
            for (;;) {
                const cloze = irAncestorsBelow(mark, para).find((a) => a.hasAttribute("data-cloze"));
                if (!cloze) { return; }
                if (!irLiftMark(mark, cloze, false)) { throw new Error("the selection starts or ends inside a cloze"); }
            }
        }
        function irShallowCopy(element) {
            const copy = element.cloneNode(false);
            for (const name of ["data-ir", "id", "contenteditable"]) { copy.removeAttribute(name); }
            return copy;
        }
        // Splits `block` at the mark; returns a new element with what comes after the mark (not yet
        // in the document). Elements between them are split the same way; any left empty go.
        function irSplitAt(block, mark) {
            const touched = [];
            let node = mark, right = null;
            while (node.parentNode !== block) {
                const parent = node.parentNode, clone = irShallowCopy(parent);
                if (right) { clone.append(right); }
                while (node.nextSibling) { clone.append(node.nextSibling); }
                touched.push(parent, clone);
                right = clone;
                node = parent;
            }
            const result = irShallowCopy(block);
            if (right) { result.append(right); }
            while (node.nextSibling) { result.append(node.nextSibling); }
            mark.remove();
            for (const t of touched) { if (!t.childNodes.length) { t.remove(); } }
            return result;
        }
        // The number after an ol's last item (li value and ol start count; reversed lists aren't handled).
        function irListStart(ol) {
            const number = (v) => /^-?\d+$/.test(v || "") ? parseInt(v, 10) : null;
            let n = number(ol.getAttribute("start")) !== null ? number(ol.getAttribute("start")) - 1 : 0;
            for (const li of ol.children) {
                if (li.localName !== "li") { continue; }
                n = number(li.getAttribute("value")) !== null ? number(li.getAttribute("value")) : n + 1;
            }
            return n + 1;
        }
        // Cuts the paragraph at the mark: what is before it (prev) or after it (next) becomes a new
        // paragraph `id` next to it. At a block's edge only the paragraph splits; between list
        // items, the list splits too (an ol's second part goes on numbering); inside a block, the
        // block splits, except inside a list item. Clozes in the new paragraph get its IDs; returns
        // old ID → new.
        function irCut(para, mark, direction, id) {
            while (mark.parentNode !== para && irLiftMark(mark, mark.parentNode)) {}
            let start;
            if (mark.parentNode === para) {
                start = mark.nextSibling;
                mark.remove();
            } else {
                const block = [mark.parentNode, ...irAncestorsBelow(mark.parentNode, para)].find((a) => a.parentNode === para);
                if (IR_LIST_TAGS.includes(block.localName) && mark.parentNode !== block) {
                    throw new Error("in a list, select whole items");
                }
                const second = irSplitAt(block, mark);
                if (block.localName === "ol" && !block.hasAttribute("reversed")) { second.setAttribute("start", String(irListStart(block))); }
                block.after(second);
                start = second;
            }
            const part = [];
            if (direction === "next") {
                for (let n = start; n; n = n.nextSibling) { part.push(n); }
            } else {
                for (let n = start ? start.previousSibling : para.lastChild; n; n = n.previousSibling) { part.unshift(n); }
            }
            const box = document.createElement("div");
            box.dataset.ir = id;
            box.append(...part);
            const moved = irRenumberClozes(box, id);
            if (direction === "next") { para.after("\n", box); } else { para.before(box, "\n"); }
            return moved;
        }
        // The clozes moved into a paragraph get its placeholder IDs, in document order; the app
        // numbers them after the paragraph's own (IRStore.save).
        function irRenumberClozes(box, id) {
            const moved = {};
            let k = 0;
            for (const span of box.querySelectorAll("[data-cloze]")) {
                const old = span.dataset.cloze;
                if (old in moved || old.includes("ir-")) { throw new Error(`cloze ${old} is not in a state that can be moved`); }
                moved[old] = span.dataset.cloze = `${id}.ir-m${++k}`;
            }
            return moved;
        }

        // The paragraph right before (prev) or after (next) this one, with only white space and
        // comments between, or null (core._adjacent_para).
        function irAdjacentPara(target, direction) {
            const step = direction === "prev" ? "previousSibling" : "nextSibling";
            let n = target[step];
            while (n && (n.nodeType === 8 || (n.nodeType === 3 && !/\S/.test(n.data)))) { n = n[step]; }
            return n && n.nodeType === 1 && n.hasAttribute("data-ir") ? n : null;
        }

        // Merge Previous and Merge Next: the paragraph before or after is taken into this one, and
        // its paragraph note is deleted; its clozes and other notes come to this paragraph
        // (core.merge_paragraph). The page sends this paragraph as it is, and the merge is made on the
        // file as it is when it is saved (irMergeInto), as the add-on makes it; the card is then shown
        // again from the saved document.
        function irMerge(target, direction) {
            if (!irAdjacentPara(target, direction)) { return; }
            irMarksFromStyles(target);
            const { html, copy } = irSerialize();
            IR.busy = true;
            irPost({
                cmd: "save", op: "merge", doc: IR.card.doc, para: IR.card.para, merge: direction,
                change: { html, ...irTexts(copy, [IR.card.para]) },
            });
        }

        // ---- Basic, True or False, Multiple Choice and Enumeration

        // The rows shown, top to bottom: {head} fixed text, {hr}, {field, dim, placeholder} a field
        // (editable while being made), {html, dim} shown only. side is q, a, or new (being made).
        function irQARows(qa) {
            if (qa.kind === "tf") {
                if (qa.side === "new") { return [{ head: "True or False?" }, { field: "True" }, { field: "False", dim: true }]; }
                const t = irPick().t;
                if (qa.side === "q") { return [{ head: "True or False?" }, { field: t ? "True" : "False" }]; }
                return [{ head: t ? "True" : "False" }, { field: "True" }, { field: "False", dim: true }];
            }
            if (qa.kind === "mc") {
                if (qa.side === "new") {
                    return [{ field: "Question" },
                        { field: "Choices", placeholder: "Right choice on the first line, wrong choices on the following lines" }];
                }
                const p = irMCPick(qa), rows = [{ field: "Question" }];
                if (qa.side === "q") { for (const h of p.swap ? [p.wrong, p.right] : [p.right, p.wrong]) { rows.push({ html: h }); } }
                else { rows.push({ html: p.right }, { html: p.wrong, dim: true }); }
                return rows;
            }
            if (qa.kind === "enum") {
                if (qa.side === "new") { return [{ field: "Question" }, { field: "Items", placeholder: "Items in order, one per line" }]; }
                return [{ field: "Question" }, { html: irDrawItems(qa.values.Items || "", IR.card.ordinal + 1, qa.side) }];
            }
            if (qa.side === "q") { return [{ field: "Question" }]; }
            return [{ field: "Question" }, { hr: true }, { field: "Answer" }];
        }

        // An Enumeration's Items as drawn: item N (from the last: {{c3::first}}<br>{{c2::second}}…)
        // is asked, after the items before it; on the back, all items, with the answer.
        function irDrawItems(items, number, side) {
            const lines = [];
            for (const line of irChoiceLines(items)) {
                const match = /\{\{c(\d+)::([\s\S]*?)(?:::[\s\S]*?)?\}\}/.exec(line);
                const n = match ? Number(match[1]) : 0, item = match ? match[2] : line;
                if (n === number) {
                    lines.push(`<span class="cloze" data-ordinal="${n}">${side === "q" ? "[...]" : item}</span>`);
                    if (side === "q") { break; }
                } else {
                    lines.push(item);
                }
            }
            return lines.join("<br>");
        }

        // The lines of Choices and Items: split at <br> and at blocks; empty lines don't count (core.choice_lines).
        function irChoiceLines(html) {
            const box = irFromHTML(html), lines = [];
            let current = [];
            const end = () => {
                const line = irFromHTML(current.join(""));
                current = [];
                if (irHasContent(line)) { lines.push(line.innerHTML.trim()); }
            };
            (function walk(node) {
                for (let n = node.firstChild; n; n = n.nextSibling) {
                    if (n.nodeName === "BR") { end(); }
                    else if (irIsBlock(n)) { end(); walk(n); end(); }
                    else if (n.nodeType === 1) { current.push(n.outerHTML); }
                    else if (n.nodeType === 3) { const t = document.createElement("span"); t.textContent = n.data; current.push(t.innerHTML); }
                }
            })(box);
            end();
            return lines;
        }

        // What is chosen each time a card is shown, the same on both sides (the app's pick): whether
        // a True or False card shows the true statement, which wrong choice a Multiple Choice card
        // offers (w, from 0 to 1) and in which order.
        function irPick() {
            const n = IR.card.pick;
            return { t: n % 2 === 0, swap: Math.floor(n / 2) % 2 === 0, w: (Math.floor(n / 4) % 1000) / 1000 };
        }
        function irMCPick(qa) {
            const lines = irChoiceLines(qa.values.Choices || ""), wrongs = lines.slice(1), p = irPick();
            return { right: lines[0] || "", wrong: wrongs[Math.floor(p.w * wrongs.length)] || "", swap: p.swap };
        }

        // The question and answer, at the start of the paragraph's element.
        function irOpenQA(target, kind, side, fields) {
            const box = document.createElement("div");
            box.className = "ir-qa";
            const qa = { box, kind, side, values: { ...fields } };
            for (const row of irQARows(qa)) {
                const element = document.createElement(row.hr ? "hr" : "div");
                if (row.head) { element.textContent = row.head; }
                if (row.html !== undefined) { element.innerHTML = row.html; }
                if (row.field) {
                    element.innerHTML = qa.values[row.field] || "";
                    element.dataset.field = row.field;
                    element.dataset.placeholder = row.placeholder || row.field;
                    if (qa.side === "new") { element.contentEditable = "true"; }
                }
                if (row.dim) { element.className = "ir-qa-dim"; }
                box.append(element);
            }
            target.prepend(box);
            return qa;
        }
        function irQAFields(qa) { return Array.from(qa.box.children).filter((e) => e.hasAttribute("data-field")); }
        function irCollectQA(qa) {
            const fields = {};
            for (const e of irQAFields(qa)) { fields[e.dataset.field] = e.innerHTML; }
            return fields;
        }
        // The paragraph's HTML, as the new note's Text.
        function irParagraphText() {
            const copy = IR.target.cloneNode(true);
            for (const box of copy.querySelectorAll(".ir-qa")) { box.remove(); }
            return copy.innerHTML;
        }
        // The fields as they are saved (core.quiz_fields): made safe, with the page's colours
        // taken out; Choices one line per choice; Items one cloze per item, numbered from the last,
        // and one empty item if there are none (a cloze note needs a cloze for a card).
        function irQuizFields(kind, fields) {
            const values = {};
            for (const [name, html] of Object.entries(fields)) {
                const box = document.createElement("div");
                box.append(irParseSafe(html));
                irCleanStyles(box);
                values[name] = box.innerHTML.trim();
            }
            if ("Choices" in values) { values.Choices = irChoiceLines(values.Choices).join("<br>"); }
            if ("Items" in values) {
                const lines = irChoiceLines(values.Items);
                if (!lines.length) { lines.push(""); }
                values.Items = lines.map((line, i) => `{{c${lines.length - i}::${line}}}`).join("<br>");
            }
            return values;
        }
        // Create ▸ Basic, True or False, Multiple Choice, Enumeration: the new card's back, with
        // empty fields, the first one focused. Each change goes to the app as a draft, which it
        // makes into the note when the card is left. Once made, the note isn't changed here.
        function irOpenCreate(target, kind) {
            const qa = IR.quiz = irOpenQA(target, kind, "new", {});
            qa.box.addEventListener("input", () => {
                irPost({ cmd: "draft", kind, values: irQuizFields(kind, irCollectQA(qa)), text: irParagraphText() });
            });
            irQAFields(qa)[0].focus();
            irState();
            irPushFont();
        }

        // ---- Make Missing Paragraph Cards

        // The document's paragraphs that would be cards, as import makes them (irPrepare): each
        // <div data-ir> with content, its ID and HTML, in the document's order.
        function irParagraphs(html) {
            return Array.from(irFromHTML(html).querySelectorAll("[data-ir]"))
                .filter((e) => !e.parentElement.closest("[data-ir]") && irHasContent(e))
                .map((e) => ({ id: e.dataset.ir, html: e.innerHTML }));
        }

        // ---- Cleanup after rating

        // After a card is rated, before the next one is shown, its document loses (core.remove_empty):
        // paragraphs with no content; the notes of paragraphs that aren't alive (a paragraph is alive
        // if it has content in the document and a paragraph note); cloze notes without cloze 1; and
        // cloze marks without a cloze note, keeping their text. `notes` are the document's notes
        // (IRStore.tidyNotes). Returns what to remove and the document's new text, if it changed.
        function irTidy(html, notes) {
            const template = document.createElement("template");
            template.innerHTML = html;
            const root = template.content;
            const empty = Array.from(root.querySelectorAll("[data-ir]")).filter((e) => !irHasContent(e));
            const paras = empty.map((e) => e.dataset.ir);
            empty.forEach((e) => e.remove());
            const paragraphNotes = new Set(notes.filter((n) => n.kind === "IR2 Paragraph").map((n) => n.anchor));
            const live = new Set(Array.from(root.querySelectorAll("[data-ir]"), (e) => e.dataset.ir).filter((id) => paragraphNotes.has(id)));
            const remove = notes.filter((n) => !live.has(irParaOf(n.anchor)) || (n.kind === "IR2 Cloze" && !n.hasCloze));
            const removed = new Set(remove.map((n) => n.id));
            const kept = new Set(notes.filter((n) => n.kind === "IR2 Cloze" && !removed.has(n.id)).map((n) => n.anchor));
            const orphans = Array.from(root.querySelectorAll("[data-cloze]")).filter((s) => !kept.has(s.dataset.cloze));
            const touched = new Set(orphans.map((s) => s.closest("[data-ir]")).filter(Boolean).map((e) => e.dataset.ir));
            orphans.forEach(irUnwrap);
            const changed = empty.length > 0 || orphans.length > 0;
            const result = { remove: remove.map((n) => n.id), paras: paras.sort((a, b) => a.localeCompare(b, undefined, { numeric: true })),
                marks: orphans.length, html: changed ? template.innerHTML : null };
            Object.assign(result, irTexts(root, Array.from(touched)));
            return JSON.stringify(result);
        }
        """#
}
