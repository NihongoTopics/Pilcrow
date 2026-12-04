import Foundation

/// A file Get Info adds to a document, kept beside its other files
/// (IRStore.url(of:_:)): its PDF, and its citation, a BibTeX file with the
/// document's reference. The raw value is the file's extension.
public enum IRAttachment: String, CaseIterable, Sendable {
    case pdf
    case citation = "bib"
}

extension IRStore {
    /// The file of the names Settings ▸ Citations gave entry types.
    static let citationTypeNamesFile = "_ir2_citation_types.json"

    /// The names Settings ▸ Citations gave entry types in place of Pilcrow's
    /// own, by entry type: the collection's, kept beside the documents, as
    /// Anki keeps its scheduling and editing preferences in the collection,
    /// so they go where the documents go (Copy PBIR Decks, Anki's media sync)
    /// and every Mac fills in the same Type. Empty while none is changed.
    public static func citationTypeNames(in mediaFolder: URL) -> [String: String] {
        (try? mediaJSON(citationTypeNamesFile, in: mediaFolder)) ?? [:]
    }

    /// Writes the names, an empty file when none is changed, so a copy takes
    /// "none changed" to the other app too.
    public static func setCitationTypeNames(_ names: [String: String], in mediaFolder: URL) throws {
        try writeMediaJSON(citationTypeNamesFile, names, in: mediaFolder)
    }
}

/// The reference in a citation file, as Get Info reads it to fill in a
/// document's info: one BibTeX entry, its entry type and citation key, and
/// the title, authors and date it gives, as text, LaTeX's accents and
/// symbols turned into the characters they stand for. The file itself is
/// kept as it is; the rest of what it says is for citing the document.
public struct IRCitation: Equatable, Sendable {
    /// The entry type, in lowercase: "article", "book", "inproceedings".
    public var entryType: String
    /// The name LaTeX cites it by: "nespor2007prosodic".
    public var key: String
    public var title: String?
    /// Each author's name as it is said, the given names first: "Marina Nespor".
    public var authors: [String]
    /// A day, "2007-05-12", or a year, "2007", as Get Info keeps a date.
    public var date: String?

    /// Why a file can't be read as one reference.
    public enum ReadError: Error, Equatable {
        /// It has no BibTeX entry.
        case noEntry
        /// It has more than one; the number.
        case severalEntries(Int)
    }

    public init(entryType: String, key: String, title: String?, authors: [String], date: String?) {
        (self.entryType, self.key, self.title, self.authors, self.date) = (entryType, key, title, authors, date)
    }

    /// Reads the one entry `text` has; @string definitions are used, and
    /// @comment and @preamble passed over.
    public init(bibtex text: String) throws {
        var scanner = BibTeXScanner(text)
        let entries = scanner.entries()
        guard let entry = entries.first else { throw ReadError.noEntry }
        guard entries.count == 1 else { throw ReadError.severalEntries(entries.count) }
        entryType = entry.type
        key = entry.key
        let field = { (name: String) in entry.fields[name].map(Self.text).flatMap { $0.isEmpty ? nil : $0 } }
        title = field("title").map { title in field("subtitle").map { "\(title): \($0)" } ?? title }
        authors = (entry.fields["author"] ?? entry.fields["editor"]).map(Self.names) ?? []
        date = Self.date(field("date"), year: field("year"), month: entry.fields["month"], day: field("day"))
    }

    /// Reads the one entry of a file (text(of:)).
    public init(contentsOf file: URL) throws {
        try self.init(bibtex: try Self.text(of: file))
    }

    /// A citation file's text: UTF-8, or else Latin-1, as older BibTeX files have it.
    public static func text(of file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    // MARK: Names

    /// The names in an author field, which "and" parts: "Last, First" said
    /// as "First Last", "Last, Jr., First" as "First Last Jr.", a name in
    /// braces kept whole ("{World Health Organization}"); "others" (et al.) left out.
    static func names(_ field: String) -> [String] {
        split(field, onWord: "and").compactMap { name in
            let parts = split(name, on: ",").map { text($0) }
            let said: String
            switch parts.count {
            case 0: return nil
            case 1: said = parts[0]
            case 2: said = "\(parts[1]) \(parts[0])"
            default: said = "\(parts[2...].joined(separator: " ")) \(parts[0]) \(parts[1])"
            }
            let name = said.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return name.isEmpty || name.lowercased() == "others" ? nil : name
        }
    }

    /// `text` parted where `separator` stands outside braces.
    private static func split(_ text: String, on separator: Character) -> [String] {
        var parts: [String] = [], part = "", depth = 0
        for character in text {
            if character == "{" { depth += 1 } else if character == "}" { depth -= 1 }
            if character == separator && depth == 0 {
                parts.append(part)
                part = ""
            } else {
                part.append(character)
            }
        }
        return (parts + [part]).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// `text` parted where `word` stands alone, in any case, outside braces.
    private static func split(_ text: String, onWord word: String) -> [String] {
        var parts: [String] = [], part = "", depth = 0
        let characters = Array(text), length = word.count
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "{" { depth += 1 } else if character == "}" { depth -= 1 }
            if depth == 0, character.isWhitespace, index + length + 1 < characters.count,
                String(characters[(index + 1)...(index + length)]).lowercased() == word,
                characters[index + length + 1].isWhitespace
            {
                parts.append(part)
                part = ""
                index += length + 1
                continue
            }
            part.append(character)
            index += 1
        }
        return (parts + [part]).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // MARK: Dates

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// BibLaTeX's date, "2007-05-12", or else the year, month and day
    /// fields: the day if there is one, or else the year; the first of a range.
    static func date(_ date: String?, year: String?, month: String?, day: String?) -> String? {
        if let date, let match = date.prefixMatch(of: /(\d{4})(?:-(\d{2})-(\d{2}))?/) {
            let whole = String(match.0)
            return IRDocumentInfo.isDate(whole) ? whole : String(match.1)
        }
        guard let year = year?.firstMatch(of: /\d{4}/).map({ String($0.0) }) else { return nil }
        let monthNumber = month.flatMap { month -> Int? in
            let name = text(month).lowercased()
            return Int(name) ?? months.firstIndex(where: name.hasPrefix).map { $0 + 1 }
        }
        if let monthNumber, let dayNumber = day.flatMap({ Int($0) }) {
            let whole = String(format: "%@-%02d-%02d", year, monthNumber, dayNumber)
            if IRDocumentInfo.isDate(whole) { return whole }
        }
        return year
    }

    // MARK: LaTeX

    /// The characters an accent command puts over or under a letter, as Unicode's combining marks.
    private static let accents: [Character: Character] = [
        "'": "\u{301}", "`": "\u{300}", "^": "\u{302}", "\"": "\u{308}", "~": "\u{303}", "=": "\u{304}",
        ".": "\u{307}", "u": "\u{306}", "v": "\u{30C}", "H": "\u{30B}", "c": "\u{327}", "k": "\u{328}",
        "r": "\u{30A}", "d": "\u{323}", "b": "\u{331}",
    ]

    /// The letters and symbols LaTeX writes as commands.
    private static let symbols: [String: String] = [
        "ss": "ß", "o": "ø", "O": "Ø", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ", "aa": "å", "AA": "Å",
        "l": "ł", "L": "Ł", "i": "ı", "j": "ȷ", "dh": "ð", "DH": "Ð", "th": "þ", "TH": "Þ", "ng": "ŋ", "NG": "Ŋ",
        "textendash": "–", "textemdash": "—", "textquoteleft": "‘", "textquoteright": "’",
        "textquotedblleft": "“", "textquotedblright": "”", "dots": "…", "ldots": "…", "textellipsis": "…",
        "S": "§", "P": "¶", "copyright": "©", "pounds": "£", "euro": "€",
    ]

    /// A field's value as text: commands that only style their argument
    /// (\emph{…}) leave the argument, accents and symbols become characters,
    /// braces go, and dashes, quotes, ties and spaces read as typeset.
    static func text(_ value: String) -> String {
        var out = "", index = value.startIndex
        func next() -> Character? { index < value.endIndex ? value[index] : nil }
        while let character = next() {
            index = value.index(after: index)
            switch character {
            case "{", "}": continue
            case "~": out.append(" ")
            case "\\":
                guard let first = next() else { break }
                if let mark = accents[first], !(first.isLetter && value[value.index(after: index)...].first?.isLetter == true) {
                    index = value.index(after: index)
                    // The letter: "\'e", "\'{e}", "\' e", "\'{\i}".
                    while next() == " " || next() == "{" { index = value.index(after: index) }
                    var base = ""
                    if next() == "\\" {
                        index = value.index(after: index)
                        let name = String(value[index...].prefix { $0.isLetter })
                        index = value.index(index, offsetBy: name.count)
                        base = name == "i" ? "i" : name == "j" ? "j" : symbols[name] ?? name
                    } else if let letter = next() {
                        index = value.index(after: index)
                        base = String(letter)
                    }
                    out += (base + String(mark)).precomposedStringWithCanonicalMapping
                } else if first.isLetter {
                    let name = String(value[index...].prefix { $0.isLetter })
                    index = value.index(index, offsetBy: name.count)
                    if let symbol = symbols[name] { out += symbol }
                    // A command's own space ends it: "\ss{}" and "\ss " are "ß".
                    if next() == " " { index = value.index(after: index) }
                } else {
                    // "\&", "\%", "\$", "\_", "\#", "\{", "\}", "\ " stand for themselves.
                    index = value.index(after: index)
                    out.append(first == " " ? " " : first)
                }
            default: out.append(character)
            }
        }
        out = out.replacing("---", with: "—").replacing("--", with: "–")
            .replacing("``", with: "“").replacing("''", with: "”")
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Reads BibTeX's entries: `@type{key, name = value, …}`, or in
/// parentheses; values in braces, in quotes or bare (a number, or a name
/// @string defines), joined by "#".
private struct BibTeXScanner {
    struct Entry {
        let type: String
        let key: String
        let fields: [String: String]
    }

    private let characters: [Character]
    private var index = 0
    private var strings: [String: String] = [:]

    init(_ text: String) { characters = Array(text) }

    mutating func entries() -> [Entry] {
        var entries: [Entry] = []
        while let at = characters[index...].firstIndex(of: "@") {
            index = at + 1
            let type = identifier().lowercased()
            skipSpace()
            guard let open = peek(), open == "{" || open == "(" else { continue }
            index += 1
            let close: Character = open == "{" ? "}" : ")"
            switch type {
            case "comment", "preamble":
                skipBalanced(until: close)
            case "string":
                for (name, value) in fields(until: close) { strings[name] = value }
            default:
                skipSpace()
                let key = String(characters[index...].prefix { $0 != "," && $0 != close && !$0.isNewline })
                    .trimmingCharacters(in: .whitespaces)
                index += key.count
                while index < characters.count, characters[index] != "," && characters[index] != close { index += 1 }
                if peek() == "," { index += 1 }
                guard !type.isEmpty else { continue }
                entries.append(Entry(type: type, key: key, fields: fields(until: close)))
            }
        }
        return entries
    }

    private func peek() -> Character? { index < characters.count ? characters[index] : nil }

    private mutating func skipSpace() {
        while let character = peek(), character.isWhitespace { index += 1 }
    }

    private mutating func identifier() -> String {
        let name = String(characters[index...].prefix { $0.isLetter || $0.isNumber || "_-:.+/".contains($0) })
        index += name.count
        return name
    }

    /// Passes over what is left of an entry, braces and all.
    private mutating func skipBalanced(until close: Character) {
        var depth = 0
        while let character = peek() {
            index += 1
            if character == "{" { depth += 1 } else if character == "}" && depth > 0 { depth -= 1 }
            else if character == close && depth == 0 { return }
        }
    }

    /// `name = value` pairs up to the entry's end; names in lowercase.
    private mutating func fields(until close: Character) -> [String: String] {
        var fields: [String: String] = [:]
        while true {
            skipSpace()
            guard let character = peek() else { return fields }
            if character == close { index += 1; return fields }
            if character == "," { index += 1; continue }
            let name = identifier().lowercased()
            skipSpace()
            guard !name.isEmpty, peek() == "=" else { skipBalanced(until: close); return fields }
            index += 1
            fields[name] = value(until: close)
        }
    }

    /// A value, its parts joined by "#".
    private mutating func value(until close: Character) -> String {
        var result = ""
        while true {
            skipSpace()
            guard let character = peek() else { return result }
            if character == "{" {
                index += 1
                result += delimited { depth, character in depth == 0 && character == "}" }
            } else if character == "\"" {
                index += 1
                result += delimited { depth, character in depth == 0 && character == "\"" }
            } else {
                let word = identifier()
                if word.isEmpty { return result }
                result += word.allSatisfy(\.isNumber) ? word : strings[word.lowercased()] ?? word
            }
            skipSpace()
            guard peek() == "#" else { return result }
            index += 1
        }
    }

    /// The text up to the character that `ends` it, outside nested braces.
    private mutating func delimited(_ ends: (Int, Character) -> Bool) -> String {
        var text = "", depth = 0
        while let character = peek() {
            index += 1
            if ends(depth, character) { return text }
            if character == "{" { depth += 1 } else if character == "}" { depth -= 1 }
            text.append(character)
        }
        return text
    }
}
