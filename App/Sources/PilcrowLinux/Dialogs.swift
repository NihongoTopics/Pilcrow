import AnkiCore
import CGtk
import Foundation

/// File choosers (GtkFileDialog), for Import Document…, Add PDF…, Add Citation File… and Export Citations….
@MainActor
enum FileChooser {
    static func open(title: String, accept: String, filterName: String, suffixes: [String], multiple: Bool,
                     over parent: Widget?, done: @escaping ([URL]) -> Void) {
        let dialog = gtk_file_dialog_new()!
        gtk_file_dialog_set_title(dialog, title)
        gtk_file_dialog_set_accept_label(dialog, accept)
        gtk_file_dialog_set_modal(dialog, 1)
        if !suffixes.isEmpty {
            let filter = gtk_file_filter_new()!
            gtk_file_filter_set_name(filter, filterName)
            for suffix in suffixes { gtk_file_filter_add_suffix(filter, suffix) }
            let filters = g_list_store_new(gtk_file_filter_get_type())!
            g_list_store_append(filters, filter.raw)
            gtk_file_dialog_set_filters(dialog, pl_listmodel(filters.raw))
            gtk_file_dialog_set_default_filter(dialog, filter)
            g_object_unref(filter.raw)
            g_object_unref(filters.raw)
        }
        let window = parent.flatMap { pl_window($0) }
        if multiple {
            let (callback, data) = asyncCallback { _, result in
                var error: UnsafeMutablePointer<GError>?
                let files = gtk_file_dialog_open_multiple_finish(dialog, result, &error)
                if let error { g_error_free(error) }
                var urls: [URL] = []
                if let files {
                    for index in 0..<g_list_model_get_n_items(files) {
                        let file = g_list_model_get_item(files, index)
                        if let path = String(gOwned: g_file_get_path(pl_file(file))) { urls.append(URL(filePath: path)) }
                        g_object_unref(file)
                    }
                    g_object_unref(files.raw)
                }
                g_object_unref(dialog.raw)
                done(urls)
            }
            gtk_file_dialog_open_multiple(dialog, window, nil, callback, data)
        } else {
            let (callback, data) = asyncCallback { _, result in
                var error: UnsafeMutablePointer<GError>?
                let file = gtk_file_dialog_open_finish(dialog, result, &error)
                if let error { g_error_free(error) }
                var urls: [URL] = []
                if let file {
                    if let path = String(gOwned: g_file_get_path(file)) { urls.append(URL(filePath: path)) }
                    g_object_unref(file.raw)
                }
                g_object_unref(dialog.raw)
                done(urls)
            }
            gtk_file_dialog_open(dialog, window, nil, callback, data)
        }
    }

    static func save(title: String, name: String, over parent: Widget?, done: @escaping (URL) -> Void) {
        let dialog = gtk_file_dialog_new()!
        gtk_file_dialog_set_title(dialog, title)
        gtk_file_dialog_set_initial_name(dialog, name)
        let (callback, data) = asyncCallback { _, result in
            var error: UnsafeMutablePointer<GError>?
            let file = gtk_file_dialog_save_finish(dialog, result, &error)
            if let error { g_error_free(error) }
            if let file {
                if let path = String(gOwned: g_file_get_path(file)) { done(URL(filePath: path)) }
                g_object_unref(file.raw)
            }
            g_object_unref(dialog.raw)
        }
        gtk_file_dialog_save(dialog, parent.flatMap { pl_window($0) }, nil, callback, data)
    }
}

/// A dialog with Cancel and a confirming button in its header bar and a preferences page of rows,
/// as the Mac app's sheets with a form.
@MainActor
final class FormDialog {
    let dialog: UnsafeMutablePointer<AdwDialog>
    let page: Widget
    let confirm: Widget
    private var closedByButton = false
    var onCancel: () -> Void = {}

    init(title: String, confirm confirmTitle: String, width: Int32 = 480, height: Int32 = -1, onConfirm: @escaping () -> Void) {
        dialog = adw_dialog_new()
        adw_dialog_set_title(dialog, title)
        adw_dialog_set_content_width(dialog, width)
        if height > 0 { adw_dialog_set_content_height(dialog, height) }
        let toolbar = adw_toolbar_view_new()!
        let header = adw_header_bar_new()!
        adw_header_bar_set_show_end_title_buttons(pl_adwheaderbar(header), 0)
        adw_header_bar_set_show_start_title_buttons(pl_adwheaderbar(header), 0)
        confirm = Gtk.button(confirmTitle, classes: ["suggested-action"])
        let cancel = Gtk.button("Cancel")
        adw_header_bar_pack_start(pl_adwheaderbar(header), cancel)
        adw_header_bar_pack_end(pl_adwheaderbar(header), confirm)
        adw_toolbar_view_add_top_bar(pl_toolbarview(toolbar), header)
        page = adw_preferences_page_new()
        adw_toolbar_view_set_content(pl_toolbarview(toolbar), page)
        adw_dialog_set_child(dialog, toolbar)
        adw_dialog_set_default_widget(dialog, confirm)
        onSignal(cancel, "clicked") { [weak self] in self?.close() }
        onSignal(confirm, "clicked") { [weak self] in
            guard let self else { return }
            self.closedByButton = true
            onConfirm()
            adw_dialog_force_close(self.dialog)
        }
        // Escape, or Cancel: what the sheet's Cancel does.
        let retained = Unmanaged.passRetained(self)
        onSignal(dialog, "closed") {
            let me = retained.takeRetainedValue()
            if !me.closedByButton { me.onCancel() }
        }
    }

    func group(_ title: String? = nil, description: String? = nil) -> Widget {
        let group = adw_preferences_group_new()!
        if let title { adw_preferences_group_set_title(pl_prefgroup(group), Gtk.markup(title)) }
        if let description { adw_preferences_group_set_description(pl_prefgroup(group), Gtk.markup(description)) }
        adw_preferences_page_add(pl_prefpage(page), pl_prefgroup(group))
        return group
    }

    func entry(_ title: String, _ text: String, in group: Widget, changed: ((String) -> Void)? = nil) -> Widget {
        let row = adw_entry_row_new()!
        adw_preferences_row_set_title(pl_prefrow(row), title)
        gtk_editable_set_text(pl_editable(row), text)
        adw_preferences_group_add(pl_prefgroup(group), row)
        if let changed { onSignal(row, "changed") { changed(Gtk.entryText(row)) } }
        return row
    }

    func add(_ row: Widget, to group: Widget) { adw_preferences_group_add(pl_prefgroup(group), row) }

    func present(over parent: Widget?) { adw_dialog_present(dialog, parent) }

    func close() { adw_dialog_close(dialog) }
}

/// Get Info for one document (the Mac app's DocumentInfoSheet): its info, its PDF and its citation.
@MainActor
enum InfoDialog {
    private(set) static var shownDraft: String?

    static func show(_ start: DocumentInfoDraft, suggestions: InfoValues, over parent: Widget?, cancel: @escaping () -> Void,
                     save: @escaping (DocumentInfoDraft) -> Void) {
        shownDraft = start.id
        final class State { var draft: DocumentInfoDraft; init(_ draft: DocumentInfoDraft) { self.draft = draft } }
        let state = State(start)
        var form: FormDialog!
        form = FormDialog(title: "Get Info", confirm: "Save") {
            shownDraft = nil
            save(state.draft)
        }
        form.onCancel = {
            shownDraft = nil
            cancel()
        }
        let info = form.group(start.shownTitle)
        var rows: [WritableKeyPath<DocumentInfoDraft, String>: Widget] = [:]
        func field(_ title: String, _ path: WritableKeyPath<DocumentInfoDraft, String>) {
            rows[path] = form.entry(title, start[keyPath: path], in: info) { text in
                state.draft[keyPath: path] = text
                if path == \.date {
                    Gtk.enable(form.confirm, state.draft.dateIsValid)
                    if state.draft.dateIsValid { gtk_widget_remove_css_class(rows[path], "error") }
                    else { gtk_widget_add_css_class(rows[path], "error") }
                }
            }
        }
        field("Title", \.title)
        field("Authors", \.author)
        field("Date Published (YYYY-MM-DD or YYYY)", \.date)
        field("Subject", \.subject)
        field("Classification", \.classification)
        field("Source", \.source)
        field("Type", \.type)
        let commentsGroup = form.group("Comments")
        let comments = gtk_text_view_new()!
        gtk_text_view_set_wrap_mode(pl_textview(comments), GTK_WRAP_WORD_CHAR)
        gtk_text_view_set_top_margin(pl_textview(comments), 8)
        gtk_text_view_set_bottom_margin(pl_textview(comments), 8)
        gtk_text_view_set_left_margin(pl_textview(comments), 8)
        gtk_text_view_set_right_margin(pl_textview(comments), 8)
        let buffer = gtk_text_view_get_buffer(pl_textview(comments))
        gtk_text_buffer_set_text(buffer, start.comments, -1)
        onSignal(buffer, "changed") {
            var begin = GtkTextIter(), end = GtkTextIter()
            gtk_text_buffer_get_bounds(buffer, &begin, &end)
            state.draft.comments = String(gOwned: gtk_text_buffer_get_text(buffer, &begin, &end, 0)) ?? ""
        }
        let frame = gtk_frame_new(nil)!
        gtk_widget_set_size_request(comments, -1, 90)
        gtk_frame_set_child(pl_frame(frame), comments)
        gtk_widget_add_css_class(frame, "card")
        form.add(frame, to: commentsGroup)

        let attachments = form.group("Attachments")
        let pdfRow = adw_action_row_new()!
        adw_preferences_row_set_title(pl_prefrow(pdfRow), "PDF")
        let pdfButtons = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 6)
        gtk_widget_set_valign(pdfButtons, GTK_ALIGN_CENTER)
        adw_action_row_add_suffix(pl_actionrow(pdfRow), pdfButtons)
        form.add(pdfRow, to: attachments)
        let citationRow = adw_action_row_new()!
        adw_preferences_row_set_title(pl_prefrow(citationRow), "Citation")
        let citationButtons = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 6)
        gtk_widget_set_valign(citationButtons, GTK_ALIGN_CENTER)
        adw_action_row_add_suffix(pl_actionrow(citationRow), citationButtons)
        form.add(citationRow, to: attachments)
        let checklist = form.group("Filled in from the citation")

        func clear(_ box: Widget) {
            while let child = gtk_widget_get_first_child(box) { gtk_box_remove(pl_box(box), child) }
        }
        var refresh: () -> Void = {}
        refresh = {
            clear(pdfButtons)
            if let file = state.draft.pdf.file(.pdf, of: state.draft.id) {
                adw_action_row_set_subtitle(pl_actionrow(pdfRow), file.lastPathComponent)
                gtk_box_append(pl_box(pdfButtons), Gtk.button("Open") {
                    DocumentWindowController.show(.init(title: state.draft.shownTitle, copy: .pdf, file: file))
                })
                gtk_box_append(pl_box(pdfButtons), Gtk.button("Remove") { state.draft.pdf = .absent; refresh() })
            } else {
                adw_action_row_set_subtitle(pl_actionrow(pdfRow), "")
                gtk_box_append(pl_box(pdfButtons), Gtk.button("Add PDF…") {
                    FileChooser.open(title: "Choose a PDF for the document", accept: "Add", filterName: "PDF", suffixes: ["pdf"],
                                     multiple: false, over: gtk_widget_get_root(form.page).map { pl_widget($0.raw) }) { files in
                        if let file = files.first { state.draft.pdf = .chosen(file); refresh() }
                    }
                })
            }
            clear(citationButtons)
            if let file = state.draft.citation.file(.citation, of: state.draft.id) {
                adw_action_row_set_subtitle(pl_actionrow(citationRow), state.draft.citationKey ?? file.deletingPathExtension().lastPathComponent)
                gtk_box_append(pl_box(citationButtons), Gtk.button("Remove") {
                    state.draft.removeCitation()
                    for (path, row) in rows { gtk_editable_set_text(pl_editable(row), state.draft[keyPath: path]) }
                    refresh()
                })
            } else {
                adw_action_row_set_subtitle(pl_actionrow(citationRow), "")
                gtk_box_append(pl_box(citationButtons), Gtk.button("Add Citation File…") {
                    FileChooser.open(title: "Choose a BibTeX file with the document’s reference", accept: "Add",
                                     filterName: "BibTeX", suffixes: ["bib", "bibtex", "txt"], multiple: false,
                                     over: gtk_widget_get_root(form.page).map { pl_widget($0.raw) }) { files in
                        guard let file = files.first else { return }
                        do {
                            let citation = try IRCitation(contentsOf: file)
                            state.draft.choose(citation: file, citation, type: CitationTypeName.type(for: citation.entryType))
                            for (path, row) in rows { gtk_editable_set_text(pl_editable(row), state.draft[keyPath: path]) }
                            refresh()
                        } catch let error as IRCitation.ReadError {
                            Alert.show("Pilcrow can’t add “\(file.lastPathComponent)”", error.explanation, over: form.page)
                        } catch {
                            Alert.show("Pilcrow can’t add “\(file.lastPathComponent)”", error.localizedDescription, over: form.page)
                        }
                    }
                })
            }
            // The fields the citation filled in, each with a check box that puts back what was there.
            for row in checklistRows { adw_preferences_group_remove(pl_prefgroup(checklist), row) }
            checklistRows = []
            let fields = state.draft.checklist
            gtk_widget_set_visible(checklist, fields.isEmpty ? 0 : 1)
            for field in fields {
                let row = adw_switch_row_new()!
                adw_preferences_row_set_title(pl_prefrow(row), Self.label(field))
                adw_switch_row_set_active(OpaquePointer(row), state.draft.uses(field) ? 1 : 0)
                onSignal(row, "notify::active") { _ in
                    state.draft.use(field, adw_switch_row_get_active(OpaquePointer(row)) != 0)
                    if let entry = rows[field.field] { gtk_editable_set_text(pl_editable(entry), state.draft[keyPath: field.field]) }
                }
                form.add(row, to: checklist)
                checklistRows.append(row)
            }
        }
        refresh()
        form.present(over: parent)
    }

    private static var checklistRows: [Widget] = []

    private static func label(_ field: DocumentInfoDraft.Filled) -> String {
        switch field {
        case .title: "Title"
        case .authors: "Authors"
        case .date: "Date Published"
        case .type: "Type"
        }
    }
}

/// Watches the models' requests for dialogs (the Mac views' alerts and sheets bound to them) and
/// shows each over the browser.
@MainActor
enum DialogPresenter {
    private static var model: CollectionModel { App.shared.collection }
    private static var browser: BrowserModel { BrowserWindow.shared.browser }
    private static var window: Widget { BrowserWindow.shared.window }
    private static var shown: Set<String> = []

    static func start() {
        observe { update() }
    }

    /// Shows a dialog once for a request that stays set until the dialog ends it.
    private static func once(_ key: String, _ present: Bool, _ show: () -> Void) {
        if present {
            guard !shown.contains(key) else { return }
            shown.insert(key)
            show()
        } else {
            shown.remove(key)
        }
    }

    private static func update() {
        once("choose", model.choosingDocuments) {
            FileChooser.open(title: "Choose articles to read: HTML, plain text or Markdown", accept: "Import",
                             filterName: "HTML, plain text or Markdown", suffixes: DocumentImport.fileTypes, multiple: true,
                             over: window) { urls in
                model.choosingDocuments = false
                if !urls.isEmpty { Task { await model.importDocuments(urls) } }
            }
        }
        once("address", model.askingForAddress) { askForAddress() }
        once("copy", model.copyToConfirm != nil) { if let direction = model.copyToConfirm { confirmCopy(direction) } }
        if let alert = model.alerts.first, !AlertQueue.showing {
            AlertQueue.show(alert, over: window) { if !model.alerts.isEmpty { model.alerts.removeFirst() } }
        }
        let deleting = browser.documentsToDelete
        once("delete", !deleting.isEmpty) {
            let one = deleting.count == 1
            Alert.show(
                one ? "Are you sure you want to delete “\(deleting[0].title)” from your collection?"
                    : "Are you sure you want to delete these \(deleting.count) documents from your collection?",
                one ? "Its current copy, its original, its images, its PDF, its paragraph cards and the cards made from them are deleted, and it leaves its dossiers."
                    : "Their current copies, their originals, their images, their PDFs, their paragraph cards and the cards made from them are deleted, and they leave their dossiers.",
                over: window,
                choices: [.init(id: "delete", title: one ? "Delete Document" : "Delete Documents", destructive: true) {
                    Task { await browser.delete(deleting) }
                }], cancel: true) { browser.documentsToDelete = [] }
        }
        let postponing = browser.documentsToPostpone
        once("postpone", !postponing.isEmpty) {
            let one = postponing.count == 1
            Alert.show(
                one ? "Are you sure you want to postpone “\(postponing[0].title)”?"
                    : "Are you sure you want to postpone these \(postponing.count) documents?",
                one ? "Its cards start over as new cards, suspended ones too, after all the other new cards: its paragraph cards in its order, then the cards made from them. Its mature cards that aren’t overdue keep their schedules. You can’t undo this."
                    : "Their cards start over as new cards, suspended ones too, after all the other new cards, one document after another: its paragraph cards in its order, then the cards made from them. Their mature cards that aren’t overdue keep their schedules. You can’t undo this.",
                over: window,
                choices: [.init(id: "postpone", title: Commands.postponeTitle(postponing), destructive: true) {
                    Task { await browser.postpone(postponing) }
                }], cancel: true) { browser.documentsToPostpone = [] }
        }
        let dossier = browser.dossierToDelete
        once("dossier", dossier != nil) {
            guard let dossier else { return }
            let kind = dossier.search == nil ? "dossier" : "Smart Dossier"
            Alert.show("Are you sure you want to delete the \(kind) \(browser.quotedName(of: .dossier(dossier.id)))?", "Its documents stay in your collection.",
                       over: window, choices: [.init(id: "delete", title: "Delete", destructive: true) {
                           browser.delete(dossier: dossier.id)
                       }], cancel: true) { browser.dossierToDelete = nil }
        }
        let several = browser.documentsToGetInfo
        once("several", !several.isEmpty) {
            Alert.show("Are you sure you want to edit information for multiple documents?", nil, over: window,
                       choices: [.init(id: "edit", title: "Edit Documents", suggested: true) {
                           Task { await browser.editInfo(of: several) }
                       }], cancel: true) { browser.documentsToGetInfo = [] }
        }
        if let draft = browser.infoDraft, InfoDialog.shownDraft != draft.id {
            InfoDialog.show(draft, suggestions: browser.infoValues, over: window, cancel: { browser.infoDraft = nil }) { draft in
                Task { await browser.saveInfo(draft) }
            }
        }
        let searchInfo = browser.searchInfo
        once("search-\(searchInfo?.id.uuidString ?? "")", searchInfo != nil) { if let searchInfo { SearchInfoDialog.show(searchInfo, over: window) } }
        once("severalDraft", browser.severalInfoDraft != nil) { if let draft = browser.severalInfoDraft { severalInfo(draft) } }
        once("reminder", browser.reminderDraft != nil) { if let draft = browser.reminderDraft { reminder(draft) } }
        once("citations", browser.citationsToExport != nil) {
            guard let citations = browser.citationsToExport else { return }
            FileChooser.save(title: "Export Citations", name: "Citations.bib", over: window) { url in
                do {
                    try Data(citations.text.utf8).write(to: url)
                } catch {
                    model.alerts.append(.init(title: "Couldn’t export the citations", message: error.localizedDescription))
                }
            }
            browser.citationsToExport = nil
        }
        let naming = browser.namingDossier
        once("naming-\(naming?.id ?? "")", naming != nil) { if let naming { rename(naming.id) } }
    }

    private static func askForAddress() {
        let dialog = adw_alert_dialog_new("Import from URL", "Enter the address of a web page, or of a text or Markdown file.")!
        let entry = gtk_entry_new()!
        gtk_entry_set_placeholder_text(pl_entry(entry), "https://")
        gtk_entry_set_activates_default(pl_entry(entry), 1)
        adw_alert_dialog_set_extra_child(pl_alertdialog(dialog), entry)
        adw_alert_dialog_add_response(pl_alertdialog(dialog), "cancel", "Cancel")
        adw_alert_dialog_add_response(pl_alertdialog(dialog), "import", "Import")
        adw_alert_dialog_set_response_appearance(pl_alertdialog(dialog), "import", ADW_RESPONSE_SUGGESTED)
        adw_alert_dialog_set_default_response(pl_alertdialog(dialog), "import")
        adw_alert_dialog_set_close_response(pl_alertdialog(dialog), "cancel")
        onSignalString(dialog, "response") { response in
            model.askingForAddress = false
            guard response == "import" else { return }
            let text = Gtk.entryText(entry).trimmed
            guard let url = URL(address: text), DocumentImport.isWebAddress(url) else {
                model.alerts.append(.init(title: "Couldn’t import “\(text)”", message: "A web address starts with http:// or https://."))
                return
            }
            Task { await model.importDocuments([url]) }
        }
        adw_dialog_present(pl_adwdialog(dialog), window)
        gtk_widget_grab_focus(entry)
    }

    private static func rename(_ id: String) {
        guard let dossier = browser.dossiers.first(where: { $0.id == id }) else { return }
        let dialog = adw_alert_dialog_new("Rename Dossier", nil)!
        let entry = gtk_entry_new()!
        gtk_editable_set_text(pl_editable(entry), dossier.name)
        gtk_entry_set_activates_default(pl_entry(entry), 1)
        adw_alert_dialog_set_extra_child(pl_alertdialog(dialog), entry)
        adw_alert_dialog_add_response(pl_alertdialog(dialog), "cancel", "Cancel")
        adw_alert_dialog_add_response(pl_alertdialog(dialog), "rename", "Rename")
        adw_alert_dialog_set_response_appearance(pl_alertdialog(dialog), "rename", ADW_RESPONSE_SUGGESTED)
        adw_alert_dialog_set_default_response(pl_alertdialog(dialog), "rename")
        adw_alert_dialog_set_close_response(pl_alertdialog(dialog), "cancel")
        onSignalString(dialog, "response") { response in
            if response == "rename" { browser.rename(id, to: Gtk.entryText(entry)) }
            if browser.namingDossier?.id == id { browser.namingDossier = nil }
        }
        adw_dialog_present(pl_adwdialog(dialog), window)
        gtk_editable_select_region(pl_editable(entry), 0, -1)
        gtk_widget_grab_focus(entry)
    }

    static func names(_ direction: CollectionModel.CopyDirection) -> (from: String, to: String) {
        direction == .fromAnki ? ("Anki", "Pilcrow") : ("Pilcrow", "Anki")
    }

    private static func confirmCopy(_ direction: CollectionModel.CopyDirection) {
        let (from, to) = names(direction)
        let dialog = adw_alert_dialog_new(
            "Copy the PBIR decks from \(from) to \(to)?",
            "\(to)’s Tier decks are replaced with \(from)’s, and \(from)’s document files are copied to \(to). "
                + "Both collections and their media folders are backed up first. "
                + "Quit Anki first: Pilcrow reads and writes Anki’s collection only while Anki is closed.")!
        var dropdown: Widget?
        let profiles = model.copyProfiles
        if profiles.count >= 2 {
            let names = profiles.map { strdup($0) } + [nil]
            let list = names.withUnsafeBufferPointer { gtk_string_list_new($0.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: UnsafePointer<CChar>?.self) }) }
            for name in names { free(name) }
            let picker = gtk_drop_down_new(pl_listmodel(list!.raw), nil)!
            gtk_drop_down_set_selected(pl_dropdown(picker), guint(profiles.firstIndex(of: model.copyProfile) ?? 0))
            let row = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 8, [Gtk.label("Anki profile:"), picker])
            adw_alert_dialog_set_extra_child(pl_alertdialog(dialog), row)
            dropdown = picker
        }
        adw_alert_dialog_add_response(pl_alertdialog(dialog), "cancel", "Cancel")
        adw_alert_dialog_add_response(pl_alertdialog(dialog), "copy", "Copy")
        adw_alert_dialog_set_response_appearance(pl_alertdialog(dialog), "copy", ADW_RESPONSE_SUGGESTED)
        adw_alert_dialog_set_default_response(pl_alertdialog(dialog), "copy")
        adw_alert_dialog_set_close_response(pl_alertdialog(dialog), "cancel")
        onSignalString(dialog, "response") { response in
            if let dropdown {
                let index = Int(gtk_drop_down_get_selected(pl_dropdown(dropdown)))
                if profiles.indices.contains(index) { model.copyProfile = profiles[index] }
            }
            let profile = model.copyProfile
            model.copyToConfirm = nil
            guard response == "copy" else { return }
            Task { await copyDecks(direction, profile: profile) }
        }
        adw_dialog_present(pl_adwdialog(dialog), window)
    }

    private static func copyDecks(_ direction: CollectionModel.CopyDirection, profile: String) async {
        let (from, to) = names(direction)
        do {
            let summary = try await model.copyDecks(direction, profile: profile)
            var lines = ["\(summary.copied.joined(separator: ", ")): \(plural(summary.cards, "card"))."]
            if !summary.emptied.isEmpty {
                let emptied = summary.emptied.joined(separator: ", ")
                lines.append(summary.emptied.count == 1
                    ? "\(emptied) is empty, as \(from)’s PBIR deck has no \(emptied)."
                    : "\(emptied) are empty, as \(from)’s PBIR deck doesn’t have them.")
            }
            lines.append(summary.documentFiles == 1 ? "1 document file was copied." : "\(summary.documentFiles.formatted()) document files were copied.")
            lines.append("The backups are in \(summary.backup.path).")
            model.alerts.append(.init(title: "Copied the PBIR decks from \(from) to \(to)", message: lines.joined(separator: " ")))
        } catch {
            model.alerts.append(.init(title: "Couldn’t copy the PBIR decks from \(from) to \(to)", message: error.localizedDescription))
        }
    }

    private static func severalInfo(_ start: BrowserModel.SeveralInfoDraft) {
        final class State { var draft: BrowserModel.SeveralInfoDraft; init(_ d: BrowserModel.SeveralInfoDraft) { draft = d } }
        let state = State(start)
        var form: FormDialog!
        form = FormDialog(title: "Get Info", confirm: "Save") {
            let draft = state.draft
            Task { await browser.saveInfo(draft) }
        }
        form.onCancel = { browser.severalInfoDraft = nil }
        let group = form.group("\(start.documentIDs.count) Documents")
        let fields: [(String, BrowserModel.SeveralInfoDraft.Field)] = [
            ("Authors", .author), ("Date Published (YYYY-MM-DD or YYYY)", .date), ("Subject", .subject),
            ("Classification", .classification), ("Type", .type),
        ]
        for (title, field) in fields {
            let shownTitle = start.mixed.contains(field) ? "\(title) (Mixed)" : title
            _ = form.entry(shownTitle, start.values[field, default: ""], in: group) { text in
                state.draft.values[field] = text
                Gtk.enable(form.confirm, state.draft.dateIsValid)
            }
        }
        form.present(over: window)
    }

    private static func reminder(_ start: BrowserModel.ReminderDraft) {
        final class State { var draft: BrowserModel.ReminderDraft; init(_ d: BrowserModel.ReminderDraft) { draft = d } }
        let state = State(start)
        var form: FormDialog!
        form = FormDialog(title: "Set Reminder", confirm: "Set Reminder") {
            let draft = state.draft
            Task { await browser.setReminder(draft) }
        }
        form.onCancel = { browser.reminderDraft = nil }
        let group = form.group("Set a reminder for “\(start.document.title)”")
        let summary = form.group()
        let perDay = Gtk.label("", xalign: 0, wrap: true)
        let explanation = Gtk.label(
            "The \(plural(start.cards, "card")) you haven’t studied \(start.cards == 1 ? "becomes" : "become") due on these days, in their order in the document. The cards you have studied keep their schedules.",
            classes: ["dim-label"], xalign: 0, wrap: true)
        form.add(Gtk.box(GTK_ORIENTATION_VERTICAL, spacing: 8, [perDay, explanation]), to: summary)
        let today = Calendar.current.startOfDay(for: .now)
        var fromRow: DateRow!, toRow: DateRow!
        func updated() {
            if state.draft.last < state.draft.first {
                state.draft.last = state.draft.first
                toRow.set(state.draft.last)
            }
            let average = Double(state.draft.cards) / Double(state.draft.days)
            let number = average.formatted(.number.precision(.fractionLength(0...1)))
            Gtk.setText(perDay, "About \(number) \(average == 1 ? "card" : "cards") a day, over \(plural(state.draft.days, "day")).")
        }
        fromRow = DateRow("From", start.first, minimum: { today }) { date in state.draft.first = date; updated() }
        toRow = DateRow("To", start.last, minimum: { state.draft.first }) { date in state.draft.last = date; updated() }
        form.add(fromRow.row, to: group)
        form.add(toRow.row, to: group)
        updated()
        form.present(over: window)
    }
}

/// A row with a date, chosen on a calendar in a popover (the Mac's DatePicker).
@MainActor
final class DateRow {
    let row: Widget
    private let button: Widget
    private let calendar: Widget
    private let minimum: () -> Date
    private let changed: (Date) -> Void
    private var updating = false

    init(_ title: String, _ date: Date, minimum: @escaping () -> Date, changed: @escaping (Date) -> Void) {
        self.minimum = minimum
        self.changed = changed
        row = adw_action_row_new()
        adw_preferences_row_set_title(pl_prefrow(row), title)
        button = gtk_menu_button_new()
        gtk_widget_set_valign(button, GTK_ALIGN_CENTER)
        calendar = gtk_calendar_new()
        let popover = gtk_popover_new()!
        gtk_popover_set_child(pl_popover(popover), calendar)
        gtk_menu_button_set_popover(pl_menubutton(button), popover)
        adw_action_row_add_suffix(pl_actionrow(row), button)
        set(date)
        onSignal(calendar, "day-selected") { [weak self] in self?.picked() }
    }

    func set(_ date: Date) {
        updating = true
        gtk_menu_button_set_label(pl_menubutton(button), date.formatted(date: .abbreviated, time: .omitted))
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let gdate = g_date_time_new_local(Int32(parts.year!), Int32(parts.month!), Int32(parts.day!), 12, 0, 0)
        gtk_calendar_select_day(pl_calendar(calendar), gdate)
        g_date_time_unref(gdate)
        updating = false
    }

    private func picked() {
        guard !updating, let gdate = gtk_calendar_get_date(pl_calendar(calendar)) else { return }
        defer { g_date_time_unref(gdate) }
        var parts = DateComponents()
        parts.year = Int(g_date_time_get_year(gdate))
        parts.month = Int(g_date_time_get_month(gdate))
        parts.day = Int(g_date_time_get_day_of_month(gdate))
        guard var date = Calendar.current.date(from: parts) else { return }
        if date < Calendar.current.startOfDay(for: minimum()) { date = minimum() }
        set(date)
        changed(date)
    }
}

/// What a BibTeX entry type is called as a document's type (the Mac app's Citations.swift; its
/// names are kept in the collection's media folder, so both apps share them).
struct CitationTypeName: Hashable, Identifiable {
    let entryType: String
    var type: String
    var id: String { entryType }

    static let defaults: [CitationTypeName] = [
        ("article", "Article"), ("book", "Book"), ("mvbook", "Book"), ("inbook", "Book Chapter"),
        ("bookinbook", "Book"), ("suppbook", "Supplement"), ("booklet", "Booklet"), ("collection", "Collection"),
        ("mvcollection", "Collection"), ("incollection", "Book Chapter"), ("suppcollection", "Supplement"),
        ("dataset", "Dataset"), ("manual", "Manual"), ("misc", ""), ("online", "Online Resource"),
        ("patent", "Patent"), ("periodical", "Periodical Issue"), ("suppperiodical", "Supplement"),
        ("proceedings", "Proceedings"), ("mvproceedings", "Proceedings"), ("inproceedings", "Conference Paper"),
        ("reference", "Reference Work"), ("mvreference", "Reference Work"), ("inreference", "Reference Article"),
        ("report", "Report"), ("software", "Software"), ("thesis", "Thesis"), ("unpublished", "Unpublished Work"),
        ("conference", "Conference Paper"), ("electronic", "Online Resource"), ("mastersthesis", "Master’s Thesis"),
        ("phdthesis", "PhD Thesis"), ("techreport", "Technical Report"), ("www", "Online Resource"),
    ].map { CitationTypeName(entryType: $0.0, type: $0.1) }

    @MainActor
    static var saved: [CitationTypeName] {
        get {
            let changed = CollectionModel.media.citationTypeNames
            return defaults.map { CitationTypeName(entryType: $0.entryType, type: changed[$0.entryType] ?? $0.type) }
        }
        set {
            let changed = zip(defaults, newValue).filter { $0.type != $1.type }.map { ($1.entryType, $1.type) }
            try? CollectionModel.media.setCitationTypeNames(Dictionary(uniqueKeysWithValues: changed))
        }
    }

    @MainActor
    static func type(for entryType: String) -> String? {
        saved.first { $0.entryType == entryType.lowercased() }.map(\.type.trimmed).flatMap { $0.isEmpty ? nil : $0 }
    }
}

extension IRCitation.ReadError {
    var explanation: String {
        switch self {
        case .noEntry: "It doesn’t have a BibTeX reference."
        case .severalEntries(let count):
            "It has \(count) references. Choose a file with only this document’s reference."
        }
    }
}


/// Get Info for a search (the Mac app's SearchInfoSheet): its name, and the search Anki makes of it, as
/// Anki's browser shows it, to be selected or copied and searched for in Anki. Nothing in it is edited,
/// so it has the header bar's close button alone, as a GNOME dialog that only shows something.
@MainActor
enum SearchInfoDialog {
    static func show(_ info: BrowserModel.SearchInfo, over parent: Widget?) {
        let browser = BrowserWindow.shared.browser
        let dialog = adw_dialog_new()!
        adw_dialog_set_title(dialog, "Get Info")
        adw_dialog_set_content_width(dialog, 520)
        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(pl_toolbarview(toolbar), adw_header_bar_new())
        let page = adw_preferences_page_new()!
        let group = adw_preferences_group_new()!
        adw_preferences_group_set_title(pl_prefgroup(group), Gtk.markup(info.name))
        if let search = info.search {
            let row = adw_action_row_new()!
            adw_preferences_row_set_title(pl_prefrow(row), "Query")
            adw_action_row_set_subtitle(pl_actionrow(row), Gtk.markup(search))
            adw_action_row_set_subtitle_selectable(pl_actionrow(row), 1)
            // Shown as a value, under its name, as libadwaita's property rows show one.
            gtk_widget_add_css_class(row, "property")
            let copy = Gtk.button(icon: "edit-copy-symbolic", tooltip: "Copy", classes: ["flat"]) {
                gdk_clipboard_set_text(gtk_widget_get_clipboard(row), search)
            }
            gtk_widget_set_valign(copy, GTK_ALIGN_CENTER)
            adw_action_row_add_suffix(pl_actionrow(row), copy)
            adw_preferences_group_add(pl_prefgroup(group), row)
        } else {
            adw_preferences_group_set_description(
                pl_prefgroup(group), Gtk.markup("Anki can’t search for what this page shows, so the search has no query."))
        }
        adw_preferences_page_add(pl_prefpage(page), pl_prefgroup(group))
        adw_toolbar_view_set_content(pl_toolbarview(toolbar), page)
        adw_dialog_set_child(dialog, toolbar)
        onSignal(dialog, "closed") { browser.searchInfo = nil }
        adw_dialog_present(dialog, parent)
    }
}
