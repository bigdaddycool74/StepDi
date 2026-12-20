import Charts
import HealthKit
import SwiftUI
import WidgetKit

struct StepDiWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let diagnostic: String?

    init(date: Date, snapshot: WidgetSnapshot?, diagnostic: String? = nil) {
        self.date = date
        self.snapshot = snapshot
        self.diagnostic = diagnostic
    }
}

private enum WidgetFallbackCache {
    private static let lock = NSLock()
    private static var lastSnapshot: WidgetSnapshot?

    static func load() -> WidgetSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return lastSnapshot
    }

    static func save(_ snapshot: WidgetSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        lastSnapshot = snapshot
    }
}

struct StepDiTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> StepDiWidgetEntry {
        StepDiWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.load() ?? WidgetFallbackCache.load())
    }

    func getSnapshot(in context: Context, completion: @escaping (StepDiWidgetEntry) -> Void) {
        let cached = WidgetSnapshotStore.load()
        if let cached, !needsHealthKitFallback(cached) {
            WidgetFallbackCache.save(cached)
            completion(StepDiWidgetEntry(date: Date(), snapshot: cached, diagnostic: nil))
            return
        }

        if context.isPreview {
            let fallback = cached ?? WidgetFallbackCache.load()
            let diag = fallback == nil ? "\(defaultsDiagnostic()) · hk:preview" : nil
            completion(StepDiWidgetEntry(date: Date(), snapshot: fallback, diagnostic: diag))
            return
        }

        let base = cached ?? WidgetFallbackCache.load()
        let udStatus = defaultsDiagnostic()
        Task {
            let (resolved, hkStatus) = await loadFromHealthKitFallback(base: base)
            if let resolved {
                WidgetFallbackCache.save(resolved)
            }
            let diag = resolved == nil ? "\(udStatus) · hk:\(hkStatus)" : nil
            completion(StepDiWidgetEntry(date: Date(), snapshot: resolved, diagnostic: diag))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StepDiWidgetEntry>) -> Void) {
        let now = Date()
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
        let cached = WidgetSnapshotStore.load()

        if let cached, !needsHealthKitFallback(cached) {
            WidgetFallbackCache.save(cached)
            let entry = StepDiWidgetEntry(date: now, snapshot: cached, diagnostic: nil)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
            return
        }

        let base = cached ?? WidgetFallbackCache.load()
        let udStatus = defaultsDiagnostic()
        Task {
            let (resolved, hkStatus) = await loadFromHealthKitFallback(base: base)
            if let resolved {
                WidgetFallbackCache.save(resolved)
            }
            let diag = resolved == nil ? "\(udStatus) · hk:\(hkStatus)" : nil
            let entry = StepDiWidgetEntry(date: now, snapshot: resolved, diagnostic: diag)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    private func defaultsDiagnostic() -> String {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let keys = ["stepdi_widget_snapshot_v1", "widgetSnapshotJSON"]
        var sawUnreadable = false

        for groupID in WidgetSnapshotStore.candidateGroupIdentifiers {
            guard let defaults = UserDefaults(suiteName: groupID) else { continue }
            for key in keys {
                if let str = defaults.string(forKey: key) {
                    if let data = str.data(using: .utf8),
                       (try? decoder.decode(WidgetSnapshot.self, from: data)) != nil {
                        return "ud:decoded"
                    }
                    sawUnreadable = true
                } else if let data = defaults.data(forKey: key) {
                    if (try? decoder.decode(WidgetSnapshot.self, from: data)) != nil {
                        return "ud:decoded"
                    }
                    sawUnreadable = true
                }
            }
        }
        return sawUnreadable ? "ud:unreadable" : "ud:nil"
    }

    private func needsHealthKitFallback(_ snapshot: WidgetSnapshot) -> Bool {
        snapshot.isStale || (snapshot.steps > 0 && snapshot.rolling7DayAverage <= 0)
    }

    private func loadFromHealthKitFallback(base: WidgetSnapshot?) async -> (WidgetSnapshot?, String) {
        guard HealthKitManager.shared.isAvailable else {
            return (base ?? WidgetFallbackCache.load(), "err:unavail")
        }

        do {
            async let summaryTask = HealthKitManager.shared.fetchTodaySummary()
            async let hourlyTask = HealthKitManager.shared.fetchHourlySteps(for: Date())
            async let history7Task = HealthKitManager.shared.fetchDailyHistory(days: 7)
            let (summary, hourly, history7) = try await (summaryTask, hourlyTask, history7Task)

            // Avoid replacing an empty state with zero-data if HealthKit returned nothing and we never had a snapshot.
            let hasHealthData = summary.steps > 0 || summary.distanceMeters > 0 || summary.floors > 0 || history7.contains(where: { $0.steps > 0 })
            if !hasHealthData {
                return (base ?? WidgetFallbackCache.load(), "empty")
            }

            let rolling7Avg: Double = {
                if !history7.isEmpty {
                    let total = history7.reduce(0) { $0 + $1.steps }
                    return Double(total) / Double(history7.count)
                }
                return base?.rolling7DayAverage ?? 0
            }()

            let now = Date()
            let snapshot = WidgetSnapshot(
                generatedAt: now,
                dayKey: DayKey.string(from: now),
                steps: summary.steps,
                dailyGoal: base?.dailyGoal ?? AppConstants.defaultDailyGoal,
                distanceMeters: summary.distanceMeters,
                floors: summary.floors,
                rolling7DayAverage: rolling7Avg,
                currentStreak: base?.currentStreak ?? 0,
                hourly: hourly,
                accentPresetRaw: base?.accentPresetRaw ?? AccentPreset.neonMint.rawValue,
                appearanceModeRaw: base?.appearanceModeRaw ?? AppearanceMode.system.rawValue,
                darkSurfaceRaw: base?.darkSurfaceRaw ?? DarkSurfaceStyle.oled.rawValue,
                distanceUnitRaw: base?.distanceUnitRaw ?? DistanceUnit.km.rawValue
            )
            return (snapshot, "ok:\(summary.steps)")
        } catch {
            return (base ?? WidgetFallbackCache.load(), shortHealthKitStatus(for: error))
        }
    }

    private func shortHealthKitStatus(for error: Error) -> String {
        if let hkError = error as? HKError {
            switch hkError.code {
            case .errorNoData:
                return "empty"
            case .errorDatabaseInaccessible:
                return "locked"
            case .errorAuthorizationDenied:
                return "err:denied"
            case .errorAuthorizationNotDetermined:
                return "err:noAuth"
            case .errorHealthDataUnavailable:
                return "err:unavail"
            default:
                return "err:\(hkError.errorCode)"
            }
        }
        let nsError = error as NSError
        let desc = nsError.localizedDescription.lowercased()
        if desc.contains("protected") || desc.contains("locked") {
            return "locked"
        }
        return "err:\(nsError.code)"
    }
}

struct StepDiWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var systemScheme
    let entry: StepDiWidgetEntry

    var body: some View {
        let snapshot = entry.snapshot
        let appearance = snapshot?.appearanceMode ?? .system
        let effectiveDark: Bool = {
            switch appearance {
            case .system: return systemScheme == .dark
            case .day: return false
            case .night: return true
            }
        }()
        let surface = snapshot?.darkSurface ?? .oled
        let accentPreset = snapshot?.accentPreset ?? .neonMint

        let bgColor: Color = effectiveDark
            ? Color(hex: surface == .oled ? 0x000000 : 0x14161A)
            : Color(hex: 0xF5F7FA)
        let cardColor: Color = effectiveDark
            ? Color(hex: surface == .oled ? 0x121316 : 0x1E2128)
            : Color(hex: 0xFFFFFF)
        let primaryText: Color = effectiveDark ? .white : Color(hex: 0x101318)
        let secondaryText: Color = effectiveDark ? Color.white.opacity(0.62) : Color(hex: 0x5B6472)
        let trackColor: Color = effectiveDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)

        Group {
            if let snapshot {
                switch family {
                case .systemMedium:
                    mediumView(
                        snapshot: snapshot,
                        accent: accentPreset,
                        card: cardColor,
                        primary: primaryText,
                        secondary: secondaryText,
                        track: trackColor
                    )
                default:
                    smallView(
                        snapshot: snapshot,
                        accent: accentPreset,
                        primary: primaryText,
                        secondary: secondaryText,
                        track: trackColor
                    )
                }
            } else {
                emptyStateView(
                    accent: accentPreset.color,
                    primary: primaryText,
                    secondary: secondaryText,
                    diagnostic: entry.diagnostic
                )
            }
        }
        .containerBackground(bgColor, for: .widget)
    }

    private func emptyStateView(accent: Color, primary: Color, secondary: Color, diagnostic: String?) -> some View {
        VStack(spacing: 5) {
            Image(systemName: "figure.walk.circle")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(accent)

            Text("Open StepDi")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            Text("Tap to sync steps")
                .font(.caption2)
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            if let diagnostic, !diagnostic.isEmpty {
                Text(diagnostic)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(secondary.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 2)
            }
        }
        .padding(8)
    }

    private func smallView(
        snapshot: WidgetSnapshot,
        accent: AccentPreset,
        primary: Color,
        secondary: Color,
        track: Color
    ) -> some View {
        let ratio = snapshot.progress

        return VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(track, lineWidth: 10)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(
                        accent.gradient,
                        style: StrokeStyle(lineWidth: 10, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                VStack(spacing: 1) {
                    Text(FormattingHelpers.steps(snapshot.steps))
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(primary)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(FormattingHelpers.percent(snapshot.rawProgress))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent.color)
                }
                .padding(.horizontal, 12)
            }
            .frame(maxWidth: 96, maxHeight: 96)

            HStack(spacing: 6) {
                Text(FormattingHelpers.distance(meters: snapshot.distanceMeters, unit: snapshot.distanceUnit))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(secondary)
                Text("·")
                    .font(.caption2)
                    .foregroundStyle(secondary)
                Text("\(snapshot.floors) fl")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(secondary)
            }
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
        }
        .padding(2)
    }

    private func mediumView(
        snapshot: WidgetSnapshot,
        accent: AccentPreset,
        card: Color,
        primary: Color,
        secondary: Color,
        track: Color
    ) -> some View {
        let ratio = snapshot.progress

        return HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(track, lineWidth: 12)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(
                        accent.gradient,
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                VStack(spacing: 2) {
                    Text(FormattingHelpers.steps(snapshot.steps))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(primary)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text("of \(FormattingHelpers.compactSteps(snapshot.dailyGoal))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(secondary)
                }
                .padding(.horizontal, 14)
            }
            .frame(width: 112, height: 112)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("StepDi")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accent.color)
                    Spacer()
                    if snapshot.currentStreak > 0 {
                        Text("\(snapshot.currentStreak)d streak")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(secondary)
                    }
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(FormattingHelpers.distance(meters: snapshot.distanceMeters, unit: snapshot.distanceUnit))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text("Distance")
                            .font(.caption2)
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(snapshot.floors)")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text("Floors")
                            .font(.caption2)
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(FormattingHelpers.compactSteps(Int(snapshot.rolling7DayAverage.rounded())))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text("7D Avg")
                            .font(.caption2)
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                Chart(snapshot.hourly) { bucket in
                    BarMark(
                        x: .value("H", bucket.hour),
                        y: .value("S", bucket.steps)
                    )
                    .foregroundStyle(accent.color.opacity(0.85))
                    .cornerRadius(2)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 36)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(.vertical, 4)
    }
}

struct StepDiStatusWidget: Widget {
    let kind: String = "StepDiStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StepDiTimelineProvider()) { entry in
            StepDiWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("StepDi Steps")
        .description("Track your daily steps, distance, floors, and hourly cadence.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct StepDiWidgetsBundle: WidgetBundle {
    var body: some Widget {
        StepDiStatusWidget()
    }
}

#if DEBUG
#Preview(as: .systemSmall) {
    StepDiStatusWidget()
} timeline: {
    StepDiWidgetEntry(date: .now, snapshot: nil)
}

#Preview(as: .systemMedium) {
    StepDiStatusWidget()
} timeline: {
    StepDiWidgetEntry(date: .now, snapshot: nil)
}
#endif
