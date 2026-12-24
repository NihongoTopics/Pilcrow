import Foundation

/// Text from a file's or web page's bytes, as the add-on's decode_text reads
/// it: the byte order mark; else the encodings named for it (labels) and
/// UTF-8, the first that reads; else a guess from the content; else
/// Windows-1252. Labels mean what they mean to browsers (encoding(_:)).
enum TextDecoding {
    static func decode(_ data: Data, labels: [String?]) -> String {
        let marks: [([UInt8], String.Encoding)] = [([0xEF, 0xBB, 0xBF], .utf8), ([0xFE, 0xFF], .utf16BigEndian),
                                                   ([0xFF, 0xFE], .utf16LittleEndian)]
        for (bom, encoding) in marks where data.starts(with: bom) {
            if let text = String(data: data.dropFirst(bom.count), encoding: encoding) { return text }
        }
        var candidates = labels.compactMap { $0.flatMap(encoding) } + [.utf8]
        candidates = candidates.enumerated().filter { !candidates[..<$0.offset].contains($0.element) }.map(\.element)
        for encoding in candidates {
            if let text = String(data: data, encoding: encoding) { return text }
        }
        var guessed: NSString?
        var lossy = ObjCBool(false)
        let found = NSString.stringEncoding(
            for: data, encodingOptions: [.allowLossyKey: false], convertedString: &guessed, usedLossyConversion: &lossy)
        if found != 0, let guessed { return guessed as String }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// An encoding by its label, with the meaning the WHATWG Encoding Standard
    /// gives it (the add-on's _WHATWG_LABELS): Shift_JIS is Windows' (with ①
    /// and the like), ISO-8859-1 and ASCII are Windows-1252, and so on.
    /// Other labels are looked up as IANA names.
    private static func encoding(_ label: String) -> String.Encoding? {
        let key = label.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "'\""))).lowercased()
        if let encoding = browserEncodings[key] { return encoding }
        let iana = CFStringConvertIANACharSetNameToEncoding(key as CFString)
        guard iana != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(iana))
    }

    private static let browserEncodings: [String: String.Encoding] = {
        func cf(_ encoding: CFStringEncodings) -> String.Encoding {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
        }
        let table: [(String.Encoding, [String])] = [
            (.utf8, ["unicode-1-1-utf-8", "unicode11utf8", "unicode20utf8", "utf-8", "utf8", "x-unicode20utf8"]),
            (cf(.dosJapanese), ["csshiftjis", "ms932", "ms_kanji", "shift-jis", "shift_jis", "sjis", "windows-31j",
                                "x-sjis"]),
            (cf(.EUC_JP), ["cseucpkdfmtjapanese", "euc-jp", "x-euc-jp"]),
            (cf(.ISO_2022_JP), ["csiso2022jp", "iso-2022-jp"]),
            (.windowsCP1252, ["ansi_x3.4-1968", "ascii", "cp1252", "cp819", "csisolatin1", "ibm819", "iso-8859-1",
                              "iso-ir-100", "iso8859-1", "iso88591", "iso_8859-1", "iso_8859-1:1987", "l1", "latin1",
                              "us-ascii", "windows-1252", "x-cp1252"]),
            (cf(.GB_18030_2000), ["chinese", "csgb2312", "csiso58gb231280", "gb2312", "gb_2312", "gb_2312-80", "gbk",
                                  "iso-ir-58", "x-gbk", "gb18030"]),
            (cf(.dosKorean), ["cseuckr", "csksc56011987", "euc-kr", "iso-ir-149", "korean", "ks_c_5601-1987",
                              "ks_c_5601-1989", "ksc5601", "ksc_5601", "windows-949"]),
            (cf(.big5_HKSCS_1999), ["big5", "big5-hkscs", "cn-big5", "csbig5", "x-x-big5"]),
        ]
        return Dictionary(table.flatMap { encoding, labels in labels.map { ($0, encoding) } }) { first, _ in first }
    }()
}
