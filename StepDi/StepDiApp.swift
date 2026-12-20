import SwiftUI

@main
struct StepDiApp: App {
    @StateObject private var theme = ThemeManager()
    @StateObject private var store = StepStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(theme)
                .environmentObject(store)
                .preferredColorScheme(theme.preferredColorScheme)
                .tint(theme.accentPreset.color)
                .task {
                    HealthKitManager.shared.registerBackgroundObservers {
                        Task { @MainActor in
                            await store.refresh(theme: theme, requestAuthIfNeeded: false)
                        }
                    }
                    if HealthKitManager.shared.hasRequestedAuthorization() {
                        await store.refresh(theme: theme, requestAuthIfNeeded: false)
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active, HealthKitManager.shared.hasRequestedAuthorization() {
                        Task {
                            await store.refresh(theme: theme, requestAuthIfNeeded: false)
                        }
                    } else if newPhase == .background {
                        if !store.dailyRecords.isEmpty || HealthKitManager.shared.hasRequestedAuthorization() {
                            store.writeSnapshot(theme: theme, generatedAt: Date())
                        }
                    }
                }
        }
    }
}
