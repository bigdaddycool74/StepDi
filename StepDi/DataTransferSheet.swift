import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct DataImportSheet: View {
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var store: StepStore
    @Environment(\.dismiss) private var dismiss

    @State private var preset: ImportFormatPreset = .auto
    @State private var strategy: ImportConflictStrategy = .keepHealthKit
    @State private var selectedURL: URL?
    @State private var preview: ImportPreviewResult?
    @State private var errorMessage: String?
    @State private var showFilePicker = false
    @State private var didImport = false

    // Manual column mapping overrides for CSV
    @State private var dateColIndex: Int = 0
    @State private var stepsColIndex: Int = 1
    @State private var distanceColIndex: Int = -1
    @State private var floorsColIndex: Int = -1
    @State private var distanceInMiles: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Source Format") {
                    Picker("Preset", selection: $preset) {
                        ForEach(ImportFormatPreset.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .onChange(of: preset) { _, _ in
                        if let url = selectedURL {
                            loadPreview(url: url, useManualMapping: false)
                        }
                    }

                    Button {
                        showFilePicker = true
                    } label: {
                        Label(selectedURL == nil ? "Choose CSV or JSON File" : (selectedURL?.lastPathComponent ?? "File Selected"), systemImage: "doc.badge.plus")
                    }
                }

                if let headers = preview?.detectedHeaders, !headers.isEmpty {
                    Section("Column Mapping") {
                        Picker("Date", selection: $dateColIndex) {
                            ForEach(headers.indices, id: \.self) { idx in
                                Text(headers[idx]).tag(idx)
                            }
                        }
                        Picker("Steps", selection: $stepsColIndex) {
                            ForEach(headers.indices, id: \.self) { idx in
                                Text(headers[idx]).tag(idx)
                            }
                        }
                        Picker("Distance", selection: $distanceColIndex) {
                            Text("None").tag(-1)
                            ForEach(headers.indices, id: \.self) { idx in
                                Text(headers[idx]).tag(idx)
                            }
                        }
                        if distanceColIndex >= 0 {
                            Toggle("Distance column is in miles", isOn: $distanceInMiles)
                        }
                        Picker("Floors", selection: $floorsColIndex) {
                            Text("None").tag(-1)
                            ForEach(headers.indices, id: \.self) { idx in
                                Text(headers[idx]).tag(idx)
                            }
                        }

                        Button("Re-run Dry Preview") {
                            if let url = selectedURL {
                                loadPreview(url: url, useManualMapping: true)
                            }
                        }
                    }
                }

                if let preview {
                    Section("Dry-Run Preview") {
                        LabeledContent("Valid Days", value: "\(preview.records.count)")
                        LabeledContent("Skipped Rows", value: "\(preview.skippedRows)")
                        if !preview.records.isEmpty {
                            LabeledContent("Date Range", value: preview.dateRangeDescription)
                            Picker("On Conflict", selection: $strategy) {
                                ForEach(ImportConflictStrategy.allCases) { s in
                                    Text(s.rawValue).tag(s)
                                }
                            }
                        }
                        ForEach(preview.warnings, id: \.self) { warning in
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }

                    if !preview.records.isEmpty {
                        Section("Sample Rows (first 5)") {
                            ForEach(preview.records.prefix(5)) { rec in
                                HStack {
                                    Text(rec.id)
                                        .font(.caption.monospaced())
                                    Spacer()
                                    Text("\(FormattingHelpers.steps(rec.steps)) steps")
                                        .font(.caption.weight(.semibold))
                                    if rec.floors > 0 {
                                        Text("· \(rec.floors) fl")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }

                        Section {
                            Button {
                                store.applyImportedRecords(preview.records, strategy: strategy, theme: theme)
                                didImport = true
                            } label: {
                                HStack {
                                    Spacer()
                                    Text(didImport ? "Imported Successfully" : "Import \(preview.records.count) Days")
                                        .fontWeight(.semibold)
                                    Spacer()
                                }
                            }
                            .disabled(didImport)
                        }
                    }
                }

                if let errorMessage {
                    Section("Error") {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("Import Steps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(didImport ? "Done" : "Cancel") {
                        dismiss()
                    }
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.commaSeparatedText, .json, .plainText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        selectedURL = url
                        didImport = false
                        loadPreview(url: url, useManualMapping: false)
                    }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func loadPreview(url: URL, useManualMapping: Bool) {
        errorMessage = nil
        do {
            let custom: ImportColumnMapping? = useManualMapping
                ? ImportColumnMapping(
                    dateColumn: dateColIndex,
                    stepsColumn: stepsColIndex,
                    distanceColumn: distanceColIndex >= 0 ? distanceColIndex : nil,
                    floorsColumn: floorsColIndex >= 0 ? floorsColIndex : nil,
                    distanceIsMiles: distanceInMiles
                )
                : nil

            let result = try ImportExportService.parsePreview(
                url: url,
                preset: preset,
                customMapping: custom,
                defaultDistanceUnit: theme.distanceUnit
            )
            self.preview = result

            if let mapping = result.usedMapping {
                dateColIndex = mapping.dateColumn
                stepsColIndex = mapping.stepsColumn
                distanceColIndex = mapping.distanceColumn ?? -1
                floorsColIndex = mapping.floorsColumn ?? -1
                distanceInMiles = mapping.distanceIsMiles
            }
        } catch {
            self.preview = nil
            self.errorMessage = error.localizedDescription
        }
    }
}
