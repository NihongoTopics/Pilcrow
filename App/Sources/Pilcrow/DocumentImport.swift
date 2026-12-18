import AnkiCore
import Foundation
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif
#if canImport(WebKit)
import WebKit
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking  // Linux: URLSession and URLRequest
#endif

/// Reads an article for import, as the add-on's import does (core.py and
/// ImportDialog in importer.py), from a file or a web page: the text is
/// decoded as a browser would; Markdown is read as plain text. Then the
/// add-on's import.js, which Pilcrow has too (BundledScript.importer), makes
/// it IR2's document form (irImport): an HTML page's article is taken out of
/// it by Readability, from the page as WebKit shows it once its scripts have
/// run, with its title and byline above it, and plain text is
/// split into paragraphs at blank lines. Its images, embedded or on the web,
/// are stored as files, and each gets its size as width and height (irPlaceImages).
@MainActor
enum DocumentImport {
    static let fileTypes = ["html", "htm", "xhtml"] + plainTextTypes
    /// Markdown too, imported as plain text, its marks as written.
    static let plainTextTypes = ["txt", "text", "md", "markdown"]

    /// What import writes: the document, its paragraphs and its images
    /// (IRStore.importDocument), the source URL for a web page, and a web
    /// page's byline and date as Readability gives them, for its Get Info.
    struct Prepared {
        let html: String
        let paragraphs: [(id: String, html: String)]
        let images: [(placeholder: String, data: Data, ext: String)]
        let source: String
        let info: IRDocumentInfo?
    }

    enum Failure: LocalizedError {
        case status(Int), noArticle, noParagraphs

        var errorDescription: String? {
            switch self {
            case .status(let code): "The server answered \(code) (\(HTTPURLResponse.localizedString(forStatusCode: code)))."
            case .noArticle: "No article was found in it."
            case .noParagraphs: "No paragraphs were found in it."
            }
        }
    }

    /// http or https with a host, as the add-on's _looks_like_url.
    static func isWebAddress(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !(url.host() ?? "").isEmpty
    }

    static func prepare(_ url: URL) async throws -> Prepared {
        let (text, kind) = url.isFileURL ? read(try Data(contentsOf: url), path: url.path) : try await fetch(url)
        let source: [String: Any] = [
            "source": text, "kind": kind.rawValue, "url": url.isFileURL ? "" : url.absoluteString,
        ]
        // An HTML page is read as WebKit shows it, its scripts run, in a page with no view. Readability
        // tries once the page has loaded, and every half second after, for ten seconds. When the HTML
        // the server sent has no article, the page's scripts draw it (Scrapbox's, X's), and what is
        // around it, its menus and title, may be drawn first and taken for one. So such a page must also
        // pass Firefox's test for offering its Reader View, on the text that shows; if it never does,
        // the last article found is taken.
        var isDrawn = false
        if kind == .html {
            isDrawn = try await WebPage().callJavaScript(
                BundledScript.readability + BundledScript.importer + "\nreturn !!irReadArticle(source, url).error;",
                arguments: source, contentWorld: .defaultClient) as? Bool == true
        }
        let page = isDrawn ? pageWithFrames() : WebPage()
        if kind == .html {
            for try await _ in page.load(html: text, baseURL: url.isFileURL ? URL(string: "about:blank")! : url) {}
        }
        let deadline = ContinuousClock.now + .seconds(10)
        var found: [String: Any]?
        while true {
            guard let tried = try await page.callJavaScript(
                BundledScript.readability + BundledScript.readerable + BundledScript.importer + """

                    const article = irImport(kind === 'html' ? document.documentElement.outerHTML : source, kind, url);
                    const shows = !isDrawn || isProbablyReaderable(document, (node) => node.checkVisibility());
                    return { ...article, shows };
                    """,
                arguments: source.merging(["isDrawn": isDrawn]) { $1 }, contentWorld: .defaultClient) as? [String: Any]
            else { throw CocoaError(.fileReadCorruptFile) }
            if tried["error"] == nil { found = tried }
            if tried["error"] == nil && tried["shows"] as? Bool == true || ContinuousClock.now >= deadline { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        guard let result = found else { throw Failure.noArticle }
        guard let html = result["html"] as? String, let paragraphs = result["paragraphs"] as? [[String: String]],
            let images = result["images"] as? [String]
        else { throw CocoaError(.fileReadCorruptFile) }
        guard !paragraphs.isEmpty else { throw Failure.noParagraphs }

        // The images to store, by their source: embedded ones, and those on the web, fetched now.
        // Each stored image is named by a placeholder, which IRStore.importDocument replaces with its
        // file's name, and gets its size; one that can't be fetched keeps its address.
        let fetched = await fetchImages(images.filter { !$0.hasPrefix("data:") }, referrer: url.isFileURL ? nil : url)
        var stored: [(placeholder: String, data: Data, ext: String)] = []
        var placed: [String: [String: Any]] = [:]
        for src in images {
            guard let file = fetched[src] ?? embeddedImage(src) else { continue }
            let placeholder = "__ir2_image_\(stored.count + 1)__"
            stored.append((placeholder, file.data, file.ext))
            var place: [String: Any] = ["src": placeholder]
            if let size = ImageSizes.size(of: file.data) {
                place["width"] = size[0]
                place["height"] = size[1]
            }
            placed[src] = place
        }
        let final = try await page.callJavaScript(
            BundledScript.importer + "\nreturn irPlaceImages(html, paragraphs, placed);",
            arguments: ["html": html, "paragraphs": paragraphs, "placed": placed], contentWorld: .defaultClient)
        guard let final = final as? [String: Any], let finalHTML = final["html"] as? String,
            let finalParagraphs = final["paragraphs"] as? [[String: String]]
        else { throw CocoaError(.fileReadCorruptFile) }

        let author = (result["byline"] as? String)?.trimmed
        let date = (result["date"] as? String).flatMap { IRDocumentInfo.isDate($0) ? $0 : nil }
        return Prepared(
            html: finalHTML,
            paragraphs: finalParagraphs.map { (id: $0["id"] ?? "", html: $0["html"] ?? "") },
            images: stored,
            source: url.isFileURL ? "" : url.absoluteString,
            info: author?.isEmpty == false || date != nil
                ? IRDocumentInfo(author: author?.isEmpty == false ? author : nil, date: date) : nil)
    }

    /// A page with no view, for an article its scripts draw. WebKit draws no frames for a page with no
    /// view, and what the scripts leave for the next frame would never happen: React then shows the
    /// parts of a page that come late, an X Article's text among them. A timer stands in for the frames.
    private static func pageWithFrames() -> WebPage {
        #if canImport(WebKit)
        let configuration = WebPage.Configuration()
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
                window.requestAnimationFrame = (callback) => setTimeout(() => callback(performance.now()), 16);
                window.cancelAnimationFrame = clearTimeout;
                """,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        return WebPage(configuration: configuration)
        #else
        return WebPage()
        #endif
    }

    // MARK: - Kinds of text

    enum Kind: String { case html, text }

    /// A file's or page's text and kind, as the add-on's read_article: plain
    /// text by its extension (Markdown's too), by its server's type
    /// (text/plain, which a browser shows as text), or when there is no `<`
    /// in it; HTML otherwise. Plain text isn't searched for <meta>.
    private static func read(_ data: Data, path: String, plain: Bool = false, charset: String? = nil) -> (String, Kind) {
        let plain = plain || plainTextTypes.contains((path as NSString).pathExtension.lowercased())
        let text = decode(data, isHTML: !plain, charset: charset)
        return (text, plain || !text.contains("<") ? .text : .html)
    }

    // MARK: - Web pages

    /// Reads a web page as a file is read, with the server's type and charset.
    private static func fetch(_ url: URL) async throws -> (String, Kind) {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(IRStore.webUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure.status(http.statusCode)
        }
        return read(data, path: url.path, plain: response.mimeType?.lowercased() == "text/plain", charset: response.textEncodingName)
    }

    // MARK: - Decoding

#if os(Linux)
    /// Linux: as below, with GLib's iconv for the labels' encodings (LinuxText), which Foundation on
    /// Linux mostly lacks.
    static func decode(_ data: Data, isHTML: Bool, charset: String? = nil) -> String {
        LinuxText.decode(data, labels: [charset, isHTML ? declaredCharset(data) : nil])
    }
#elseif os(Windows)
    static func decode(_ data: Data, isHTML: Bool, charset: String? = nil) -> String {
        WindowsText.decode(data, labels: [charset, isHTML ? declaredCharset(data) : nil])
    }
#else
    /// Text from a file's or page's bytes, as the add-on's decode_text: the
    /// byte order mark; else the server's charset, the page's <meta> (HTML
    /// only) and UTF-8, the first that reads; else a guess from the content;
    /// else Windows-1252. Labels mean what they mean to browsers (encoding(_:)).
    static func decode(_ data: Data, isHTML: Bool, charset: String? = nil) -> String {
        let marks: [([UInt8], String.Encoding)] = [([0xEF, 0xBB, 0xBF], .utf8), ([0xFE, 0xFF], .utf16BigEndian),
                                                   ([0xFF, 0xFE], .utf16LittleEndian)]
        for (bom, encoding) in marks where data.starts(with: bom) {
            if let text = String(data: data.dropFirst(bom.count), encoding: encoding) { return text }
        }
        var candidates = [charset.flatMap(encoding), isHTML ? declaredCharset(data).flatMap(encoding) : nil, .utf8]
            .compactMap { $0 }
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

#endif

    /// The encoding a page declares: <meta charset>, <meta http-equiv … charset=>, or an XML declaration.
    private static func declaredCharset(_ data: Data) -> String? {
        let head = String(decoding: data.prefix(65536), as: UTF8.self)
        let patterns = [/<\?xml[^>]*encoding\s*=\s*["']([^"']+)["']/.ignoresCase(),
                        /<meta[^>]*charset\s*=\s*["']?\s*([-\w.:]+)/.ignoresCase()]
        for pattern in patterns {
            if let match = head.firstMatch(of: pattern) { return String(match.1) }
        }
        return nil
    }

#if !os(Linux) && !os(Windows)
    /// An encoding by its label, with the meaning the WHATWG Encoding Standard
    /// gives it (the add-on's _WHATWG_LABELS): Shift_JIS is Windows' (with ①
    /// and the like), ISO-8859-1 and ASCII are Windows-1252, and so on.
    /// Other labels are looked up as IANA names.
    static func encoding(_ label: String) -> String.Encoding? {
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
#endif

    // MARK: - Images

    /// Images on the web, by address, fetched as the page is (fetch), with
    /// the page as the referrer, as a browser sends it: their bytes and a file
    /// extension for their type. One that doesn't come, or isn't an image, is left out.
    private nonisolated static func fetchImages(
        _ addresses: [String], referrer: URL?
    ) async -> [String: (data: Data, ext: String)] {
        await withTaskGroup(of: (String, (data: Data, ext: String)?).self) { group in
            for address in addresses {
                group.addTask {
                    guard let url = URL(address: address) else { return (address, nil) }
                    var request = URLRequest(url: url, timeoutInterval: 30)
                    request.setValue(IRStore.webUserAgent, forHTTPHeaderField: "User-Agent")
                    if let referrer { request.setValue(referrer.absoluteString, forHTTPHeaderField: "Referer") }
                    guard let (data, response) = try? await URLSession.shared.data(for: request),
                        (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                        let ext = imageFileExtension(data, mime: response.mimeType?.lowercased() ?? "")
                    else { return (address, nil) }
                    return (address, (data, ext))
                }
            }
            var fetched: [String: (data: Data, ext: String)] = [:]
            for await (address, file) in group {
                if let file { fetched[address] = file }
            }
            return fetched
        }
    }

    /// An embedded image, a base64 data: URI: its bytes and a file extension
    /// for its type (the add-on's _data_image). Nil if it isn't one, or is empty.
    private static func embeddedImage(_ src: String) -> (data: Data, ext: String)? {
        guard let match = src.wholeMatch(of: /data:([\w.+-]+\/[\w.+-]+);base64,(.*)/.dotMatchesNewlines()),
            let data = Data(base64Encoded: String(match.2).filter { !$0.isWhitespace }), !data.isEmpty
        else { return nil }
        return (data, imageExtension(String(match.1).lowercased()))
    }

    /// A file extension for fetched bytes that are an image: by the type the
    /// server gives, or else by what ImageIO finds in them. Nil if they aren't one.
    private nonisolated static func imageFileExtension(_ data: Data, mime: String) -> String? {
        guard !data.isEmpty else { return nil }
        if mime.hasPrefix("image/") { return imageExtension(mime) }
        #if os(Windows)
        return WindowsImage.fileExtension(data)
        #elseif !canImport(ImageIO)
        // Linux: gdk-pixbuf in place of ImageIO.
        return LinuxImage.fileExtension(data)
        #else
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source)
        else { return nil }
        return UTType(type as String)?.preferredFilenameExtension
        #endif
    }

    /// A file extension for an image's MIME type, as the add-on's _ext_for.
    private nonisolated static func imageExtension(_ mime: String) -> String {
        let known = ["image/png": "png", "image/jpeg": "jpg", "image/jpg": "jpg", "image/gif": "gif",
                     "image/webp": "webp", "image/svg+xml": "svg", "image/bmp": "bmp", "image/tiff": "tiff",
                     "image/avif": "avif"]
        if let ext = known[mime] { return ext }
        let sub = mime.split(separator: "/").last.map { $0.split(separator: "+").first ?? $0 } ?? ""
        let ext = sub.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return ext.isEmpty ? "bin" : ext
    }
}
