import AnkiCore
import CGtk
import Foundation

/// File ▸ Show Statistics, and Show Statistics in a list's context menu: a StatisticsPage in a window of
/// its own; choosing the command again for the same subject brings that window to the front.
@MainActor
enum StatisticsWindow {
    private static var windows: [IRStatisticsSubject: StatisticsWindowView] = [:]

    static func show(_ subject: IRStatisticsSubject, title: String) {
        if let shown = windows[subject] {
            gtk_window_present(pl_window(shown.window))
            shown.page.read()
            return
        }
        let view = StatisticsWindowView(subject, title: title) { windows[subject] = nil }
        windows[subject] = view
        gtk_window_present(pl_window(view.window))
    }
}

@MainActor
final class StatisticsWindowView {
    let window: UnsafeMutablePointer<GtkWidget>
    let page: StatisticsPage

    init(_ subject: IRStatisticsSubject, title: String, closed: @escaping () -> Void) {
        page = StatisticsPage(subject)
        window = gtk_application_window_new(App.shared.application)
        gtk_window_set_default_size(pl_window(window), 640, 780)
        gtk_application_window_set_show_menubar(pl_appwindow(window), 1)
        let header = gtk_header_bar_new()!
        gtk_window_set_titlebar(pl_window(window), header)
        setTitle(subject == .collection ? "Collection Statistics" : "\(title) Statistics")
        page.onTitle = { [weak self] in self?.setTitle($0) }
        gtk_window_set_child(pl_window(window), page.web.widget)
        onSignal(window, "notify::is-active") { [weak self] _ in
            guard let self, gtk_window_is_active(pl_window(self.window)) != 0 else { return }
            Focus.shared.window = .other
            self.page.read()
        }
        onSignalBool(window, "close-request") { () -> Bool in
            closed()
            return false
        }
        // Read again as each day begins, as the Mac window is.
        task(id: { App.shared.collection.day }) { [weak self] in self?.page.read() }
    }

    private func setTitle(_ title: String) {
        gtk_window_set_title(pl_window(window), title)
    }
}
