import Foundation
// URLSession and URLRequest, which the Mac's Foundation has. Exported, so every file that imports
// Foundation in this module or AnkiCore in another finds them.
@_exported import FoundationNetworking
import WinSDK

extension NSString {
    /// Paths are shown whole here.
    var abbreviatingWithTildeInPath: String { description }
}

extension FileManager {
    /// Foundation's replaceItemAt isn't implemented on Windows (it stops the program); MoveFileExW replaces
    /// the target in one step, copying if the new file is on another drive.
    func replaceItemAt(_ target: URL, withItemAt copy: URL) throws -> URL? {
        let replaced = copy.path.withCString(encodedAs: UTF16.self) { from in
            target.path.withCString(encodedAs: UTF16.self) { to in
                MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED | MOVEFILE_WRITE_THROUGH))
            }
        }
        if !replaced {
            try? removeItem(at: target)
            try moveItem(at: copy, to: target)
        }
        return target
    }
}

/// The C library's memmem, which Windows' doesn't have: where `needle` first is in `haystack`.
func memmem(
    _ haystack: UnsafeRawPointer, _ count: Int, _ needle: UnsafeRawPointer, _ length: Int
) -> UnsafeMutableRawPointer? {
    guard length > 0, count >= length else { return nil }
    let first = Int32(needle.load(as: UInt8.self)), last = haystack + (count - length)
    var start = haystack
    while start <= last, let found = memchr(start, first, last - start + 1) {
        if memcmp(found, needle, length) == 0 { return found }
        start = UnsafeRawPointer(found) + 1
    }
    return nil
}
