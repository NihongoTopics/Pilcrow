import Foundation

/// "1 card", "1,067 cards": a count with its word, as the browser and the
/// study window's notes say it; "3 leeches", with the plural given, for a word that doesn't take an s.
func plural(_ count: Int, _ word: String, _ words: String? = nil) -> String {
    "\(count.formatted()) \(count == 1 ? word : words ?? word + "s")"
}

extension String {
    /// The string without white space and line breaks at its ends.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The string as a JavaScript string literal, for scripts the app writes.
    var jsonLiteral: String {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}
