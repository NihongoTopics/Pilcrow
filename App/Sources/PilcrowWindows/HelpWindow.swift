import Foundation

/// Help ▸ Pilcrow Help (F1): the Mac app's help book (Help/Pilcrow.help), shown in a window of its own by
/// WebView2 instead of Apple's Help Viewer, with Back, Forward and the title page in its header. The
/// pages are the Mac app's, so a note at the top of each says how its keys and menus read on Windows.
/// The help is installed beside the app (Help/Pilcrow.help in its folder, as scripts/build-app-windows.ps1 puts it).
@MainActor
enum HelpWindow {
    private static var shown: HelpWindowView?

    static var folder: URL? {
        Bundle.main.executableURL?.deletingLastPathComponent()
            .appending(path: "Help/Pilcrow.help/Contents/Resources/en.lproj", directoryHint: .isDirectory)
    }

    static func show(anchor: String? = nil) {
        let view = shown ?? HelpWindowView { shown = nil }
        shown = view
        view.show(anchor: anchor)
    }
}

@MainActor
final class HelpWindowView {
    let window: NativeWindow
    private let web = WebView()
    private let toolbar = ToolbarPane()

    private static let note = """
        (() => {
          if (window.top !== window || document.getElementById("pilcrow-windows-note")) return;
          const note = document.createElement("p");
          note.id = "pilcrow-windows-note";
          note.style.cssText = "background:color-mix(in srgb, var(--pl-accent, #0078d4) 12%, transparent);border-radius:12px;padding:8px 12px;font-size:.9em;margin:0 0 1.2em";
          note.textContent = "This help was written for the Mac. On Windows, ⌘ is Ctrl and ⌥ is Alt; Settings (Ctrl+,) and Quit "
            + "are in the File menu, and About Pilcrow is in the Help menu.";
          const main = document.querySelector("main") || document.body;
          main.insertBefore(note, main.firstChild);
        })();
        """

    init(closed: @escaping () -> Void) {
        window = NativeWindow(title: "Pilcrow Help", width: 760, height: 820, menuBar: false)
        window.content = BoxPane(.vertical, [(toolbar, .fixed(46)), (web.widget, .fill)])
        web.addUserScript(Self.note, atEnd: true)
        web.decideNavigation = { url, clicked in
            if url.isFileURL, let folder = HelpWindow.folder?.deletingLastPathComponent().deletingLastPathComponent(),
               url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") { return true }
            if url.scheme == "about" { return true }
            if clicked, url.scheme == "http" || url.scheme == "https" || url.scheme == "mailto" { OpenURLAction()(url) }
            return false
        }
        toolbar.onClick = { [weak self] id in
            guard let self else { return }
            switch id {
            case "back": web.goHistory(back: true)
            case "forward": web.goHistory(back: false)
            default: show(anchor: nil)
            }
        }
        updateButtons()
        window.onActiveChanged = { active in
            if active { Focus.shared.window = .other }
        }
        window.onCloseRequest = {
            closed()
            return true
        }
        web.onHistoryChanged = { [weak self] in self?.updateButtons() }
    }

    func show(anchor: String?) {
        if let folder = HelpWindow.folder, FileManager.default.fileExists(atPath: folder.path) {
            let page = anchor.map { folder.appending(path: "pgs/\($0).html") } ?? folder.appending(path: "Pilcrow.html")
            web.load(url: page)
        } else {
            web.load(html: """
                <body style="font: 11pt sans-serif; text-align: center; padding-top: 30vh; color: gray">
                <h2>Pilcrow Help isn’t installed</h2><p>Its pages go in the Help folder beside the app.</p></body>
                """, baseURL: nil)
        }
        window.present()
    }

    private func updateButtons() {
        let items: [ToolbarPane.Item] = [
            .init(kind: .button, id: "back", icon: "Back", tooltip: "Back", enabled: web.historyURL(back: true) != nil),
            .init(kind: .button, id: "forward", icon: "Forward", tooltip: "Forward", enabled: web.historyURL(back: false) != nil),
            .init(kind: .button, id: "home", icon: "Home", tooltip: "Pilcrow Help"),
        ]
        if toolbar.items.map(\.enabled) != items.map(\.enabled) || toolbar.items.count != items.count { toolbar.items = items }
    }
}
