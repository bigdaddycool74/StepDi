import Charts
import HealthKit
import SwiftUI
import WidgetKit

struct StepDiWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let diagnostic: String?
    let isStale: Bool
    let fetchedAt: Date?
    let source: WidgetFetchSource?

    init(
        date: Date,
        snapshot: WidgetSnapshot?,
        diagnostic: String? = nil,
        isStale: Bool = false,
        fetchedAt: Date? = nil,
        source: WidgetFetchSource? = nil
    ) {
        self.date = date
        self.snapshot = snapshot
        self.diagnostic = diagnostic
        self.isStale = isStale
        self.fetchedAt = fetchedAt ?? snapshot?.effectiveFetchedAt
        self.source = source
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
        // Only cache valid non-empty readings so failed/empty background reads cannot poison fallback cache.
        guard snapshot.steps > 0 || snapshot.distanceMeters > 0 || snapshot.floors > 0 else {
            return
        }
        if snapshot.steps == 0,
           let existing = lastSnapshot,
           existing.steps > 0,
           existing.dayKey == snapshot.dayKey {
            return
        }
        lastSnapshot = snapshot
    }
}

struct StepDiTimelineProvider: TimelineProvider {
    private static let cleanRefreshMinutes = 45
    private static let retryRefreshMinutes = 15

    func placeholder(in context: Context) -> StepDiWidgetEntry {
        let cached = WidgetSnapshotStore.load() ?? WidgetFallbackCache.load()
        return StepDiWidgetEntry(
            date: Date(),
            snapshot: cached?.markedAsStale(),
            isStale: true,
            fetchedAt: cached?.effectiveFetchedAt,
            source: cached != nil ? .localCacheStale : nil
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (StepDiWidgetEntry) -> Void) {
        let now = Date()
        if context.isPreview {
            let cached = WidgetSnapshotStore.load()
            let fallback = cached ?? WidgetFallbackCache.load()
            let isFallbackFromAppGroup = cached != nil
            let diag = fallback == nil ? "\(defaultsDiagnostic()) · hk:preview" : nil
            let entry = StepDiWidgetEntry(
                date: now,
                snapshot: fallback?.markedAsStale(),
                diagnostic: diag,
                isStale: true,
                fetchedAt: fallback?.effectiveFetchedAt,
                source: fallback == nil ? nil : (isFallbackFromAppGroup ? .appGroup : .localCacheStale)
            )
            completion(entry)
            return
        }

        Task {
            let result = await resolveEntry(now: now)
            completion(result.entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StepDiWidgetEntry>) -> Void) {
        let now = Date()
        Task {
            let result = await resolveEntry(now: now)
            let refreshMinutes = (result.entry.isStale || result.didEncounterHKError || result.entry.snapshot == nil)
                ? Self.retryRefreshMinutes
                : Self.cleanRefreshMinutes
            let nextRefresh = Calendar.current.date(byAdding: .minute, value: refreshMinutes, to: now)
                ?? now.addingTimeInterval(TimeInterval(refreshMinutes * 60))
            completion(Timeline(entries: [result.entry], policy: .after(nextRefresh)))
        }
    }

    private struct ResolvedTimelineResult {
        let entry: StepDiWidgetEntry
        let didEncounterHKError: Bool
    }

    private func resolveEntry(now: Date) async -> ResolvedTimelineResult {
        let appGroupSnapshot = WidgetSnapshotStore.load()
        let base = appGroupSnapshot ?? WidgetFallbackCache.load()
        let udStatus = defaultsDiagnostic()

        // 1. Prioritize a live today-window HealthKit query over cached snapshots.
        let (liveSnapshot, hkStatus, didEncounterError) = await loadLiveFromHealthKit(base: base, now: now)
        if let liveSnapshot {
            WidgetFallbackCache.save(liveSnapshot)
            WidgetSnapshotStore.recordWidgetFetch(source: .hkLive, fetchedAt: now, isStale: false)
            let entry = StepDiWidgetEntry(
                date: now,
                snapshot: liveSnapshot,
                diagnostic: nil,
                isStale: false,
                fetchedAt: now,
                source: .hkLive
            )
            return ResolvedTimelineResult(entry: entry, didEncounterHKError: false)
        }

        // 2. Fall back to a cached snapshot only on error/empty read, always marking it stale with fetchedAt.
        if let appGroupSnapshot {
            let fetchedAt = appGroupSnapshot.effectiveFetchedAt
            let staleSnapshot = appGroupSnapshot.markedAsStale(fetchedAt: fetchedAt)
            WidgetFallbackCache.save(staleSnapshot)
            WidgetSnapshotStore.recordWidgetFetch(source: .appGroup, fetchedAt: fetchedAt, isStale: true)
            let entry = StepDiWidgetEntry(
                date: now,
                snapshot: staleSnapshot,
                diagnostic: "\(udStatus) · hk:\(hkStatus)",
                isStale: true,
                fetchedAt: fetchedAt,
                source: .appGroup
            )
            return ResolvedTimelineResult(entry: entry, didEncounterHKError: didEncounterError)
        }

        if let localCached = WidgetFallbackCache.load() {
            let fetchedAt = localCached.effectiveFetchedAt
            let staleSnapshot = localCached.markedAsStale(fetchedAt: fetchedAt)
            WidgetSnapshotStore.recordWidgetFetch(source: .localCacheStale, fetchedAt: fetchedAt, isStale: true)
            let entry = StepDiWidgetEntry(
                date: now,
                snapshot: staleSnapshot,
                diagnostic: "\(udStatus) · hk:\(hkStatus)",
                isStale: true,
                fetchedAt: fetchedAt,
                source: .localCacheStale
            )
            return ResolvedTimelineResult(entry: entry, didEncounterHKError: didEncounterError)
        }

        WidgetSnapshotStore.recordWidgetFetch(source: .localCacheStale, fetchedAt: now, isStale: true)
        let entry = StepDiWidgetEntry(
            date: now,
            snapshot: nil,
            diagnostic: "\(udStatus) · hk:\(hkStatus)",
            isStale: true,
            fetchedAt: now,
            source: nil
        )
        return ResolvedTimelineResult(entry: entry, didEncounterHKError: didEncounterError)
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

    private func loadLiveFromHealthKit(base: WidgetSnapshot?, now: Date) async -> (WidgetSnapshot?, String, Bool) {
        guard HealthKitManager.shared.isAvailable else {
            return (nil, "err:unavail", true)
        }

        do {
            // Query today-window directly (startOfDay(for: now) to now).
            let summary = try await HealthKitManager.shared.fetchTodaySummary()
            async let hourlyTask: [HourlyStepBucket]? = (try? await HealthKitManager.shared.fetchHourlySteps(for: now))
            async let history7Task: [DailyRecord]? = (try? await HealthKitManager.shared.fetchDailyHistory(days: 7, endingOn: now))
            let hourlyResult = await hourlyTask
            let history7Result = await history7Task

            let history7 = history7Result ?? []
            let hasSummaryData = summary.steps > 0 || summary.distanceMeters > 0 || summary.floors > 0
            let hasHistoryData = history7.contains(where: { $0.steps > 0 })

            // In background locked states HealthKit can return errorNoData (mapped to 0).
            // Avoid overwriting a known positive snapshot from today with an empty zero read.
            if !hasSummaryData {
                if let base, base.isFromToday, base.steps > 0 {
                    return (nil, "empty", true)
                }
                if !hasHistoryData {
                    return (nil, "empty", true)
                }
            }

            let rolling7Avg: Double = {
                if hasHistoryData && !history7.isEmpty {
                    let total = history7.reduce(0) { $0 + $1.steps }
                    return Double(total) / Double(history7.count)
                }
                return base?.rolling7DayAverage ?? 0
            }()

            let resolvedHourly: [HourlyStepBucket] = {
                if let hourlyResult, hourlyResult.contains(where: { $0.steps > 0 }) {
                    return hourlyResult
                }
                if let base, base.isFromToday, base.hourly.contains(where: { $0.steps > 0 }) {
                    return base.hourly
                }
                return hourlyResult ?? base?.hourly ?? (0..<24).map { HourlyStepBucket(hour: $0, steps: 0) }
            }()

            let snapshot = WidgetSnapshot(
                generatedAt: now,
                dayKey: DayKey.string(from: now),
                steps: summary.steps,
                dailyGoal: base?.dailyGoal ?? AppConstants.defaultDailyGoal,
                distanceMeters: summary.distanceMeters,
                floors: summary.floors,
                rolling7DayAverage: rolling7Avg,
                currentStreak: base?.currentStreak ?? 0,
                hourly: resolvedHourly,
                accentPresetRaw: base?.accentPresetRaw ?? AccentPreset.neonMint.rawValue,
                appearanceModeRaw: base?.appearanceModeRaw ?? AppearanceMode.system.rawValue,
                darkSurfaceRaw: base?.darkSurfaceRaw ?? DarkSurfaceStyle.oled.rawValue,
                distanceUnitRaw: base?.distanceUnitRaw ?? DistanceUnit.km.rawValue,
                isStale: false,
                fetchedAt: now
            )
            return (snapshot, "ok:\(summary.steps)", false)
        } catch {
            return (nil, shortHealthKitStatus(for: error), true)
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
                if entry.isStale {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.orange.opacity(0.85))
                }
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
                    if entry.isStale {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.orange.opacity(0.85))
                    }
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
