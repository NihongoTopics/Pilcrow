import CPilcrowWebView
import Foundation
import WinSDK

@MainActor
enum Alert {
    struct Choice {
        let id: String
        let title: String
        var destructive = false
        var suggested = false
        var run: () -> Void = {}
    }

    static func show(_ title: String, _ message: String? = nil, over parent: Widget?,
                     choices: [Choice] = [.init(id: "ok", title: "OK")], cancel: Bool = false,
                     closed: @escaping () -> Void = {}) {
        Task { @MainActor in
            let owner = parent?.window?.handle
            let defaultChoice = choices.firstIndex(where: \.suggested)
                ?? (cancel ? nil : choices.firstIndex(where: { !$0.destructive }))
            var labels: [CChar] = []
            let offsets = choices.map { choice in
                let offset = labels.count
                labels.append(contentsOf: choice.title.utf8CString)
                return offset
            }
            var chosen: Int32 = -1
            let result = labels.withUnsafeBufferPointer { buffer in
                let buttons = offsets.map { buffer.baseAddress?.advanced(by: $0) }
                return PilcrowTaskDialog(owner, "Pilcrow", title, message ?? "", buttons, Int32(buttons.count),
                                         Int32(defaultChoice ?? -1), cancel ? 1 : 0, &chosen)
            }
            if result < 0 {
                _ = MessageBoxW(owner, [title, message].compactMap { $0 }.joined(separator: "\n\n").wide,
                                "Pilcrow".wide, UINT(MB_OK | MB_ICONERROR))
            } else if choices.indices.contains(Int(chosen)) {
                choices[Int(chosen)].run()
            }
            closed()
        }
    }
}

@MainActor
enum FileChooser {
    private static let cancelled = Int32(bitPattern: 0x800704C7)

    private final class Selection {
        var files: [URL] = []
        static let append: PilcrowFileCallback = { context, path in
            guard let context, let path else { return }
            Unmanaged<Selection>.fromOpaque(context).takeUnretainedValue().files.append(URL(filePath: String(cString: path)))
        }

        var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }
    }

    static func open(title: String, accept: String, filterName: String, suffixes: [String], multiple: Bool,
                     over parent: Widget?, done: @escaping ([URL]) -> Void) {
        Task { @MainActor in
            let selection = Selection()
            let patterns = suffixes.map { "*.\($0)" }.joined(separator: ";")
            let result = PilcrowFileOpen(parent?.window?.handle, title, accept, filterName, patterns,
                                         multiple ? 1 : 0, Selection.append, selection.context)
            if result < 0 && result != cancelled {
                Alert.show("Couldn’t open the file picker.", error(result), over: parent)
            }
            done(result < 0 ? [] : selection.files)
        }
    }

    static func save(title: String, name: String, over parent: Widget?, done: @escaping (URL) -> Void) {
        Task { @MainActor in
            let selection = Selection()
            let result = PilcrowFileSave(parent?.window?.handle, title, name, Selection.append, selection.context)
            if result < 0 && result != cancelled {
                Alert.show("Couldn’t open the save dialog.", error(result), over: parent)
            } else if let file = selection.files.first {
                done(file)
            }
        }
    }

    private static func error(_ code: Int32) -> String {
        String(format: "Windows error 0x%08X.", UInt32(bitPattern: code))
    }
}
