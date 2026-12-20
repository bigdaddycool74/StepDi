import Foundation
import SwiftUI

struct WidgetSnapshot: Codable, Equatable {
    var generatedAt: Date
    var dayKey: String
    var steps: Int
    var dailyGoal: Int
    var distanceMeters: Double
    var floors: Int
    var rolling7DayAverage: Double
    var currentStreak: Int
    var hourly: [HourlyStepBucket]
    var accentPresetRaw: String
    var appearanceModeRaw: String
    var darkSurfaceRaw: String
    var distanceUnitRaw: String

    init(
        generatedAt: Date,
        dayKey: String,
        steps: Int,
        dailyGoal: Int,
        distanceMeters: Double,
        floors: Int,
        rolling7DayAverage: Double,
        currentStreak: Int,
        hourly: [HourlyStepBucket],
        accentPresetRaw: String,
        appearanceModeRaw: String,
        darkSurfaceRaw: String,
        distanceUnitRaw: String
    ) {
        self.generatedAt = generatedAt
        self.dayKey = dayKey
        self.steps = max(0, steps)
        self.dailyGoal = dailyGoal > 0 ? dailyGoal : AppConstants.defaultDailyGoal
        self.distanceMeters = max(0, distanceMeters)
        self.floors = max(0, floors)
        self.rolling7DayAverage = max(0, rolling7DayAverage)
        self.currentStreak = max(0, currentStreak)
        self.hourly = hourly
        self.accentPresetRaw = accentPresetRaw
        self.appearanceModeRaw = appearanceModeRaw
        self.darkSurfaceRaw = darkSurfaceRaw
        self.distanceUnitRaw = distanceUnitRaw
    }

    private enum CodingKeys: String, CodingKey {
        case generatedAt
        case dayKey
        case steps
        case dailyGoal
        case distanceMeters
        case floors
        case rolling7DayAverage
        case currentStreak
        case hourly
        case accentPresetRaw
        case appearanceModeRaw
        case darkSurfaceRaw
        case distanceUnitRaw
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    private struct SafeHourlyBucket: Decodable {
        let bucket: HourlyStepBucket?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)
            let hour = Self.decodeInt(container, keys: ["hour", "id", "h"]) ?? -1
            guard (0..<24).contains(hour) else {
                self.bucket = nil
                return
            }
            let steps = Self.decodeInt(container, keys: ["steps", "count", "value", "s"]) ?? 0
            self.bucket = HourlyStepBucket(hour: hour, steps: max(0, steps))
        }

        private static func decodeInt(_ container: KeyedDecodingContainer<DynamicKey>, keys: [String]) -> Int? {
            for name in keys {
                guard let key = DynamicKey(stringValue: name), container.contains(key) else { continue }
                if let intVal = try? container.decode(Int.self, forKey: key) {
                    return intVal
                }
                if let doubleVal = try? container.decode(Double.self, forKey: key) {
                    return Int(doubleVal.rounded())
                }
                if let strVal = try? container.decode(String.self, forKey: key),
                   let parsed = Double(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    return Int(parsed.rounded())
                }
            }
            return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)

        let decodedDate = Self.decodeDate(container, keys: ["generatedAt", "updatedAt"]) ?? Date()
        let decodedDayKey = Self.decodeString(container, keys: ["dayKey", "dateKey"]) ?? DayKey.string(from: decodedDate)
        let decodedSteps = Self.decodeInt(container, keys: ["steps", "stepCount"]) ?? 0
        let decodedGoal = Self.decodeInt(container, keys: ["dailyGoal", "goal"]) ?? AppConstants.defaultDailyGoal
        let decodedDistance = Self.decodeDouble(container, keys: ["distanceMeters", "distance"]) ?? 0
        let decodedFloors = Self.decodeInt(container, keys: ["floors", "flightsClimbed"]) ?? 0
        let decodedAvg7 = Self.decodeDouble(container, keys: ["rolling7DayAverage", "avg7Day"]) ?? 0
        let decodedStreak = Self.decodeInt(container, keys: ["currentStreak", "streak"]) ?? 0
        let decodedHourly = Self.decodeHourly(container, keys: ["hourly", "hourlyBuckets"])
        let decodedAccent = Self.decodeString(container, keys: ["accentPresetRaw", "accentPreset"]) ?? AccentPreset.neonMint.rawValue
        let decodedAppearance = Self.decodeString(container, keys: ["appearanceModeRaw", "appearanceMode"]) ?? AppearanceMode.system.rawValue
        let decodedSurface = Self.decodeString(container, keys: ["darkSurfaceRaw", "darkSurface"]) ?? DarkSurfaceStyle.oled.rawValue
        let decodedUnit = Self.decodeString(container, keys: ["distanceUnitRaw", "distanceUnit"]) ?? DistanceUnit.km.rawValue

        self.init(
            generatedAt: decodedDate,
            dayKey: decodedDayKey,
            steps: decodedSteps,
            dailyGoal: decodedGoal,
            distanceMeters: decodedDistance,
            floors: decodedFloors,
            rolling7DayAverage: decodedAvg7,
            currentStreak: decodedStreak,
            hourly: decodedHourly,
            accentPresetRaw: decodedAccent,
            appearanceModeRaw: decodedAppearance,
            darkSurfaceRaw: decodedSurface,
            distanceUnitRaw: decodedUnit
        )
    }

    private static func decodeString(_ container: KeyedDecodingContainer<DynamicKey>, keys: [String]) -> String? {
        for name in keys {
            guard let key = DynamicKey(stringValue: name), container.contains(key) else { continue }
            if let value = try? container.decode(String.self, forKey: key), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func decodeInt(_ container: KeyedDecodingContainer<DynamicKey>, keys: [String]) -> Int? {
        for name in keys {
            guard let key = DynamicKey(stringValue: name), container.contains(key) else { continue }
            if let value = try? container.decode(Int.self, forKey: key) {
                return value
            }
            if let value = try? container.decode(Double.self, forKey: key) {
                return Int(value.rounded())
            }
            if let value = try? container.decode(String.self, forKey: key),
               let parsed = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return Int(parsed.rounded())
            }
        }
        return nil
    }

    private static func decodeDouble(_ container: KeyedDecodingContainer<DynamicKey>, keys: [String]) -> Double? {
        for name in keys {
            guard let key = DynamicKey(stringValue: name), container.contains(key) else { continue }
            if let value = try? container.decode(Double.self, forKey: key) {
                return value
            }
            if let value = try? container.decode(Int.self, forKey: key) {
                return Double(value)
            }
            if let value = try? container.decode(String.self, forKey: key),
               let parsed = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return parsed
            }
        }
        return nil
    }

    private static func decodeDate(_ container: KeyedDecodingContainer<DynamicKey>, keys: [String]) -> Date? {
        let isoStandard = ISO8601DateFormatter()
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for name in keys {
            guard let key = DynamicKey(stringValue: name), container.contains(key) else { continue }
            if let date = try? container.decode(Date.self, forKey: key) {
                return date
            }
            if let str = try? container.decode(String.self, forKey: key) {
                if let date = isoFractional.date(from: str) ?? isoStandard.date(from: str) {
                    return date
                }
            }
            if let number = try? container.decode(Double.self, forKey: key) {
                // Distinguish Unix epoch (1970-based) from Swift Date reference epoch (2001-based).
                return number > 1_000_000_000
                    ? Date(timeIntervalSince1970: number)
                    : Date(timeIntervalSinceReferenceDate: number)
            }
        }
        return nil
    }

    private static func decodeHourly(_ container: KeyedDecodingContainer<DynamicKey>, keys: [String]) -> [HourlyStepBucket] {
        for name in keys {
            guard let key = DynamicKey(stringValue: name), container.contains(key) else { continue }
            if let buckets = try? container.decode([SafeHourlyBucket].self, forKey: key) {
                let valid = buckets.compactMap { $0.bucket }
                if !valid.isEmpty {
                    var byHour = [Int: Int]()
                    for bucket in valid {
                        byHour[bucket.hour] = bucket.steps
                    }
                    return (0..<24).map { HourlyStepBucket(hour: $0, steps: byHour[$0] ?? 0) }
                }
            }
        }
        return (0..<24).map { HourlyStepBucket(hour: $0, steps: 0) }
    }

    var accentPreset: AccentPreset {
        AccentPreset(rawValue: accentPresetRaw) ?? .neonMint
    }

    var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceModeRaw) ?? .system
    }

    var darkSurface: DarkSurfaceStyle {
        DarkSurfaceStyle(rawValue: darkSurfaceRaw) ?? .oled
    }

    var distanceUnit: DistanceUnit {
        DistanceUnit(rawValue: distanceUnitRaw) ?? .km
    }

    var progress: Double {
        guard dailyGoal > 0 else { return 0 }
        return min(1.0, Double(steps) / Double(dailyGoal))
    }

    var rawProgress: Double {
        guard dailyGoal > 0 else { return 0 }
        return Double(steps) / Double(dailyGoal)
    }

    var isFromToday: Bool {
        dayKey == DayKey.string(from: Date())
    }

    var isStale: Bool {
        !isFromToday || Date().timeIntervalSince(generatedAt) > 1800
    }
}

enum WidgetSnapshotSource: String {
    case appGroupFile = "App Group File"
    case appGroupDefaults = "App Group Defaults"
    case localFallback = "Local Fallback"
    case none = "None"
}

struct WidgetSnapshotDiagnostics {
    let containerValid: Bool
    let fileExists: Bool
    let defaultsExists: Bool
    let localFallbackExists: Bool
    let source: WidgetSnapshotSource
    let lastDecodeError: String?
    let updatedAt: Date?
    let steps: Int?

    var summaryLine: String {
        let containerLabel = containerValid ? "OK" : "nil"
        let fileLabel = fileExists ? "yes" : "no"
        let defaultsLabel = defaultsExists ? "yes" : "no"
        return "Container: \(containerLabel) · File: \(fileLabel) · Defaults: \(defaultsLabel)"
    }

    var sourceLine: String {
        "Source: \(source.rawValue)"
    }

    var lastErrorLine: String {
        "Last Error: \(lastDecodeError ?? "none")"
    }

    var updatedLabel: String {
        guard let updatedAt else { return "Never" }
        return updatedAt.formatted(date: .omitted, time: .shortened)
    }

    var snapshotAgeLabel: String {
        guard let updatedAt else { return "None" }
        let seconds = max(0, Int(Date().timeIntervalSince(updatedAt)))
        if seconds < 60 { return "Just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        if hours < 24 {
            return remainingMinutes > 0 ? "\(hours)h \(remainingMinutes)m ago" : "\(hours)h ago"
        }
        let days = hours / 24
        return "\(days)d ago"
    }
}

enum WidgetSnapshotStore {
    private static let fileName = "widget_snapshot.json"
    private static let defaultsKey = "widgetSnapshotJSON"
    private static let stateLock = NSLock()
    private static var _lastDecodeError: String?
    private static var _lastSource: WidgetSnapshotSource = .none

    static var lastDecodeError: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _lastDecodeError
    }

    private static func recordSuccess(source: WidgetSnapshotSource) {
        stateLock.lock()
        defer { stateLock.unlock() }
        _lastDecodeError = nil
        _lastSource = source
    }

    private static func recordError(_ message: String) {
        stateLock.lock()
        defer { stateLock.unlock() }
        _lastDecodeError = message
    }

    private static func currentLastSource() -> WidgetSnapshotSource {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _lastSource
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private static func fileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID)?
            .appendingPathComponent(fileName)
    }

    private static func localFallbackURL() -> URL? {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(fileName)
    }

    private static func decodeData(_ data: Data, sourceLabel: String) -> WidgetSnapshot? {
        do {
            return try decoder.decode(WidgetSnapshot.self, from: data)
        } catch {
            recordError("\(sourceLabel): \(error.localizedDescription)")
            return nil
        }
    }

    private static func loadLocalFallbackForDiagnostics() -> WidgetSnapshot? {
        if let url = localFallbackURL(),
           let data = try? Data(contentsOf: url),
           let snapshot = decodeData(data, sourceLabel: "Local file") {
            return snapshot
        }
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let snapshot = decodeData(data, sourceLabel: "Local defaults") {
            return snapshot
        }
        return nil
    }

    static func diagnostics() -> WidgetSnapshotDiagnostics {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID)
        let url = container?.appendingPathComponent(fileName)
        let fileExists = url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let defaultsExists = UserDefaults(suiteName: AppConstants.appGroupID)?.data(forKey: defaultsKey) != nil

        let localFileExists = localFallbackURL().map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let localDefaultsExists = UserDefaults.standard.data(forKey: defaultsKey) != nil
        let localFallbackExists = localFileExists || localDefaultsExists

        let loaded = load()
        let resolvedSource: WidgetSnapshotSource
        let resolvedSnapshot: WidgetSnapshot?
        if let loaded {
            resolvedSource = currentLastSource()
            resolvedSnapshot = loaded
        } else if let local = loadLocalFallbackForDiagnostics() {
            resolvedSource = .localFallback
            resolvedSnapshot = local
        } else {
            resolvedSource = .none
            resolvedSnapshot = nil
        }

        return WidgetSnapshotDiagnostics(
            containerValid: container != nil,
            fileExists: fileExists,
            defaultsExists: defaultsExists,
            localFallbackExists: localFallbackExists,
            source: resolvedSource,
            lastDecodeError: lastDecodeError,
            updatedAt: resolvedSnapshot?.generatedAt,
            steps: resolvedSnapshot?.steps
        )
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let data = try? encoder.encode(snapshot) else {
            recordError("Encode failed")
            return
        }

        var wroteShared = false
        if let url = fileURL() {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic])
                wroteShared = true
                recordSuccess(source: .appGroupFile)
            } catch {
                recordError("App Group file write: \(error.localizedDescription)")
            }
        }

        if let defaults = UserDefaults(suiteName: AppConstants.appGroupID) {
            defaults.set(data, forKey: defaultsKey)
            if !wroteShared {
                recordSuccess(source: .appGroupDefaults)
            }
        }

        // Write a local app-container copy strictly for Settings diagnostics.
        if let localURL = localFallbackURL() {
            try? FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: localURL, options: [.atomic])
        }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    /// Reads the shared App Group snapshot (file first, then UserDefaults suite).
    /// Returns `nil` when none exists yet or both sources fail to decode (never returns mock data).
    static func load() -> WidgetSnapshot? {
        if let url = fileURL(),
           let data = try? Data(contentsOf: url),
           let snapshot = decodeData(data, sourceLabel: "App Group file") {
            recordSuccess(source: .appGroupFile)
            return snapshot
        }

        if let defaults = UserDefaults(suiteName: AppConstants.appGroupID),
           let data = defaults.data(forKey: defaultsKey),
           let snapshot = decodeData(data, sourceLabel: "App Group defaults") {
            recordSuccess(source: .appGroupDefaults)
            return snapshot
        }

        return nil
    }

    /// Updates theme/unit/goal fields on an existing snapshot without fabricating step data.
    static func updatePreferencesIfSnapshotExists(
        dailyGoal: Int,
        accentPreset: AccentPreset,
        appearanceMode: AppearanceMode,
        darkSurface: DarkSurfaceStyle,
        distanceUnit: DistanceUnit
    ) {
        guard var existing = load() else { return }
        existing.generatedAt = Date()
        existing.dailyGoal = dailyGoal
        existing.accentPresetRaw = accentPreset.rawValue
        existing.appearanceModeRaw = appearanceMode.rawValue
        existing.darkSurfaceRaw = darkSurface.rawValue
        existing.distanceUnitRaw = distanceUnit.rawValue
        save(existing)
    }
}
