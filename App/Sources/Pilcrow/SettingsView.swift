import AnkiCore
import SwiftUI

/// Pilcrow ▸ Settings (⌘,): a pane for each kind of setting, chosen in the
/// window's toolbar, as Apple's documentation of the Settings scene lays them
/// out (a TabView of Tabs, General with a gear). The window is titled with
/// the pane shown, and opens at the pane last viewed (Settings: "Update the
/// window's title to reflect the currently visible pane", "Restore the most
/// recently viewed pane").
struct SettingsView: View {
    let model: CollectionModel
    @AppStorage("settingsPane") private var pane = Pane.general

    enum Pane: String {
        case general, sidebar, importing, citations
    }

    var body: some View {
        TabView(selection: $pane) {
            Tab("General", systemImage: "gear", value: Pane.general) {
                GeneralSettings(model: model)
            }
            // With the symbol of the toolbar's button that shows and hides the sidebar,
            // as Finder's Settings ▸ Sidebar has.
            Tab("Sidebar", systemImage: "sidebar.left", value: Pane.sidebar) {
                SidebarSettings(model: model)
            }
            // With the symbol of the toolbar's Import Document….
            Tab("Import", systemImage: "square.and.arrow.down", value: Pane.importing) {
                ImportSettings(model: model)
            }
            Tab("Citations", systemImage: "quote.opening", value: Pane.citations) {
                CitationSettings()
            }
        }
    }
}

/// Settings ▸ General, laid out as Calendar's General pane is: right-aligned
/// labels, number fields sized to their numbers (Text fields: "match the size
/// of a text field to the quantity of anticipated text"), the two groups apart
/// with a separator, and no description in the pane, which the Help button in
/// its corner opens instead, as Calendar's does. First the study limit
/// multiplier's base α and Health exponent β and the equation with today's
/// numbers; then the cards to study today, which they decide; then Postpone
/// Documents.
private struct GeneralSettings: View {
    @Bindable var model: CollectionModel
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        let multiplier = model.multiplier
        VStack(alignment: .trailing, spacing: 12) {
            // A grid, not a Form, so that the separator spans both columns, as Calendar's do.
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 10) {
                row("Base multiplier (α):") {
                    TextField("Base multiplier (α):", value: $model.baseMultiplier, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                }
                row("Health exponent (β):") {
                    NumberField("Health exponent (β):", value: $model.healthExponent, in: 0...99)
                }
                row("Today’s multiplier:") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Text(verbatim: "α × "))\(power("H", "β"))\(Text(verbatim: " = \(model.baseMultiplier) × "))\(power("\(Decimal(model.dayHealth ?? 100) / 100)", "\(model.healthExponent)"))\(Text(verbatim: " = \(multiplier)"))")
                        Text("H is your collection’s Health at the start of the day.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                    .padding(.vertical, 4)
                // A heading above the table, not a label beside it, as TextEdit's
                // settings and Screen Time's Time Allowances have.
                Text("Cards to study today")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                today(multiplier)
                Divider()
                    .padding(.vertical, 4)
                row("Postpone documents:") {
                    VStack(alignment: .leading, spacing: 6) {
                        condition("With Health below", isOn: $model.postponesBelowHealth, value: $model.postponeHealth, in: 1...100) {
                            Text(verbatim: "%")
                        }
                        condition("With at least", isOn: $model.postponesWithLeeches, value: $model.postponeLeeches, in: 1...999) {
                            Text(model.postponeLeeches == 1 ? "leech" : "leeches")
                        }
                    }
                }
            }
            HelpLink(anchor: "change-general-settings")
        }
        .padding(20)
        .frame(width: 500)
        // Read as the pane is shown and as its window comes to the front again,
        // as Screen Time's App & Website Activity is ("Updated today at 1:16 PM").
        .task { await model.readDayCounts() }
        .onChange(of: activeState) {
            if activeState == .key { Task { await model.readDayCounts() } }
        }
    }

    /// A row with its label right-aligned on the left, as a settings form has it.
    private func row(_ label: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        GridRow {
            Text(label)
                .gridColumnAlignment(.trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A checkbox whose number, in a field with a stepper, is dimmed while it is off.
    private func condition(
        _ title: LocalizedStringKey, isOn: Binding<Bool>, value: Binding<Int>, in range: ClosedRange<Int>,
        @ViewBuilder unit: () -> some View
    ) -> some View {
        HStack(spacing: 6) {
            Toggle(title, isOn: isOn)
                .toggleStyle(.checkbox)
            Group {
                NumberField(title, value: value, in: range)
                unit()
            }
            .disabled(!isOn.wrappedValue)
        }
    }

    /// A power, its exponent raised, as the equation writes it.
    private func power(_ base: String, _ exponent: String) -> Text {
        Text("\(Text(verbatim: base))\(Text(verbatim: exponent).font(.caption).baselineOffset(6))")
    }

    /// Each Tier's cards left to study today, new and review, as Screen Time's
    /// App & Website Activity lists apps with their time, "All Usage" first;
    /// under each Tier's name its limits with `multiplier`, as Time Allowances
    /// writes a limit under a category's name ("Up to 1 hr 30 min"), the two
    /// in one line as Time Machine joins two facts ("137.62 GB available,
    /// Encrypted"). New and Review don't overlap, so they add up.
    private func today(_ multiplier: Decimal) -> some View {
        let tiers = zip(IRDecks.tierNames, IRDecks.tiers).compactMap { name, deck in
            model.deckIDs[deck].map { (name: name, id: $0) }
        }
        let counts = tiers.compactMap { model.dayCounts[$0.id] }
        return Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 6) {
            GridRow {
                Text("Tiers").gridColumnAlignment(.leading)
                Text("New")
                Text("Review")
            }
            .foregroundStyle(.secondary)
            Divider()
            GridRow {
                Text("All Tiers")
                Text(counts.reduce(0) { $0 + $1.new }.formatted())
                Text(counts.reduce(0) { $0 + $1.review }.formatted())
            }
            ForEach(tiers, id: \.id) { tier in
                GridRow(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tier.name)
                        if let limits = model.baseLimits[tier.id] {
                            let all = Int(StudyLimits.scaled(limits.review, by: multiplier))
                            let new = Int(StudyLimits.scaled(limits.new, by: multiplier))
                            Text("Up to ^[\(all) card](inflect: true), up to \(new) new")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(model.dayCounts[tier.id].map { $0.new.formatted() } ?? "")
                    Text(model.dayCounts[tier.id].map { $0.review.formatted() } ?? "")
                }
            }
        }
        .monospacedDigit()
    }
}

/// A whole number in a field with a stepper beside it, as the print dialog's
/// Copies has (Steppers: "pairing a stepper with a text field").
private struct NumberField: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    let range: ClosedRange<Int>

    init(_ title: LocalizedStringKey, value: Binding<Int>, in range: ClosedRange<Int>) {
        self.title = title
        _value = value
        self.range = range
    }

    var body: some View {
        HStack(spacing: 4) {
            TextField(title, value: $value, format: .number)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
            Stepper(title, value: $value, in: range)
                .labelsHidden()
        }
    }
}

/// Settings ▸ Sidebar: which of the browser's sidebar items it shows, as
/// Finder's Settings ▸ Sidebar has a checkbox with each item's name and symbol
/// under "Show these items in the sidebar:" (Sidebars: "When possible, let
/// people customize the contents of a sidebar"). The rows at the top, then the
/// sections, each as a whole, as Finder's Tags section is one item there
/// (Recent Tags). A section's checkbox is never dimmed: Favorites is left out of the sidebar
/// while it has nothing, and the checkbox says whether it is shown once it has something.
/// The titles line up after symbols of different widths, as the sidebar's own do: each label
/// reserves the width of the widest symbol, Collection's books (19 points at this size), and
/// centers each symbol in it, as the sidebar centers its own. Outside a sidebar, SwiftUI starts
/// each title where its symbol ends (macOS 27, 2026-12-07). Under them, the days Recently Studied covers.
private struct SidebarSettings: View {
    @Bindable var model: CollectionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Show these items in the sidebar:")
            checkboxes(BrowserModel.SidebarOption.rows)
            checkboxes(BrowserModel.SidebarOption.sections)
            Divider()
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Recently Studied covers:")
                    NumberField("Recently Studied covers:", value: $model.recentDays, in: 1...365)
                    Text(model.recentDays == 1 ? "day" : "days")
                }
                Text("Today counts as one day.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .labelReservedIconWidth(20)
        .padding(20)
        .frame(width: 360, alignment: .leading)
    }

    private func checkboxes(_ options: [BrowserModel.SidebarOption]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(options, id: \.self) { option in
                Toggle(isOn: Binding {
                    !model.hiddenSidebarItems.contains(option)
                } set: { shown in
                    if shown {
                        model.hiddenSidebarItems.remove(option)
                    } else {
                        model.hiddenSidebarItems.insert(option)
                    }
                }) {
                    Label(option.title, systemImage: option.symbol)
                        .labelStyle(.titleAndIcon)
                }
                .toggleStyle(.checkbox)
            }
        }
        .padding(.leading, 20)
    }
}

/// Settings ▸ Import: the Tier imported documents go into, as Calendar's Default Calendar is where new
/// events go.
private struct ImportSettings: View {
    @Bindable var model: CollectionModel

    var body: some View {
        Picker("Default Tier:", selection: $model.studySettings.defaultTier) {
            ForEach(IRDecks.tierNames, id: \.self) { Text($0) }
        }
        .fixedSize()
        .padding(20)
        .frame(width: 360)
    }
}

/// Settings ▸ Citations: the Type a citation of each entry type fills in Get
/// Info (CitationTypeName), as System Settings ▸ Keyboard ▸ Keyboard Shortcuts
/// lists commands it has, each with its shortcut to change: a table of
/// BibTeX's and BibLaTeX's entry types, fixed, each with its name edited in
/// place, sorted by the columns' headings; one line above it on what it does,
/// as Keyboard Shortcuts has, and Restore Defaults under it, as there. Each
/// change is kept as it is made, as a settings pane has no Done.
private struct CitationSettings: View {
    @State private var names = CitationTypeName.saved
    @State private var sortOrder = [KeyPathComparator(\CitationTypeName.entryType)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("""
                When you add a citation file, Pilcrow fills in Type with the name for its entry type. \
                Leave a name empty to leave Type as it is.
                """)
                .fixedSize(horizontal: false, vertical: true)
            Table(names, sortOrder: $sortOrder) {
                TableColumn("Entry Type", value: \.entryType)
                TableColumn("Type", value: \.type) { row in
                    // No placeholder: an empty name is meant.
                    TextField("Type", text: name(row.entryType), prompt: Text(verbatim: ""))
                        .textFieldStyle(.plain)
                        .labelsHidden()
                }
            }
            Button("Restore Defaults") { names = CitationTypeName.defaults.sorted(using: sortOrder) }
        }
        .padding(20)
        .frame(width: 440, height: 460)
        .onAppear { names.sort(using: sortOrder) }
        .onChange(of: sortOrder) { names.sort(using: sortOrder) }
        .onChange(of: names) {
            let byType = Dictionary(uniqueKeysWithValues: names.map { ($0.entryType, $0) })
            CitationTypeName.saved = CitationTypeName.defaults.compactMap { byType[$0.entryType] }
        }
    }

    private func name(_ entryType: String) -> Binding<String> {
        Binding {
            names.first { $0.entryType == entryType }?.type ?? ""
        } set: { value in
            if let index = names.firstIndex(where: { $0.entryType == entryType }) { names[index].type = value }
        }
    }
}
