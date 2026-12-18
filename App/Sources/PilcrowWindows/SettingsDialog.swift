import AnkiCore
import Foundation

/// Edit ▸ Settings (the Mac app's Settings window, SettingsView): a window with the same three pages.
/// General: the study limit multiplier (α and β, with today's), the cards left to study today in each
/// Tier, and when documents are postponed. Sidebar: which rows and sections the browser's sidebar
/// shows. Citations: the Type name a citation file's entry type fills in. Every change applies at once.
@MainActor
enum SettingsDialog {
    private static let view = SettingsDialogView()

    static func show() { view.present() }
}

@MainActor
final class SettingsDialogView {
    private var model: CollectionModel { App.shared.collection }
    private var form: FormDialog?
    private var tierRows: [(id: Int64, row: String)] = []
    private var started = false

    func present() {
        if let form {
            form.present(over: nil)
            return
        }
        let form = FormDialog(title: "Settings", confirm: nil, cancel: nil, width: 640, height: 700, modal: false)
        form.onCancel = { [weak self] in self?.form = nil }
        self.form = form
        form.setPages([("general", "General"), ("sidebar", "Sidebar"), ("citations", "Citations")])
        general(form)
        sidebar(form)
        citations(form)
        form.present(over: nil)
        let model = model
        Task { await model.readDayCounts() }
        update()
        if !started {
            started = true
            observe { [weak self] in self?.update() }
        }
    }

    // MARK: General

    private func general(_ form: FormDialog) {
        let model = model
        form.add(FormGroup(id: "multiplier", title: "Study limit multiplier", rows: [
            .number("base", "Base multiplier (α)", NSDecimalNumber(decimal: model.baseMultiplier).doubleValue, in: 0...100,
                    step: 0.05, digits: 2) { value in
                let model = App.shared.collection
                model.baseMultiplier = Decimal(string: String(format: "%.2f", value)) ?? model.baseMultiplier
            },
            .number("exponent", "Health exponent (β)", Double(model.healthExponent), in: 0...99) { App.shared.collection.healthExponent = Int($0) },
            .label("today", "Today’s multiplier", subtitle: "H is your collection’s Health at the start of the day.", values: [todayText()]),
        ]), page: "general")

        var today = FormGroup(id: "today", title: "Cards to study today", description: "New and review cards left today, in each Tier.")
        today.rows.append(.label("all", "All Tiers", values: ["", ""], dim: true))
        tierRows = []
        for (index, (name, deck)) in zip(IRDecks.tierNames, IRDecks.tiers).enumerated() {
            guard let id = model.deckIDs[deck] else { continue }
            tierRows.append((id, "tier\(index)"))
            today.rows.append(.label("tier\(index)", name, values: ["", ""]))
        }
        form.add(today, page: "general")

        form.add(FormGroup(id: "postpone", title: "Postpone documents", rows: [
            condition("belowHealth", "With Health below", unit: "%", isOn: model.postponesBelowHealth, value: model.postponeHealth, in: 1...100,
                      setOn: { App.shared.collection.postponesBelowHealth = $0 }, setValue: { App.shared.collection.postponeHealth = $0 }),
            condition("leeches", "With at least", unit: "leeches", isOn: model.postponesWithLeeches, value: model.postponeLeeches, in: 1...999,
                      setOn: { App.shared.collection.postponesWithLeeches = $0 }, setValue: { App.shared.collection.postponeLeeches = $0 }),
        ]), page: "general")
    }

    private func condition(
        _ id: String, _ title: String, unit: String, isOn: Bool, value: Int, in range: ClosedRange<Int>,
        setOn: @escaping (Bool) -> Void, setValue: @escaping (Int) -> Void
    ) -> FormRow {
        .number(id, title, Double(value), in: Double(range.lowerBound)...Double(range.upperBound), unit: unit, toggle: isOn,
                toggled: setOn) { setValue(Int($0)) }
    }

    private func todayText() -> String {
        let health = Decimal(model.dayHealth ?? 100) / 100
        return "α × H^β = \(model.baseMultiplier) × \(health)^\(model.healthExponent) = \(model.multiplier)"
    }

    /// Today's multiplier, and the counts, as they are now.
    private func update() {
        let model = model
        form?.patch("today", ["values": [todayText()]])
        let multiplier = model.multiplier
        var new: UInt32 = 0, review: UInt32 = 0
        for tier in tierRows {
            let counts = model.dayCounts[tier.id]
            new += counts?.new ?? 0
            review += counts?.review ?? 0
            var fields: [String: Any] = ["values": [counts.map { "\($0.new) new" } ?? "", counts.map { "\($0.review) review" } ?? ""]]
            if let limits = model.baseLimits[tier.id] {
                let all = Int(StudyLimits.scaled(limits.review, by: multiplier))
                let newLimit = Int(StudyLimits.scaled(limits.new, by: multiplier))
                fields["subtitle"] = "Up to \(plural(all, "card")), up to \(newLimit) new"
            }
            form?.patch(tier.row, fields)
        }
        form?.patch("all", ["values": ["\(new) new", "\(review) review"]])
    }

    // MARK: Sidebar

    private func sidebar(_ form: FormDialog) {
        for (id, title, options) in [("items", "Show these items in the sidebar", BrowserModel.SidebarOption.rows),
                                     ("sections", "Show these sections", BrowserModel.SidebarOption.sections)] {
            var group = FormGroup(id: id, title: title)
            for (index, option) in options.enumerated() {
                group.rows.append(.check("\(id)\(index)", option.title, !model.hiddenSidebarItems.contains(option)) { on in
                    let model = App.shared.collection
                    if on { model.hiddenSidebarItems.remove(option) } else { model.hiddenSidebarItems.insert(option) }
                })
            }
            form.add(group, page: "sidebar")
        }
    }

    // MARK: Citations

    private func citations(_ form: FormDialog) {
        var group = FormGroup(id: "types", title: "Type names", description: """
            When you add a citation file, Pilcrow fills in Type with the name for its entry type. \
            Leave a name empty to leave Type as it is.
            """)
        for name in CitationTypeName.saved.sorted(by: { $0.entryType < $1.entryType }) {
            group.rows.append(.text("type.\(name.entryType)", name.entryType, name.type) { text in
                var names = CitationTypeName.saved
                guard let index = names.firstIndex(where: { $0.entryType == name.entryType }) else { return }
                names[index].type = text
                CitationTypeName.saved = names
            })
        }
        let rows = group.rows
        group.button = .init(id: "restore", title: "Restore Defaults") { [weak form] in
            CitationTypeName.saved = CitationTypeName.defaults
            for row in rows {
                let entryType = String(row.id.dropFirst("type.".count))
                form?.patch(row.id, ["value": CitationTypeName.defaults.first { $0.entryType == entryType }?.type ?? ""])
            }
        }
        form.add(group, page: "citations")
    }
}
