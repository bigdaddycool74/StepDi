import Foundation
import SwiftUI

enum AppConstants {
    /// Pre-provisioned App Group identifier from the FlareStore signing certificate (matches TrendScale & FastDi).
    static let appGroupID = "group.07ebc045030d1934.1"
    /// Legacy App Group fallback identifier for Xcode / custom profiles.
    static let legacyAppGroupID = "group.com.bigdaddycool74.StepDi"
    static let widgetKind = "StepDiStatusWidget"
    static let defaultDailyGoal = 6000
    static let goalStepIncrement = 100
    static let minDailyGoal = 500
    static let maxDailyGoal = 100_000
}

enum AppStorageKeys {
    static let dailyGoal = "stepdi.dailyGoal"
    static let appearanceMode = "stepdi.appearanceMode"
    static let darkSurface = "stepdi.darkSurface"
    static let accentPreset = "stepdi.accentPreset"
    static let distanceUnit = "stepdi.distanceUnit"
    static let hasRequestedHealthAuth = "stepdi.hasRequestedHealthAuth"
    static let lastSyncTimestamp = "stepdi.lastSyncTimestamp"
}

enum DistanceUnit: String, CaseIterable, Identifiable, Codable {
    case km
    case mi

    var id: String { rawValue }

    var label: String {
        switch self {
        case .km: return "km"
        case .mi: return "mi"
        }
    }

    var fullName: String {
        switch self {
        case .km: return "Kilometers (km)"
        case .mi: return "Miles (mi)"
        }
    }

    func convert(meters: Double) -> Double {
        switch self {
        case .km: return meters / 1000.0
        case .mi: return meters / 1609.344
        }
    }

    func meters(from value: Double) -> Double {
        switch self {
        case .km: return value * 1000.0
        case .mi: return value * 1609.344
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable, Codable {
    case system
    case day
    case night

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .day: return "Day"
        case .night: return "Night"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .day: return .light
        case .night: return .dark
        }
    }
}

enum DarkSurfaceStyle: String, CaseIterable, Identifiable, Codable {
    case oled
    case charcoal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oled: return "OLED Black"
        case .charcoal: return "Charcoal"
        }
    }

    var subtitle: String {
        switch self {
        case .oled: return "#000000 base"
        case .charcoal: return "#14161A base"
        }
    }
}

enum AccentPreset: String, CaseIterable, Identifiable, Codable {
    case neonMint
    case turquoise
    case amberPulse
    case iceBlue
    case warmSand

    var id: String { rawValue }

    var title: String {
        switch self {
        case .neonMint: return "Neon Mint"
        case .turquoise: return "Turquoise"
        case .amberPulse: return "Amber Pulse"
        case .iceBlue: return "Ice Blue"
        case .warmSand: return "Warm Sand"
        }
    }

    var primaryHex: UInt32 {
        switch self {
        case .neonMint: return 0x00E5A0
        case .turquoise: return 0x16D2D9
        case .amberPulse: return 0xFFB020
        case .iceBlue: return 0x5CC8FF
        case .warmSand: return 0xE6B980
        }
    }

    var secondaryHex: UInt32 {
        switch self {
        case .neonMint: return 0x12C2E9
        case .turquoise: return 0x4DF3C0
        case .amberPulse: return 0xFF6B35
        case .iceBlue: return 0x8BA8FF
        case .warmSand: return 0xD4956A
        }
    }

    var color: Color {
        Color(hex: primaryHex)
    }

    var secondaryColor: Color {
        Color(hex: secondaryHex)
    }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [color, secondaryColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

enum TrendRange: String, CaseIterable, Identifiable {
    case sevenDays = "7D"
    case thirtyDays = "30D"
    case ninetyDays = "90D"
    case oneYear = "1Y"

    var id: String { rawValue }

    var dayCount: Int {
        switch self {
        case .sevenDays: return 7
        case .thirtyDays: return 30
        case .ninetyDays: return 90
        case .oneYear: return 365
        }
    }
}

enum TrendMetric: String, CaseIterable, Identifiable {
    case steps = "Steps"
    case distance = "Distance"
    case floors = "Floors"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .steps: return "figure.walk"
        case .distance: return "map"
        case .floors: return "stairs"
        }
    }
}

enum RecordSource: String, Codable, Hashable {
    case healthKit
    case imported
    case merged
}

struct DailyRecord: Identifiable, Codable, Hashable {
    let id: String // yyyy-MM-dd in local calendar
    let date: Date
    var steps: Int
    var distanceMeters: Double
    var floors: Int
    var source: RecordSource

    init(
        date: Date,
        steps: Int,
        distanceMeters: Double = 0,
        floors: Int = 0,
        source: RecordSource = .healthKit,
        calendar: Calendar = .current
    ) {
        let dayStart = calendar.startOfDay(for: date)
        self.id = DayKey.string(from: dayStart, calendar: calendar)
        self.date = dayStart
        self.steps = max(0, steps)
        self.distanceMeters = max(0, distanceMeters)
        self.floors = max(0, floors)
        self.source = source
    }
}

struct HourlyStepBucket: Identifiable, Codable, Hashable {
    let id: Int
    let hour: Int
    let steps: Int

    init(hour: Int, steps: Int) {
        self.id = hour
        self.hour = hour
        self.steps = max(0, steps)
    }
}

enum DayKey {
    static func string(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func date(from key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: m, day: d))
    }
}

enum FormattingHelpers {
    private static let integerFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    static func steps(_ value: Int) -> String {
        integerFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func compactSteps(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000.0)
        } else if value >= 10_000 {
            return String(format: "%.1fk", Double(value) / 1_000.0)
        }
        return steps(value)
    }

    static func distance(meters: Double, unit: DistanceUnit, includeUnit: Bool = true) -> String {
        let converted = unit.convert(meters: meters)
        let formatted: String
        if converted >= 100 {
            formatted = String(format: "%.0f", converted)
        } else if converted >= 10 {
            formatted = String(format: "%.1f", converted)
        } else {
            formatted = String(format: "%.2f", converted)
        }
        return includeUnit ? "\(formatted) \(unit.label)" : formatted
    }

    static func floors(_ value: Int) -> String {
        integerFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func percent(_ ratio: Double) -> String {
        "\(Int((ratio * 100).rounded()))%"
    }

    static func hourLabel(_ hour: Int) -> String {
        switch hour {
        case 0: return "12a"
        case 12: return "12p"
        case 1...11: return "\(hour)a"
        default: return "\(hour - 12)p"
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
