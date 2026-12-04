import AnkiCore
import Charts
import SwiftUI

/// The Tiers' new cards over the next three months, a dot each: a row for
/// each Tier that has new cards then, on one axis of days from today, each
/// day's dots stacked in its column, so a column's height is how many new
/// cards the Tier gives that day. Swift Charts' dot plot, a PointMark for
/// each card. The days are study days (IRTiers.schedule), named by the dates
/// they fall on if new cards are studied every day, as a forecast is.
///
/// It is drawn at one scale, 16 points a day and a dot's pitch a row, wider
/// than its pane: no part of it depends on the room the window gives it, so
/// resizing the window or its panes moves it and never lays it out again.
/// The days scroll sideways under the pointer, and the Tiers' names and
/// legends stay, as Calendar's hours and Numbers' header columns do; all of
/// it scrolls up and down when the page is shorter than it (Human Interface
/// Guidelines, Scroll views: a horizontal scroll view in a vertical one).
/// Its leading edge is the title's and the table's (Charts: align a chart
/// with surrounding interface elements). A light line parts each day from
/// the next, and a grid line each week, with its date.
///
/// Its marks are identified as Apple's charts identify theirs (Human
/// Interface Guidelines, Charts): the first three documents of each Tier,
/// those read now and next, have a color, named in a legend under the row,
/// and the others are gray, together as Others; a document's dots also stand
/// apart by where they come in time. The day under the pointer is named in
/// the line over the chart, with each document's cards that day, as Show
/// Statistics names the bar under the pointer and the Health app its
/// selection (Swift Charts' chartXSelection, the pointer resting on a day
/// being the Mac's selection). Selecting documents in the table under the
/// chart brings their dots forward, others' in their Tier fading, as rows
/// under an Apple chart update it.
struct TierChart: View {
    let schedule: IRTierSchedule
    let titles: [String: String]
    let dailyNewCards: [Int]
    let selection: Set<String>
    /// Around the chart, inside the area that scrolls.
    let insets: EdgeInsets
    @State private var pointer: DayPointer?

    /// The study days the chart shows: three months', thirteen weeks.
    nonisolated static let days = 91

    var body: some View {
        let rows = TierRow.rows(schedule, titles: titles, dailyNewCards: dailyNewCards, selection: selection)
        VStack(alignment: .leading, spacing: 10) {
            Text(line(rows))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, insets.leading)
            if !rows.isEmpty {
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: Layout.spacing) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(rows) { row in
                                TierLabel(row: row)
                                    .padding(.bottom, Layout.legendHeight + Layout.rowSpacing)
                            }
                        }
                        ScrollView(.horizontal) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(rows) { row in
                                    TierPlot(row: row, pointer: $pointer)
                                        .padding(.bottom, Layout.legendHeight + Layout.rowSpacing)
                                }
                                DayAxis(schedule: schedule)
                            }
                            .padding(.trailing, insets.trailing)
                        }
                        // Under each row, where the days leave room for it, and still while they scroll.
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(rows) { row in
                                    TierLegend(titles: row.titles)
                                        .frame(height: Layout.legendHeight)
                                        .padding(.top, row.plotHeight)
                                        .padding(.bottom, Layout.rowSpacing)
                                }
                            }
                        }
                    }
                    .padding(EdgeInsets(top: insets.top, leading: insets.leading, bottom: insets.bottom, trailing: 0))
                }
                // As tall as the chart, or shorter, scrolling, when the page hasn't the room.
                .frame(maxHeight: rows.map(\.totalHeight).reduce(0, +) + Layout.axisHeight + insets.top + insets.bottom)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "31 new cards a day", or the day under the pointer: "Tier 4 · Sat,
    /// Nov 21 · 16 new cards: Thought as Syntax 14, Conditionals 2".
    private func line(_ rows: [TierRow]) -> String {
        guard let pointer, let row = rows.first(where: { $0.tier == pointer.tier }) else {
            let total = rows.map(\.rate).reduce(0, +)
            return total == 0 ? "No new cards" : plural(total, "new card") + " a day"
        }
        let cards = row.days.indices.contains(pointer.day) ? row.days[pointer.day] : []
        let date = schedule.date(pointer.day).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let head = [IRDecks.tierNames[row.tier], pointer.day == 0 ? "Today" : date, plural(cards.count, "new card")]
            .joined(separator: " · ")
        let places = cards.reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        guard !places.isEmpty else { return head }
        return head + ": " + places.map { place in
            "\(row.titles[place]) \(cards.filter { $0 == place }.count.formatted())"
        }.joined(separator: ", ")
    }

}

extension IRTierSchedule {
    /// "Today", "Nov 21, 2026": a study day as the table names it.
    func name(ofDay day: Int) -> String {
        day == 0 ? "Today" : date(day).formatted(date: .abbreviated, time: .omitted)
    }
}

/// A document's color in the chart, its legend and the table: the first
/// three documents of a Tier have a system color each, the others gray.
enum TierMark {
    static let colors: [Color] = [.blue, .orange, .green]

    static func color(_ place: Int) -> Color { place < colors.count ? colors[place] : .gray }
}

/// A document's color as a legend shows it, the size of a line's capitals.
struct TierMarkSymbol: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

/// The chart's fixed measures, in points.
private enum Layout {
    /// A day's column: three dots side by side at a dot's pitch, and a gap, which the line between days is in.
    static let dayWidth: CGFloat = 16
    static let across = 3
    static let pitch: CGFloat = 4
    static let diameter: CGFloat = 3
    static var plotWidth: CGFloat { dayWidth * CGFloat(TierChart.days) }
    /// The Tier's name over its new cards a day, beside its row.
    static let labelWidth: CGFloat = 64
    static let labelHeight: CGFloat = 30
    static let spacing: CGFloat = 8
    static let legendHeight: CGFloat = 18
    static let rowSpacing: CGFloat = 12
    static let axisHeight: CGFloat = 24
}

/// The day under the pointer, in a Tier's row.
private struct DayPointer: Equatable {
    let tier: Int
    let day: Int
}

/// A Tier's row: its cards on each study day of the chart, as their
/// documents' places in the Tier, and the titles of its documents there.
private struct TierRow: Identifiable {
    let tier: Int
    let rate: Int
    let days: [[Int]]
    let titles: [String]
    /// The places of the documents whose dots fade: all but those selected, if any of its documents is.
    let faded: Set<Int>
    var id: Int { tier }

    /// The height of its dots: as many rows of dots as its fullest day needs, and no less than its name's.
    var plotHeight: CGFloat {
        let most = days.map(\.count).max() ?? 0
        return max(CGFloat((most + Layout.across - 1) / Layout.across) * Layout.pitch + 2, Layout.labelHeight)
    }

    /// Its dots, its name beside them and its legend under them.
    var totalHeight: CGFloat { plotHeight + Layout.legendHeight + Layout.rowSpacing }

    static func rows(
        _ schedule: IRTierSchedule, titles: [String: String], dailyNewCards: [Int], selection: Set<String>
    ) -> [TierRow] {
        schedule.days.indices.compactMap { tier in
            let days = Array(schedule.days[tier].prefix(TierChart.days))
            guard let last = days.flatMap(\.self).max() else { return nil }
            let documents = Array(schedule.documents[tier].prefix(last + 1))
            let selected = Set(documents.indices.filter { selection.contains(documents[$0]) })
            return TierRow(
                tier: tier, rate: dailyNewCards.indices.contains(tier) ? dailyNewCards[tier] : 0, days: days,
                titles: documents.map { titles[$0] ?? "" },
                faded: selected.isEmpty ? [] : Set(documents.indices).subtracting(selected))
        }
    }
}

/// A Tier's name over its new cards a day, beside its row, at its foot.
private struct TierLabel: View {
    let row: TierRow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(IRDecks.tierNames[row.tier])
                .fontWeight(.medium)
            Text("\(row.rate.formatted()) a day")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(width: Layout.labelWidth, height: row.plotHeight, alignment: .bottomLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(IRDecks.tierNames[row.tier]), \(row.rate.formatted()) new cards a day")
        .accessibilityValue(row.titles.joined(separator: ", "))
    }
}

/// A Tier's dots, over its days' lines and the day under the pointer.
private struct TierPlot: View {
    let row: TierRow
    @Binding var pointer: DayPointer?

    var body: some View {
        ZStack {
            DayHighlight(row: row, pointer: $pointer)
            RowDots(days: row.days, faded: row.faded, height: row.plotHeight)
                .equatable()
                .allowsHitTesting(false)
        }
        .frame(width: Layout.plotWidth, height: row.plotHeight)
        .accessibilityHidden(true)
    }
}

/// A Tier's legend: the colored documents' titles, and Others for the gray
/// ones, if any; titles are shortened to the room there is.
private struct TierLegend: View {
    let titles: [String]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(titles.prefix(TierMark.colors.count).indices, id: \.self) { place in
                entry(titles[place], color: TierMark.color(place))
            }
            if titles.count > TierMark.colors.count {
                entry("Others", color: .gray)
                    .layoutPriority(1)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func entry(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            TierMarkSymbol(color: color)
            Text(title)
                .lineLimit(1)
        }
        .help(title)
    }
}

/// Behind a row's dots: a light line between days, its weeks' grid lines,
/// and the day under the pointer, shaded. Only this is drawn again as the pointer moves, not the
/// dots, which pass the pointer through to it.
private struct DayHighlight: View {
    let row: TierRow
    @Binding var pointer: DayPointer?

    var body: some View {
        Chart {
            if let pointer, pointer.tier == row.tier {
                RectangleMark(
                    xStart: .value("Day", Double(pointer.day)), xEnd: .value("Day", Double(pointer.day + 1)),
                    yStart: .value("Height", 0.0), yEnd: .value("Height", Double(row.plotHeight)))
                .foregroundStyle(Color.primary.opacity(0.1))
            }
        }
        .modifier(PlotScales(height: row.plotHeight))
        .chartXAxis {
            // Light, as the day under the pointer is named too (Charts: fewer, lighter lines where people can inspect).
            AxisMarks(values: Array(0...TierChart.days).filter { $0 % 7 != 0 }) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color.primary.opacity(0.1))
            }
            AxisMarks(values: Array(stride(from: 0, through: TierChart.days, by: 7))) { _ in AxisGridLine() }
        }
        .chartXSelection(value: Binding {
            pointer.flatMap { $0.tier == row.tier ? Double($0.day) + 0.5 : nil }
        } set: { value in
            if let value {
                pointer = DayPointer(tier: row.tier, day: min(max(Int(value), 0), TierChart.days - 1))
            } else if pointer?.tier == row.tier {
                pointer = nil
            }
        })
    }
}

/// A row's dots, drawn again only when they change.
private struct RowDots: View, Equatable {
    let days: [[Int]]
    let faded: Set<Int>
    let height: CGFloat

    var body: some View {
        // Made once for the chart, not once for each of its marks.
        let dots = dots
        Chart {
            ForEach(dots.indices, id: \.self) { index in
                let dot = dots[index]
                // PointMarks, not a PointPlot: in a window on screen, macOS 27 draws a PointPlot's symbols at
                // their default size whatever symbolSize says (an image renderer draws them at the size given).
                PointMark(x: .value("Day", dot.x), y: .value("Height", dot.y))
                    .foregroundStyle(TierMark.color(dot.place))
                    .opacity(faded.contains(dot.place) ? 0.12 : 1)
                    .symbolSize(CGSize(width: Layout.diameter, height: Layout.diameter))
            }
        }
        .modifier(PlotScales(height: height))
        .chartXAxis(.hidden)
    }

    /// Each card at its place: its day's column, from the bottom, three to a row.
    private var dots: [(x: Double, y: Double, place: Int)] {
        let gap = Layout.dayWidth - CGFloat(Layout.across) * Layout.pitch
        return days.enumerated().flatMap { day, places in
            places.enumerated().map { index, place in
                let x = (gap / 2 + (CGFloat(index % Layout.across) + 0.5) * Layout.pitch) / Layout.dayWidth
                let y = (CGFloat(index / Layout.across) + 0.5) * Layout.pitch + 1
                return (Double(day) + Double(x), Double(y), place)
            }
        }
    }
}

/// A row's days across and points up, with no y axis or legend, the same for its two charts.
private struct PlotScales: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: 0...Double(TierChart.days))
            .chartYScale(domain: 0...Double(height))
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
    }
}

/// The chart's axis, under its rows: a date a week from today, Today first,
/// each after its grid line's tick (Charts: a label on the trailing side of
/// its grid line, anchored by a tick).
private struct DayAxis: View {
    let schedule: IRTierSchedule

    var body: some View {
        Chart {
            RuleMark(x: .value("Day", 0))
                .foregroundStyle(.clear)
        }
        .chartXScale(domain: 0...Double(TierChart.days))
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, to: TierChart.days, by: 7))) { value in
                let day = value.as(Int.self) ?? 0
                AxisTick()
                AxisValueLabel(anchor: .topLeading) {
                    Text(day == 0 ? "Today" : schedule.date(day).formatted(.dateTime.month(.abbreviated).day()))
                }
            }
        }
        .chartYAxis(.hidden)
        .chartPlotStyle { $0.frame(height: 0) }
        .frame(width: Layout.plotWidth, height: Layout.axisHeight, alignment: .top)
        .accessibilityHidden(true)
    }
}
