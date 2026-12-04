import AnkiCore
import Charts
import SwiftUI

/// File ▸ Show Statistics: a document's statistics, in a window of its own;
/// and, from the context menu of Collection, a dossier, an author, a subject, a
/// classification, a website or a type in the sidebar, its documents' together. As Finder's Get
/// Info gives each item a window of its own, each of them has one: choosing
/// the command again for it brings that window to the front.
///
/// Everything in it is the subject's own (IRStatistics), laid out as System
/// Settings lays out a pane: a grouped form, a section to a chart. Progress,
/// Comprehension and Health, and Card Counts, are the cards as they are now;
/// Reviews is the time spent on them, day by day, over a range chosen over
/// the chart, as the Health app chooses one over its chart.
///
/// A color means one thing throughout (Human Interface Guidelines, Color:
/// avoid using the same color to mean different things): the accent color
/// is an amount, as in the gauges and Reviews' bars, where a quiz card's
/// part is lighter; and the five card states each have their own system
/// color, which nothing else uses. Card Counts tells paragraph cards from
/// quiz cards by where they are, not by color.
struct StatisticsView: View {
    static let windowID = "statistics"

    let model: CollectionModel
    /// What the window is for, which is all that names it, so a document's or a dossier's window stays the
    /// same one when it is renamed; restored with the window at launch.
    let subject: IRStatisticsSubject
    @State private var phase = Phase.reading
    @Environment(\.appearsActive) private var appearsActive

    private enum Phase {
        case reading, read(IRStatistics), gone, failed(String)
    }

    var body: some View {
        // A ZStack, not a Group: while the statistics are read it holds nothing, and a Group of nothing would
        // drop the modifiers below, the task that reads them among them.
        ZStack {
            switch phase {
            case .reading: EmptyView()
            case .read(let statistics): StatisticsForm(statistics: statistics)
            case .gone:
                switch subject {
                case .dossier:
                    ContentUnavailableView(
                        "No Dossier", systemImage: "folder", description: Text("The dossier has been deleted."))
                case .info(let field, let name):
                    ContentUnavailableView(
                        "No Documents", systemImage: BrowserModel.SidebarOption(field).symbol,
                        description: Text("No document has “\(name)” in its info any more."))
                default:
                    ContentUnavailableView(
                        "No Document", systemImage: "doc", description: Text("The document is no longer in your collection."))
                }
            case .failed(let message):
                ContentUnavailableView(
                    "Couldn’t Read the Statistics", systemImage: "exclamationmark.triangle", description: Text(message))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // As Finder names a Get Info window: "<name> Info".
        .navigationTitle(title)
        // Read when the collection opens, again after File ▸ Copy PBIR Decks… and as each day begins; and on
        // coming back to the window, as studying changes the cards (the browser reads them again the same way).
        .task(id: model.day) { await read() }
        .onChange(of: appearsActive) {
            if appearsActive { Task { await read() } }
        }
    }

    /// The name as it is now, as Get Info or Rename Dossier may have changed it since the window opened; a
    /// author's, classification's, subject's or type's is its own.
    private var title: String {
        if subject == .collection { return "Collection Statistics" }
        switch (subject, phase) {
        case (.info(_, let name), _): return "\(name) Statistics"
        case (_, .read(let statistics)): return statistics.name.map { "\($0) Statistics" } ?? "Statistics"
        default: return "Statistics"
        }
    }

    private func read() async {
        // Nothing while the collection is closed (File ▸ Copy PBIR Decks…).
        guard model.deck != nil, let store = model.store else {
            phase = .reading
            return
        }
        let subject = subject
        do {
            phase = try await inBackground { try store.statistics(of: subject) }.map(Phase.read) ?? .gone
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

extension OpenWindowAction {
    /// Show Statistics: the subject's Statistics window, which opens or comes to the front.
    func statistics(of subject: IRStatisticsSubject) {
        self(id: StatisticsView.windowID, value: subject)
    }

    /// File ▸ Show Statistics: the document's.
    func statistics(of document: IRDocument) {
        statistics(of: .document(document.id))
    }
}

/// How far back Reviews goes.
enum StatisticsRange: String, CaseIterable {
    case month, threeMonths, year, all

    var title: String {
        switch self {
        case .month: "1 Month"
        case .threeMonths: "3 Months"
        case .year: "1 Year"
        case .all: "All"
        }
    }

    /// How many days, today among them; nil for as far as there is anything.
    var days: Int? {
        switch self {
        case .month: 30
        case .threeMonths: 91
        case .year: 365
        case .all: nil
        }
    }
}

private struct StatisticsForm: View {
    let statistics: IRStatistics

    var body: some View {
        Form {
            Section("Progress, Comprehension and Health") {
                PercentGauges(progress: statistics.progress)
            }
            Section("Card Counts") {
                CardCounts(cards: statistics.cards, originalCards: statistics.originalCards)
            }
            Section("Reviews") {
                ReviewsChart(reviews: statistics.reviews, today: statistics.today)
            }
        }
        .formStyle(.grouped)
    }
}

/// The three percentages now, each in a row with a capacity gauge, Apple's
/// control for a value in a range (Human Interface Guidelines, Gauges): 0% to
/// 100%, a percentage past 100% filling it. The gauges span the rows from
/// the names to the percentages, all three from the same place to the same
/// place, as one scale.
private struct PercentGauges: View {
    let progress: IRDocumentProgress

    private enum Measure: String, CaseIterable {
        case progress = "Progress", comprehension = "Comprehension", health = "Health"

        func percent(_ progress: IRDocumentProgress) -> Int {
            switch self {
            case .progress: progress.progress
            case .comprehension: progress.comprehension
            case .health: progress.health
            }
        }
    }

    var body: some View {
        ForEach(Measure.allCases, id: \.self) { measure in
            let percent = measure.percent(progress)
            // A row of its own, not LabeledContent, which sets the name at the top of a row the gauge makes taller.
            HStack(spacing: 12) {
                // As wide as the widest name, in any language, so each gauge starts where the others do.
                ZStack(alignment: .leading) {
                    ForEach(Measure.allCases, id: \.self) { Text($0.rawValue).hidden() }
                    Text(measure.rawValue)
                }
                // The row names it; the capacity style would show a label of its own over the bar. In the
                // accent color, as amounts are here, not the style's green, which is Mature's.
                Gauge(value: Double(min(percent, 100)), in: 0...100) { EmptyView() }
                    .gaugeStyle(.linearCapacity)
                    .labelsHidden()
                    .tint(.accentColor)
                    .accessibilityLabel(measure.rawValue)
                    .accessibilityValue("\(percent)%")
                Text("\(percent)%")
                    .frame(minWidth: 40, alignment: .trailing)
            }
            .monospacedDigit()
        }
    }
}

/// The cards import made, and the cards there are now, as two bars on one
/// scale, in the order of time: import's, in gray, and then Now's. Now's
/// bar is the paragraph cards and then the quiz cards, each named over its
/// part, with a wider gap between them; each part by state, in the states'
/// colors, a thin gap between them (Human Interface Guidelines, Charts: add
/// visual separation between contiguous areas of color). Under them, the numbers.
private struct CardCounts: View {
    let cards: [IRCardGroup: [IRCardState: Int]]
    let originalCards: Int

    private static let original = "At Import", now = "Now"

    var body: some View {
        let scale = Double(max(1, originalCards, total))
        // The gaps, as fractions of the scale: about 2 points between states, 6 between paragraph and quiz cards.
        let (gap, groupGap) = (scale * 0.004, scale * 0.012)
        VStack(alignment: .leading, spacing: 16) {
            Chart {
                BarMark(
                    xStart: .value("Cards", 0), xEnd: .value("Cards", Double(originalCards)),
                    y: .value("When", Self.original), height: 16)
                .foregroundStyle(.gray.opacity(0.45))
                .annotation(position: .top, alignment: .leading, spacing: 4) { label("\(Self.original) \(originalCards.formatted())") }
                .accessibilityLabel(Self.original)
                .accessibilityValue(plural(originalCards, "card"))
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    // Inset from the next state's part, and further from the next group's.
                    let start = Double(segment.start) + (segment.firstOfGroup && segment.start > 0 ? groupGap / 2 : gap / 2)
                    let end = Double(segment.start + segment.count) - (segment.lastOfGroup ? groupGap / 2 : gap / 2)
                    BarMark(xStart: .value("Cards", start), xEnd: .value("Cards", max(start, end)), y: .value("When", Self.now), height: 16)
                        .foregroundStyle(segment.state.color)
                        .annotation(position: .top, alignment: .leading, spacing: 4) {
                            if segment.firstOfGroup { label("\(segment.group.title) \(count(segment.group).formatted())") }
                        }
                        .accessibilityLabel("\(segment.group.title), \(segment.state.title)")
                        .accessibilityValue(plural(segment.count, "card"))
                }
            }
            .chartXScale(domain: 0...scale)
            .chartYScale(domain: [Self.original, Self.now])
            // Each bar, and each group in Now's, is named over it instead.
            .chartYAxis(.hidden)
            .frame(height: 110)
            table
        }
        .padding(.vertical, 4)
    }

    private func count(_ group: IRCardGroup, _ state: IRCardState) -> Int { cards[group]?[state] ?? 0 }
    private func count(_ group: IRCardGroup) -> Int { cards[group]?.values.reduce(0, +) ?? 0 }
    private var total: Int { IRCardGroup.allCases.map(count).reduce(0, +) }

    /// A bar's name, or a group's, over it.
    private func label(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
    }

    /// Now's bar, part by part: where each starts, how many cards it is, and whether it begins or ends its group.
    private var segments: [(group: IRCardGroup, state: IRCardState, start: Int, count: Int, firstOfGroup: Bool, lastOfGroup: Bool)] {
        var start = 0
        return IRCardGroup.allCases.flatMap { group in
            let parts = IRCardState.allCases.filter { count(group, $0) > 0 }
            return parts.enumerated().map { index, state in
                defer { start += count(group, state) }
                return (group, state, start, count(group, state), index == 0, index == parts.count - 1)
            }
        }
    }

    /// The states across, each with its color; down, as the bars go, the cards import made, then paragraph
    /// cards, quiz cards and their total.
    private var table: some View {
        Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                ForEach(IRCardState.allCases, id: \.self) { state in
                    HStack(spacing: 4) {
                        Circle().fill(state.color).frame(width: 8, height: 8)
                        Text(state.title)
                    }
                }
                Text("Total")
            }
            .foregroundStyle(.secondary)
            GridRow {
                Text(Self.original).gridColumnAlignment(.leading)
                ForEach(IRCardState.allCases, id: \.self) { _ in Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                Text(originalCards.formatted())
            }
            .foregroundStyle(.secondary)
            Divider()
            ForEach(IRCardGroup.allCases, id: \.self) { group in
                GridRow {
                    Text(group.title).gridColumnAlignment(.leading)
                    ForEach(IRCardState.allCases, id: \.self) { state in Text(count(group, state).formatted()) }
                    Text(count(group).formatted())
                }
            }
            Divider()
            GridRow {
                Text("Total").gridColumnAlignment(.leading)
                ForEach(IRCardState.allCases, id: \.self) { state in
                    Text(IRCardGroup.allCases.map { count($0, state) }.reduce(0, +).formatted())
                }
                Text(total.formatted())
            }
            .fontWeight(.semibold)
        }
        .monospacedDigit()
    }
}

/// The time spent on the document each day (or week, or month), a bar for
/// each in the accent color, its quiz cards' part lighter. The
/// line over it gives the reviews and the time over the range, or where the
/// pointer rests.
private struct ReviewsChart: View {
    let reviews: [IRReviewCount]
    let today: Date
    /// The window's choice, kept with it; a new window starts at 1 Month.
    @SceneStorage("range") private var range = StatisticsRange.month
    @State private var selected: Date?

    var body: some View {
        let domain = domain
        let shown = reviews.filter { domain.contains($0.date) }
        let unit = domain.barUnit
        let bar = selected.flatMap { Calendar.current.dateInterval(of: unit, for: $0) }
        VStack(alignment: .leading, spacing: 12) {
            Picker("Range", selection: $range) {
                ForEach(StatisticsRange.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity)
            Text(bar.map { bar in "\(bar.title(unit)): " + summary(shown.filter { bar.contains($0.date) }) }
                ?? summary(shown))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Chart {
                ForEach(shown.indices, id: \.self) { index in
                    BarMark(
                        x: .value("Date", shown[index].date, unit: unit),
                        y: .value("Minutes", Double(shown[index].milliseconds) / 60_000))
                    .foregroundStyle(by: .value("Cards", shown[index].group.title))
                }
                if let bar { BarHighlight(bar) }
            }
            .chartXScale(domain: domain)
            .chartYAxisLabel("Minutes")
            .chartForegroundStyleScale(
                domain: IRCardGroup.allCases.map(\.title),
                range: IRCardGroup.allCases.map { Color.accentColor.opacity($0.opacity) })
            .chartXSelection(value: $selected)
            .frame(height: 160)
        }
        .padding(.vertical, 4)
    }

    /// From the range's first day, or the first day with a review, to the end of today.
    private var domain: ClosedRange<Date> {
        let day: TimeInterval = 86_400
        let first = range.days.map { today - Double($0 - 1) * day } ?? reviews.first?.date ?? today
        return min(first, today)...today + day
    }

    /// "828 reviews (600 of paragraph cards, 228 of quiz cards), 30 hr, 28 min".
    private func summary(_ reviews: [IRReviewCount]) -> String {
        let count = reviews.map(\.count).reduce(0, +)
        guard count > 0 else { return "No reviews" }
        let groups = IRCardGroup.allCases.map { group in
            "\(reviews.filter { $0.group == group }.map(\.count).reduce(0, +).formatted()) of \(group.title.lowercased())"
        }
        let time = Duration.milliseconds(reviews.map(\.milliseconds).reduce(0, +))
        return plural(count, "review") + " (\(groups.joined(separator: ", "))), "
            + time.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}

/// The bar the pointer rests on, shaded behind from top to bottom.
private struct BarHighlight: ChartContent {
    let bar: DateInterval

    init(_ bar: DateInterval) {
        self.bar = bar
    }

    var body: some ChartContent {
        RectangleMark(xStart: .value("Date", bar.start), xEnd: .value("Date", bar.end))
            .foregroundStyle(.primary.opacity(0.08))
    }
}

extension ClosedRange<Date> {
    /// What a bar stands for over the range: a day, or over more than three
    /// months a week, and over more than a year a month, as the Health app's bars widen with its range.
    fileprivate var barUnit: Calendar.Component {
        let days = upperBound.timeIntervalSince(lowerBound) / 86_400
        return days > 400 ? .month : days > 100 ? .weekOfYear : .day
    }
}

extension DateInterval {
    /// "Sat, Oct 25", "Week of Oct 20" or "October 2026".
    fileprivate func title(_ unit: Calendar.Component) -> String {
        switch unit {
        case .month: start.formatted(.dateTime.month(.wide).year())
        case .weekOfYear: "Week of \(start.formatted(.dateTime.month().day()))"
        default: start.formatted(.dateTime.weekday().month().day())
        }
    }
}

extension IRCardState {
    fileprivate var title: String {
        switch self {
        case .new: "New"
        case .learning: "Learning"
        case .relearning: "Relearning"
        case .young: "Young"
        case .mature: "Mature"
        }
    }

    /// System colors, which adapt to dark mode and Increase Contrast, none of them the default accent (blue), with
    /// each next to its neighbors in the bar told apart with or without color vision.
    fileprivate var color: Color {
        switch self {
        case .new: .indigo
        case .learning: .orange
        case .relearning: .red
        case .young: .teal
        case .mature: .green
        }
    }
}

extension IRCardGroup {
    fileprivate var title: String {
        switch self {
        case .paragraph: "Paragraph cards"
        case .quiz: "Quiz cards"
        }
    }

    /// In Reviews, a quiz card's time is in the accent color made lighter.
    fileprivate var opacity: Double {
        switch self {
        case .paragraph: 1
        case .quiz: 0.45
        }
    }
}
