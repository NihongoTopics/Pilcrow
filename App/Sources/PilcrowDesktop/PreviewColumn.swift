import Foundation
import Observation

/// Whether the browser's window has the preview at its right, kept from one launch to the next. (On the Mac it
/// is a column of the window's split view, and always there.)
@MainActor @Observable
final class PreviewColumn {
    static let shared = PreviewColumn()

    var isShown = UserDefaults.standard.object(forKey: "showsPreview") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isShown, forKey: "showsPreview") }
    }
}
