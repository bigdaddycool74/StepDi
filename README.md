# StepDi

StepDi is a clean, local-first iOS 17+ step tracker built for iPhone. It reads steps, walking/running distance, and flights climbed directly from Apple Health, displays daily progress and multi-range trends, supports CSV/JSON import and export, and provides small and medium Home Screen widgets.

## Scope

- **iPhone-only (iOS 17.0+)** — no watchOS target, no Mac Catalyst.
- **Local-first & private** — no user accounts, no cloud sync, no third-party analytics.
- **Focused metrics** — steps, distance, and floors only; no calorie tracking.

## Tech Stack

- **Language:** Swift 5.9
- **UI & Charts:** SwiftUI, Swift Charts
- **Data:** HealthKit (read-only)
- **Widgets:** WidgetKit (`.systemSmall`, `.systemMedium`)
- **Project Generation:** XcodeGen (`project.yml`)
- **CI / Distribution:** GitHub Actions (`macos-latest`) building unsigned IPAs for FlareStore

## Folder Layout

```text
StepDi/
├── .github/workflows/
│   └── build-ipa.yml        # Unsigned IPA build, artifact upload, FlareStore repo.json & VPS deploy
├── Shared/                  # Code compiled into both StepDi and StepDiWidgets targets
│   ├── HealthKitManager.swift
│   ├── Models.swift
│   ├── StepStore.swift
│   ├── ThemeManager.swift
│   └── WidgetSnapshot.swift
├── StepDi/                  # Main iOS app target
│   ├── Assets.xcassets/
│   ├── ContentView.swift
│   ├── DataTransferSheet.swift
│   ├── ImportExportService.swift
│   ├── Info.plist
│   ├── SettingsView.swift
│   ├── StepDi.entitlements
│   ├── StepDiApp.swift
│   ├── TodayView.swift
│   └── TrendsView.swift
├── StepDiWidgets/           # WidgetKit app extension target
│   ├── Info.plist
│   ├── StepDiWidgets.entitlements
│   └── StepDiWidgets.swift
└── project.yml              # XcodeGen specification (source of truth)
```

## Setup, Build & Test

`*.xcodeproj/` is gitignored and generated from `project.yml`. On macOS with Xcode 15+ and XcodeGen installed:

```bash
# Install XcodeGen (if needed)
brew install xcodegen

# Generate StepDi.xcodeproj from project.yml
xcodegen generate

# Open in Xcode to run on a simulator or device
open StepDi.xcodeproj

# Command-line unsigned Release build (mirrors CI)
xcodebuild \
  -project StepDi.xcodeproj \
  -scheme StepDi \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_IDENTITY="" \
  clean build
```

> **Note:** No unit or UI test targets are currently defined in `project.yml`. Run `xcodegen generate` after adding or moving source files or changing target configuration.

## Documentation

For architecture, HealthKit/widget sync details, CI/deploy notes, and the feature & change log, see [BLUEPRINT.md](BLUEPRINT.md).
