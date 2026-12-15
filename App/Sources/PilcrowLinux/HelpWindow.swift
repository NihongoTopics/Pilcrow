import CGtk
import Foundation

/// Help ▸ Pilcrow Help (F1): the Mac app's help book (Help/Pilcrow.help), shown in a window of its own by
/// WebKitGTK instead of Apple's Help Viewer, with Back, Forward and the title page in its header bar. The
/// pages are the Mac app's, so a note at the top of each says how its keys and menus read on Linux.
/// The help is installed beside the app (Help/ in its folder, as scripts/package-linux.sh puts it).
@MainActor
enum HelpWindow {
    private static var shown: HelpWindowView?

    static var folder: URL? {
        Bundle.main.resourceURL?.appending(path: "Help/Pilcrow.help/Contents/Resources/en.lproj", directoryHint: .isDirectory)
    }

    static func show(anchor: String? = nil) {
        let view = shown ?? HelpWindowView { shown = nil }
        shown = view
        view.show(anchor: anchor)
    }
}

@MainActor
final class HelpWindowView {
    let window: UnsafeMutablePointer<GtkWidget>
    private let web = WebView()
    private let back: Widget
    private let forward: Widget

    private static let note = """
        (() => {
          if (window.top !== window || document.getElementById("pilcrow-linux-note")) return;
          const note = document.createElement("p");
          note.id = "pilcrow-linux-note";
          note.style.cssText = "background:color-mix(in srgb, var(--pl-accent, #3584e4) 12%, transparent);border-radius:12px;padding:8px 12px;font-size:.9em;margin:0 0 1.2em";
          note.textContent = "This help was written for the Mac. On Linux, ⌘ is Ctrl and ⌥ is Alt; Settings (Ctrl+,) and Quit "
            + "are in the File menu, and About Pilcrow is in the Help menu.";
          const main = document.querySelector("main") || document.body;
          main.insertBefore(note, main.firstChild);
        })();
        """

    init(closed: @escaping () -> Void) {
        window = gtk_application_window_new(App.shared.application)
        gtk_window_set_title(pl_window(window), "Pilcrow Help")
        gtk_window_set_default_size(pl_window(window), 760, 820)
        let header = gtk_header_bar_new()!
        back = Gtk.button(icon: "go-previous-symbolic", tooltip: "Back")
        forward = Gtk.button(icon: "go-next-symbolic", tooltip: "Forward")
        let home = Gtk.button(icon: "go-home-symbolic", tooltip: "Pilcrow Help")
        gtk_header_bar_pack_start(pl_headerbar(header), Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, [back, forward], classes: ["linked"]))
        gtk_header_bar_pack_start(pl_headerbar(header), home)
        gtk_window_set_titlebar(pl_window(window), header)
        gtk_window_set_child(pl_window(window), web.widget)
        web.addUserScript(Self.note, atEnd: true)
        web.decideNavigation = { url, clicked in
            if url.isFileURL, let folder = HelpWindow.folder?.deletingLastPathComponent().deletingLastPathComponent(),
               url.path.hasPrefix(folder.path) { return true }
            if url.scheme == "about" { return true }
            if clicked, url.scheme == "http" || url.scheme == "https" || url.scheme == "mailto" { OpenURLAction()(url) }
            return false
        }
        onSignal(back, "clicked") { [weak self] in if let self { webkit_web_view_go_back(self.web.view) } }
        onSignal(forward, "clicked") { [weak self] in if let self { webkit_web_view_go_forward(self.web.view) } }
        onSignal(home, "clicked") { [weak self] in self?.show(anchor: nil) }
        onSignalUInt(web.widget, "load-changed") { [weak self] _ in self?.updateButtons() }
        onSignal(window, "notify::is-active") { [weak self] _ in
            guard let self, gtk_window_is_active(pl_window(self.window)) != 0 else { return }
            Focus.shared.window = .other
        }
        onSignalBool(window, "close-request") { () -> Bool in
            closed()
            return false
        }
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
        gtk_window_present(pl_window(window))
    }

    private func updateButtons() {
        gtk_widget_set_sensitive(back, webkit_web_view_can_go_back(web.view))
        gtk_widget_set_sensitive(forward, webkit_web_view_can_go_forward(web.view))
    }
}
