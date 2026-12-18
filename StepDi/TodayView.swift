import Charts
import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var store: StepStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let today = store.todayRecord
        let goal = theme.dailyGoal
        let ratio = goal > 0 ? Double(today.steps) / Double(goal) : 0
        let avg7 = store.rolling7DayAverage()
        let streak = store.currentStreak(goal: goal)
        let currentHour = max(1, Calendar.current.component(.hour, from: Date()) + 1)
        let pacePerHour = today.steps / currentHour

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if needsHealthPrompt {
                        healthConnectBanner(palette: palette)
                    }

                    // Main Goal Ring Card
                    VStack(spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.secondaryText)
                                Text("Daily Steps")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(palette.primaryText)
                            }
                            Spacer()
                            // 7-day rolling average badge
                            HStack(spacing: 5) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.caption.weight(.semibold))
                                Text("7D Avg \(FormattingHelpers.steps(Int(avg7.rounded())))")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                        }

                        ZStack {
                            Circle()
                                .stroke(palette.track, lineWidth: 22)

                            Circle()
                                .trim(from: 0, to: min(1.0, max(0, ratio)))
                                .stroke(
                                    palette.accentGradient,
                                    style: StrokeStyle(lineWidth: 22, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                                .animation(.spring(response: 0.65, dampingFraction: 0.8), value: ratio)

                            VStack(spacing: 6) {
                                Text(FormattingHelpers.steps(today.steps))
                                    .font(.system(size: 46, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(palette.primaryText)
                                    .minimumScaleFactor(0.6)
                                    .lineLimit(1)

                                Text("of \(FormattingHelpers.steps(goal)) goal")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.secondaryText)

                                if today.steps >= goal {
                                    Label("Goal reached", systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .padding(.top, 2)
                                } else {
                                    Text("\(FormattingHelpers.steps(max(0, goal - today.steps))) left")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.secondaryText)
                                        .padding(.top, 2)
                                }
                            }
                            .padding(.horizontal, 28)
                        }
                        .frame(width: 230, height: 230)
                        .padding(.vertical, 6)

                        // Distance + Floors pills
                        HStack(spacing: 12) {
                            statPill(
                                icon: "map.fill",
                                label: "Distance",
                                value: FormattingHelpers.distance(meters: today.distanceMeters, unit: theme.distanceUnit),
                                palette: palette
                            )
                            statPill(
                                icon: "stairs",
                                label: "Floors",
                                value: FormattingHelpers.floors(today.floors),
                                palette: palette
                            )
                        }

                        // Goal % / Pace / Streak pill
                        HStack(spacing: 0) {
                            compactMetric(title: "Goal", value: FormattingHelpers.percent(ratio), palette: palette)
                            Divider()
                                .frame(height: 26)
                                .background(palette.border)
                            compactMetric(title: "Pace", value: "\(FormattingHelpers.steps(pacePerHour))/hr", palette: palette)
                            Divider()
                                .frame(height: 26)
                                .background(palette.border)
                            compactMetric(title: "Streak", value: "\(streak)d", palette: palette)
                        }
                        .padding(.vertical, 10)
                        .background(palette.elevatedCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(18)
                    .background(palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(palette.border, lineWidth: 1)
                    )

                    // Hourly Cadence Bar Chart
                    hourlyChartCard(palette: palette)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("StepDi")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await store.refresh(theme: theme, requestAuthIfNeeded: true)
                        }
                    } label: {
                        if case .syncing = store.syncState {
                            ProgressView()
                                .tint(palette.accent)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .accessibilityLabel("Refresh steps")
                }
            }
            .refreshable {
                await store.refresh(theme: theme, requestAuthIfNeeded: true)
            }
        }
    }

    private var needsHealthPrompt: Bool {
        if case .unavailable = store.syncState { return false }
        return !HealthKitManager.shared.hasRequestedAuthorization()
    }

    private func healthConnectBanner(palette: StepDiPalette) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "heart.text.square.fill")
                .font(.title2)
                .foregroundStyle(palette.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text("Connect Apple Health")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Text("Sync merged steps, distance, and floors.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }

            Spacer()

            Button("Sync") {
                Task {
                    await store.connectAndSync(theme: theme)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.isDark ? Color.black : Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.accent, in: Capsule())
        }
        .padding(14)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.accent.opacity(0.35), lineWidth: 1)
        )
    }

    private func statPill(icon: String, label: String, value: String, palette: StepDiPalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 30, height: 30)
                .background(palette.accent.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                Text(value)
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.primaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.elevatedCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func compactMetric(title: String, value: String, palette: StepDiPalette) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(palette.primaryText)
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private func hourlyChartCard(palette: StepDiPalette) -> some View {
        let peakBucket = store.hourlySteps.max(by: { $0.steps < $1.steps })
        let peakSteps = peakBucket?.steps ?? 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hourly Cadence")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(palette.primaryText)
                    if let peak = peakBucket, peak.steps > 0 {
                        Text("Peak \(FormattingHelpers.steps(peak.steps)) steps around \(FormattingHelpers.hourLabel(peak.hour))")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    } else {
                        Text("Steps by hour today")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                Spacer()
            }

            Chart(store.hourlySteps) { bucket in
                BarMark(
                    x: .value("Hour", bucket.hour),
                    y: .value("Steps", bucket.steps)
                )
                .foregroundStyle(
                    bucket.steps > 0 && bucket.steps == peakSteps
                        ? palette.accentGradient
                        : LinearGradient(
                            colors: [palette.accent.opacity(0.75), palette.accent.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                )
                .cornerRadius(4)
            }
            .chartXScale(domain: 0...23)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                    AxisValueLabel {
                        if let hour = value.as(Int.self) {
                            Text(FormattingHelpers.hourLabel(hour))
                                .font(.caption2)
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(palette.border)
                    AxisValueLabel {
                        if let v = value.as(Int.self) {
                            Text(FormattingHelpers.compactSteps(v))
                                .font(.caption2)
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                }
            }
            .frame(height: 180)
        }
        .padding(18)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
    }
}

#if DEBUG
#Preview {
    TodayView()
        .environmentObject(ThemeManager())
        .environmentObject(StepStore())
}
#endif
