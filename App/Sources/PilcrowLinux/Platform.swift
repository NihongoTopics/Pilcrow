import AnkiCore
import CGtk
import Foundation

// What the shared logic files (Sources/Pilcrow) take from SwiftUI, WebKit, ImageIO and Apple's
// Foundation on the Mac, given here for Linux with the same names, so those files compile unchanged
// or with small #if blocks. Everything here is Linux only.

extension URL {
    /// The XDG data folder ($XDG_DATA_HOME, else ~/.local/share), where Linux keeps what macOS keeps in
    /// Application Support: Pilcrow's collection in Pilcrow/, Anki's profiles in Anki2/ (as Anki itself
    /// keeps them on Linux).
    static var applicationSupportDirectory: URL {
        if let home = ProcessInfo.processInfo.environment["XDG_DATA_HOME"], home.hasPrefix("/") {
            return URL(filePath: home, directoryHint: .isDirectory)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/share", directoryHint: .isDirectory)
    }
}

/// SwiftUI's localized label type, which the shared files use for a few labels; plain text here.
typealias LocalizedStringKey = String

extension Array {
    /// SwiftUI's move(fromOffsets:toOffset:), as List's onMove gives it.
    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.sorted().map { self[$0] }
        let before = offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) { remove(at: index) }
        insert(contentsOf: moving, at: destination - before)
    }
}

extension String.StandardComparator {
    /// Foundation's .localizedStandard (Finder's order: case-insensitive, numbers by value), which
    /// Foundation on Linux doesn't have; here a comparator of its own with localizedStandardCompare.
    static var localizedStandard: LocalizedStandardComparator { LocalizedStandardComparator() }
}

extension SortComparator where Self == LocalizedStandardComparator {
    static var localizedStandard: LocalizedStandardComparator { LocalizedStandardComparator() }
}

struct LocalizedStandardComparator: SortComparator, Hashable, Sendable {
    var order: SortOrder = .forward

    func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let result = lhs.localizedStandardCompare(rhs)
        guard order == .reverse else { return result }
        switch result {
        case .orderedAscending: return .orderedDescending
        case .orderedDescending: return .orderedAscending
        case .orderedSame: return .orderedSame
        }
    }
}

/// SwiftUI's openURL: web pages in the default browser, files in their usual app.
struct OpenURLAction {
    @MainActor func callAsFunction(_ url: URL) { Desktop.open(url) }
}

/// SwiftUI's openWindow, for File ▸ Open Document's windows (DocumentWindow).
struct OpenWindowAction {
    @MainActor func document(_ content: DocumentWindow.Content) { DocumentWindowController.show(content) }
}

/// File ▸ Export Citations…'s file (a SwiftUI FileDocument on the Mac).
struct CitationsDocument {
    let text: String
}

@MainActor
enum Desktop {
    /// Opens a URL with the desktop's default app for it (xdg-open's choice), through GTK's launcher.
    static func open(_ url: URL) {
        let launcher = gtk_uri_launcher_new(url.absoluteString)
        gtk_uri_launcher_launch(launcher, App.shared.activeWindow, nil, { source, result, _ in
            gtk_uri_launcher_launch_finish(OpaquePointer(source), result, nil)
            g_object_unref(source)
        }, nil)
    }
}

/// The pixel sizes of a document's images that are files in the media folder, by their path in it,
/// as the card page lays them out (irImageSizes), read with gdk-pixbuf in place of ImageIO and kept,
/// as the Mac's ImageSizes keeps them (a media file's name stands for its content).
final class ImageSizes: @unchecked Sendable {
    static let shared = ImageSizes()
    private let lock = NSLock()
    private var known: [String: [Int]?] = [:]

    func sizes(in html: String, folder: URL) -> [String: [Int]] {
        var sizes: [String: [Int]] = [:]
        for match in html.matches(of: /<img\b[^>]*?\ssrc\s*=\s*["']([^"']*)["']/.ignoresCase()) {
            let src = String(match.output.1).replacing("&amp;", with: "&")
            guard let url = URL(string: src, relativeTo: MediaFiles.baseURL), url.scheme?.lowercased() == MediaFiles.scheme,
                let file = MediaFiles.file(for: url, in: folder)
            else { continue }
            let path = String(url.absoluteURL.path(percentEncoded: false).trimmingPrefix("/"))
            lock.lock()
            let cached = known[path]
            lock.unlock()
            if let cached {
                if let cached { sizes[path] = cached }
                continue
            }
            let size = LinuxImage.size(of: file)
            lock.lock()
            known[path] = size
            lock.unlock()
            if let size { sizes[path] = size }
        }
        return sizes
    }

    static func size(of data: Data) -> [Int]? { LinuxImage.size(of: data) }
}

/// The collection's media folder at ankimedia://media/, the card page's base URL (MediaSchemeHandler on the Mac).
enum MediaFiles {
    static let scheme = "ankimedia"
    static let baseURL = URL(string: "\(scheme)://media/")!

    static func file(for url: URL, in folder: URL) -> URL? {
        let relative = url.path(percentEncoded: false).trimmingPrefix("/")
        guard !relative.isEmpty else { return nil }
        let root = folder.standardizedFileURL
        let file = root.appending(path: String(relative)).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/") else { return nil }
        return file
    }

    static func mimeType(_ file: URL) -> String {
        let types = [
            "html": "text/html; charset=utf-8", "htm": "text/html; charset=utf-8", "css": "text/css", "js": "text/javascript",
            "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
            "svg": "image/svg+xml", "bmp": "image/bmp", "tif": "image/tiff", "tiff": "image/tiff", "avif": "image/avif",
            "pdf": "application/pdf", "mp3": "audio/mpeg", "ogg": "audio/ogg", "mp4": "video/mp4", "webm": "video/webm",
            "txt": "text/plain; charset=utf-8", "json": "application/json", "bib": "text/plain; charset=utf-8",
        ]
        return types[file.pathExtension.lowercased()] ?? "application/octet-stream"
    }
}
