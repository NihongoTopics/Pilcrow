import AnkiCore
import Foundation

/// File ▸ Show Statistics, and Show Statistics in a list's context menu: a StatisticsPage in a window of
/// its own; choosing the command again for the same subject brings that window to the front.
@MainActor
enum StatisticsWindow {
    private static var windows: [IRStatisticsSubject: StatisticsWindowView] = [:]

    static func show(_ subject: IRStatisticsSubject, title: String) {
        if let shown = windows[subject] {
            shown.window.present()
            shown.page.read()
            return
        }
        let view = StatisticsWindowView(subject, title: title) { windows[subject] = nil }
        windows[subject] = view
        view.window.present()
    }
}

@MainActor
final class StatisticsWindowView {
    let window: NativeWindow
    let page: StatisticsPage

    init(_ subject: IRStatisticsSubject, title: String, closed: @escaping () -> Void) {
        page = StatisticsPage(subject)
        window = NativeWindow(title: subject == .collection ? "Collection Statistics" : "\(title) Statistics", width: 640, height: 780)
        page.onTitle = { [weak self] in self?.window.title = $0 }
        window.content = page.web.widget
        window.onActiveChanged = { [weak self] active in
            guard let self, active else { return }
            Focus.shared.window = .other
            self.page.read()
        }
        window.onCloseRequest = {
            closed()
            return true
        }
        // Read again as each day begins, as the Mac window is.
        task(id: { App.shared.collection.day }) { [weak self] in self?.page.read() }
    }
}
