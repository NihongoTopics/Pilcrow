import AnkiCore
import CGtk
import Foundation

/// The study window (the Mac app's ContentView and ReviewView): the card's page; under it a toolbar
/// with Infinite Review at the start, Flip or the five answers in the middle and the answer timer at
/// the end; and in the header bar Source Text, the paragraph commands, the format commands, Create
/// and Bookmark, as the Mac window's toolbar has them.
@MainActor
final class StudyWindow {
    static let shared = StudyWindow()

    let window: UnsafeMutablePointer<GtkWidget>
    private let stack: Widget
    private let cardBox: Widget
    private let doneTitle: Widget
    private let failedPage: Widget
    private let errorPage: Widget
    private let flip: Widget
    private let answers: Widget
    private let infinite: Widget
    private let timer: Widget
    private let toolbarView: Widget
    private let bookmarkButton: Widget
    private var shownReview: ObjectIdentifier?
    private var opened = false

    private var model: CollectionModel { App.shared.collection }

    private init() {
        window = gtk_application_window_new(App.shared.application)
        gtk_window_set_title(pl_window(window), "Study")
        gtk_window_set_default_size(pl_window(window), 1000, 700)
        gtk_window_set_hide_on_close(pl_window(window), 1)
        gtk_application_window_set_show_menubar(pl_appwindow(window), 1)

        let header = gtk_header_bar_new()!
        let source = Gtk.button(icon: "text-x-generic-symbolic", tooltip: "Source Text", action: "app.source-text")
        gtk_header_bar_pack_start(pl_headerbar(header), source)
        let paragraph = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, [
            Gtk.button(icon: "go-up-symbolic", tooltip: "Merge Previous", action: "app.merge-previous"),
            Gtk.button(icon: "go-down-symbolic", tooltip: "Merge Next", action: "app.merge-next"),
            Gtk.button(icon: "edit-cut-symbolic", tooltip: "Extract", action: "app.extract"),
        ], classes: ["linked"])
        gtk_header_bar_pack_start(pl_headerbar(header), paragraph)
        let format = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, [
            Gtk.button(icon: "format-text-bold-symbolic", tooltip: "Bold", action: "app.bold"),
            Gtk.button(icon: "format-text-italic-symbolic", tooltip: "Italic", action: "app.italic"),
            Gtk.button(icon: "format-text-underline-symbolic", tooltip: "Underline", action: "app.underline"),
            Gtk.button("Highlight", tooltip: "Highlight", action: "app.highlight"),
            Gtk.button("x²", tooltip: "Superscript", action: "app.superscript"),
            Gtk.button("x₂", tooltip: "Subscript", action: "app.subscript"),
        ], classes: ["linked"])
        gtk_header_bar_set_title_widget(pl_headerbar(header), format)
        let bookmark = Gtk.button(icon: "user-bookmarks-symbolic", tooltip: "Bookmark Card", action: "app.bookmark")
        gtk_header_bar_pack_end(pl_headerbar(header), bookmark)
        bookmarkButton = bookmark
        let create = gtk_menu_button_new()!
        gtk_menu_button_set_icon_name(pl_menubutton(create), "list-add-symbolic")
        gtk_widget_set_tooltip_text(create, "Create")
        let createMenu = Menu.build { menu in
            menu.item("Cloze", "create-cloze")
            for kind in Commands.createKinds { menu.item(kind.title, "create::\(kind.rawValue)") }
        }
        gtk_menu_button_set_menu_model(pl_menubutton(create), pl_menumodel(createMenu.raw))
        gtk_header_bar_pack_end(pl_headerbar(header), create)
        gtk_window_set_titlebar(pl_window(window), header)

        stack = gtk_stack_new()
        gtk_stack_add_named(pl_stack(stack), Self.spinner(), "loading")
        cardBox = Gtk.box(GTK_ORIENTATION_VERTICAL)
        gtk_stack_add_named(pl_stack(stack), cardBox, "card")
        let done = Gtk.statusPage("All Done", icon: "object-select-symbolic")
        doneTitle = done
        gtk_stack_add_named(pl_stack(stack), done, "done")
        failedPage = Gtk.statusPage("Couldn’t Show Card", icon: "dialog-warning-symbolic")
        gtk_stack_add_named(pl_stack(stack), failedPage, "failed")
        errorPage = Gtk.statusPage("Couldn’t Open the Collection", icon: "dialog-warning-symbolic")
        gtk_stack_add_named(pl_stack(stack), errorPage, "error")
        gtk_stack_add_named(pl_stack(stack), Gtk.box(GTK_ORIENTATION_VERTICAL), "empty")

        // The card's controls sit in a bar under the page, as libadwaita lays out a view's bottom
        // toolbar (AdwToolbarView), not floating over the text: Infinite Review at the start,
        // Flip or the five answers in the middle, the answer timer at the end.
        flip = Gtk.button("Flip", tooltip: "Space", classes: ["suggested-action"], action: "app.flip")
        var buttons: [Widget] = []
        for answer in Answer.allCases {
            let button = Gtk.button(answer.title, tooltip: "Key \(answer.rawValue)", action: "app.\(answer.action)")
            buttons.append(button)
        }
        answers = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 6, buttons)
        gtk_box_set_homogeneous(pl_box(answers), 1)
        let controls = Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, [flip, answers])

        infinite = gtk_toggle_button_new()
        gtk_button_set_label(pl_button(infinite), "∞")
        gtk_widget_set_tooltip_text(infinite, "Infinite Review")
        gtk_actionable_set_action_name(OpaquePointer(infinite), "app.infinite-review")

        timer = Gtk.label("", classes: ["dim-label", "numeric"])

        let bar = gtk_center_box_new()!
        gtk_widget_add_css_class(bar, "toolbar")
        gtk_center_box_set_start_widget(pl_centerbox(bar), infinite)
        gtk_center_box_set_center_widget(pl_centerbox(bar), controls)
        gtk_center_box_set_end_widget(pl_centerbox(bar), timer)

        let view = adw_toolbar_view_new()!
        adw_toolbar_view_set_content(pl_toolbarview(view), stack)
        adw_toolbar_view_add_bottom_bar(pl_toolbarview(view), bar)
        adw_toolbar_view_set_bottom_bar_style(pl_toolbarview(view), ADW_TOOLBAR_RAISED_BORDER)
        toolbarView = view
        gtk_window_set_child(pl_window(window), view)

        // Space flips and 1–5 answer while the card isn't being edited, as the Mac window's single-key
        // shortcuts; taken before the page sees them.
        let keys = gtk_event_controller_key_new()!
        gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE)
        onKeyPressed(keys) { [weak self] keyval, _, state in self?.key(keyval, state) ?? false }
        gtk_widget_add_controller(window, keys)

        onSignal(window, "notify::is-active") { [weak self] _ in
            guard let self, gtk_window_is_active(pl_window(self.window)) != 0 else { return }
            Focus.shared.window = .study
            Task { await self.model.followDay() }
        }
        onSignalBool(window, "close-request") { [weak self] () -> Bool in
            self?.closed()
            return false
        }
        observe { [weak self] in self?.update() }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { StudyWindow.shared.tick() }
        }
    }

    private static func spinner() -> Widget {
        let spinner = Gtk.spinner()
        gtk_widget_set_size_request(spinner, 32, 32)
        gtk_widget_set_halign(spinner, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(spinner, GTK_ALIGN_CENTER)
        return spinner
    }

    func present() {
        if !opened {
            opened = true
            model.studying = true
        }
        gtk_window_present(pl_window(window))
        // A window closed while it was the active one can come back still active, with no
        // notify::is-active to say so; the study commands are then its own at once.
        if gtk_window_is_active(pl_window(window)) != 0 { Focus.shared.window = .study }
    }

    private func closed() {
        opened = false
        if let review = model.review { Task { await review.finish() } }
        model.studying = false
        if Focus.shared.window == .study { Focus.shared.window = .other }
    }

    private func flipCard() {
        if let review = model.review { Task { await review.showAnswer() } }
    }

    private func key(_ keyval: UInt32, _ state: UInt32) -> Bool {
        guard let review = model.review, !review.editing, review.infoDraft == nil else { return false }
        let modifiers = state & (GDK_CONTROL_MASK.rawValue | GDK_ALT_MASK.rawValue | GDK_SUPER_MASK.rawValue)
        guard modifiers == 0 else { return false }
        if keyval == UInt32(GDK_KEY_space), review.phase == .question {
            flipCard()
            return true
        }
        if review.phase == .answer, keyval >= UInt32(GDK_KEY_1), keyval <= UInt32(GDK_KEY_5),
            let answer = Answer(rawValue: Int(keyval) - Int(GDK_KEY_0)) {
            Task { await review.give(answer) }
            return true
        }
        return false
    }

    private func update() {
        let review = model.review
        if let error = model.error {
            adw_status_page_set_description(pl_statuspage(errorPage), error)
            gtk_stack_set_visible_child_name(pl_stack(stack), "error")
            setControls(false, review)
            return
        }
        guard let review else {
            gtk_stack_set_visible_child_name(pl_stack(stack), "empty")
            setControls(false, nil)
            return
        }
        if shownReview != ObjectIdentifier(review) {
            shownReview = ObjectIdentifier(review)
            if let child = gtk_widget_get_first_child(cardBox) { gtk_box_remove(pl_box(cardBox), child) }
            gtk_widget_set_vexpand(review.page.widget, 1)
            gtk_box_append(pl_box(cardBox), review.page.widget)
        }
        // Adwaita has no filled bookmark: the icon takes the accent color while the card has one.
        if review.bookmarked { gtk_widget_add_css_class(bookmarkButton, "accent") } else { gtk_widget_remove_css_class(bookmarkButton, "accent") }
        gtk_widget_set_tooltip_text(bookmarkButton, review.bookmarked ? "Remove Bookmark" : "Bookmark Card")
        let phase = review.phase
        switch phase {
        case .loading:
            gtk_stack_set_visible_child_name(pl_stack(stack), "loading")
        case .question, .answer:
            gtk_stack_set_visible_child_name(pl_stack(stack), "card")
            review.page.show(review.display)
        case .finished:
            if let title = review.source.title {
                adw_status_page_set_title(pl_statuspage(doneTitle), "All Done")
                adw_status_page_set_description(pl_statuspage(doneTitle), "You’ve gone through \(title).")
            } else {
                adw_status_page_set_title(pl_statuspage(doneTitle), "All Done for Today")
                adw_status_page_set_description(pl_statuspage(doneTitle), "This deck has no more cards due today.")
            }
            gtk_stack_set_visible_child_name(pl_stack(stack), "done")
        case .failed(let message):
            adw_status_page_set_description(pl_statuspage(failedPage), message)
            gtk_stack_set_visible_child_name(pl_stack(stack), "failed")
        }
        Gtk.show(flip, phase == .question)
        Gtk.show(answers, phase == .answer)
        setControls(phase != .loading && !phase.failed, review)
        if let draft = review.infoDraft, InfoDialog.shownDraft != draft.id {
            InfoDialog.show(draft, suggestions: review.infoSuggestions, over: window,
                            cancel: { review.infoDraft = nil }, save: { draft in Task { await review.saveInfo(draft) } })
        }
        if let alert = model.studyAlerts.first, !AlertQueue.showing {
            AlertQueue.show(alert, over: window) { [weak self] in
                if self?.model.studyAlerts.isEmpty == false { self?.model.studyAlerts.removeFirst() }
            }
        }
    }

    private func setControls(_ shown: Bool, _ review: ReviewModel?) {
        if (adw_toolbar_view_get_reveal_bottom_bars(pl_toolbarview(toolbarView)) != 0) != shown {
            adw_toolbar_view_set_reveal_bottom_bars(pl_toolbarview(toolbarView), shown ? 1 : 0)
        }
        Gtk.show(timer, shown && review?.answerTimer != nil)
        if !shown {
            Gtk.show(flip, false)
            Gtk.show(answers, false)
        }
    }

    private func tick() {
        guard let timerState = model.review?.answerTimer else { return }
        Gtk.setText(timer, ReviewModel.AnswerTimer.text(timerState.seconds(at: .now)))
    }
}

/// The collection's alerts, one at a time (the Mac app's alerts modifier).
@MainActor
enum AlertQueue {
    private(set) static var showing = false

    static func show(_ alert: CollectionModel.AlertText, over window: Widget?, done: @escaping () -> Void) {
        showing = true
        Alert.show(alert.title, alert.message.isEmpty ? nil : alert.message, over: window) {
            showing = false
            done()
        }
    }
}
