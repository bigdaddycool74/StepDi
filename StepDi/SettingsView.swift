import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var store: StepStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var showImportSheet = false
    @State private var exportURL: URL?
    @State private var showShareSheet = false
    @State private var showClearConfirm = false

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.1"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        NavigationStack {
            List {
                // Daily Goal
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Daily Step Goal")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(palette.primaryText)
                            Text("Adjust in steps of \(AppConstants.goalStepIncrement)")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                        }

                        Spacer()

                        HStack(spacing: 14) {
                            Button {
                                theme.adjustGoal(by: -AppConstants.goalStepIncrement)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Decrease daily goal by 100")

                            Text(FormattingHelpers.steps(theme.dailyGoal))
                                .font(.headline.weight(.bold))
                                .monospacedDigit()
                                .frame(minWidth: 64, alignment: .center)
                                .foregroundStyle(palette.primaryText)

                            Button {
                                theme.adjustGoal(by: AppConstants.goalStepIncrement)
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Increase daily goal by 100")
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Goal")
                }

                // Appearance & Theme
                Section {
                    Picker("Appearance", selection: $theme.appearanceModeRaw) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Dark Surface", selection: $theme.darkSurfaceRaw) {
                        ForEach(DarkSurfaceStyle.allCases) { style in
                            Text(style.title).tag(style.rawValue)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Accent Theme")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.primaryText)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(AccentPreset.allCases) { preset in
                                    let isSelected = theme.accentPreset == preset
                                    Button {
                                        theme.accentPreset = preset
                                    } label: {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(preset.gradient)
                                                .frame(width: 16, height: 16)
                                            Text(preset.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            isSelected ? preset.color.opacity(0.18) : palette.elevatedCard,
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule()
                                                .stroke(isSelected ? preset.color : palette.border, lineWidth: isSelected ? 1.5 : 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.vertical, 4)

                    Picker("Distance Unit", selection: $theme.distanceUnitRaw) {
                        ForEach(DistanceUnit.allCases) { unit in
                            Text(unit.label).tag(unit.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Appearance & Units")
                }

                // Apple Health Status
                Section {
                    let diag = WidgetSnapshotStore.diagnostics()

                    HStack {
                        Label("Status", systemImage: "heart.fill")
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Text(healthStatusText)
                            .font(.subheadline)
                            .foregroundStyle(healthStatusColor(palette: palette))
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Widget Snapshot")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                            Text("Age: \(diag.snapshotAgeLabel)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.secondaryText)
                        }
                        Text(diag.summaryLine)
                            .font(.caption2.monospaced())
                            .foregroundStyle(palette.secondaryText)
                        Text(diag.sourceLine)
                            .font(.caption2.monospaced())
                            .foregroundStyle(palette.secondaryText)
                        Text(diag.widgetSourceLine)
                            .font(.caption2.monospaced())
                            .foregroundStyle(diag.widgetFetch?.isStale == true ? .orange : palette.secondaryText)
                        Text(diag.widgetFetchedAtLine)
                            .font(.caption2.monospaced())
                            .foregroundStyle(palette.secondaryText)
                        if let lastError = diag.lastDecodeError, !lastError.isEmpty {
                            Text("Last Error: \(lastError)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                        } else {
                            Text(diag.lastErrorLine)
                                .font(.caption2.monospaced())
                                .foregroundStyle(palette.secondaryText)
                        }
                    }

                    Button {
                        Task {
                            await store.connectAndSync(theme: theme)
                        }
                    } label: {
                        HStack {
                            Label("Re-sync Apple Health", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if case .syncing = store.syncState {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(store.syncState == .unavailable || store.syncState == .syncing)
                } header: {
                    Text("Apple Health")
                }

                // Data Import / Export
                Section {
                    Button {
                        if let url = ImportExportService.exportCSV(records: store.dailyRecords, unit: theme.distanceUnit) {
                            exportURL = url
                            showShareSheet = true
                        }
                    } label: {
                        Label("Export CSV", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        if let url = ImportExportService.exportJSON(records: store.dailyRecords) {
                            exportURL = url
                            showShareSheet = true
                        }
                    } label: {
                        Label("Export JSON", systemImage: "curlybraces.square")
                    }

                    Button {
                        showImportSheet = true
                    } label: {
                        Label("Import CSV / JSON", systemImage: "square.and.arrow.down")
                    }

                    if store.importedCount > 0 {
                        Button(role: .destructive) {
                            showClearConfirm = true
                        } label: {
                            Label("Clear Imported Records (\(store.importedCount))", systemImage: "trash")
                        }
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Supports Generic CSV, StepsApp, StepsGo, and StepDi JSON with a dry-run preview before writing.")
                }

                // Version Footer
                Section {
                    EmptyView()
                } footer: {
                    VStack(spacing: 4) {
                        Text("StepDi")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text("v\(appVersion) (Build #\(buildNumber))")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, 96, for: .scrollContent)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showImportSheet) {
                DataImportSheet()
                    .environmentObject(theme)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showShareSheet) {
                if let url = exportURL {
                    ShareSheet(items: [url])
                }
            }
            .confirmationDialog(
                "Remove all locally imported records?",
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear Imported Records", role: .destructive) {
                    store.clearImportedRecords(theme: theme)
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var healthStatusText: String {
        switch store.syncState {
        case .notConnected:
            return "Not synced yet"
        case .syncing:
            return "Syncing..."
        case .connected(let date):
            return "Synced \(date.formatted(.relative(presentation: .named)))"
        case .unavailable:
            return "Unavailable"
        case .failed:
            return "Sync error"
        }
    }

    private func healthStatusColor(palette: StepDiPalette) -> Color {
        switch store.syncState {
        case .connected: return palette.accent
        case .failed: return .red
        case .unavailable: return .orange
        default: return palette.secondaryText
        }
    }
}

#if DEBUG
#Preview {
    SettingsView()
        .environmentObject(ThemeManager())
        .environmentObject(StepStore())
}
#endif
