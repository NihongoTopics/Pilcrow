import Foundation

extension URL {
    /// The address that text a person typed or a page wrote stands for, read as
    /// a browser reads it (the URL Standard; WebKit, and the add-on's ascii_url):
    /// characters an address can't hold are escaped as UTF-8, and escapes
    /// already in it stay as they are. Relative text is resolved against `base`.
    ///
    /// URL(string:) alone escapes the % of an existing escape again once anything
    /// else in the text needs escaping: Safari's address for a page whose title
    /// has Japanese and a 。 holds both, and %E3 would become %25E3. So everything
    /// after the host is escaped here first, and the host is left to URL, which
    /// turns a name like 日本語.jp into Punycode.
    public init?(address text: String, relativeTo base: URL? = nil) {
        let host = text.firstMatch(of: /^(?:[a-zA-Z][a-zA-Z0-9+.-]*:)?\/\/[^\/?#]*/)?.0 ?? ""
        guard let rest = text.dropFirst(host.count).addingPercentEncoding(withAllowedCharacters: Self.addressCharacters)
        else { return nil }
        self.init(string: host + rest, relativeTo: base)
    }

    /// What an address holds as it is: printable ASCII, but for the space and
    /// the characters RFC 3986 leaves out. % stays, for the escapes.
    private static let addressCharacters = CharacterSet(charactersIn: "!"..."~").subtracting(.init(charactersIn: "\"<>[\\]^`{|}"))
}
