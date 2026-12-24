import CGtk
import Foundation

/// Decoding a file's or page's bytes on Linux, as Pilcrow/TextDecoding.swift does on the Mac (the add-on's
/// decode_text): the byte order mark; else the labels given (server's charset, the page's <meta>) and
/// UTF-8, the first that reads; else a guess; else Windows-1252. Labels mean what they mean to browsers
/// (the WHATWG Encoding Standard, as the add-on's _WHATWG_LABELS); the text is converted by GLib's
/// iconv, since Foundation on Linux lacks most of these encodings. The guess differs from the Mac's
/// (NSString's detector): EUC-JP, then Shift_JIS (Windows'), each only if every byte reads.
enum TextDecoding {
    static func decode(_ data: Data, labels: [String?]) -> String {
        let marks: [([UInt8], String)] = [([0xEF, 0xBB, 0xBF], "UTF-8"), ([0xFE, 0xFF], "UTF-16BE"), ([0xFF, 0xFE], "UTF-16LE")]
        for (bom, name) in marks where data.starts(with: bom) {
            if let text = convert(data.dropFirst(bom.count), from: name) { return text }
        }
        var names = labels.compactMap { $0.map(iconvName) } + ["UTF-8"]
        names = names.enumerated().filter { !names[..<$0.offset].contains($0.element) }.map(\.element)
        for name in names {
            if let text = convert(data, from: name) { return text }
        }
        for name in ["EUC-JP", "CP932"] {
            if let text = convert(data, from: name) { return text }
        }
        return convert(data, from: "CP1252") ?? String(decoding: data, as: UTF8.self)
    }

    /// The iconv name for an encoding label: the browsers' meaning where they give one, else the label.
    static func iconvName(_ label: String) -> String {
        let key = label.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "'\""))).lowercased()
        return browserNames[key] ?? key.uppercased()
    }

    private static let browserNames: [String: String] = {
        let table: [(String, [String])] = [
            ("UTF-8", ["unicode-1-1-utf-8", "unicode11utf8", "unicode20utf8", "utf-8", "utf8", "x-unicode20utf8"]),
            ("CP932", ["csshiftjis", "ms932", "ms_kanji", "shift-jis", "shift_jis", "sjis", "windows-31j", "x-sjis"]),
            ("EUC-JP", ["cseucpkdfmtjapanese", "euc-jp", "x-euc-jp"]),
            ("ISO-2022-JP", ["csiso2022jp", "iso-2022-jp"]),
            ("CP1252", ["ansi_x3.4-1968", "ascii", "cp1252", "cp819", "csisolatin1", "ibm819", "iso-8859-1", "iso-ir-100",
                        "iso8859-1", "iso88591", "iso_8859-1", "iso_8859-1:1987", "l1", "latin1", "us-ascii",
                        "windows-1252", "x-cp1252"]),
            ("GB18030", ["chinese", "csgb2312", "csiso58gb231280", "gb2312", "gb_2312", "gb_2312-80", "gbk", "iso-ir-58",
                         "x-gbk", "gb18030"]),
            ("CP949", ["cseuckr", "csksc56011987", "euc-kr", "iso-ir-149", "korean", "ks_c_5601-1987", "ks_c_5601-1989",
                       "ksc5601", "ksc_5601", "windows-949"]),
            ("BIG5-HKSCS", ["big5", "big5-hkscs", "cn-big5", "csbig5", "x-x-big5"]),
        ]
        return Dictionary(table.flatMap { name, labels in labels.map { ($0, name) } }) { first, _ in first }
    }()

    /// The bytes as text in the named encoding, or nil if any byte doesn't read.
    static func convert(_ data: Data, from name: String) -> String? {
        if name == "UTF-8" { return String(validating: data, as: UTF8.self) }
        if data.isEmpty { return "" }
        var written: gsize = 0
        var error: UnsafeMutablePointer<GError>?
        let converted = data.withUnsafeBytes { bytes in
            g_convert(bytes.baseAddress?.assumingMemoryBound(to: gchar.self), gssize(bytes.count), "UTF-8", name, nil, &written, &error)
        }
        if let error { g_error_free(error) }
        guard let converted else { return nil }
        defer { g_free(converted) }
        return String(validating: UnsafeRawBufferPointer(start: converted, count: Int(written)), as: UTF8.self)
    }
}
