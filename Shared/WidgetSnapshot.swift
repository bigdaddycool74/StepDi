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

struct WidgetSnapshotDiagnostics {
    let containerValid: Bool
    let fileExists: Bool
    let defaultsExists: Bool
    let updatedAt: Date?
    let steps: Int?

    var summaryLine: String {
        let containerLabel = containerValid ? "OK" : "nil"
        let fileLabel = fileExists ? "yes" : "no"
        let defaultsLabel = defaultsExists ? "yes" : "no"
        return "Container: \(containerLabel) · File: \(fileLabel) · Defaults: \(defaultsLabel)"
    }

    var updatedLabel: String {
        guard let updatedAt else { return "Never" }
        return updatedAt.formatted(date: .omitted, time: .shortened)
    }
}

enum WidgetSnapshotStore {
    private static let fileName = "widget_snapshot.json"
    private static let defaultsKey = "widgetSnapshotJSON"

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

    static func diagnostics() -> WidgetSnapshotDiagnostics {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID)
        let url = container?.appendingPathComponent(fileName)
        let fileExists = url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let defaultsExists = UserDefaults(suiteName: AppConstants.appGroupID)?.data(forKey: defaultsKey) != nil
        let loaded = load()
        return WidgetSnapshotDiagnostics(
            containerValid: container != nil,
            fileExists: fileExists,
            defaultsExists: defaultsExists,
            updatedAt: loaded?.generatedAt,
            steps: loaded?.steps
        )
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let data = try? encoder.encode(snapshot) else { return }

        if let url = fileURL() {
            try? data.write(to: url, options: [.atomic])
        }

        if let defaults = UserDefaults(suiteName: AppConstants.appGroupID) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    /// Reads the shared App Group snapshot. Returns `nil` when none exists yet (never returns mock data).
    static func load() -> WidgetSnapshot? {
        if let url = fileURL(),
           let data = try? Data(contentsOf: url),
           let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) {
            return snapshot
        }

        if let defaults = UserDefaults(suiteName: AppConstants.appGroupID),
           let data = defaults.data(forKey: defaultsKey),
           let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) {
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
        existing.dailyGoal = dailyGoal
        existing.accentPresetRaw = accentPreset.rawValue
        existing.appearanceModeRaw = appearanceMode.rawValue
        existing.darkSurfaceRaw = darkSurface.rawValue
        existing.distanceUnitRaw = distanceUnit.rawValue
        save(existing)
    }
}
