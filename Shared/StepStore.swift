import Foundation
import WidgetKit

enum ImportConflictStrategy: String, CaseIterable, Identifiable {
    case keepHealthKit = "Keep Apple Health"
    case overwriteWithImport = "Prefer Imported"

    var id: String { rawValue }
}

enum HealthSyncState: Equatable {
    case notConnected
    case syncing
    case connected(lastSync: Date)
    case unavailable
    case failed(String)
}

@MainActor
final class StepStore: ObservableObject {
    @Published private(set) var dailyRecords: [DailyRecord] = []
    @Published private(set) var hourlySteps: [HourlyStepBucket] = (0..<24).map { HourlyStepBucket(hour: $0, steps: 0) }
    @Published private(set) var syncState: HealthSyncState = .notConnected
    @Published private(set) var importedCount: Int = 0

    private var healthKitRecords: [String: DailyRecord] = [:]
    private var importedRecords: [String: DailyRecord] = [:]

    private let importedFileName = "stepdi_imported_records.json"
    private let legacyImportedFileName = "imported_records.json"

    init() {
        loadImportedRecords()
        rebuildMergedRecords()
        if !HealthKitManager.shared.isAvailable {
            syncState = .unavailable
        } else if let ts = UserDefaults.standard.object(forKey: AppStorageKeys.lastSyncTimestamp) as? Double, ts > 0 {
            syncState = .connected(lastSync: Date(timeIntervalSince1970: ts))
        }
    }

    var todayRecord: DailyRecord {
        let todayKey = DayKey.string(from: Date())
        if let found = dailyRecords.first(where: { $0.id == todayKey }) {
            return found
        }
        return DailyRecord(date: Date(), steps: 0, distanceMeters: 0, floors: 0, source: .healthKit)
    }

    func rolling7DayAverage(endingOn date: Date = Date()) -> Double {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: date)
        let byKey = Dictionary(uniqueKeysWithValues: dailyRecords.map { ($0.id, $0) })

        var total = 0
        var daysWithData = 0
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { continue }
            let key = DayKey.string(from: day, calendar: calendar)
            if let rec = byKey[key] {
                total += rec.steps
                daysWithData += 1
            }
        }
        guard daysWithData > 0 else { return 0 }
        return Double(total) / Double(daysWithData)
    }

    func currentStreak(goal: Int) -> Int {
        guard goal > 0 else { return 0 }
        let calendar = Calendar.current
        let byKey = Dictionary(uniqueKeysWithValues: dailyRecords.map { ($0.id, $0) })
        let todayStart = calendar.startOfDay(for: Date())

        var streak = 0
        // If today hasn't hit the goal yet, check starting from yesterday so an active streak isn't prematurely zeroed.
        let todayKey = DayKey.string(from: todayStart, calendar: calendar)
        let startOffset = (byKey[todayKey]?.steps ?? 0) >= goal ? 0 : 1

        for offset in startOffset..<730 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { break }
            let key = DayKey.string(from: day, calendar: calendar)
            if let rec = byKey[key], rec.steps >= goal {
                streak += 1
            } else {
                break
            }
        }
        return streak
    }

    func longestStreak(goal: Int, in records: [DailyRecord]) -> Int {
        guard goal > 0 else { return 0 }
        let sorted = records.sorted { $0.date < $1.date }
        var best = 0
        var run = 0
        let calendar = Calendar.current
        var prevDate: Date?

        for rec in sorted {
            if let prev = prevDate,
               let next = calendar.date(byAdding: .day, value: 1, to: prev),
               calendar.isDate(next, inSameDayAs: rec.date) == false {
                run = 0
            }

            if rec.steps >= goal {
                run += 1
                best = max(best, run)
            } else {
                run = 0
            }
            prevDate = rec.date
        }
        return best
    }

    func records(for range: TrendRange, endingOn endDate: Date = Date()) -> [DailyRecord] {
        let calendar = Calendar.current
        let endStart = calendar.startOfDay(for: endDate)
        let byKey = Dictionary(uniqueKeysWithValues: dailyRecords.map { ($0.id, $0) })
        let count = range.dayCount
        guard let start = calendar.date(byAdding: .day, value: -(count - 1), to: endStart) else {
            return []
        }

        return (0..<count).compactMap { i in
            guard let day = calendar.date(byAdding: .day, value: i, to: start) else { return nil }
            let key = DayKey.string(from: day, calendar: calendar)
            return byKey[key] ?? DailyRecord(date: day, steps: 0, distanceMeters: 0, floors: 0, source: .healthKit, calendar: calendar)
        }
    }

    func connectAndSync(theme: ThemeManager) async {
        guard HealthKitManager.shared.isAvailable else {
            syncState = .unavailable
            return
        }

        syncState = .syncing
        do {
            try await HealthKitManager.shared.requestAuthorization()
            WidgetCenter.shared.reloadAllTimelines()
            await refresh(theme: theme, requestAuthIfNeeded: false)
        } catch {
            syncState = .failed(error.localizedDescription)
        }
    }

    func refresh(theme: ThemeManager, requestAuthIfNeeded: Bool = false) async {
        guard HealthKitManager.shared.isAvailable else {
            syncState = .unavailable
            return
        }

        if requestAuthIfNeeded && !HealthKitManager.shared.hasRequestedAuthorization() {
            do {
                try await HealthKitManager.shared.requestAuthorization()
            } catch {
                syncState = .failed(error.localizedDescription)
                return
            }
        }

        syncState = .syncing
        do {
            async let historyTask = HealthKitManager.shared.fetchDailyHistory(days: 365)
            async let hourlyTask = HealthKitManager.shared.fetchHourlySteps(for: Date())

            let (history, hourly) = try await (historyTask, hourlyTask)

            var newMap: [String: DailyRecord] = [:]
            for rec in history {
                newMap[rec.id] = rec
            }
            self.healthKitRecords = newMap
            self.hourlySteps = hourly
            rebuildMergedRecords()

            let now = Date()
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: AppStorageKeys.lastSyncTimestamp)
            syncState = .connected(lastSync: now)

            writeSnapshot(theme: theme, generatedAt: now)
        } catch {
            syncState = .failed(error.localizedDescription)
        }
    }

    func applyImportedRecords(
        _ incoming: [DailyRecord],
        strategy: ImportConflictStrategy,
        theme: ThemeManager
    ) {
        for rec in incoming {
            let normalized = DailyRecord(
                date: rec.date,
                steps: rec.steps,
                distanceMeters: rec.distanceMeters,
                floors: rec.floors,
                source: .imported
            )
            importedRecords[normalized.id] = normalized

            if strategy == .overwriteWithImport {
                healthKitRecords.removeValue(forKey: normalized.id)
            }
        }

        saveImportedRecords()
        rebuildMergedRecords()
        writeSnapshot(theme: theme, generatedAt: Date())
    }

    func clearImportedRecords(theme: ThemeManager) {
        importedRecords.removeAll()
        saveImportedRecords()
        rebuildMergedRecords()
        writeSnapshot(theme: theme, generatedAt: Date())
    }

    func writeSnapshot(theme: ThemeManager, generatedAt: Date = Date()) {
        let today = todayRecord
        let snapshot = WidgetSnapshot(
            generatedAt: generatedAt,
            dayKey: today.id,
            steps: today.steps,
            dailyGoal: theme.dailyGoal,
            distanceMeters: today.distanceMeters,
            floors: today.floors,
            rolling7DayAverage: rolling7DayAverage(),
            currentStreak: currentStreak(goal: theme.dailyGoal),
            hourly: hourlySteps,
            accentPresetRaw: theme.accentPreset.rawValue,
            appearanceModeRaw: theme.appearanceMode.rawValue,
            darkSurfaceRaw: theme.darkSurface.rawValue,
            distanceUnitRaw: theme.distanceUnit.rawValue
        )
        WidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: AppConstants.widgetKind)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func rebuildMergedRecords() {
        var merged: [String: DailyRecord] = [:]

        // Start with imported records
        for (key, rec) in importedRecords {
            merged[key] = rec
        }

        // Overlay HealthKit records where HealthKit has data (or always keep if no imported record)
        for (key, hkRec) in healthKitRecords {
            if let imp = merged[key] {
                if hkRec.steps > 0 || hkRec.distanceMeters > 0 || hkRec.floors > 0 {
                    merged[key] = DailyRecord(
                        date: hkRec.date,
                        steps: hkRec.steps,
                        distanceMeters: hkRec.distanceMeters > 0 ? hkRec.distanceMeters : imp.distanceMeters,
                        floors: hkRec.floors > 0 ? hkRec.floors : imp.floors,
                        source: .merged
                    )
                }
            } else {
                merged[key] = hkRec
            }
        }

        dailyRecords = merged.values.sorted { $0.date < $1.date }
        importedCount = importedRecords.count
    }

    private func importedFileURL() -> URL? {
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID) {
            return container.appendingPathComponent(importedFileName)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(importedFileName)
    }

    private func loadImportedRecords() {
        let candidateURLs: [URL] = [
            importedFileURL(),
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID)?
                .appendingPathComponent(legacyImportedFileName),
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent(legacyImportedFileName)
        ].compactMap { $0 }

        guard let data = candidateURLs.lazy.compactMap({ try? Data(contentsOf: $0) }).first else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let list = try? decoder.decode([DailyRecord].self, from: data) {
            importedRecords = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            importedCount = importedRecords.count
        }
    }

    private func saveImportedRecords() {
        guard let url = importedFileURL() else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let sorted = importedRecords.values.sorted { $0.date < $1.date }
        if let data = try? encoder.encode(sorted) {
            try? data.write(to: url, options: [.atomic])
        }
    }
}
