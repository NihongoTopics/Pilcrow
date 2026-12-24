import Foundation
import WinSDK

/// Pilcrow/TextDecoding.swift with Windows' code pages.
enum TextDecoding {
    static func decode(_ data: Data, labels: [String?]) -> String {
        let marks: [([UInt8], String.Encoding)] = [([0xEF, 0xBB, 0xBF], .utf8),
            ([0xFE, 0xFF], .utf16BigEndian), ([0xFF, 0xFE], .utf16LittleEndian)]
        for (prefix, encoding) in marks where data.starts(with: prefix) {
            if let text = String(data: data.dropFirst(prefix.count), encoding: encoding) { return text }
        }
        var tried: Set<UInt32> = []
        for codePage in labels.compactMap({ $0.flatMap(Self.page) }) + [65001, 51932, 932, 1252] {
            if tried.insert(codePage).inserted, let text = convert(data, from: codePage) { return text }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static let pages: [String: UInt32] = {
        let aliases: [(UInt32, [String])] = [
            (65001, ["unicode-1-1-utf-8", "unicode11utf8", "unicode20utf8", "utf-8", "utf8", "x-unicode20utf8"]),
            (932, ["csshiftjis", "ms932", "ms_kanji", "shift-jis", "shift_jis", "sjis", "windows-31j", "x-sjis"]),
            (51932, ["cseucpkdfmtjapanese", "euc-jp", "x-euc-jp"]),
            (50220, ["csiso2022jp", "iso-2022-jp"]),
            (1252, ["ansi_x3.4-1968", "ascii", "cp1252", "cp819", "csisolatin1", "ibm819", "iso-8859-1",
                    "iso-ir-100", "iso8859-1", "iso88591", "iso_8859-1", "iso_8859-1:1987", "l1", "latin1", "us-ascii", "x-cp1252"]),
            (54936, ["gb18030"]),
            (936, ["chinese", "csgb2312", "csiso58gb231280", "gb2312", "gb_2312", "gb_2312-80", "gbk", "iso-ir-58", "x-gbk"]),
            (949, ["cseuckr", "csksc56011987", "euc-kr", "iso-ir-149", "korean", "ks_c_5601-1987", "ksc5601", "ksc_5601"]),
            (950, ["big5", "big5-hkscs", "cn-big5", "csbig5", "x-x-big5"]),
        ]
        return Dictionary(uniqueKeysWithValues: aliases.flatMap { codePage, names in names.map { ($0, codePage) } })
    }()

    private static func page(_ label: String) -> UInt32? {
        let name = label.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "'\""))).lowercased()
        if let page = pages[name] { return page }
        if name.hasPrefix("windows-") { return UInt32(name.dropFirst(8)) }
        if name.hasPrefix("iso-8859-"), let suffix = UInt32(name.dropFirst(9)), (2...9).contains(suffix) { return 28590 + suffix }
        return nil
    }

    private static func convert(_ data: Data, from codePage: UInt32) -> String? {
        guard let count = Int32(exactly: data.count) else { return nil }
        if count == 0 { return "" }
        let flags: DWORD = codePage == 50220 ? 0 : DWORD(MB_ERR_INVALID_CHARS)
        return data.withUnsafeBytes { bytes in
            let source = bytes.baseAddress?.assumingMemoryBound(to: CChar.self)
            let length = MultiByteToWideChar(codePage, flags, source, count, nil, 0)
            guard length > 0 else { return nil }
            var decoded = [WCHAR](repeating: 0, count: Int(length))
            guard MultiByteToWideChar(codePage, flags, source, count, &decoded, length) == length else { return nil }
            return String(decoding: decoded, as: UTF16.self)
        }
    }
}
