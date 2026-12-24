import AnkiCore
import Foundation

/// The browser (the Mac app's BrowserView): the sidebar of lists on the left, the list or the
/// document's page in the middle (BrowserPage, a web page that draws the tables), and the preview
/// on the right (PreviewPane).
@MainActor
final class BrowserWindow {
    static let shared = BrowserWindow()

    let window: NativeWindow
    let browser: BrowserModel
    private let sidebar: Sidebar
    private let page: BrowserPage
    private let preview: PreviewPane
    private let toolbar: ToolbarPane
    private let inner: SplitPane
    private var model: CollectionModel { App.shared.collection }

    /// Go ▸ Back and Forward in the browser: the preview's document page, as on the Mac.
    var places: (back: Bool, forward: Bool, go: (Bool) -> Void)? { preview.places }

    private init() {
        browser = App.shared.collection.browser
        window = NativeWindow(title: "Browser", width: 1400, height: 800)
        page = BrowserPage()
        preview = PreviewPane()
        sidebar = Sidebar(browser, page: page)
        toolbar = ToolbarPane()

        sidebar.widget.minimumSize = (180, 0)
        preview.widget.minimumSize = (280, 0)
        let inner = SplitPane(.horizontal, page.web.widget, preview.widget, position: 1400 - 220 - 360,
                              shrinkFirst: false, shrinkSecond: false, resizeFirst: true)
        self.inner = inner
        let outer = SplitPane(.horizontal, sidebar.widget, inner, position: 220, shrinkFirst: false, shrinkSecond: true)
        window.content = BoxPane(.vertical, [(toolbar, .fixed(46)), (outer, .fill)])

        toolbar.onSearch = { [weak self] text in
            guard let self, text != self.browser.query else { return }
            self.browser.query = text
        }
        toolbar.onClick = { [weak self] id in if id == "more" { self?.moreMenu() } }

        window.onActiveChanged = { [weak self] active in
            guard let self, active else { return }
            Focus.shared.window = .browser
            Task { await self.model.followDay() }
            Task { await self.browser.reload() }
        }
        window.onCloseRequest = {
            // The browser is the main window: closing it quits, as closing the Mac app's only
            // window leaves the app with nothing to show.
            App.shared.quit()
            return false
        }
        startUpdating()
    }

    func present() {
        window.present()
        // A window shown while it is already the active one has no activation to say so.
        if window.isActive { Focus.shared.window = .browser }
    }

    var isActive: Bool { window.isActive }

    private func startUpdating() {
        let browser = browser, model = model
        // As the collection opens or closes, and as each day begins, for Today and what is due.
        task(id: { model.day }) { await browser.reload() }
        task(id: { browser.listPosition }) { await browser.loadList() }
        task(id: { browser.contextDocID }) { await browser.loadContents() }
        onChange(of: { model.inCustomStudy }) { _ in Task { await browser.reload() } }
        // The sidebar always has a row chosen while one is left (BrowserView's onChange of selectedRow).
        onChange(of: { browser.shownItems }) { _ in browser.keepSelectionShown() }
        observe { [weak self] in
            guard let self else { return }
            let shows = PreviewColumn.shared.isShown
            if self.preview.widget.isHidden == shows { self.preview.widget.isHidden = !shows }
        }
        observe { [weak self] in self?.updateToolbar() }
        page.start(browser)
        preview.start(browser)
    }

    // MARK: Header

    /// The header bar: Import Document and Import from URL at the start, Back and the page's name, and at
    /// the end Get Info, More, the preview's button and the search field, as the Mac's toolbar has them
    /// (BrowserToolbar, Search). The search field is dimmed on Tiers.
    private func updateToolbar() {
        let title = browser.shown.page.map { browser.name(of: $0) } ?? "Browser"
        let query = browser.query
        toolbar.items = [
            .init(kind: .button, id: "import-document", icon: "OpenFile", tooltip: "Import Document…", action: "import-document"),
            .init(kind: .button, id: "import-url", icon: "Link", tooltip: "Import from URL…", action: "import-url"),
            .init(kind: .button, id: "back", icon: "Back", tooltip: "Back", action: "go-back"),
            .init(kind: .spacer, id: "spacer-1"),
            .init(kind: .label, id: "title", title: title),
            .init(kind: .spacer, id: "spacer-2"),
            .init(kind: .button, id: "get-info", icon: "Info", tooltip: "Get Info", action: "get-info"),
            .init(kind: .button, id: "more", icon: "More", tooltip: "More"),
            .init(kind: .toggle, id: "preview", icon: "OpenPane", tooltip: "Show or Hide Preview", enabled: true,
                  on: PreviewColumn.shared.isShown, action: "toggle-preview"),
            .init(kind: .search, id: "search", title: "Search", enabled: browser.canSearch),
        ]
        // Another page's query, or none, as pages open and close; the model's query to the field.
        if toolbar.searchText != query { toolbar.searchText = query }
    }

    /// Ctrl+F: the keyboard to the search field.
    func startSearch() {
        present()
        toolbar.focusSearch()
    }

    /// The header bar's More menu: the page's document's commands, or the list's (BrowserToolbar's more).
    private func moreMenu() {
        let menu = browser.pageDocumentID.map { ContextMenu.forDocuments([$0], page: browser.shownPage) }
            ?? browser.shown.page.flatMap { ContextMenu.forList($0, inSidebar: false) }
        guard let menu, let anchor = toolbar.anchor(of: "more") else { return }
        ContextMenu.show(menu, at: toolbar, anchor.x, anchor.y)
    }
}
