import AnkiCore
import CGtk
import Foundation

/// Edit ▸ Preferences… (the Mac app's Settings window, SettingsView): libadwaita's preferences dialog with
/// the same three panes. General: the study limit multiplier (α and β, with today's), the cards left to
/// study today in each Tier, and when documents are postponed. Sidebar: which rows and sections the
/// browser's sidebar shows. Citations: the Type name a citation file's entry type fills in.
@MainActor
enum SettingsDialog {
    private static var shown: SettingsDialogView?

    static func show() {
        let view = shown ?? SettingsDialogView { shown = nil }
        shown = view
        view.present()
    }
}

@MainActor
final class SettingsDialogView {
    private let dialog: Widget
    private var model: CollectionModel { App.shared.collection }
    private var todayLabel: Widget!
    private var tierRows: [(id: Int64, row: Widget, new: Widget, review: Widget)] = []
    private var allNew: Widget!
    private var allReview: Widget!
    private var started = false

    init(closed: @escaping () -> Void) {
        dialog = UnsafeMutablePointer<GtkWidget>(OpaquePointer(adw_preferences_dialog_new()!))
        adw_preferences_dialog_add(pl_prefdialog(dialog), pl_prefpage(general()))
        adw_preferences_dialog_add(pl_prefdialog(dialog), pl_prefpage(sidebar()))
        adw_preferences_dialog_add(pl_prefdialog(dialog), pl_prefpage(citations()))
        onSignal(dialog, "closed") { closed() }
    }

    func present() {
        adw_dialog_present(pl_adwdialog(dialog), App.shared.activeWindow.map { UnsafeMutablePointer<GtkWidget>(OpaquePointer($0)) })
        let model = model
        Task { await model.readDayCounts() }
        if !started {
            started = true
            observe { [weak self] in self?.update() }
        }
    }

    // MARK: General

    private func general() -> Widget {
        let page = Self.page("General", icon: "emblem-system-symbolic")

        let multiplier = Self.group("Study limit multiplier")
        let base = gtk_spin_button_new_with_range(0, 100, 0.05)!
        gtk_spin_button_set_digits(pl_spinbutton(base), 2)
        gtk_spin_button_set_value(pl_spinbutton(base), NSDecimalNumber(decimal: model.baseMultiplier).doubleValue)
        gtk_widget_set_valign(base, GTK_ALIGN_CENTER)
        onSignal(base, "value-changed") { [weak self] in
            guard let self else { return }
            let value = gtk_spin_button_get_value(pl_spinbutton(base))
            self.model.baseMultiplier = Decimal(string: String(format: "%.2f", value)) ?? self.model.baseMultiplier
        }
        Self.add(Self.row("Base multiplier (α)", suffix: base), to: multiplier)
        let exponent = Self.intSpin(0...99, model.healthExponent) { [weak self] in self?.model.healthExponent = $0 }
        Self.add(Self.row("Health exponent (β)", suffix: exponent), to: multiplier)
        todayLabel = Gtk.label("", classes: ["numeric"], xalign: 1)
        Self.add(Self.row("Today’s multiplier", subtitle: "H is your collection’s Health at the start of the day.", suffix: todayLabel), to: multiplier)
        Self.addGroup(multiplier, to: page)

        let today = Self.group("Cards to study today")
        allNew = Gtk.label("", classes: ["numeric", "dim-label"])
        allReview = Gtk.label("", classes: ["numeric", "dim-label"])
        let allRow = Self.row("All Tiers", suffix: Self.counts(allNew, allReview))
        Self.add(allRow, to: today)
        for (name, deck) in zip(IRDecks.tierNames, IRDecks.tiers) {
            guard let id = model.deckIDs[deck] else { continue }
            let new = Gtk.label("", classes: ["numeric"]), review = Gtk.label("", classes: ["numeric"])
            let row = Self.row(name, suffix: Self.counts(new, review))
            tierRows.append((id, row, new, review))
            Self.add(row, to: today)
        }
        adw_preferences_group_set_description(pl_prefgroup(today), "New and review cards left today, in each Tier.")
        Self.addGroup(today, to: page)

        let postpone = Self.group("Postpone documents")
        Self.add(condition(
            "With Health below", unit: "%", isOn: model.postponesBelowHealth, value: model.postponeHealth, in: 1...100,
            setOn: { [weak self] in self?.model.postponesBelowHealth = $0 }, setValue: { [weak self] in self?.model.postponeHealth = $0 }),
            to: postpone)
        Self.add(condition(
            "With at least", unit: "leeches", isOn: model.postponesWithLeeches, value: model.postponeLeeches, in: 1...999,
            setOn: { [weak self] in self?.model.postponesWithLeeches = $0 }, setValue: { [weak self] in self?.model.postponeLeeches = $0 }),
            to: postpone)
        Self.addGroup(postpone, to: page)
        return page
    }

    private func condition(
        _ title: String, unit: String, isOn: Bool, value: Int, in range: ClosedRange<Int>,
        setOn: @escaping (Bool) -> Void, setValue: @escaping (Int) -> Void
    ) -> Widget {
        let check = gtk_check_button_new()!
        gtk_check_button_set_active(pl_checkbutton(check), isOn ? 1 : 0)
        let spin = Self.intSpin(range, value, setValue)
        gtk_widget_set_sensitive(spin, isOn ? 1 : 0)
        onSignal(check, "toggled") {
            let on = gtk_check_button_get_active(pl_checkbutton(check)) != 0
            gtk_widget_set_sensitive(spin, on ? 1 : 0)
            setOn(on)
        }
        let row = Self.row(title, suffix: Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 6, [spin, Gtk.label(unit)]))
        adw_action_row_add_prefix(pl_actionrow(row), check)
        adw_action_row_set_activatable_widget(pl_actionrow(row), check)
        return row
    }

    /// Today's multiplier, and the counts, as they are now.
    private func update() {
        let multiplier = model.multiplier
        let health = Decimal(model.dayHealth ?? 100) / 100
        gtk_label_set_text(pl_label(todayLabel), "α × H^β = \(model.baseMultiplier) × \(health)^\(model.healthExponent) = \(multiplier)")
        var new: UInt32 = 0, review: UInt32 = 0
        for tier in tierRows {
            let counts = model.dayCounts[tier.id]
            new += counts?.new ?? 0
            review += counts?.review ?? 0
            gtk_label_set_text(pl_label(tier.new), counts.map { "\($0.new) new" } ?? "")
            gtk_label_set_text(pl_label(tier.review), counts.map { "\($0.review) review" } ?? "")
            if let limits = model.baseLimits[tier.id] {
                let all = Int(StudyLimits.scaled(limits.review, by: multiplier))
                let newLimit = Int(StudyLimits.scaled(limits.new, by: multiplier))
                adw_action_row_set_subtitle(pl_actionrow(tier.row), "Up to \(plural(all, "card")), up to \(newLimit) new")
            }
        }
        gtk_label_set_text(pl_label(allNew), "\(new) new")
        gtk_label_set_text(pl_label(allReview), "\(review) review")
    }

    // MARK: Sidebar

    private func sidebar() -> Widget {
        let page = Self.page("Sidebar", icon: "sidebar-show-symbolic")
        for (title, options) in [("Show these items in the sidebar", BrowserModel.SidebarOption.rows),
                                 ("Show these sections", BrowserModel.SidebarOption.sections)] {
            let group = Self.group(title)
            for option in options {
                let check = gtk_check_button_new()!
                gtk_check_button_set_active(pl_checkbutton(check), model.hiddenSidebarItems.contains(option) ? 0 : 1)
                onSignal(check, "toggled") { [weak self] in
                    guard let self else { return }
                    if gtk_check_button_get_active(pl_checkbutton(check)) != 0 {
                        self.model.hiddenSidebarItems.remove(option)
                    } else {
                        self.model.hiddenSidebarItems.insert(option)
                    }
                }
                let row = Self.row(option.title)
                adw_action_row_add_prefix(pl_actionrow(row), check)
                adw_action_row_set_activatable_widget(pl_actionrow(row), check)
                Self.add(row, to: group)
            }
            Self.addGroup(group, to: page)
        }
        return page
    }

    // MARK: Citations

    private func citations() -> Widget {
        let page = Self.page("Citations", icon: "x-office-address-book-symbolic")
        let group = Self.group("Type names")
        adw_preferences_group_set_description(pl_prefgroup(group), """
            When you add a citation file, Pilcrow fills in Type with the name for its entry type. \
            Leave a name empty to leave Type as it is.
            """)
        var entries: [(String, Widget)] = []
        for name in CitationTypeName.saved.sorted(by: { $0.entryType < $1.entryType }) {
            let row = adw_entry_row_new()!
            adw_preferences_row_set_title(pl_prefrow(row), name.entryType)
            gtk_editable_set_text(pl_editable(row), name.type)
            onSignal(row, "changed") {
                var names = CitationTypeName.saved
                guard let index = names.firstIndex(where: { $0.entryType == name.entryType }) else { return }
                names[index].type = String(cString: gtk_editable_get_text(pl_editable(row)))
                CitationTypeName.saved = names
            }
            entries.append((name.entryType, row))
            Self.add(row, to: group)
        }
        let restore = Gtk.button("Restore Defaults", classes: ["flat"]) {
            CitationTypeName.saved = CitationTypeName.defaults
            for (entryType, row) in entries {
                gtk_editable_set_text(pl_editable(row), CitationTypeName.defaults.first { $0.entryType == entryType }?.type ?? "")
            }
        }
        adw_preferences_group_set_header_suffix(pl_prefgroup(group), restore)
        Self.addGroup(group, to: page)
        return page
    }

    // MARK: Building

    private static func page(_ title: String, icon: String) -> Widget {
        let page = adw_preferences_page_new()!
        adw_preferences_page_set_title(pl_prefpage(page), title)
        adw_preferences_page_set_icon_name(pl_prefpage(page), icon)
        return page
    }

    private static func group(_ title: String) -> Widget {
        let group = adw_preferences_group_new()!
        adw_preferences_group_set_title(pl_prefgroup(group), title)
        return group
    }

    private static func addGroup(_ group: Widget, to page: Widget) {
        adw_preferences_page_add(pl_prefpage(page), pl_prefgroup(group))
    }

    private static func add(_ row: Widget, to group: Widget) {
        adw_preferences_group_add(pl_prefgroup(group), row)
    }

    private static func row(_ title: String, subtitle: String? = nil, suffix: Widget? = nil) -> Widget {
        let row = adw_action_row_new()!
        adw_preferences_row_set_title(pl_prefrow(row), title)
        if let subtitle { adw_action_row_set_subtitle(pl_actionrow(row), subtitle) }
        if let suffix { adw_action_row_add_suffix(pl_actionrow(row), suffix) }
        return row
    }

    private static func counts(_ new: Widget, _ review: Widget) -> Widget {
        gtk_widget_set_size_request(new, 70, -1)
        gtk_widget_set_size_request(review, 90, -1)
        gtk_label_set_xalign(pl_label(new), 1)
        gtk_label_set_xalign(pl_label(review), 1)
        return Gtk.box(GTK_ORIENTATION_HORIZONTAL, spacing: 12, [new, review])
    }

    private static func intSpin(_ range: ClosedRange<Int>, _ value: Int, _ set: @escaping (Int) -> Void) -> Widget {
        let spin = gtk_spin_button_new_with_range(Double(range.lowerBound), Double(range.upperBound), 1)!
        gtk_spin_button_set_value(pl_spinbutton(spin), Double(value))
        gtk_widget_set_valign(spin, GTK_ALIGN_CENTER)
        onSignal(spin, "value-changed") { set(Int(gtk_spin_button_get_value_as_int(pl_spinbutton(spin)))) }
        return spin
    }
}
