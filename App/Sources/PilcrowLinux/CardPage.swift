import AnkiCore
import CGtk
import Foundation

/// The card pages' failures (a page that didn't load, a script that failed), on standard error:
/// there is nothing in them for the person to do. (The Mac app logs them to the system log.)
enum PageLog {
    static func error(_ message: String) {
        FileHandle.standardError.write(Data("Pilcrow: \(message)\n".utf8))
    }
}

/// One long-lived page (IRPage.page) that each card is drawn in (irShow), owned by what shows the
/// cards: the study window's ReviewModel, or the browser's preview. As the Mac's CardPage, on a
/// WebKitGTK view.
@MainActor
final class CardPage {
    let web = WebView()
    var widget: UnsafeMutablePointer<GtkWidget> { web.widget }
    /// Messages from the page's script.
    var onCommand: (String) -> Void = { _ in }
    var openURL: OpenURLAction? = OpenURLAction()
    private(set) var loaded = false
    private var shownID: Int?
    private var pending: CardDisplay?

    init() {
        web.addMessageHandler("ir") { [weak self] in self?.onCommand($0) }
        // The page itself loads once. After that, anything that would navigate the page away opens
        // elsewhere instead: web pages in the browser, media files such as PDFs in their usual app.
        web.decideNavigation = { [weak self] url, _ in
            guard let self, self.loaded else { return true }
            // Frames inside the card (about:blank, srcdoc) load normally.
            if url.scheme == "about" || url.scheme == "data" { return true }
            self.open(url)
            return false
        }
        web.load(html: IRPage.page, baseURL: MediaFiles.baseURL)
        Task {
            do {
                try await web.waitForLoad()
            } catch {
                PageLog.error("The card page didn’t load: \(error.localizedDescription)")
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

    /// Shows the next card again even if it is the one shown (after the page was cleared).
    func forget() { shownID = nil }

    private func flush() {
        guard loaded, let display = pending else { return }
        pending = nil
        let folder = CollectionModel.media.url
        Task {
            let sizes = await inBackground { ImageSizes.shared.sizes(in: display.html ?? "", folder: folder) }
            guard display.id == shownID else { return }
            do {
                _ = try await web.call(
                    "irShow(html, JSON.parse(card), sizes);",
                    ["html": display.html.map { $0 as Any } ?? NSNull(), "card": display.card, "sizes": sizes])
            } catch {
                PageLog.error("A card wasn’t shown: \(error.localizedDescription)")
            }
        }
    }

    /// Runs a script in the page, for IR2's commands.
    func run(_ script: String) {
        Task {
            do {
                _ = try await web.call(script)
            } catch {
                PageLog.error("A script in the card page failed: \(error.localizedDescription)")
            }
        }
    }

    func call(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await web.call(body, arguments)
    }

    private func open(_ url: URL) {
        switch url.scheme?.lowercased() {
        case MediaFiles.scheme:
            if let file = MediaFiles.file(for: url, in: CollectionModel.media.url) { openURL?(file) }
        case "http", "https", "mailto":
            openURL?(url)
        default:
            break
        }
    }
}
