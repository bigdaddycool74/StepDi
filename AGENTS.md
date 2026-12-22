# AGENTS.md

Repository instructions and conventions for coding agents working in `StepDi`.

## Repository Conventions

- **`project.yml` is the source of truth** for targets, bundle IDs, deployment target, entitlements, build settings, and baseline versions. `*.xcodeproj/` is generated and gitignored—never edit it directly as the primary config.
- **Run `xcodegen generate`** after any structural change (adding, moving, or removing files, changing targets, entitlements, or build settings).
- **Keep `Shared/` widget-safe.** Every file under `Shared/` is compiled into both the main `StepDi` app target and the `StepDiWidgets` app extension target. Avoid app-only APIs (`UIApplication.shared`, UIKit view controllers, etc.) in `Shared/`.
- **Preserve project scope:** local-first, iPhone-only (iOS 17.0+), no watchOS target, no calorie/energy tracking, and no user accounts or cloud backends.
- **Preserve App Group alignment:** Keep `group.07ebc045030d1934.1` aligned across `project.yml`, `StepDi/StepDi.entitlements`, `StepDiWidgets/StepDiWidgets.entitlements`, and `Shared/Models.swift` unless explicitly asked to change signing/provisioning.
- **No automatic pushes, version bumps, or release workflows:**
  - Do **not** run `git push` automatically (pushing to `main`/`master` triggers an iOS IPA build and FlareStore deploy on GitHub Actions).
  - Do **not** manually bump `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION` in `project.yml` (CI injects them from `github.run_number`).
  - Do **not** trigger or modify `.github/workflows/` release workflows unless explicitly requested.

## Feature Tracking & Handoff Rules

- Before implementing a new feature, check `BLUEPRINT.md` and the codebase to avoid duplicates.
- At the end of any task that adds or modifies features/behavior, append a concise entry to `## Feature & Change Log` in `BLUEPRINT.md` (date, AG1/AG2 or user, summary, files touched).
- If you edited code without updating `BLUEPRINT.md`, explicitly flag that in your final response.
