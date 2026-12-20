import Foundation
import HealthKit

enum HealthKitError: LocalizedError {
    case unavailable
    case invalidType

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple Health is not available on this device."
        case .invalidType:
            return "Required HealthKit data types are unavailable."
        }
    }
}

final class HealthKitManager: @unchecked Sendable {
    static let shared = HealthKitManager()

    private let store = HKHealthStore()
    private var observerQueries: [HKObserverQuery] = []

    private init() {}

    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    private var readTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>()
        if let steps = HKQuantityType.quantityType(forIdentifier: .stepCount) {
            types.insert(steps)
        }
        if let distance = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) {
            types.insert(distance)
        }
        if let floors = HKQuantityType.quantityType(forIdentifier: .flightsClimbed) {
            types.insert(floors)
        }
        return types
    }

    func requestAuthorization() async throws {
        guard isAvailable else { throw HealthKitError.unavailable }
        try await store.requestAuthorization(toShare: [], read: readTypes)
        UserDefaults.standard.set(true, forKey: AppStorageKeys.hasRequestedHealthAuth)
    }

    func hasRequestedAuthorization() -> Bool {
        UserDefaults.standard.bool(forKey: AppStorageKeys.hasRequestedHealthAuth)
    }

    struct TodaySummary {
        let steps: Int
        let distanceMeters: Double
        let floors: Int
    }

    /// Lightweight direct query for today's totals using `HKStatisticsQuery` (used by widgets as a fallback when the App Group snapshot is missing or stale).
    func fetchTodaySummary(calendar: Calendar = .current) async throws -> TodaySummary {
        guard isAvailable else { throw HealthKitError.unavailable }
        guard let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount),
              let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning),
              let flightsType = HKQuantityType.quantityType(forIdentifier: .flightsClimbed) else {
            throw HealthKitError.invalidType
        }

        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)

        async let stepsTask = executeTodaySum(type: stepType, unit: .count(), start: startOfDay, end: now)
        async let distanceTask: Double = (try? await executeTodaySum(type: distanceType, unit: .meter(), start: startOfDay, end: now)) ?? 0
        async let floorsTask: Double = (try? await executeTodaySum(type: flightsType, unit: .count(), start: startOfDay, end: now)) ?? 0

        let steps = try await stepsTask
        let distance = await distanceTask
        let floors = await floorsTask
        return TodaySummary(
            steps: max(0, Int(steps.rounded())),
            distanceMeters: max(0, distance),
            floors: max(0, Int(floors.rounded()))
        )
    }

    private func executeTodaySum(
        type: HKQuantityType,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async throws -> Double {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                if let error {
                    if let hkError = error as? HKError, hkError.code == .errorNoData {
                        continuation.resume(returning: 0)
                        return
                    }
                    continuation.resume(throwing: error)
                    return
                }
                let value = statistics?.sumQuantity()?.doubleValue(for: unit) ?? 0
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    func fetchHourlySteps(for date: Date, calendar: Calendar = .current) async throws -> [HourlyStepBucket] {
        guard isAvailable else { throw HealthKitError.unavailable }
        guard let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount) else {
            throw HealthKitError.invalidType
        }

        let startOfDay = calendar.startOfDay(for: date)
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
            return (0..<24).map { HourlyStepBucket(hour: $0, steps: 0) }
        }

        let interval = DateComponents(hour: 1)
        let values = try await executeStatisticsCollection(
            type: stepType,
            unit: .count(),
            anchorDate: startOfDay,
            startDate: startOfDay,
            endDate: endOfDay,
            interval: interval
        )

        var byHour = [Int: Int]()
        for (bucketDate, value) in values {
            let hour = calendar.component(.hour, from: bucketDate)
            byHour[hour] = max(0, Int(value.rounded()))
        }

        return (0..<24).map { hour in
            HourlyStepBucket(hour: hour, steps: byHour[hour] ?? 0)
        }
    }

    func fetchDailyHistory(
        days: Int,
        endingOn endDate: Date = Date(),
        calendar: Calendar = .current
    ) async throws -> [DailyRecord] {
        guard isAvailable else { throw HealthKitError.unavailable }
        guard let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount),
              let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning),
              let flightsType = HKQuantityType.quantityType(forIdentifier: .flightsClimbed) else {
            throw HealthKitError.invalidType
        }

        let todayStart = calendar.startOfDay(for: endDate)
        let offset = max(0, days - 1)
        guard let startDate = calendar.date(byAdding: .day, value: -offset, to: todayStart),
              let exclusiveEnd = calendar.date(byAdding: .day, value: 1, to: todayStart) else {
            return []
        }

        let interval = DateComponents(day: 1)

        async let stepsTask = executeStatisticsCollection(
            type: stepType,
            unit: .count(),
            anchorDate: startDate,
            startDate: startDate,
            endDate: exclusiveEnd,
            interval: interval
        )
        async let distanceTask = executeStatisticsCollection(
            type: distanceType,
            unit: .meter(),
            anchorDate: startDate,
            startDate: startDate,
            endDate: exclusiveEnd,
            interval: interval
        )
        async let floorsTask = executeStatisticsCollection(
            type: flightsType,
            unit: .count(),
            anchorDate: startDate,
            startDate: startDate,
            endDate: exclusiveEnd,
            interval: interval
        )

        let (stepMap, distMap, floorMap) = try await (stepsTask, distanceTask, floorsTask)

        var records: [DailyRecord] = []
        records.reserveCapacity(days)

        for i in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: i, to: startDate) else { continue }
            let dayStart = calendar.startOfDay(for: day)
            let steps = Int((stepMap[dayStart] ?? 0).rounded())
            let dist = distMap[dayStart] ?? 0
            let floors = Int((floorMap[dayStart] ?? 0).rounded())
            records.append(
                DailyRecord(
                    date: dayStart,
                    steps: steps,
                    distanceMeters: dist,
                    floors: floors,
                    source: .healthKit,
                    calendar: calendar
                )
            )
        }

        return records
    }

    func registerBackgroundObservers(onChange: @escaping @Sendable () -> Void) {
        guard isAvailable else { return }
        guard observerQueries.isEmpty else { return }

        guard let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return }

        let query = HKObserverQuery(sampleType: stepType, predicate: nil) { _, completionHandler, error in
            if error == nil {
                onChange()
            }
            completionHandler()
        }

        store.execute(query)
        observerQueries.append(query)
        store.enableBackgroundDelivery(for: stepType, frequency: .hourly) { _, _ in }
    }

    private func executeStatisticsCollection(
        type: HKQuantityType,
        unit: HKUnit,
        anchorDate: Date,
        startDate: Date,
        endDate: Date,
        interval: DateComponents
    ) async throws -> [Date: Double] {
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: .strictStartDate)
        let calendar = Calendar.current

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: anchorDate,
                intervalComponents: interval
            )

            query.initialResultsHandler = { _, results, error in
                if let error {
                    if let hkError = error as? HKError, hkError.code == .errorNoData {
                        continuation.resume(returning: [:])
                        return
                    }
                    continuation.resume(throwing: error)
                    return
                }

                var output: [Date: Double] = [:]
                results?.enumerateStatistics(from: startDate, to: endDate) { stats, _ in
                    let sum = stats.sumQuantity()?.doubleValue(for: unit) ?? 0
                    let keyDate = calendar.startOfDay(for: stats.startDate)
                    // Keep exact bucket date for hourly queries by checking interval
                    if interval.hour != nil {
                        output[stats.startDate] = sum
                    } else {
                        output[keyDate] = sum
                    }
                }
                continuation.resume(returning: output)
            }

            store.execute(query)
        }
    }
}
