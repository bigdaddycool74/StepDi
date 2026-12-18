import Charts
import SwiftUI

struct TrendsView: View {
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var store: StepStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedRange: TrendRange = .sevenDays
    @State private var selectedMetric: TrendMetric = .steps

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let records = store.records(for: selectedRange)
        let goal = theme.dailyGoal

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Range Toggle
                    Picker("Range", selection: $selectedRange) {
                        ForEach(TrendRange.allCases) { range in
                            Text(range.rawValue).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)

                    // Metric Toggle
                    Picker("Metric", selection: $selectedMetric) {
                        ForEach(TrendMetric.allCases) { metric in
                            Text(metric.rawValue).tag(metric)
                        }
                    }
                    .pickerStyle(.segmented)

                    // Chart Card
                    chartCard(records: records, goal: goal, palette: palette)

                    // Key Metric Cards
                    metricsGrid(records: records, goal: goal, palette: palette)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Trends")
            .navigationBarTitleDisplayMode(.large)
            .refreshable {
                await store.refresh(theme: theme, requestAuthIfNeeded: true)
            }
        }
    }

    private func xAxisValues(for records: [DailyRecord], range: TrendRange) -> [Date] {
        guard !records.isEmpty else { return [] }
        switch range {
        case .sevenDays:
            return records.map(\.date)
        case .thirtyDays:
            let step = max(1, (records.count - 1) / 4)
            var indices = stride(from: 0, to: records.count, by: step).map { $0 }
            if let last = indices.last, records.count - 1 - last < step / 2 {
                indices.removeLast()
            }
            indices.append(records.count - 1)
            return indices.map { records[$0].date }
        case .ninetyDays, .oneYear:
            // 4 evenly spaced dates pulled slightly inside the right edge to prevent "..." truncation.
            let maxIdx = max(0, records.count - 1)
            let safeEnd = max(0, maxIdx - (range == .ninetyDays ? 4 : 14))
            let positions = [0, safeEnd / 3, (safeEnd * 2) / 3, safeEnd]
            var unique: [Date] = []
            for idx in positions {
                let d = records[idx].date
                if !unique.contains(d) {
                    unique.append(d)
                }
            }
            return unique
        }
    }

    private func metricValue(for record: DailyRecord) -> Double {
        switch selectedMetric {
        case .steps:
            return Double(record.steps)
        case .distance:
            return theme.distanceUnit.convert(meters: record.distanceMeters)
        case .floors:
            return Double(record.floors)
        }
    }

    private func formattedMetric(_ value: Double) -> String {
        switch selectedMetric {
        case .steps:
            return FormattingHelpers.steps(Int(value.rounded()))
        case .distance:
            if value >= 100 {
                return "\(String(format: "%.0f", value)) \(theme.distanceUnit.label)"
            } else if value >= 10 {
                return "\(String(format: "%.1f", value)) \(theme.distanceUnit.label)"
            } else {
                return "\(String(format: "%.2f", value)) \(theme.distanceUnit.label)"
            }
        case .floors:
            return FormattingHelpers.floors(Int(value.rounded()))
        }
    }

    private func chartCard(records: [DailyRecord], goal: Int, palette: StepDiPalette) -> some View {
        let total = records.reduce(0.0) { $0 + metricValue(for: $1) }
        let avg = records.isEmpty ? 0 : total / Double(records.count)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(selectedRange.rawValue) \(selectedMetric.rawValue)")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(palette.primaryText)
                    Text("Avg \(formattedMetric(avg)) / day")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
                if selectedMetric == .steps {
                    Label("Goal \(FormattingHelpers.compactSteps(goal))", systemImage: "line.diagonal")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                }
            }

            Chart {
                ForEach(records) { rec in
                    let val = metricValue(for: rec)
                    if selectedRange == .sevenDays || selectedRange == .thirtyDays {
                        BarMark(
                            x: .value("Date", rec.date, unit: .day),
                            y: .value(selectedMetric.rawValue, val)
                        )
                        .foregroundStyle(
                            selectedMetric == .steps && rec.steps >= goal
                                ? palette.accentGradient
                                : LinearGradient(
                                    colors: [palette.accent.opacity(0.75), palette.accent.opacity(0.42)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                        )
                        .cornerRadius(selectedRange == .sevenDays ? 6 : 3)
                    } else {
                        LineMark(
                            x: .value("Date", rec.date, unit: .day),
                            y: .value(selectedMetric.rawValue, val)
                        )
                        .foregroundStyle(palette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        AreaMark(
                            x: .value("Date", rec.date, unit: .day),
                            y: .value(selectedMetric.rawValue, val)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [palette.accent.opacity(0.28), palette.accent.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                }

                if selectedMetric == .steps {
                    RuleMark(y: .value("Goal", goal))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .foregroundStyle(palette.primaryText.opacity(0.5))
                }
            }
            .chartXAxis {
                let axisDates = xAxisValues(for: records, range: selectedRange)
                AxisMarks(values: axisDates) { _ in
                    AxisValueLabel(
                        format: selectedRange == .sevenDays
                            ? .dateTime.weekday(.abbreviated)
                            : .dateTime.month(.abbreviated).day(),
                        centered: selectedRange == .sevenDays
                    )
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                }
            }
            .chartPlotStyle { plotArea in
                plotArea.padding(.trailing, 14)
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(palette.border)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            if selectedMetric == .distance {
                                Text(String(format: "%.0f", v))
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryText)
                            } else {
                                Text(FormattingHelpers.compactSteps(Int(v.rounded())))
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryText)
                            }
                        }
                    }
                }
            }
            .frame(height: 240)
        }
        .padding(18)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
    }

    private func metricsGrid(records: [DailyRecord], goal: Int, palette: StepDiPalette) -> some View {
        let total = records.reduce(0.0) { $0 + metricValue(for: $1) }
        let average = records.isEmpty ? 0 : total / Double(records.count)
        let best = records.max(by: { metricValue(for: $0) < metricValue(for: $1) })
        let bestValue = best.map { metricValue(for: $0) } ?? 0
        let bestDateLabel = best.map { $0.date.formatted(.dateTime.month(.abbreviated).day()) } ?? "—"

        let goalHits = records.filter { $0.steps >= goal }.count
        let hitRate = records.isEmpty ? 0 : Double(goalHits) / Double(records.count)
        let activeStreak = store.currentStreak(goal: goal)
        let longest = store.longestStreak(goal: goal, in: records)

        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 12
        ) {
            metricCard(
                title: "Daily Average",
                value: formattedMetric(average),
                subtitle: "Over \(selectedRange.rawValue)",
                icon: "chart.line.uptrend.xyaxis",
                palette: palette
            )
            metricCard(
                title: "Total",
                value: formattedMetric(total),
                subtitle: "\(records.count) days",
                icon: "sum",
                palette: palette
            )
            metricCard(
                title: "Best Day",
                value: formattedMetric(bestValue),
                subtitle: bestDateLabel,
                icon: "trophy.fill",
                palette: palette
            )

            if selectedMetric == .steps {
                metricCard(
                    title: "Goal Hit Rate",
                    value: FormattingHelpers.percent(hitRate),
                    subtitle: "\(goalHits) of \(records.count) days",
                    icon: "target",
                    palette: palette
                )
                metricCard(
                    title: "Current Streak",
                    value: "\(activeStreak)d",
                    subtitle: "Consecutive goal days",
                    icon: "flame.fill",
                    palette: palette
                )
                metricCard(
                    title: "Longest Streak",
                    value: "\(longest)d",
                    subtitle: "Within \(selectedRange.rawValue)",
                    icon: "crown.fill",
                    palette: palette
                )
            } else {
                metricCard(
                    title: "Goal Days",
                    value: "\(goalHits)",
                    subtitle: "Step goal hit in \(selectedRange.rawValue)",
                    icon: "checkmark.seal.fill",
                    palette: palette
                )
            }
        }
    }

    private func metricCard(
        title: String,
        value: String,
        subtitle: String,
        icon: String,
        palette: StepDiPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }

            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(palette.primaryText)
                .minimumScaleFactor(0.75)
                .lineLimit(1)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
    }
}

#if DEBUG
#Preview {
    TrendsView()
        .environmentObject(ThemeManager())
        .environmentObject(StepStore())
}
#endif
