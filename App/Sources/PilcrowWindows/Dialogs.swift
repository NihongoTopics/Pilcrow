import AnkiCore
import Foundation

/// One row of a form: the fields the page draws it from, and what to run when the person changes it
/// (the value as the page posts it) or presses its buttons.
struct FormRow {
    struct Action {
        let id: String
        let title: String
        var enabled = true
        var copy: String?
        var run: () -> Void = {}

        var fields: [String: Any] {
            var fields: [String: Any] = ["id": id, "title": title, "enabled": enabled]
            if let copy { fields["copy"] = copy }
            return fields
        }
    }

    var fields: [String: Any]
    var handlers: [String: (Any?) -> Void] = [:]
    var id: String { fields["id"] as! String }

    private static func bool(_ value: Any?) -> Bool? { (value as? Bool) ?? (value as? NSNumber)?.boolValue }

    static func text(_ id: String, _ title: String, _ value: String, placeholder: String? = nil, error: Bool = false,
                     autofocus: Bool = false, select: Bool = false, changed: @escaping (String) -> Void = { _ in }) -> FormRow {
        var fields: [String: Any] = ["id": id, "kind": "text", "title": title, "value": value, "error": error,
                                     "autofocus": autofocus, "select": select]
        if let placeholder { fields["placeholder"] = placeholder }
        return FormRow(fields: fields, handlers: [id: { if let text = $0 as? String { changed(text) } }])
    }

    static func multiline(_ id: String, _ value: String, changed: @escaping (String) -> Void) -> FormRow {
        FormRow(fields: ["id": id, "kind": "multiline", "title": "", "value": value],
                handlers: [id: { if let text = $0 as? String { changed(text) } }])
    }

    static func date(_ id: String, _ title: String, _ value: Date, minimum: Date?, changed: @escaping (Date) -> Void) -> FormRow {
        var fields: [String: Any] = ["id": id, "kind": "date", "title": title, "value": FormDate.string(value)]
        if let minimum { fields["min"] = FormDate.string(minimum) }
        return FormRow(fields: fields, handlers: [id: { if let text = $0 as? String, let date = FormDate.date(text) { changed(date) } }])
    }

    static func check(_ id: String, _ title: String, _ on: Bool, subtitle: String? = nil, switch asSwitch: Bool = false,
                      changed: @escaping (Bool) -> Void) -> FormRow {
        var fields: [String: Any] = ["id": id, "kind": "check", "title": title, "value": on, "switch": asSwitch]
        if let subtitle { fields["subtitle"] = subtitle }
        return FormRow(fields: fields, handlers: [id: { if let on = bool($0) { changed(on) } }])
    }

    /// A number in a range. With `toggle`, a check box before the title turns it on or off (`toggled`).
    static func number(_ id: String, _ title: String, _ value: Double, in range: ClosedRange<Double>, step: Double = 1,
                       digits: Int = 0, unit: String? = nil, toggle: Bool? = nil, toggled: @escaping (Bool) -> Void = { _ in },
                       changed: @escaping (Double) -> Void) -> FormRow {
        var fields: [String: Any] = ["id": id, "kind": "number", "title": title, "value": value, "min": range.lowerBound,
                                     "max": range.upperBound, "step": step, "digits": digits]
        if let unit { fields["unit"] = unit }
        var handlers: [String: (Any?) -> Void] = [id: { if let number = ($0 as? NSNumber)?.doubleValue { changed(number) } }]
        if let toggle {
            fields["toggle"] = toggle
            handlers[id + ".on"] = { if let on = bool($0) { toggled(on) } }
        }
        return FormRow(fields: fields, handlers: handlers)
    }

    static func choice(_ id: String, _ title: String, _ options: [String], selected: Int, changed: @escaping (Int) -> Void) -> FormRow {
        FormRow(fields: ["id": id, "kind": "choice", "title": title, "options": options, "selected": selected],
                handlers: [id: { if let index = ($0 as? NSNumber)?.intValue { changed(index) } }])
    }

    static func button(_ id: String, _ title: String, label: String, enabled: Bool = true, pressed: @escaping () -> Void) -> FormRow {
        FormRow(fields: ["id": id, "kind": "button", "title": title, "label": label, "enabled": enabled],
                handlers: [id: { _ in pressed() }])
    }

    /// Text on its own (`text`), or a title with values at the right (`values`).
    static func label(_ id: String, _ title: String = "", subtitle: String? = nil, text: String? = nil,
                      values: [String]? = nil, dim: Bool = false) -> FormRow {
        var fields: [String: Any] = ["id": id, "kind": "label", "title": title, "dim": dim]
        if let subtitle { fields["subtitle"] = subtitle }
        if let text { fields["text"] = text }
        if let values { fields["values"] = values }
        return FormRow(fields: fields)
    }

    /// A row with a name, a value under it (`property`) or a subtitle, and buttons.
    static func file(_ id: String, _ title: String, subtitle: String = "", property: Bool = false, actions: [Action]) -> FormRow {
        var handlers: [String: (Any?) -> Void] = [:]
        let buttons = actions.map { action in
            let key = id + "." + action.id
            if action.copy == nil { handlers[key] = { _ in action.run() } }
            var fields = action.fields
            fields["id"] = key
            return fields
        }
        return FormRow(fields: ["id": id, "kind": "file", "title": title, "subtitle": subtitle, "property": property,
                                "actions": buttons], handlers: handlers)
    }
}

struct FormGroup {
    var id: String
    var title: String?
    var description: String?
    var button: FormRow.Action?
    var rows: [FormRow] = []
    var hidden = false

    var fields: [String: Any] {
        var fields: [String: Any] = ["id": id, "rows": rows.map(\.fields), "hidden": hidden]
        if let title { fields["title"] = title }
        if let description { fields["description"] = description }
        if let button { fields["button"] = button.fields }
        return fields
    }
}

enum FormDate {
    static func string(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    static func date(_ text: String) -> Date? {
        let numbers = text.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
    }
}

/// A window with groups of rows drawn from data in a web view (FormPage), and Cancel and a confirming
/// button at its foot, as the Mac app's sheets with a form. It is modal to the window it is shown over
/// (that window is disabled until it closes); Escape cancels, Return confirms.
@MainActor
final class FormDialog {
    private static var open: [FormDialog] = []

    private let web = WebView()
    private(set) var window: NativeWindow?
    private let title: String
    private let heading: String?
    private let message: String?
    private let confirmTitle: String?
    private let cancelTitle: String?
    private let width: Int
    private let height: Int
    private let modal: Bool
    private let onConfirm: () -> Void
    private var pages: [(id: String, title: String)] = [("page", "")]
    private var groups: [(page: String, group: FormGroup)] = []
    private var handlers: [String: (Any?) -> Void] = [:]
    private var ready = false
    private var pending: [String] = []
    private var finished = false
    private(set) var confirmEnabled = true
    var onCancel: () -> Void = {}

    init(title: String, heading: String? = nil, message: String? = nil, confirm: String?, cancel: String? = "Cancel",
         width: Int = 480, height: Int = 600, modal: Bool = true, onConfirm: @escaping () -> Void = {}) {
        self.title = title
        self.heading = heading
        self.message = message
        confirmTitle = confirm
        cancelTitle = cancel
        self.width = width
        self.height = height
        self.modal = modal
        self.onConfirm = onConfirm
        web.addMessageHandler("form") { [weak self] text in self?.receive(text) }
    }

    /// Pages, each with a tab, for a form with more than one.
    func setPages(_ pages: [(id: String, title: String)]) { self.pages = pages }

    func add(_ group: FormGroup, page: String? = nil) {
        groups.append((page ?? pages[0].id, group))
        register(group)
    }

    /// Draws a group again with `rows` (and sets its description and visibility).
    func replace(group id: String, rows: [FormRow], hidden: Bool = false) {
        guard let index = groups.firstIndex(where: { $0.group.id == id }) else { return }
        for row in groups[index].group.rows {
            for id in row.handlers.keys { handlers.removeValue(forKey: id) }
        }
        groups[index].group.rows = rows
        groups[index].group.hidden = hidden
        register(groups[index].group)
        send("form.group(\(Self.json(groups[index].group.fields)));")
    }

    /// Changes fields of a row already drawn: "value", "error", "text", "values", "subtitle", "min", "enabled".
    func patch(_ id: String, _ fields: [String: Any]) {
        send("form.patch(\(Self.json(id)), \(Self.json(fields)));")
    }

    /// Whether the confirming button can be pressed.
    func enable(confirm on: Bool) {
        confirmEnabled = on
        send("form.enable(\(on));")
    }

    func present(over parent: Widget?) {
        if let window {
            window.present()
            return
        }
        let owner = parent.flatMap { ($0 as? NativeWindow) ?? $0.window }
        let window = NativeWindow(title: title, width: width, height: height, menuBar: false, owner: owner, modal: modal && owner != nil)
        self.window = window
        window.content = web.widget
        window.onCloseRequest = { [weak self] in
            self?.finish(confirmed: false, closingWindow: true)
            return true
        }
        Self.open.append(self)
        var state: [String: Any] = [
            "pages": pages.map { page in
                ["id": page.id, "title": page.title, "groups": groups.filter { $0.page == page.id }.map(\.group.fields)]
            },
        ]
        if let heading { state["heading"] = heading }
        if let message { state["message"] = message }
        if let confirmTitle { state["confirm"] = confirmTitle }
        if let cancelTitle { state["cancel"] = cancelTitle }
        web.load(html: FormPage.html(state), baseURL: nil)
        window.present()
        web.focus()
    }

    func close() { finish(confirmed: false) }

    private func finish(confirmed: Bool, closingWindow: Bool = false) {
        guard !finished else { return }
        finished = true
        Self.open.removeAll { $0 === self }
        handlers.removeAll()
        groups.removeAll()
        pending.removeAll()
        if confirmed { onConfirm() } else { onCancel() }
        if !closingWindow { window?.close() }
        window = nil
    }

    private func register(_ group: FormGroup) {
        for row in group.rows { handlers.merge(row.handlers) { $1 } }
        if let button = group.button { handlers[button.id] = { _ in button.run() } }
    }

    private func send(_ script: String) {
        if ready { web.run(script) } else { pending.append(script) }
    }

    private func receive(_ text: String) {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = message["type"] as? String
        else { return }
        switch type {
        case "ready":
            ready = true
            for script in pending { web.run(script) }
            pending = []
        case "change", "click":
            if let id = message["id"] as? String { handlers[id]?(message["value"]) }
        case "confirm":
            if confirmEnabled { finish(confirmed: true) }
        case "cancel":
            finish(confirmed: false)
        default: break
        }
    }

    private static func json(_ value: Any) -> String {
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

/// Get Info for one document (the Mac app's DocumentInfoSheet): its info, its PDF and its citation.
@MainActor
enum InfoDialog {
    private(set) static var shownDraft: String?

    private static let fields: [(id: String, title: String, path: WritableKeyPath<DocumentInfoDraft, String>)] = [
        ("title", "Title", \.title),
        ("author", "Authors", \.author),
        ("date", "Date Published (YYYY-MM-DD or YYYY)", \.date),
        ("subject", "Subject", \.subject),
        ("classification", "Classification", \.classification),
        ("source", "Source", \.source),
        ("type", "Type", \.type),
    ]

    static func show(_ start: DocumentInfoDraft, suggestions: InfoValues, over parent: Widget?, cancel: @escaping () -> Void,
                     save: @escaping (DocumentInfoDraft) -> Void) {
        shownDraft = start.id
        final class State { var draft: DocumentInfoDraft; init(_ draft: DocumentInfoDraft) { self.draft = draft } }
        let state = State(start)
        var form: FormDialog!
        form = FormDialog(title: "Get Info", confirm: "Save", height: 760) {
            shownDraft = nil
            save(state.draft)
        }
        form.onCancel = {
            shownDraft = nil
            cancel()
        }
        func validate() {
            form.enable(confirm: state.draft.dateIsValid)
            form.patch("date", ["error": !state.draft.dateIsValid])
        }
        func fill() {
            for field in fields { form.patch(field.id, ["value": state.draft[keyPath: field.path]]) }
            validate()
        }

        var info = FormGroup(id: "info", title: start.shownTitle)
        for field in fields {
            info.rows.append(.text(field.id, field.title, start[keyPath: field.path], autofocus: field.id == "title") { text in
                state.draft[keyPath: field.path] = text
                if field.id == "date" { validate() }
            })
        }
        form.add(info)
        form.add(FormGroup(id: "comments", title: "Comments", rows: [
            .multiline("comments", start.comments) { state.draft.comments = $0 },
        ]))
        form.add(FormGroup(id: "attachments", title: "Attachments"))
        form.add(FormGroup(id: "checklist", title: "Filled in from the citation", hidden: true))

        func refresh() {
            var attachments: [FormRow] = []
            if let file = state.draft.pdf.file(.pdf, of: state.draft.id) {
                attachments.append(.file("pdf", "PDF", subtitle: file.lastPathComponent, actions: [
                    .init(id: "open", title: "Open") {
                        DocumentWindowController.show(.init(title: state.draft.shownTitle, copy: .pdf, file: file))
                    },
                    .init(id: "remove", title: "Remove") { state.draft.pdf = .absent; refresh() },
                ]))
            } else {
                attachments.append(.file("pdf", "PDF", actions: [
                    .init(id: "add", title: "Add PDF…") {
                        FileChooser.open(title: "Choose a PDF for the document", accept: "Add", filterName: "PDF", suffixes: ["pdf"],
                                         multiple: false, over: form.window) { files in
                            if let file = files.first { state.draft.pdf = .chosen(file); refresh() }
                        }
                    },
                ]))
            }
            if let file = state.draft.citation.file(.citation, of: state.draft.id) {
                attachments.append(.file("citation", "Citation",
                                         subtitle: state.draft.citationKey ?? file.deletingPathExtension().lastPathComponent, actions: [
                    .init(id: "remove", title: "Remove") {
                        state.draft.removeCitation()
                        fill()
                        refresh()
                    },
                ]))
            } else {
                attachments.append(.file("citation", "Citation", actions: [
                    .init(id: "add", title: "Add Citation File…") {
                        FileChooser.open(title: "Choose a BibTeX file with the document’s reference", accept: "Add",
                                         filterName: "BibTeX", suffixes: ["bib", "bibtex", "txt"], multiple: false,
                                         over: form.window) { files in
                            guard let file = files.first else { return }
                            do {
                                let citation = try IRCitation(contentsOf: file)
                                state.draft.choose(citation: file, citation, type: CitationTypeName.type(for: citation.entryType))
                                fill()
                                refresh()
                            } catch let error as IRCitation.ReadError {
                                Alert.show("Pilcrow can’t add “\(file.lastPathComponent)”", error.explanation, over: form.window)
                            } catch {
                                Alert.show("Pilcrow can’t add “\(file.lastPathComponent)”", error.localizedDescription, over: form.window)
                            }
                        }
                    },
                ]))
            }
            form.replace(group: "attachments", rows: attachments)

            // The fields the citation filled in, each with a switch that puts back what was there.
            let filled = state.draft.checklist
            form.replace(group: "checklist", rows: filled.enumerated().map { index, field in
                .check("use\(index)", label(field), state.draft.uses(field), switch: true) { on in
                    state.draft.use(field, on)
                    if let row = fields.first(where: { $0.path == field.field }) {
                        form.patch(row.id, ["value": state.draft[keyPath: field.field]])
                    }
                    validate()
                }
            }, hidden: filled.isEmpty)
        }
        refresh()
        form.present(over: parent)
    }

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

    /// The dossier whose Rename Dossier box is open; nil again once it closes, so the same dossier can be
    /// renamed again.
    private static var namingShown: String?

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
        // The sidebar renames a dossier it has just made, or one renamed there, in its row.
        let naming = browser.namingDossier.flatMap { $0.inSidebar ? nil : $0.id }
        if naming != namingShown {
            namingShown = naming
            if let naming { rename(naming) }
        }
    }

    private static func askForAddress() {
        final class State { var text = "" }
        let state = State()
        let form = FormDialog(title: "Import from URL", message: "Enter the address of a web page, or of a text or Markdown file.",
                              confirm: "Import", width: 460, height: 230) {
            model.askingForAddress = false
            let text = state.text.trimmed
            guard let url = URL(address: text), DocumentImport.isWebAddress(url) else {
                model.alerts.append(.init(title: "Couldn’t import “\(text)”", message: "A web address starts with http:// or https://."))
                return
            }
            Task { await model.importDocuments([url]) }
        }
        form.onCancel = { model.askingForAddress = false }
        form.add(FormGroup(id: "address", rows: [
            .text("address", "", "", placeholder: "https://", autofocus: true) { state.text = $0 },
        ]))
        form.present(over: window)
    }

    private static func rename(_ id: String) {
        guard let dossier = browser.dossiers.first(where: { $0.id == id }) else { return }
        final class State { var text = "" }
        let state = State()
        state.text = dossier.name
        let ended = {
            if browser.namingDossier?.id == id { browser.namingDossier = nil }
        }
        let form = FormDialog(title: "Rename Dossier", confirm: "Rename", width: 420, height: 190) {
            browser.rename(id, to: state.text)
            ended()
        }
        form.onCancel = ended
        form.add(FormGroup(id: "name", rows: [
            .text("name", "", dossier.name, autofocus: true, select: true) { state.text = $0 },
        ]))
        form.present(over: window)
    }

    static func names(_ direction: CollectionModel.CopyDirection) -> (from: String, to: String) {
        direction == .fromAnki ? ("Anki", "Pilcrow") : ("Pilcrow", "Anki")
    }

    private static func confirmCopy(_ direction: CollectionModel.CopyDirection) {
        let (from, to) = names(direction)
        let profiles = model.copyProfiles
        final class State { var index = 0 }
        let state = State()
        state.index = profiles.firstIndex(of: model.copyProfile) ?? 0
        let finish: () -> String = {
            if profiles.indices.contains(state.index), profiles.count >= 2 { model.copyProfile = profiles[state.index] }
            let profile = model.copyProfile
            model.copyToConfirm = nil
            return profile
        }
        let form = FormDialog(
            title: "Copy PBIR Decks",
            heading: "Copy the PBIR decks from \(from) to \(to)?",
            message: "\(to)’s Tier decks are replaced with \(from)’s, and \(from)’s document files are copied to \(to). "
                + "Both collections and their media folders are backed up first. "
                + "Quit Anki first: Pilcrow reads and writes Anki’s collection only while Anki is closed.",
            confirm: "Copy", width: 520, height: profiles.count >= 2 ? 360 : 300) {
            let profile = finish()
            Task { await copyDecks(direction, profile: profile) }
        }
        form.onCancel = { _ = finish() }
        if profiles.count >= 2 {
            form.add(FormGroup(id: "profile", rows: [
                .choice("profile", "Anki profile:", profiles, selected: state.index) { state.index = $0 },
            ]))
        }
        form.present(over: window)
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
        form = FormDialog(title: "Get Info", confirm: "Save", height: 480) {
            let draft = state.draft
            Task { await browser.saveInfo(draft) }
        }
        form.onCancel = { browser.severalInfoDraft = nil }
        let fields: [(String, BrowserModel.SeveralInfoDraft.Field)] = [
            ("Authors", .author), ("Date Published (YYYY-MM-DD or YYYY)", .date), ("Subject", .subject),
            ("Classification", .classification), ("Type", .type),
        ]
        var group = FormGroup(id: "fields", title: "\(start.documentIDs.count) Documents")
        for (index, (title, field)) in fields.enumerated() {
            let shownTitle = start.mixed.contains(field) ? "\(title) (Mixed)" : title
            group.rows.append(.text("field\(index)", shownTitle, start.values[field, default: ""], autofocus: index == 0) { text in
                state.draft.values[field] = text
                let valid = state.draft.dateIsValid
                form.enable(confirm: valid)
                form.patch("field1", ["error": !valid])
            })
        }
        form.add(group)
        form.present(over: window)
    }

    private static func reminder(_ start: BrowserModel.ReminderDraft) {
        final class State { var draft: BrowserModel.ReminderDraft; init(_ d: BrowserModel.ReminderDraft) { draft = d } }
        let state = State(start)
        var form: FormDialog!
        form = FormDialog(title: "Set Reminder", confirm: "Set Reminder", height: 460) {
            let draft = state.draft
            Task { await browser.setReminder(draft) }
        }
        form.onCancel = { browser.reminderDraft = nil }
        let today = Calendar.current.startOfDay(for: .now)
        var fromRow: DateRow!, toRow: DateRow!
        func updated() {
            if state.draft.last < state.draft.first {
                state.draft.last = state.draft.first
                toRow.set(state.draft.last)
            }
            toRow.updateMinimum()
            let average = Double(state.draft.cards) / Double(state.draft.days)
            let number = average.formatted(.number.precision(.fractionLength(0...1)))
            form.patch("perDay", ["text": "About \(number) \(average == 1 ? "card" : "cards") a day, over \(plural(state.draft.days, "day"))."])
        }
        fromRow = DateRow("from", "From", start.first, minimum: { today }) { date in state.draft.first = date; updated() }
        toRow = DateRow("to", "To", start.last, minimum: { state.draft.first }) { date in state.draft.last = date; updated() }
        fromRow.form = { form }
        toRow.form = { form }
        form.add(FormGroup(id: "dates", title: "Set a reminder for “\(start.document.title)”", rows: [fromRow.row, toRow.row]))
        let average = Double(start.cards) / Double(start.days)
        let number = average.formatted(.number.precision(.fractionLength(0...1)))
        form.add(FormGroup(id: "summary", rows: [
            .label("perDay", text: "About \(number) \(average == 1 ? "card" : "cards") a day, over \(plural(start.days, "day"))."),
            .label("explanation", text:
                "The \(plural(start.cards, "card")) you haven’t studied \(start.cards == 1 ? "becomes" : "become") due on these days, in their order in the document. The cards you have studied keep their schedules.",
                dim: true),
        ]))
        form.present(over: window)
    }
}

/// A row with a date, chosen in the date input's calendar (the Mac's DatePicker).
@MainActor
final class DateRow {
    private let id: String
    private let minimum: () -> Date
    private let changed: (Date) -> Void
    private let title: String
    private var date: Date
    var form: () -> FormDialog? = { nil }

    init(_ id: String, _ title: String, _ date: Date, minimum: @escaping () -> Date, changed: @escaping (Date) -> Void) {
        self.id = id
        self.title = title
        self.date = date
        self.minimum = minimum
        self.changed = changed
    }

    var row: FormRow {
        .date(id, title, date, minimum: Calendar.current.startOfDay(for: minimum())) { [weak self] picked in self?.picked(picked) }
    }

    func set(_ date: Date) {
        self.date = date
        form()?.patch(id, ["value": FormDate.string(date)])
    }

    /// The earliest date the calendar offers, as the minimum is now.
    func updateMinimum() {
        form()?.patch(id, ["min": FormDate.string(Calendar.current.startOfDay(for: minimum()))])
    }

    private func picked(_ picked: Date) {
        var date = picked
        if date < Calendar.current.startOfDay(for: minimum()) { date = minimum() }
        set(date)
        changed(date)
    }
}

/// Get Info for a search (the Mac app's SearchInfoSheet): its name, and the search Anki makes of it, as
/// Anki's browser shows it, to be selected or copied and searched for in Anki. Nothing in it is edited,
/// so it has Close alone.
@MainActor
enum SearchInfoDialog {
    static func show(_ info: BrowserModel.SearchInfo, over parent: Widget?) {
        let browser = BrowserWindow.shared.browser
        let form = FormDialog(title: "Get Info", confirm: nil, cancel: "Close", width: 520, height: 280)
        form.onCancel = { browser.searchInfo = nil }
        if let search = info.search {
            form.add(FormGroup(id: "search", title: info.name, rows: [
                .file("query", "Query", subtitle: search, property: true, actions: [.init(id: "copy", title: "Copy", copy: search)]),
            ]))
        } else {
            form.add(FormGroup(id: "search", title: info.name,
                               description: "Anki can’t search for what this page shows, so the search has no query."))
        }
        form.present(over: parent)
    }
}
