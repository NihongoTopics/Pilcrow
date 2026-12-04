import AnkiCore
import ImageIO
import SwiftUI
import Synchronization
import UniformTypeIdentifiers
import WebKit
import os

/// The pages' own failures (a card page that didn't load, a script that failed), in the
/// system's log, which Console shows: there is nothing in them for the person to do.
let pageLog = Logger(subsystem: "local.ankimac.ir", category: "pages")

/// Shows a card page (CardPage) in WebKit's SwiftUI web view.
struct CardWebView: View {
    let page: CardPage
    let display: CardDisplay?
    /// Whether the page takes the keyboard focus when a card is shown, so the
    /// caret can go into the paragraph (the study window, not the browser).
    var takesFocus = false

    @FocusState private var focused: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        WebView(page.webPage)
            .webViewMagnificationGestures(.enabled)
            .focused($focused)
            .onAppear(perform: show)
            .onChange(of: display, show)
    }

    private func show() {
        page.openURL = openURL
        page.show(display)
        if takesFocus { focused = true }
    }
}

/// One long-lived page (IRPage.page) that each card is drawn in (irShow), owned
/// by what shows the cards: the study window's ReviewModel, or the browser's preview.
@MainActor
final class CardPage {
    let webPage: WebPage
    /// Messages from the page's script.
    var onCommand: (String) -> Void = { _ in }
    var openURL: OpenURLAction?
    private(set) var loaded = false
    private var shownID: Int?
    private var pending: CardDisplay?
    private let messages = Messages()

    init() {
        var configuration = WebPage.Configuration()
        configuration.urlSchemeHandlers[MediaSchemeHandler.urlScheme] = MediaSchemeHandler(folder: CollectionModel.mediaFolder)
        configuration.userContentController.add(messages, name: "ir")
        let decider = Navigation()
        webPage = WebPage(configuration: configuration, navigationDecider: decider)
        decider.card = self
        messages.card = self
        Task {
            do {
                for try await _ in webPage.load(html: IRPage.page, baseURL: MediaSchemeHandler.baseURL) {}
            } catch {
                pageLog.error("The card page didn’t load: \(error.localizedDescription, privacy: .public)")
            }
            loaded = true
            flush()
        }
    }

    func show(_ display: CardDisplay?) {
        guard let display, display.id != shownID else { return }
        shownID = display.id
        pending = display
        flush()
    }

    private func flush() {
        guard loaded, let display = pending else { return }
        pending = nil
        let folder = CollectionModel.mediaFolder
        Task {
            // The images' sizes go with the document, so the page is laid out once (irImageSizes).
            let sizes = await inBackground { ImageSizes.shared.sizes(in: display.html ?? "", folder: folder) }
            // A later card came while they were read.
            guard display.id == shownID else { return }
            do {
                try await webPage.callJavaScript(
                    "irShow(html, JSON.parse(card), sizes);",
                    arguments: ["html": display.html.map { $0 as Any } ?? NSNull(), "card": display.card, "sizes": sizes])
            } catch {
                pageLog.error("A card wasn’t shown: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Runs a script in the page, for IR2's commands.
    func run(_ script: String) {
        Task {
            do {
                try await webPage.callJavaScript(script)
            } catch {
                pageLog.error("A script in the card page failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Runs `body` as the body of an async function in the page, with
    /// `arguments` as its variables, and returns its result.
    func call(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await webPage.callJavaScript(body, arguments: arguments)
    }

    private func open(_ url: URL) {
        switch url.scheme?.lowercased() {
        case MediaSchemeHandler.scheme:
            if let file = MediaSchemeHandler.file(for: url, in: CollectionModel.mediaFolder) { openURL?(file) }
        case "http", "https", "mailto":
            openURL?(url)
        default:
            break
        }
    }

    /// The page's messages; it holds the page weakly, as the page's user content controller keeps it.
    private final class Messages: NSObject, WKScriptMessageHandler {
        weak var card: CardPage?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let command = message.body as? String else { return }
            MainActor.assumeIsolated { card?.onCommand(command) }
        }
    }

    /// The page itself loads once. After that, anything that would navigate
    /// the page away (links, links to a new window, scripts setting location)
    /// opens elsewhere instead: web pages in the browser, media files such as
    /// PDFs in their usual app. Frames inside the card load normally. A link
    /// to a place in the card's document doesn't come here: the page's script
    /// follows it (IRPage.script, Links within the document).
    private final class Navigation: WebPage.NavigationDeciding {
        weak var card: CardPage?

        func decidePolicy(
            for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences
        ) async -> WKNavigationActionPolicy {
            let isMainFrame = action.target?.isMainFrame ?? true
            guard let card, card.loaded, isMainFrame, let url = action.request.url else { return .allow }
            card.open(url)
            return .cancel
        }
    }
}

/// Serves files from the collection's media folder at ankimedia://media/,
/// which is also the page's base URL, so `<img src="foo.jpg">` just works.
struct MediaSchemeHandler: URLSchemeHandler {
    static let scheme = "ankimedia"
    @MainActor static var urlScheme: URLScheme { URLScheme(scheme)! }
    static let baseURL = URL(string: "\(scheme)://media/")!

    let folder: URL

    func reply(for request: URLRequest) -> AsyncThrowingStream<URLSchemeTaskResult, any Error> {
        AsyncThrowingStream { continuation in
            guard let url = request.url, let file = Self.file(for: url, in: folder), let data = try? Data(contentsOf: file)
            else {
                continuation.finish(throwing: URLError(.fileDoesNotExist))
                return
            }
            var mimeType = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            // IR2 writes its documents as UTF-8 without saying so in the file;
            // WebKit would take them for Latin-1.
            if mimeType == "text/html" { mimeType += "; charset=utf-8" }
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": mimeType, "Content-Length": String(data.count)])!
            continuation.yield(.response(response))
            continuation.yield(.data(data))
            continuation.finish()
        }
    }

    /// The media file a URL points at, if it is inside the media folder.
    static func file(for url: URL, in folder: URL) -> URL? {
        let relative = url.path(percentEncoded: false).trimmingPrefix("/")
        guard !relative.isEmpty else { return nil }
        let root = folder.standardizedFileURL
        let file = root.appending(path: String(relative)).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/") else { return nil }
        return file
    }
}

/// The pixel sizes of a document's images that are files in the media folder,
/// by their path in it, as the page shows them (irImageSizes): read from the
/// files' headers with ImageIO, and kept, since a media file's name stands for
/// its content. Images elsewhere, and files that can't be read, have none.
final class ImageSizes: Sendable {
    static let shared = ImageSizes()
    private let known = Mutex<[String: [Int]?]>([:])

    func sizes(in html: String, folder: URL) -> [String: [Int]] {
        var sizes: [String: [Int]] = [:]
        for match in html.matches(of: /<img\b[^>]*?\ssrc\s*=\s*["']([^"']*)["']/.ignoresCase()) {
            let src = String(match.output.1).replacing("&amp;", with: "&")
            guard let url = URL(string: src, relativeTo: MediaSchemeHandler.baseURL),
                url.scheme?.lowercased() == MediaSchemeHandler.scheme,
                let file = MediaSchemeHandler.file(for: url, in: folder)
            else { continue }
            let path = String(url.absoluteURL.path(percentEncoded: false).trimmingPrefix("/"))
            if let size = known.withLock({ $0[path] }) {
                sizes[path] = size
                continue
            }
            let size = Self.size(of: file)
            known.withLock { $0[path] = size }
            sizes[path] = size
        }
        return sizes
    }

    static func size(of file: URL) -> [Int]? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap(size)
    }

    static func size(of data: Data) -> [Int]? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(size)
    }

    /// Width and height as the image is drawn, turned as its orientation says.
    private static func size(of source: CGImageSource) -> [Int]? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? [height, width] : [width, height]
    }
}
