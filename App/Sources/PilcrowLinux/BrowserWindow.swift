import AnkiCore
import CGtk
import Foundation

/// The browser (the Mac app's BrowserView): the sidebar of lists on the left, the list or the
/// document's page in the middle (BrowserPage, a web page that draws the tables), and the preview
/// on the right (PreviewPane).
@MainActor
final class BrowserWindow {
    static let shared = BrowserWindow()

    let window: Widget
    let browser: BrowserModel
    private let sidebar: Widget
    private let page: BrowserPage
    private let preview: PreviewPane
    private let outer: Widget
    private let inner: Widget
    /// The search field (BrowserView's Search): in the header bar at its end, always there, as GNOME
    /// lets an app keep it when search matters to it, and dimmed on Tiers.
    private let searchEntry: Widget
    private var sidebarRows: [(Widget, BrowserModel.SidebarRow?)] = []
    private var updatingSidebar = false
    private var shownSidebar = ""

    private var model: CollectionModel { App.shared.collection }

    /// Go ▸ Back and Forward in the browser: the preview's document page, as on the Mac.
    var places: (back: Bool, forward: Bool, go: (Bool) -> Void)? { preview.places }

    private init() {
        browser = App.shared.collection.browser
        window = gtk_application_window_new(App.shared.application)
        gtk_window_set_title(pl_window(window), "Browser")
        gtk_window_set_default_size(pl_window(window), 1400, 800)
        gtk_application_window_set_show_menubar(pl_appwindow(window), 1)

        let header = gtk_header_bar_new()!
        gtk_header_bar_pack_start(pl_headerbar(header), Gtk.button(icon: "document-open-symbolic", tooltip: "Import Document…", action: "app.import-document"))
        gtk_header_bar_pack_start(pl_headerbar(header), Gtk.button(icon: "insert-link-symbolic", tooltip: "Import from URL…", action: "app.import-url"))
        let more = Gtk.button(icon: "view-more-symbolic", tooltip: "More")
        searchEntry = gtk_search_entry_new()
        gtk_search_entry_set_placeholder_text(pl_searchentry(searchEntry), "Search")
        gtk_widget_set_size_request(searchEntry, 220, -1)
        // At the end: Get Info, More, the preview's button, then the search field, as the Mac's toolbar
        // has them (BrowserToolbar, Search).
        gtk_header_bar_pack_end(pl_headerbar(header), searchEntry)
        gtk_header_bar_pack_end(pl_headerbar(header), Gtk.button(icon: "sidebar-show-right-symbolic", tooltip: "Show or Hide Preview", action: "app.toggle-preview"))
        gtk_header_bar_pack_end(pl_headerbar(header), more)
        gtk_header_bar_pack_end(pl_headerbar(header), Gtk.button(icon: "help-about-symbolic", tooltip: "Get Info", action: "app.get-info"))
        gtk_window_set_titlebar(pl_window(window), header)

        sidebar = gtk_list_box_new()
        gtk_widget_add_css_class(sidebar, "navigation-sidebar")
        gtk_list_box_set_selection_mode(pl_listbox(sidebar), GTK_SELECTION_SINGLE)
        let sidebarScroll = Gtk.scrolled(sidebar)
        gtk_scrolled_window_set_policy(pl_scrolled(sidebarScroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_widget_set_size_request(sidebarScroll, 180, -1)

        page = BrowserPage()
        preview = PreviewPane()

        inner = gtk_paned_new(GTK_ORIENTATION_HORIZONTAL)
        gtk_paned_set_start_child(pl_paned(inner), page.web.widget)
        gtk_paned_set_end_child(pl_paned(inner), preview.widget)
        gtk_paned_set_resize_end_child(pl_paned(inner), 0)
        gtk_paned_set_shrink_end_child(pl_paned(inner), 0)
        gtk_paned_set_shrink_start_child(pl_paned(inner), 0)
        outer = gtk_paned_new(GTK_ORIENTATION_HORIZONTAL)
        gtk_paned_set_start_child(pl_paned(outer), sidebarScroll)
        gtk_paned_set_end_child(pl_paned(outer), inner)
        gtk_paned_set_resize_start_child(pl_paned(outer), 0)
        gtk_paned_set_shrink_start_child(pl_paned(outer), 0)
        gtk_paned_set_position(pl_paned(outer), 220)
        gtk_paned_set_position(pl_paned(inner), 1400 - 220 - 360)
        gtk_window_set_child(pl_window(window), outer)

        onSignal(sidebar, "row-selected") { [weak self] row in self?.sidebarSelected(row) }
        let click = gtk_gesture_click_new()!
        pl_set_button(click.raw, 3)
        onSignalPress(click) { [weak self] x, y in self?.sidebarMenu(x, y) }
        gtk_widget_add_controller(sidebar, pl_controller(click.raw))
        onSignal(more, "clicked") { [weak self] in self?.moreMenu(more) }
        // Typing in the window starts a search, as GNOME's search does ("type to search").
        gtk_search_entry_set_key_capture_widget(pl_searchentry(searchEntry), window)
        onSignal(searchEntry, "search-changed") { [weak self] in self?.searchChanged() }
        // Esc empties the field, which goes back to the page searched (BrowserModel.query).
        onSignal(searchEntry, "stop-search") { [weak self] in
            guard let self else { return }
            gtk_editable_set_text(pl_editable(self.searchEntry), "")
            self.searchChanged()
        }

        onSignal(window, "notify::is-active") { [weak self] _ in
            guard let self, gtk_window_is_active(pl_window(self.window)) != 0 else { return }
            Focus.shared.window = .browser
            Task { await self.model.followDay() }
            Task { await self.browser.reload() }
        }
        onSignalBool(window, "close-request") { () -> Bool in
            // The browser is the main window: closing it quits, as closing the Mac app's only
            // window leaves the app with nothing to show.
            App.shared.quit()
            return true
        }
        startUpdating()
    }

    func present() { gtk_window_present(pl_window(window)) }

    var isActive: Bool { gtk_window_is_active(pl_window(window)) != 0 }

    private func startUpdating() {
        let browser = browser, model = model
        // As the collection opens or closes, and as each day begins, for Today and what is due.
        task(id: { model.day }) { await browser.reload() }
        task(id: { browser.listPosition }) { await browser.loadList() }
        task(id: { browser.contextDocID }) { await browser.loadContents() }
        onChange(of: { model.inCustomStudy }) { _ in Task { await browser.reload() } }
        // The sidebar always has a row chosen while one is left (BrowserView's onChange of selectedRow).
        onChange(of: { browser.shownItems }) { _ in browser.keepSelectionShown() }
        observe { [weak self] in self?.updateSidebar() }
        observe { [weak self] in
            guard let self else { return }
            let shows = PreviewColumn.shared.isShown
            if (gtk_widget_get_visible(self.preview.widget) != 0) != shows {
                gtk_widget_set_visible(self.preview.widget, shows ? 1 : 0)
            }
        }
        observe { [weak self] in self?.updateSearch() }
        page.start(browser)
        preview.start(browser)
    }

    // MARK: Search

    /// The field's text to the model: typing opens a search's page, emptying it goes back.
    private func searchChanged() {
        let text = Gtk.entryText(searchEntry)
        if text != browser.query { browser.query = text }
    }

    /// The model's query to the field: another page's, or none, as pages open and close.
    private func updateSearch() {
        let query = browser.query
        Gtk.enable(searchEntry, browser.canSearch)
        if Gtk.entryText(searchEntry) != query {
            gtk_editable_set_text(pl_editable(searchEntry), query)
            gtk_editable_set_position(pl_editable(searchEntry), -1)
        }
    }

    /// Ctrl+F: the keyboard to the search field.
    func startSearch() {
        present()
        gtk_widget_grab_focus(searchEntry)
    }

    // MARK: Sidebar

    private enum Entry {
        case row(BrowserModel.SidebarRow, String, String)
        case header(BrowserModel.SidebarOption, String)
        case importing
    }

    private func sidebarEntries() -> [Entry] {
        var entries: [Entry] = []
        let hidden = browser.hiddenSidebarItems
        for option in BrowserModel.SidebarOption.rows where !hidden.contains(option) {
            guard let item = option.item else { continue }
            entries.append(.row(.init(item: item), browser.name(of: item), icon(of: item)))
        }
        if model.importing > 0 { entries.append(.importing) }
        let collapsed = model.collapsedSidebarSections
        if browser.showsFavorites, !browser.favoriteItems.isEmpty {
            entries.append(.header(.favorites, "Favorites"))
            if !collapsed.contains(.favorites) {
                for item in browser.favoriteItems {
                    entries.append(.row(.init(item: item, inFavorites: true), browser.name(of: item), icon(of: item)))
                }
            }
        }
        if browser.showsDossiers {
            entries.append(.header(.dossiers, "Dossiers"))
            if !collapsed.contains(.dossiers) {
                for dossier in browser.dossiers {
                    entries.append(.row(.init(item: .dossier(dossier.id)), browser.name(of: dossier), icon(of: .dossier(dossier.id))))
                }
            }
        }
        return entries
    }

    /// A row's icon: a Smart Dossier's is the saved search folder (BrowserModel.symbol(of:)'s folder with a gear).
    private func icon(of item: BrowserModel.SidebarItem) -> String {
        browser.search(of: item) == nil ? Self.icon(item) : "folder-saved-search-symbolic"
    }

    static func icon(_ item: BrowserModel.SidebarItem) -> String {
        switch item {
        case .today: "x-office-calendar-symbolic"
        case .recentlyStudied: "document-open-recent-symbolic"
        case .bookmarks: "user-bookmarks-symbolic"
        case .reminders: "alarm-symbolic"
        case .collection: "view-grid-symbolic"
        case .tiers: "view-continuous-symbolic"
        case .dossier: "folder-symbolic"
        case .document: "x-office-document-symbolic"
        case .search: "system-search-symbolic"
        case .info(let field, _):
            switch field {
            case .author: "avatar-default-symbolic"
            case .subject: "accessories-dictionary-symbolic"
            case .classification: "view-list-symbolic"
            case .website: "web-browser-symbolic"
            case .type: "applications-engineering-symbolic"
            }
        }
    }

    private func updateSidebar() {
        let entries = sidebarEntries()
        let selected = browser.selectedRow
        let signature = entries.map { entry -> String in
            switch entry {
            case .row(let row, let name, _): "r\(row.item)|\(row.inFavorites)|\(name)"
            case .header(let option, _): "h\(option)\(model.collapsedSidebarSections.contains(option))"
            case .importing: "i"
            }
        }.joined(separator: "\n")
        updatingSidebar = true
        defer { updatingSidebar = false }
        if signature != shownSidebar {
            shownSidebar = signature
            gtk_list_box_remove_all(pl_listbox(sidebar))
            sidebarRows = []
            for entry in entries {
                let row = gtk_list_box_row_new()!
                switch entry {
                case .row(let sidebarRow, let name, let icon):
                    let image = gtk_image_new_from_icon_name(icon)!
                    let label = Gtk.label(name, xalign: 0)
                    gtk_label_set_ellipsize(pl_label(label), PANGO_ELLIPSIZE_END)
                    gtk_list_box_row_set_child(pl_listboxrow(row), Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 8, [image, label]))
                    sidebarRows.append((row, sidebarRow))
                case .header(let option, let title):
                    let collapsed = model.collapsedSidebarSections.contains(option)
                    let arrow = gtk_image_new_from_icon_name(collapsed ? "pan-end-symbolic" : "pan-down-symbolic")!
                    let label = Gtk.label(title, classes: ["heading", "dim-label"], xalign: 0)
                    gtk_widget_set_hexpand(label, 1)
                    var children = [label, arrow]
                    if option == .dossiers {
                        let add = Gtk.button(icon: "list-add-symbolic", tooltip: "New Dossier", classes: ["flat", "circular"]) { [weak self] in
                            self?.browser.newDossier(inSidebar: true)
                        }
                        children.insert(add, at: 1)
                    }
                    gtk_list_box_row_set_child(pl_listboxrow(row), Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 4, children))
                    gtk_list_box_row_set_selectable(pl_listboxrow(row), 0)
                    gtk_widget_set_margin_top(row, 12)
                    let click = gtk_gesture_click_new()!
                    onSignalPress(click) { [weak self] _, _ in
                        guard let self else { return }
                        if self.model.collapsedSidebarSections.contains(option) {
                            self.model.collapsedSidebarSections.remove(option)
                        } else {
                            self.model.collapsedSidebarSections.insert(option)
                        }
                    }
                    gtk_widget_add_controller(arrow, pl_controller(click.raw))
                    let labelClick = gtk_gesture_click_new()!
                    onSignalPress(labelClick) { [weak self] _, _ in
                        guard let self else { return }
                        if self.model.collapsedSidebarSections.contains(option) {
                            self.model.collapsedSidebarSections.remove(option)
                        } else {
                            self.model.collapsedSidebarSections.insert(option)
                        }
                    }
                    gtk_widget_add_controller(label, pl_controller(labelClick.raw))
                    sidebarRows.append((row, nil))
                case .importing:
                    let spinner = Gtk.spinner()
                    gtk_list_box_row_set_child(pl_listboxrow(row), Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 8, [
                        spinner, Gtk.label("Importing…", classes: ["dim-label"], xalign: 0),
                    ]))
                    gtk_list_box_row_set_selectable(pl_listboxrow(row), 0)
                    sidebarRows.append((row, nil))
                }
                gtk_list_box_append(pl_listbox(sidebar), row)
            }
        }
        let current = gtk_list_box_get_selected_row(pl_listbox(sidebar))
        if let match = sidebarRows.first(where: { $0.1 == selected })?.0 {
            if UnsafeMutableRawPointer(current) != UnsafeMutableRawPointer(match) {
                gtk_list_box_select_row(pl_listbox(sidebar), pl_listboxrow(match))
            }
        } else if current != nil {
            gtk_list_box_unselect_all(pl_listbox(sidebar))
        }
    }

    private func sidebarSelected(_ row: Pointer?) {
        guard !updatingSidebar else { return }
        guard let row, let entry = sidebarRows.first(where: { UnsafeMutableRawPointer($0.0) == row }), let sidebarRow = entry.1 else {
            // The sidebar always has a row chosen: it can't be left without one.
            updateSidebar()
            return
        }
        if browser.selectedRow != sidebarRow { browser.selectedRow = sidebarRow }
        page.focus()
    }

    private func sidebarMenu(_ x: Double, _ y: Double) {
        guard let row = gtk_list_box_get_row_at_y(pl_listbox(sidebar), Int32(y)),
            let entry = sidebarRows.first(where: { UnsafeMutableRawPointer($0.0) == UnsafeMutableRawPointer(row) }),
            let sidebarRow = entry.1
        else {
            if browser.showsDossiers {
                ContextMenu.show(Menu.build { $0.item("New Dossier", "ctx-new-dossier-sidebar") }, at: sidebar, x, y)
            }
            return
        }
        let item = sidebarRow.item
        let menu = item.document.map { ContextMenu.forDocuments([$0]) } ?? ContextMenu.forList(item, inSidebar: true)
        if let menu { ContextMenu.show(menu, at: sidebar, x, y) }
    }

    /// The header bar's More menu: the page's document's commands, or the list's (BrowserToolbar's more).
    private func moreMenu(_ button: Widget) {
        let menu = browser.pageDocumentID.map { ContextMenu.forDocuments([$0], page: browser.shownPage) }
            ?? browser.shown.page.flatMap { ContextMenu.forList($0, inSidebar: false) }
        guard let menu else { return }
        ContextMenu.show(menu, at: button, Double(gtk_widget_get_width(button)) / 2, Double(gtk_widget_get_height(button)))
    }
}

/// GtkGestureClick's pressed: number of presses, x, y.
@discardableResult
func onSignalPress(_ gesture: (any GObjectPointer)?, _ handler: @escaping (Double, Double) -> Void) -> gulong {
    onSignalPressed(gesture) { _, x, y in handler(x, y) }
}
