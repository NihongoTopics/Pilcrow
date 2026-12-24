import AnkiCore
import Foundation
import Synchronization
import WinSDK

extension URL {
    static var applicationSupportDirectory: URL {
        let env = ProcessInfo.processInfo.environment
        if let root = env["PILCROW_DATA"], !root.isEmpty { return URL(filePath: root, directoryHint: .isDirectory) }
        if let appData = env["APPDATA"], !appData.isEmpty { return URL(filePath: appData, directoryHint: .isDirectory) }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: "AppData/Roaming", directoryHint: .isDirectory)
    }
}

extension Bundle {
    /// The app's resources, which are beside Pilcrow.exe.
    var resourceURL: URL? { executableURL?.deletingLastPathComponent() }
}

typealias LocalizedStringKey = String

extension Array {
    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.sorted().map { self[$0] }
        let before = offsets.filter { $0 < destination }.count
        for index in offsets.sorted(by: >) { remove(at: index) }
        insert(contentsOf: moving, at: destination - before)
    }
}

extension SortComparator where Self == LocalizedStandardComparator {
    static var localizedStandard: LocalizedStandardComparator { LocalizedStandardComparator() }
}

extension String.StandardComparator {
    static var localizedStandard: LocalizedStandardComparator { LocalizedStandardComparator() }
}

struct LocalizedStandardComparator: SortComparator, Hashable, Sendable {
    var order: SortOrder = .forward

    func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        switch (lhs.localizedStandardCompare(rhs), order) {
        case (.orderedAscending, .reverse): .orderedDescending
        case (.orderedDescending, .reverse): .orderedAscending
        case (let result, _): result
        }
    }
}

struct OpenURLAction {
    @MainActor func callAsFunction(_ url: URL) {
        guard url.isFileURL || DocumentImport.isWebAddress(url) || url.scheme?.lowercased() == "mailto" else { return }
        let target = url.isFileURL ? url.nativePath : url.absoluteString
        if Int(bitPattern: ShellExecuteW(nil, "open".wide, target.wide, nil, nil, SW_SHOWNORMAL)) <= 32 {
            Alert.show("Could not open \(url.lastPathComponent).", nil, over: NativeWindow.active)
        }
    }
}

struct OpenWindowAction {
    @MainActor func document(_ content: DocumentWindow.Content) { DocumentWindowController.show(content) }
}

struct CitationsDocument {
    let text: String
}

final class ImageSizes: @unchecked Sendable {
    static let shared = ImageSizes()
    private let known = Mutex<[URL: [Int]]>([:])

    func sizes(in html: String, folder: URL) -> [String: [Int]] {
        var sizes: [String: [Int]] = [:]
        for match in html.matches(of: /<img\b[^>]*?\ssrc\s*=\s*["']([^"']*)["']/.ignoresCase()) {
            let src = String(match.output.1).replacing("&amp;", with: "&")
            guard let url = URL(string: src, relativeTo: MediaFiles.baseURL),
                  let file = MediaFiles.file(for: url, in: folder) else { continue }
            let path = String(url.absoluteURL.path(percentEncoded: false).trimmingPrefix("/"))
            guard sizes[path] == nil else { continue }
            if let cached = known.withLock({ $0[file] }) {
                sizes[path] = cached
            } else if let size = IRPicture.size(of: file) {
                known.withLock { $0[file] = size }
                sizes[path] = size
            }
        }
        return sizes
    }
}

enum MediaFiles {
    static let scheme = "ankimedia"
    static let baseURL = URL(string: "\(scheme)://media/")!

    static func file(for url: URL, in folder: URL) -> URL? {
        let url = url.absoluteURL
        guard url.scheme?.lowercased() == scheme, url.host()?.lowercased() == "media" else { return nil }
        return file(relative: String(url.path(percentEncoded: false).trimmingPrefix("/")), in: folder)
    }

    static func file(relative: String, in folder: URL) -> URL? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !relative.contains("\\"), !relative.contains(":"), !relative.contains("\0") else { return nil }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        let file = root.appending(path: relative).resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/") else { return nil }
        return file
    }

    private static let types = [
        "html": "text/html; charset=utf-8", "htm": "text/html; charset=utf-8", "css": "text/css", "js": "text/javascript",
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
        "svg": "image/svg+xml", "bmp": "image/bmp", "tif": "image/tiff", "tiff": "image/tiff", "avif": "image/avif",
        "pdf": "application/pdf", "mp3": "audio/mpeg", "ogg": "audio/ogg", "mp4": "video/mp4", "webm": "video/webm",
        "txt": "text/plain; charset=utf-8", "json": "application/json", "bib": "text/plain; charset=utf-8",
    ]

    static func mimeType(_ file: URL) -> String {
        types[file.pathExtension.lowercased()] ?? "application/octet-stream"
    }
}
