import Foundation
import Security
import SwiftUI

struct WidgetSnapshot: Codable, Equatable {
    var generatedAt: Date
    var fetchedAt: Date?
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
    private var markedStale: Bool?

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
        distanceUnitRaw: String,
        isStale: Bool = false,
        fetchedAt: Date? = nil
    ) {
        self.generatedAt = generatedAt
        self.fetchedAt = fetchedAt ?? generatedAt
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
        self.markedStale = isStale
    }

    private enum CodingKeys: String, CodingKey {
        case generatedAt
        case fetchedAt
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
        case markedStale = "isStale"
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
        let decodedFetchedAt = Self.decodeDate(container, keys: ["fetchedAt"]) ?? decodedDate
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
        let decodedIsStale = Self.decodeBool(container, keys: ["isStale", "markedStale"]) ?? false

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
            distanceUnitRaw: decodedUnit,
            isStale: decodedIsStale,
            fetchedAt: decodedFetchedAt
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

    private static func decodeBool(_ container: KeyedDecodingContainer<DynamicKey>, keys: [String]) -> Bool? {
        for name in keys {
            guard let key = DynamicKey(stringValue: name), container.contains(key) else { continue }
            if let value = try? container.decode(Bool.self, forKey: key) {
                return value
            }
            if let value = try? container.decode(Int.self, forKey: key) {
                return value != 0
            }
            if let value = try? container.decode(String.self, forKey: key) {
                let lowered = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if lowered == "true" || lowered == "1" { return true }
                if lowered == "false" || lowered == "0" { return false }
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

    var effectiveFetchedAt: Date {
        fetchedAt ?? generatedAt
    }

    var isFromToday: Bool {
        dayKey == DayKey.string(from: Date())
    }

    var isStale: Bool {
        (markedStale ?? false) || !isFromToday || Date().timeIntervalSince(effectiveFetchedAt) > 1800
    }

    func markedAsStale(fetchedAt overrideDate: Date? = nil) -> WidgetSnapshot {
        var copy = self
        copy.markedStale = true
        copy.fetchedAt = overrideDate ?? self.effectiveFetchedAt
        return copy
    }
}

enum WidgetFetchSource: String, Codable {
    case appGroup = "appGroup"
    case hkLive = "hk-live"
    case localCacheStale = "local-cache/stale"
}

struct WidgetFetchRecord: Codable, Equatable {
    let source: WidgetFetchSource
    let fetchedAt: Date
    let isStale: Bool
}

enum WidgetSnapshotSource: String {
    case appGroupFile = "App Group File"
    case appGroupDefaults = "App Group Defaults"
    case sharedKeychain = "Shared Keychain"
    case localFallback = "Local Fallback"
    case none = "None"
}

struct WidgetSnapshotDiagnostics {
    let containerValid: Bool
    let fileExists: Bool
    let defaultsExists: Bool
    let keychainExists: Bool
    let localFallbackExists: Bool
    let source: WidgetSnapshotSource
    let lastDecodeError: String?
    let updatedAt: Date?
    let steps: Int?
    let widgetFetch: WidgetFetchRecord?

    var summaryLine: String {
        let containerLabel = containerValid ? "OK" : "nil"
        let fileLabel = fileExists ? "yes" : "no"
        let defaultsLabel = defaultsExists ? "yes" : "no"
        let kcLabel = keychainExists ? "yes" : "no"
        return "Container: \(containerLabel) · File: \(fileLabel) · Defaults: \(defaultsLabel) · KC: \(kcLabel)"
    }

    var sourceLine: String {
        "Source: \(source.rawValue)"
    }

    var widgetSourceLine: String {
        if let widgetFetch {
            let staleTag = widgetFetch.isStale ? " (stale)" : ""
            return "Widget Source: \(widgetFetch.source.rawValue)\(staleTag)"
        }
        return "Widget Source: None"
    }

    var widgetFetchedAtLine: String {
        guard let fetchedAt = widgetFetch?.fetchedAt else {
            return "Widget Fetched: Never"
        }
        let timeStr = fetchedAt.formatted(date: .omitted, time: .shortened)
        return "Widget Fetched: \(timeStr) (\(Self.relativeAge(from: fetchedAt)))"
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
        return Self.relativeAge(from: updatedAt)
    }

    private static func relativeAge(from date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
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
    private static let fileName = "stepdi_widget_snapshot.json"
    private static let defaultsKey = "stepdi_widget_snapshot_v1"
    private static let legacyDefaultsKey = "widgetSnapshotJSON"
    private static let widgetFetchDefaultsKey = "stepdi_widget_last_fetch_v1"
    private static let keychainService = "com.bigdaddycool74.stepdi.shared.widget.v1"
    private static let keychainAccount = "stepdiWidgetSnapshot"
    private static let widgetFetchKeychainAccount = "stepdiWidgetLastFetch"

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

    /// Candidate App Group identifiers: FlareStore pre-provisioned group first (matches TrendScale & FastDi),
    /// followed by `group.com.bigdaddycool74.StepDi`, `ALTAppGroups`, `embedded.mobileprovision`, and derived bundle ID.
    static var candidateGroupIdentifiers: [String] {
        var ids: [String] = [AppConstants.appGroupID, AppConstants.legacyAppGroupID]

        if let altGroups = Bundle.main.infoDictionary?["ALTAppGroups"] as? [String] {
            for group in altGroups where !group.isEmpty && !ids.contains(group) {
                ids.append(group)
            }
        }

        for group in provisionedAppGroups() where !group.isEmpty && !ids.contains(group) {
            ids.append(group)
        }

        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            let baseID: String
            if let range = bundleID.range(of: ".widgets", options: [.backwards, .caseInsensitive]) {
                baseID = String(bundleID[..<range.lowerBound])
            } else if let range = bundleID.range(of: ".widget", options: [.backwards, .caseInsensitive]) {
                baseID = String(bundleID[..<range.lowerBound])
            } else {
                baseID = bundleID
            }
            let derived = "group.\(baseID)"
            if !ids.contains(derived) {
                ids.append(derived)
            }
        }

        return ids
    }

    private static func provisionedAppGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url),
              let start = raw.range(of: Data("<plist".utf8)),
              let end = raw.range(of: Data("</plist>".utf8), in: start.lowerBound..<raw.endIndex) else {
            return []
        }
        let plistData = raw.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return []
        }
        return groups
    }

    private static var resolvedContainers: [(id: String, url: URL)] {
        candidateGroupIdentifiers.compactMap { id in
            guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else {
                return nil
            }
            return (id, url)
        }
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

    private static func readDefaultsData(from defaults: UserDefaults) -> Data? {
        if let data = defaults.data(forKey: defaultsKey) {
            return data
        }
        if let str = defaults.string(forKey: defaultsKey), let data = str.data(using: .utf8) {
            return data
        }
        if let data = defaults.data(forKey: legacyDefaultsKey) {
            return data
        }
        if let str = defaults.string(forKey: legacyDefaultsKey), let data = str.data(using: .utf8) {
            return data
        }
        return nil
    }

    private static func loadLocalFallbackForDiagnostics() -> WidgetSnapshot? {
        if let url = localFallbackURL(),
           let data = try? Data(contentsOf: url),
           let snapshot = decodeData(data, sourceLabel: "Local file") {
            return snapshot
        }
        if let data = readDefaultsData(from: .standard),
           let snapshot = decodeData(data, sourceLabel: "Local defaults") {
            return snapshot
        }
        return nil
    }

    static func diagnostics() -> WidgetSnapshotDiagnostics {
        let containers = resolvedContainers
        let fileExists = containers.contains { _, dir in
            FileManager.default.fileExists(atPath: dir.appendingPathComponent(fileName).path)
        }
        let defaultsExists = candidateGroupIdentifiers.contains { groupID in
            guard let defaults = UserDefaults(suiteName: groupID) else { return false }
            return readDefaultsData(from: defaults) != nil
        }
        let keychainExists = readFromSharedKeychain() != nil

        let localFileExists = localFallbackURL().map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let localDefaultsExists = readDefaultsData(from: .standard) != nil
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
            containerValid: !containers.isEmpty,
            fileExists: fileExists,
            defaultsExists: defaultsExists,
            keychainExists: keychainExists,
            localFallbackExists: localFallbackExists,
            source: resolvedSource,
            lastDecodeError: lastDecodeError,
            updatedAt: resolvedSnapshot?.generatedAt,
            steps: resolvedSnapshot?.steps,
            widgetFetch: loadWidgetFetchRecord()
        )
    }

    static func recordWidgetFetch(source: WidgetFetchSource, fetchedAt: Date = Date(), isStale: Bool) {
        let record = WidgetFetchRecord(source: source, fetchedAt: fetchedAt, isStale: isStale)
        guard let data = try? encoder.encode(record) else { return }

        for groupID in candidateGroupIdentifiers {
            if let defaults = UserDefaults(suiteName: groupID) {
                defaults.set(data, forKey: widgetFetchDefaultsKey)
                defaults.synchronize()
            }
        }
        writeToSharedKeychain(data, account: widgetFetchKeychainAccount)
        UserDefaults.standard.set(data, forKey: widgetFetchDefaultsKey)
    }

    static func loadWidgetFetchRecord() -> WidgetFetchRecord? {
        var candidates: [WidgetFetchRecord] = []

        for groupID in candidateGroupIdentifiers {
            if let defaults = UserDefaults(suiteName: groupID),
               let data = defaults.data(forKey: widgetFetchDefaultsKey),
               let record = try? decoder.decode(WidgetFetchRecord.self, from: data) {
                candidates.append(record)
            }
        }

        if let data = readFromSharedKeychain(account: widgetFetchKeychainAccount),
           let record = try? decoder.decode(WidgetFetchRecord.self, from: data) {
            candidates.append(record)
        }

        if let data = UserDefaults.standard.data(forKey: widgetFetchDefaultsKey),
           let record = try? decoder.decode(WidgetFetchRecord.self, from: data) {
            candidates.append(record)
        }

        return candidates.max(by: { $0.fetchedAt < $1.fetchedAt })
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let data = try? encoder.encode(snapshot) else {
            recordError("Encode failed")
            return
        }

        // Channel 1: App Group Shared Container JSON File
        var wroteContainer = false
        for (groupID, dir) in resolvedContainers {
            let url = dir.appendingPathComponent(fileName)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic])
                wroteContainer = true
                recordSuccess(source: .appGroupFile)
            } catch {
                recordError("App Group file write (\(groupID)): \(error.localizedDescription)")
            }
        }

        // Channel 2: App Group UserDefaults across candidate groups
        var wroteDefaults = false
        for groupID in candidateGroupIdentifiers {
            if let defaults = UserDefaults(suiteName: groupID) {
                defaults.set(data, forKey: defaultsKey)
                defaults.set(data, forKey: legacyDefaultsKey)
                defaults.synchronize()
                wroteDefaults = true
            }
        }
        if !wroteContainer && wroteDefaults {
            recordSuccess(source: .appGroupDefaults)
        }

        // Channel 3: Shared Keychain fallback
        let wroteKeychain = writeToSharedKeychain(data)
        if !wroteContainer && !wroteDefaults && wroteKeychain {
            recordSuccess(source: .sharedKeychain)
        }

        // Local app-container copy strictly for Settings diagnostics.
        if let localURL = localFallbackURL() {
            try? FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: localURL, options: [.atomic])
        }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    /// Reads the shared snapshot across all 3 channels (App Group file -> App Group UserDefaults -> Shared Keychain),
    /// returning the freshest valid snapshot or `nil` when none exists yet (never returns mock data).
    static func load() -> WidgetSnapshot? {
        var candidates: [(snapshot: WidgetSnapshot, source: WidgetSnapshotSource)] = []

        // Channel 1: App Group Shared Container JSON File
        for (_, dir) in resolvedContainers {
            let url = dir.appendingPathComponent(fileName)
            if let data = try? Data(contentsOf: url),
               let snapshot = decodeData(data, sourceLabel: "App Group file") {
                candidates.append((snapshot, .appGroupFile))
            }
        }

        // Channel 2: App Group UserDefaults
        for groupID in candidateGroupIdentifiers {
            if let defaults = UserDefaults(suiteName: groupID),
               let data = readDefaultsData(from: defaults),
               let snapshot = decodeData(data, sourceLabel: "App Group defaults") {
                candidates.append((snapshot, .appGroupDefaults))
            }
        }

        // Channel 3: Shared Keychain fallback
        if let keychainData = readFromSharedKeychain(),
           let snapshot = decodeData(keychainData, sourceLabel: "Shared Keychain") {
            candidates.append((snapshot, .sharedKeychain))
        }

        if let best = candidates.max(by: { $0.snapshot.generatedAt < $1.snapshot.generatedAt }) {
            recordSuccess(source: best.source)
            return best.snapshot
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

    // MARK: - Shared Keychain Helpers

    @discardableResult
    private static func writeToSharedKeychain(_ data: Data, account: String = keychainAccount) -> Bool {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if status == errSecSuccess {
            return true
        }
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    private static func readFromSharedKeychain(account: String = keychainAccount) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return data
    }
}
