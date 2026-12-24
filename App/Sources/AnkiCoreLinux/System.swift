import Foundation
// URLSession and URLRequest, which the Mac's Foundation has. Exported, so every file that imports
// Foundation in this module or AnkiCore in another finds them.
@_exported import FoundationNetworking

extension NSString {
    /// Paths are shown whole here.
    var abbreviatingWithTildeInPath: String { description }
}

extension FileManager {
    /// Foundation's replaceItemAt deleted the target and failed here; rename(2) replaces it in one step,
    /// except from another drive.
    func replaceItemAt(_ target: URL, withItemAt copy: URL) throws -> URL? {
        if rename(copy.path, target.path) != 0 {
            try? removeItem(at: target)
            try moveItem(at: copy, to: target)
        }
        return target
    }
}
