import Charts
import SwiftUI

/// Study time per day, week or month. Tap or drag across the bars to read one.
struct StudyTotalsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let runs: [RunRecord]
    var now: Date
    @State private var period: StudyPeriod = .day
    @State private var picked: String?

    init(runs: [RunRecord], now: Date, period: StudyPeriod = .day) {
        self.runs = runs
        self.now = now
        _period = State(initialValue: period)
    }

    var body: some View {
        let totals = StudyTotals.recent(runs, period: period, now: now)
        let shown = totals.first { label($0) == picked } ?? totals.last
        let isCurrent = shown?.start == totals.last?.start
        VStack(alignment: .leading, spacing: 12) {
            Picker("Period", selection: $period) {
                ForEach(StudyPeriod.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: period) { _, _ in picked = nil }

            VStack(alignment: .leading, spacing: 2) {
                Text(isCurrent ? period.current : shown.map(name) ?? "").font(.subheadline).foregroundStyle(.secondary)
                Text(StudyTotals.text(shown?.seconds ?? 0))
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy)).monospacedDigit()
                Text(isCurrent && totals.count > 1 ? "\(StudyTotals.text(totals[totals.count - 2].seconds)) \(period.previous)" : "Study time, without breaks")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            chart(totals, shown: shown)
        }
        .padding(.vertical, 6)
    }

    private func chart(_ totals: [StudyTotal], shown: StudyTotal?) -> some View {
        // Dates and larger text only leave room under every other bar, counting back from now.
        let step = period == .week || typeSize > .large ? 2 : 1
        let labels = totals.indices.filter { (totals.count - 1 - $0) % step == 0 }.map { label(totals[$0]) }
        return Chart(totals) { total in
            BarMark(x: .value("Period", label(total)), y: .value("Hours", total.seconds / 3600), width: .ratio(0.6))
                .foregroundStyle(total.start == shown?.start ? Theme.orange : Theme.orange.opacity(0.45))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .accessibilityLabel(name(total))
                .accessibilityValue(StudyTotals.text(total.seconds))
        }
        .chartXSelection(value: $picked)
        .chartXAxis {
            AxisMarks { value in
                if let text = value.as(String.self), labels.contains(text) { AxisValueLabel().font(.caption) }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let hours = value.as(Double.self) { Text(StudyTotals.text(hours * 3600)).font(.caption2) }
                }
            }
        }
        // An empty week still shows a sensible scale.
        .chartYScale(domain: 0...max(1, (totals.map(\.seconds).max() ?? 0) / 3600 * 1.05))
        .frame(height: 160)
        // The chosen bar is written out above in full-size text.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("Study time, \(period.span)")
    }

    /// Short axis text, unique within the chart.
    private func label(_ total: StudyTotal) -> String {
        switch period {
        case .day: total.start.formatted(.dateTime.weekday(.abbreviated))
        case .week: total.start.formatted(.dateTime.month(.defaultDigits).day())
        case .month: total.start.formatted(.dateTime.month(.abbreviated))
        }
    }

    private func name(_ total: StudyTotal) -> String {
        switch period {
        case .day: total.start.formatted(.dateTime.weekday(.wide).month().day())
        case .week: "Week of \(total.start.formatted(.dateTime.month().day()))"
        case .month: total.start.formatted(.dateTime.month(.wide).year())
        }
    }
}

/// Today and this week in one quiet line. It stays hidden until there is something to show.
struct StudyTimeLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let runs: [RunRecord]
    let now: Date

    var body: some View {
        let week = StudyTotals.current(runs, period: .week, now: now)
        if week > 0 {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                      : AnyLayout(HStackLayout(spacing: 20))
            layout {
                total(StudyPeriod.day.current, StudyTotals.current(runs, period: .day, now: now))
                total(StudyPeriod.week.current, week)
            }
            .font(.subheadline)
            .padding(.bottom, 20)
        }
    }

    private func total(_ name: String, _ seconds: TimeInterval) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            Text(StudyTotals.text(seconds)).bold().monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
