# StepDi Blueprint

Technical reference for StepDi's architecture, targets, data sync, features, and CI/deploy pipeline.

## Architecture Overview

StepDi is a local-first SwiftUI iOS 17+ application paired with a WidgetKit app extension. Both targets share a single `Shared/` source folder, keeping models, theme definitions, HealthKit queries, and widget snapshot serialization consistent across the app and extension.

```text
HealthKit (read-only)
   │
   ├──► StepDi App (StepStore + ThemeManager)
   │       ├── TodayView
   │       ├── TrendsView
   │       ├── SettingsView (DataTransferSheet / ImportExportService)
   │       └── writes WidgetSnapshot ──► WidgetSnapshotStore (3-channel bridge)
   │                                         ├── App Group File (stepdi_widget_snapshot.json)
   │                                         ├── App Group UserDefaults (stepdi_widget_snapshot_v1)
   │                                         └── Shared Keychain (com.bigdaddycool74.stepdi.shared.widget.v1)
   │
   └──► StepDiWidgets Extension (StepDiTimelineProvider)
           ├── reads WidgetSnapshotStore (with local fallback cache)
           └── falls back to direct HealthKit HKStatisticsQuery when missing/stale
```

## Targets (`project.yml`)

| Target | Type | Bundle Identifier | Platform / Family | Entitlements | Notes |
| --- | --- | --- | --- | --- | --- |
| `StepDi` | `application` | `com.bigdaddycool74.StepDi` | iOS 17.0+, iPhone only (`TARGETED_DEVICE_FAMILY: "1"`) | HealthKit, App Group `group.07ebc045030d1934.1` | Embeds `StepDiWidgets.appex`; Swift 5.9; Mac Catalyst disabled |
| `StepDiWidgets` | `app-extension` | `com.bigdaddycool74.StepDi.widgets` | iOS 17.0+, iPhone only (`TARGETED_DEVICE_FAMILY: "1"`) | HealthKit, App Group `group.07ebc045030d1934.1` | Widget kind `StepDiStatusWidget`; `.systemSmall` & `.systemMedium` |

- **No watchOS target** is present.
- **No test targets** (unit or UI) are currently defined in `project.yml`.
- **Versioning:** `project.yml` carries baseline values (`MARKETING_VERSION: "0.0.1"`, `CURRENT_PROJECT_VERSION: "1"`). CI overwrites both from `github.run_number` during builds.

## Shared App Group & Widget Sync

- **Primary App Group:** `group.07ebc045030d1934.1` (pre-provisioned FlareStore signing group, aligned with TrendScale & FastDi).
- **Legacy Fallback:** `group.com.bigdaddycool74.StepDi`.
- **Candidate Resolution (`WidgetSnapshotStore.candidateGroupIdentifiers`):** Checks `AppConstants.appGroupID`, `legacyAppGroupID`, `ALTAppGroups` in `Info.plist`, `embedded.mobileprovision` entitlements, and a derived `group.<baseBundleID>`.
- **3-Channel Bridge:**
  1. App Group container file (`stepdi_widget_snapshot.json`)
  2. App Group `UserDefaults` (`stepdi_widget_snapshot_v1`, plus legacy key `widgetSnapshotJSON`)
  3. Shared Keychain (`com.bigdaddycool74.stepdi.shared.widget.v1` / `stepdiWidgetSnapshot`)
- **Widget Hardening:** Defensive `WidgetSnapshot` decoding accepts flexible key aliases and numeric/string values, tracks `WidgetSnapshotSource` and `lastDecodeError` for diagnostics, refreshes timelines every 30 minutes, and falls back to an in-memory cache (`WidgetFallbackCache`) and direct `HealthKitManager.fetchTodaySummary` queries (gracefully returning `0` on `HKError.errorNoData`).

## HealthKit Metrics

`HealthKitManager` requests read-only access (`toShare: []`) for:

- `HKQuantityTypeIdentifier.stepCount`
- `HKQuantityTypeIdentifier.distanceWalkingRunning`
- `HKQuantityTypeIdentifier.flightsClimbed`

No calorie/energy metrics or write permissions are requested. Background `HKObserverQuery` observers trigger `StepStore.refresh` on updates, and `StepDiApp` refreshes on foreground activation and writes a snapshot when entering the background.

## Core Screens & Features

### Today (`StepDi/TodayView.swift`)
- HealthKit authorization prompt banner when not yet connected.
- Daily goal ring showing current steps, daily goal, remaining/reached status, and 7-day rolling average badge (`7D Avg`).
- Supporting metrics (pace per hour, streak, distance in selected unit, floors) and hourly cadence chart using Swift Charts.

### Trends (`StepDi/TrendsView.swift`)
- Segmented range selector: `7D`, `30D`, `90D`, `1Y`.
- Segmented metric selector (`TrendMetric`).
- Swift Charts visualization with range-aware x-axis date ticks (preventing truncation on `90D`/`1Y`).
- Summary metric cards for the selected range.

### Settings (`StepDi/SettingsView.swift`)
- **Goal:** Daily step goal stepper in increments of `100` (range `500`–`100,000`, default `6,000`).
- **Appearance:** `System` / `Day` / `Night` mode.
- **Dark Surface:** `OLED Black` (`#000000` base) or `Charcoal` (`#14161A` base).
- **Accent Themes:** `Neon Mint`, `Turquoise`, `Amber Pulse`, `Ice Blue`, `Warm Sand`.
- **Units:** `km` (Kilometers) or `mi` (Miles).
- **Data Transfer (`DataTransferSheet.swift` & `ImportExportService.swift`):**
  - Export to CSV (`StepDi-export.csv`) or JSON (`StepDi-export.json`).
  - Import with preview, column mapping, and presets (`Auto-Detect`, `Generic CSV`, `StepsApp`, `StepsGo`).
  - Clear local data confirmation.
- **Widget Diagnostics:** Displays App Group container, file/defaults/keychain presence, source, last decode error, and snapshot age.
- **About:** Displays `CFBundleShortVersionString` and `CFBundleVersion`.

### Home Screen Widgets (`StepDiWidgets/StepDiWidgets.swift`)
- `StepDiStatusWidget` supporting `.systemSmall` and `.systemMedium`.
- Shows daily steps, progress, distance, floors, 7D average, and hourly bar chart (medium), styled with the synced accent theme and surface preference.
- Empty state surfaces UserDefaults/App Group and HealthKit diagnostic status.

## FlareStore CI & Deploy Workflow

Defined in `.github/workflows/build-ipa.yml`:

- **Triggers:** Push to `main` or `master`, and manual `workflow_dispatch`.
- **Runner:** `macos-latest`.
- **Pipeline Steps:**
  1. Check out the repository.
  2. Install XcodeGen (if missing), update `project.yml` with `MARKETING_VERSION="0.0.${BUILD_NUM}"` and `CURRENT_PROJECT_VERSION="${BUILD_NUM}"` (from `github.run_number`), and run `xcodegen generate`.
  3. Build unsigned Release IPA for `iphoneos` (`CODE_SIGNING_ALLOWED=NO`).
  4. Verify `StepDi.app` and `PlugIns/StepDiWidgets.appex`, then package `StepDi-b${BUILD_NUM}.ipa`.
  5. Upload `StepDi-b${BUILD_NUM}.ipa` as a GitHub Actions artifact.
  6. Generate FlareStore `repo.json` pointing to `https://repo.bigdaddycool74.duckdns.org/8e09edb50bf32fa0eda17c22/stepdi`.
  7. If VPS SSH secrets (`VPS_HOST`, `VPS_USER`, `VPS_SSH_KEY`, `REPO_SECRET_PATH`) are configured, deploy `ipas/${IPA_FILE}`, `icon.png`, and `repo.json` directly to `REPO_SECRET_PATH` (removing any legacy duplicate nested `stepdi/` directory).

## Feature & Change Log

| Date | Actor | Summary | Files Touched |
| --- | --- | --- | --- |
| 2026-12-23 | AG1 | Prioritize live today-window HealthKit query in widget timeline over stale local caches, preserve `rolling7DayAverage`, mark cached fallbacks `isStale` with `fetchedAt`, use 15 min retry / 45 min clean cadence, and surface widget source & `fetchedAt` in Settings diagnostics. | `Shared/WidgetSnapshot.swift`, `StepDiWidgets/StepDiWidgets.swift`, `StepDi/SettingsView.swift`, `StepDi/StepDiApp.swift`, `BLUEPRINT.md` |
| 2026-12-20 | bigdaddycool74 | `bd92a57` — Align App Group with FlareStore (`group.07ebc045030d1934.1`), add 3-channel widget sync bridge, and handle `HKError.errorNoData`. | `Shared/HealthKitManager.swift`, `Shared/Models.swift`, `Shared/StepStore.swift`, `Shared/ThemeManager.swift`, `Shared/WidgetSnapshot.swift`, `StepDi/StepDi.entitlements`, `StepDiWidgets/StepDiWidgets.entitlements`, `StepDiWidgets/StepDiWidgets.swift`, `project.yml` |
| 2026-12-20 | bigdaddycool74 | `1ba7650` — Show UserDefaults and HealthKit diagnostic info on widget empty state. | `StepDiWidgets/StepDiWidgets.swift` |
| 2026-12-20 | bigdaddycool74 | `1b9dac7` — Harden `WidgetSnapshot` decoding, diagnostics, and HealthKit fallback; write snapshot on background transition. | `Shared/WidgetSnapshot.swift`, `StepDi/SettingsView.swift`, `StepDi/StepDiApp.swift`, `StepDiWidgets/StepDiWidgets.swift` |
| 2026-12-18 | bigdaddycool74 | `f2807a1` — Fix widget 7D avg fallback, tab bar scroll padding, and `90D` x-axis labels. | `StepDi/SettingsView.swift`, `StepDi/TodayView.swift`, `StepDi/TrendsView.swift`, `StepDiWidgets/StepDiWidgets.swift` |
| 2026-12-18 | bigdaddycool74 | `3d5c576` — Add widget HealthKit fallback, App Group diagnostics, and fix small widget empty state. | `Shared/HealthKitManager.swift`, `Shared/StepStore.swift`, `Shared/WidgetSnapshot.swift`, `StepDi/SettingsView.swift`, `StepDiWidgets/StepDiWidgets.swift` |
| 2026-12-18 | bigdaddycool74 | `4b926fd` — Deploy directly to `REPO_SECRET_PATH` without extra `stepdi` segment in FlareStore CI workflow. | `.github/workflows/build-ipa.yml` |
| 2026-12-18 | bigdaddycool74 | `a90394f` — Initial scaffold of StepDi app, WidgetKit extension, CSV/JSON import/export, and CI pipeline. | `.github/workflows/build-ipa.yml`, `.gitignore`, `project.yml`, `Shared/*`, `StepDi/*`, `StepDiWidgets/*` |
