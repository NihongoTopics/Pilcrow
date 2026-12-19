import Foundation

/// What the Mac app keeps in UserDefaults from one launch to the next: the preview shown, each page's view,
/// the lists' sorts and columns, the sidebar's collapsed sections and hidden items, Infinite Review.
/// swift-corelibs-foundation's UserDefaults, on Linux and Windows, keeps it only while the app runs, so it
/// is written to a property list in the app's folder as the app quits, and read back before anything reads
/// UserDefaults.
enum SavedDefaults {
    private static var file: URL { URL.applicationSupportDirectory.appending(path: "Pilcrow/Preferences.plist") }

    static func load() {
        guard let data = try? Data(contentsOf: file),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return }
        for (key, value) in values { UserDefaults.standard.set(value, forKey: key) }
    }

    static func save() {
        let values = UserDefaults.standard.dictionaryRepresentation()
        guard let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
