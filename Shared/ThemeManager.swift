import Foundation
import SwiftUI
import WidgetKit

struct StepDiPalette {
    let background: Color
    let card: Color
    let elevatedCard: Color
    let border: Color
    let primaryText: Color
    let secondaryText: Color
    let track: Color
    let accent: Color
    let secondaryAccent: Color
    let accentGradient: LinearGradient
    let isDark: Bool
}

@MainActor
final class ThemeManager: ObservableObject {
    @AppStorage(AppStorageKeys.appearanceMode) var appearanceModeRaw: String = AppearanceMode.system.rawValue {
        didSet { notifyChange() }
    }

    @AppStorage(AppStorageKeys.darkSurface) var darkSurfaceRaw: String = DarkSurfaceStyle.oled.rawValue {
        didSet { notifyChange() }
    }

    @AppStorage(AppStorageKeys.accentPreset) var accentPresetRaw: String = AccentPreset.neonMint.rawValue {
        didSet { notifyChange() }
    }

    @AppStorage(AppStorageKeys.distanceUnit) var distanceUnitRaw: String = DistanceUnit.km.rawValue {
        didSet { notifyChange() }
    }

    @AppStorage(AppStorageKeys.dailyGoal) var dailyGoal: Int = AppConstants.defaultDailyGoal {
        didSet { notifyChange() }
    }

    var appearanceMode: AppearanceMode {
        get { AppearanceMode(rawValue: appearanceModeRaw) ?? .system }
        set { appearanceModeRaw = newValue.rawValue }
    }

    var darkSurface: DarkSurfaceStyle {
        get { DarkSurfaceStyle(rawValue: darkSurfaceRaw) ?? .oled }
        set { darkSurfaceRaw = newValue.rawValue }
    }

    var accentPreset: AccentPreset {
        get { AccentPreset(rawValue: accentPresetRaw) ?? .neonMint }
        set { accentPresetRaw = newValue.rawValue }
    }

    var distanceUnit: DistanceUnit {
        get { DistanceUnit(rawValue: distanceUnitRaw) ?? .km }
        set { distanceUnitRaw = newValue.rawValue }
    }

    var preferredColorScheme: ColorScheme? {
        appearanceMode.colorScheme
    }

    func adjustGoal(by delta: Int) {
        let rounded = ((dailyGoal + delta) / AppConstants.goalStepIncrement) * AppConstants.goalStepIncrement
        dailyGoal = min(AppConstants.maxDailyGoal, max(AppConstants.minDailyGoal, rounded))
    }

    func palette(for colorScheme: ColorScheme) -> StepDiPalette {
        let accent = accentPreset
        if colorScheme == .dark {
            let isOLED = darkSurface == .oled
            return StepDiPalette(
                background: Color(hex: isOLED ? 0x000000 : 0x14161A),
                card: Color(hex: isOLED ? 0x121316 : 0x1E2128),
                elevatedCard: Color(hex: isOLED ? 0x1A1C21 : 0x262A33),
                border: Color.white.opacity(isOLED ? 0.08 : 0.10),
                primaryText: .white,
                secondaryText: Color.white.opacity(0.62),
                track: Color.white.opacity(0.10),
                accent: accent.color,
                secondaryAccent: accent.secondaryColor,
                accentGradient: accent.gradient,
                isDark: true
            )
        } else {
            return StepDiPalette(
                background: Color(hex: 0xF3F5F8),
                card: Color(hex: 0xFFFFFF),
                elevatedCard: Color(hex: 0xEEF1F5),
                border: Color.black.opacity(0.06),
                primaryText: Color(hex: 0x101318),
                secondaryText: Color(hex: 0x5B6472),
                track: Color.black.opacity(0.08),
                accent: accent.color,
                secondaryAccent: accent.secondaryColor,
                accentGradient: accent.gradient,
                isDark: false
            )
        }
    }

    private func notifyChange() {
        objectWillChange.send()
        WidgetSnapshotStore.updatePreferencesIfSnapshotExists(
            dailyGoal: dailyGoal,
            accentPreset: accentPreset,
            appearanceMode: appearanceMode,
            darkSurface: darkSurface,
            distanceUnit: distanceUnit
        )
        WidgetCenter.shared.reloadTimelines(ofKind: AppConstants.widgetKind)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
