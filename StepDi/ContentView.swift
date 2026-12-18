import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: Tab = .today

    enum Tab: Hashable {
        case today
        case trends
        case settings
    }

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        TabView(selection: $selectedTab) {
            TodayView()
                .tabItem {
                    Label("Today", systemImage: "figure.walk")
                }
                .tag(Tab.today)

            TrendsView()
                .tabItem {
                    Label("Trends", systemImage: "chart.bar.xaxis")
                }
                .tag(Tab.trends)

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
                .tag(Tab.settings)
        }
        .tint(palette.accent)
        .toolbarBackground(palette.card, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
}

#if DEBUG
#Preview {
    ContentView()
        .environmentObject(ThemeManager())
        .environmentObject(StepStore())
}
#endif
