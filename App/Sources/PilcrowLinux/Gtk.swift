import CGtk
import Foundation
import Observation

// Small helpers for building GTK widgets from Swift.

typealias Widget = UnsafeMutablePointer<GtkWidget>

/// Runs `apply` now and again whenever an observable value it read changes (SwiftUI's view updates,
/// for GTK widgets): the change is applied on the main actor once the current work is done.
@MainActor
func observe(_ apply: @escaping @MainActor () -> Void) {
    withObservationTracking(apply) {
        Task { @MainActor in observe(apply) }
    }
}

@MainActor
enum Gtk {
    static func label(_ text: String = "", classes: [String] = [], xalign: Float = 0.5, wrap: Bool = false) -> Widget {
        let label = gtk_label_new(text)!
        gtk_label_set_xalign(pl_label(label), xalign)
        if wrap {
            gtk_label_set_wrap(pl_label(label), 1)
            gtk_label_set_wrap_mode(pl_label(label), PANGO_WRAP_WORD_CHAR)
        }
        for name in classes { gtk_widget_add_css_class(label, name) }
        return label
    }

    static func button(_ title: String? = nil, icon: String? = nil, tooltip: String? = nil, classes: [String] = [],
                       action: String? = nil, _ clicked: (() -> Void)? = nil) -> Widget {
        let button: Widget
        if let icon, title == nil {
            button = gtk_button_new_from_icon_name(icon)
        } else if let icon, let title {
            button = gtk_button_new()
            let content = adw_button_content_new()!
            adw_button_content_set_icon_name(OpaquePointer(content), icon)
            adw_button_content_set_label(OpaquePointer(content), title)
            gtk_button_set_child(pl_button(button), content)
        } else {
            button = gtk_button_new_with_label(title ?? "")
        }
        if let tooltip { gtk_widget_set_tooltip_text(button, tooltip) }
        for name in classes { gtk_widget_add_css_class(button, name) }
        if let action { gtk_actionable_set_action_name(OpaquePointer(button), action) }
        if let clicked { onSignal(button, "clicked", clicked) }
        return button
    }

    static func box(_ orientation: GtkOrientation, spacing: Int32 = 0, _ children: [Widget] = [], classes: [String] = []) -> Widget {
        let box = gtk_box_new(orientation, spacing)!
        for child in children { gtk_box_append(pl_box(box), child) }
        for name in classes { gtk_widget_add_css_class(box, name) }
        return box
    }

    static func setMargins(_ widget: Widget, _ top: Int32, _ end: Int32, _ bottom: Int32, _ start: Int32) {
        gtk_widget_set_margin_top(widget, top)
        gtk_widget_set_margin_end(widget, end)
        gtk_widget_set_margin_bottom(widget, bottom)
        gtk_widget_set_margin_start(widget, start)
    }

    static func setMargins(_ widget: Widget, horizontal: Int32, vertical: Int32) {
        setMargins(widget, vertical, horizontal, vertical, horizontal)
    }

    /// A spinning progress indicator (libadwaita's AdwSpinner is newer than Ubuntu 24.04's libadwaita).
    static func spinner() -> Widget {
        let spinner = gtk_spinner_new()!
        gtk_spinner_start(pl_spinner(spinner))
        return spinner
    }

    static func setText(_ label: Widget, _ text: String) {
        if String(cString: gtk_label_get_text(pl_label(label))) != text { gtk_label_set_text(pl_label(label), text) }
    }

    static func show(_ widget: Widget, _ visible: Bool) {
        if (gtk_widget_get_visible(widget) != 0) != visible { gtk_widget_set_visible(widget, visible ? 1 : 0) }
    }

    static func enable(_ widget: Widget, _ enabled: Bool) {
        if (gtk_widget_get_sensitive(widget) != 0) != enabled { gtk_widget_set_sensitive(widget, enabled ? 1 : 0) }
    }

    static func entryText(_ editable: Widget) -> String { String(cString: gtk_editable_get_text(pl_editable(editable))) }

    /// A status page (Adwaita's empty-state view), as SwiftUI's ContentUnavailableView.
    static func statusPage(_ title: String, icon: String, description: String? = nil) -> Widget {
        let page = adw_status_page_new()!
        adw_status_page_set_title(pl_statuspage(page), title)
        adw_status_page_set_icon_name(pl_statuspage(page), icon)
        if let description { adw_status_page_set_description(pl_statuspage(page), description) }
        return page
    }

    /// A scrolled window around a widget.
    static func scrolled(_ child: Widget) -> Widget {
        let scrolled = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_child(pl_scrolled(scrolled), child)
        return scrolled
    }

    /// Escapes text for Pango markup.
    static func markup(_ text: String) -> String {
        guard let escaped = g_markup_escape_text(text, -1) else { return text }
        defer { g_free(escaped) }
        return String(cString: escaped)
    }
}

/// An alert, as SwiftUI's alert: a title, a message and buttons; the first button that isn't
/// destructive or cancel is the default.
@MainActor
enum Alert {
    struct Choice {
        let id: String
        let title: String
        var destructive = false
        var suggested = false
        var run: () -> Void = {}
    }

    /// Shows an alert over `parent`; Cancel (id "cancel") closes it with nothing done.
    static func show(_ title: String, _ message: String? = nil, over parent: Widget?, choices: [Choice] = [Choice(id: "ok", title: "OK")],
                     cancel: Bool = false, closed: @escaping () -> Void = {}) {
        let dialog = adw_alert_dialog_new(title, message)!
        if cancel { adw_alert_dialog_add_response(pl_alertdialog(dialog), "cancel", "Cancel") }
        for choice in choices {
            adw_alert_dialog_add_response(pl_alertdialog(dialog), choice.id, choice.title)
            if choice.destructive {
                adw_alert_dialog_set_response_appearance(pl_alertdialog(dialog), choice.id, ADW_RESPONSE_DESTRUCTIVE)
            } else if choice.suggested {
                adw_alert_dialog_set_response_appearance(pl_alertdialog(dialog), choice.id, ADW_RESPONSE_SUGGESTED)
            }
        }
        if let last = choices.last { adw_alert_dialog_set_default_response(pl_alertdialog(dialog), last.id) }
        adw_alert_dialog_set_close_response(pl_alertdialog(dialog), cancel ? "cancel" : (choices.first?.id ?? "ok"))
        let byID = Dictionary(choices.map { ($0.id, $0.run) }) { first, _ in first }
        onSignalString(dialog, "response") { response in
            byID[response]?()
            closed()
        }
        adw_dialog_present(pl_adwdialog(dialog), parent)
    }
}
