import Foundation

enum ImportFormatPreset: String, CaseIterable, Identifiable {
    case auto = "Auto-Detect"
    case generic = "Generic CSV"
    case stepsApp = "StepsApp"
    case stepsGo = "StepsGo"

    var id: String { rawValue }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case csv = "CSV"
    case json = "JSON"

    var id: String { rawValue }
    var fileExtension: String { rawValue.lowercased() }
}

struct ImportColumnMapping: Equatable {
    var dateColumn: Int
    var stepsColumn: Int
    var distanceColumn: Int?
    var floorsColumn: Int?
    var distanceIsMiles: Bool
}

struct ImportPreviewResult {
    let records: [DailyRecord]
    let skippedRows: Int
    let detectedHeaders: [String]
    let usedMapping: ImportColumnMapping?
    let warnings: [String]

    var dateRangeDescription: String {
        guard let first = records.first?.date, let last = records.last?.date else { return "—" }
        let f = DateFormatter()
        f.dateStyle = .medium
        return "\(f.string(from: first)) – \(f.string(from: last))"
    }
}

enum ImportExportService {
    private static let isoDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    // MARK: - Export

    static func exportCSV(records: [DailyRecord], unit: DistanceUnit) -> URL? {
        let sorted = records.sorted { $0.date < $1.date }
        var lines = ["date,steps,distance_\(unit.label),distance_meters,floors,source"]
        for rec in sorted {
            let dateStr = isoDayFormatter.string(from: rec.date)
            let converted = unit.convert(meters: rec.distanceMeters)
            lines.append(
                "\(dateStr),\(rec.steps),\(String(format: "%.3f", converted)),\(String(format: "%.1f", rec.distanceMeters)),\(rec.floors),\(rec.source.rawValue)"
            )
        }
        return writeTempFile(name: "StepDi-export.csv", content: lines.joined(separator: "\n"))
    }

    static func exportJSON(records: [DailyRecord]) -> URL? {
        let sorted = records.sorted { $0.date < $1.date }
        struct ExportPayload: Codable {
            let app: String
            let exportedAt: Date
            let count: Int
            let records: [DailyRecord]
        }
        let payload = ExportPayload(app: "StepDi", exportedAt: Date(), count: sorted.count, records: sorted)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload),
              let content = String(data: data, encoding: .utf8) else { return nil }
        return writeTempFile(name: "StepDi-export.json", content: content)
    }

    private static func writeTempFile(name: String, content: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Import Parsing

    static func parsePreview(
        url: URL,
        preset: ImportFormatPreset,
        customMapping: ImportColumnMapping? = nil,
        defaultDistanceUnit: DistanceUnit
    ) throws -> ImportPreviewResult {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()

        if ext == "json" || data.first == UInt8(ascii: "{") || data.first == UInt8(ascii: "[") {
            return try parseJSON(data: data)
        } else {
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                throw NSError(domain: "StepDiImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unable to decode text file."])
            }
            return parseCSV(
                text: text,
                preset: preset,
                customMapping: customMapping,
                defaultDistanceUnit: defaultDistanceUnit
            )
        }
    }

    private static func parseJSON(data: Data) throws -> ImportPreviewResult {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        struct ExportWrapper: Codable {
            let records: [DailyRecord]
        }

        if let wrapped = try? decoder.decode(ExportWrapper.self, from: data) {
            return ImportPreviewResult(
                records: wrapped.records.sorted { $0.date < $1.date },
                skippedRows: 0,
                detectedHeaders: [],
                usedMapping: nil,
                warnings: []
            )
        }

        if let direct = try? decoder.decode([DailyRecord].self, from: data) {
            return ImportPreviewResult(
                records: direct.sorted { $0.date < $1.date },
                skippedRows: 0,
                detectedHeaders: [],
                usedMapping: nil,
                warnings: []
            )
        }

        // Fallback generic JSON array of dictionaries
        guard let rawArray = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "StepDiImport", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported JSON structure."])
        }

        var parsed: [DailyRecord] = []
        var skipped = 0
        for obj in rawArray {
            let dateStr = (obj["date"] ?? obj["day"] ?? obj["id"]) as? String
            guard let dStr = dateStr, let date = parseDate(dStr) else {
                skipped += 1
                continue
            }
            let steps = parseInt(obj["steps"] ?? obj["stepCount"]) ?? 0
            let distMeters: Double
            if let dm = parseDouble(obj["distanceMeters"] ?? obj["distance_meters"]) {
                distMeters = dm
            } else if let dk = parseDouble(obj["distance_km"] ?? obj["distanceKm"]) {
                distMeters = dk * 1000.0
            } else if let dmi = parseDouble(obj["distance_mi"] ?? obj["distanceMi"]) {
                distMeters = dmi * 1609.344
            } else if let d = parseDouble(obj["distance"]) {
                distMeters = d > 100 ? d : d * 1000.0
            } else {
                distMeters = 0
            }
            let floors = parseInt(obj["floors"] ?? obj["flightsClimbed"] ?? obj["flights"]) ?? 0
            parsed.append(DailyRecord(date: date, steps: steps, distanceMeters: distMeters, floors: floors, source: .imported))
        }

        return ImportPreviewResult(
            records: parsed.sorted { $0.date < $1.date },
            skippedRows: skipped,
            detectedHeaders: [],
            usedMapping: nil,
            warnings: []
        )
    }

    static func parseCSV(
        text: String,
        preset: ImportFormatPreset,
        customMapping: ImportColumnMapping?,
        defaultDistanceUnit: DistanceUnit
    ) -> ImportPreviewResult {
        let rawLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)

        guard rawLines.count >= 2 else {
            return ImportPreviewResult(
                records: [],
                skippedRows: 0,
                detectedHeaders: [],
                usedMapping: nil,
                warnings: ["CSV file needs a header row and at least one data row."]
            )
        }

        let delimiter: Character = rawLines[0].contains(";") && !rawLines[0].contains(",") ? ";" : ","
        let headers = splitCSVRow(rawLines[0], delimiter: delimiter).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        let mapping = customMapping ?? inferMapping(headers: headers, preset: preset, defaultDistanceUnit: defaultDistanceUnit)
        var warnings: [String] = []
        guard let activeMapping = mapping else {
            warnings.append("Could not match Date and Steps columns automatically. Please map columns below.")
            return ImportPreviewResult(
                records: [],
                skippedRows: rawLines.count - 1,
                detectedHeaders: headers,
                usedMapping: nil,
                warnings: warnings
            )
        }

        var byDay: [String: DailyRecord] = [:]
        var skipped = 0

        for line in rawLines.dropFirst() {
            let cols = splitCSVRow(line, delimiter: delimiter)
            guard activeMapping.dateColumn < cols.count,
                  activeMapping.stepsColumn < cols.count else {
                skipped += 1
                continue
            }

            let rawDate = cols[activeMapping.dateColumn].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let date = parseDate(rawDate) else {
                skipped += 1
                continue
            }

            let rawSteps = cols[activeMapping.stepsColumn].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let steps = parseInt(rawSteps) else {
                skipped += 1
                continue
            }

            var distMeters = 0.0
            if let dCol = activeMapping.distanceColumn, dCol < cols.count {
                let dVal = parseDouble(cols[dCol].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                let headerLower = dCol < headers.count ? headers[dCol].lowercased() : ""
                if headerLower.contains("meter") || headerLower == "m" || headerLower.contains("distance_m") {
                    distMeters = dVal
                } else if activeMapping.distanceIsMiles || headerLower.contains("mi") {
                    distMeters = dVal * 1609.344
                } else {
                    distMeters = dVal * 1000.0
                }
            }

            var floors = 0
            if let fCol = activeMapping.floorsColumn, fCol < cols.count {
                floors = parseInt(cols[fCol].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            }

            let record = DailyRecord(date: date, steps: steps, distanceMeters: distMeters, floors: floors, source: .imported)
            // Keep highest if duplicate date rows exist (common in StepsApp/StepsGo hourly exports)
            if let existing = byDay[record.id] {
                byDay[record.id] = DailyRecord(
                    date: existing.date,
                    steps: existing.steps + record.steps,
                    distanceMeters: existing.distanceMeters + record.distanceMeters,
                    floors: existing.floors + record.floors,
                    source: .imported
                )
            } else {
                byDay[record.id] = record
            }
        }

        let sorted = byDay.values.sorted { $0.date < $1.date }
        return ImportPreviewResult(
            records: sorted,
            skippedRows: skipped,
            detectedHeaders: headers,
            usedMapping: activeMapping,
            warnings: warnings
        )
    }

    static func inferMapping(
        headers: [String],
        preset: ImportFormatPreset,
        defaultDistanceUnit: DistanceUnit
    ) -> ImportColumnMapping? {
        let lower = headers.map { $0.lowercased() }

        func find(_ candidates: [String]) -> Int? {
            for c in candidates {
                if let idx = lower.firstIndex(where: { $0 == c }) { return idx }
            }
            for c in candidates {
                if let idx = lower.firstIndex(where: { $0.contains(c) }) { return idx }
            }
            return nil
        }

        let dateCandidates: [String]
        let stepCandidates: [String]
        let distanceCandidates: [String]
        let floorCandidates: [String]

        switch preset {
        case .stepsApp:
            dateCandidates = ["date", "day", "start"]
            stepCandidates = ["steps", "step count", "step_count"]
            distanceCandidates = ["distance_meters", "distance (km)", "distance (mi)", "distance"]
            floorCandidates = ["floors", "flights", "stairs"]
        case .stepsGo:
            dateCandidates = ["date", "timestamp", "day"]
            stepCandidates = ["step count", "steps", "total steps"]
            distanceCandidates = ["distance", "distance_km", "distance_mi"]
            floorCandidates = ["flights", "floors", "floors climbed"]
        case .generic, .auto:
            dateCandidates = ["date", "day", "start", "timestamp", "time"]
            stepCandidates = ["steps", "step_count", "step count", "total_steps", "count"]
            distanceCandidates = ["distance_meters", "distance_km", "distance_mi", "distance", "dist"]
            floorCandidates = ["floors", "flights_climbed", "flights", "stairs"]
        }

        guard let dateIdx = find(dateCandidates), let stepIdx = find(stepCandidates) else {
            return nil
        }

        let distIdx = find(distanceCandidates)
        let floorIdx = find(floorCandidates)
        let isMiles = distIdx.map { idx in
            let h = lower[idx]
            if h.contains("mi") && !h.contains("min") { return true }
            if h.contains("km") || h.contains("meter") { return false }
            return defaultDistanceUnit == .mi
        } ?? (defaultDistanceUnit == .mi)

        return ImportColumnMapping(
            dateColumn: dateIdx,
            stepsColumn: stepIdx,
            distanceColumn: distIdx,
            floorsColumn: floorIdx,
            distanceIsMiles: isMiles
        )
    }

    private static func splitCSVRow(_ line: String, delimiter: Character) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false

        for ch in line {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == delimiter && !inQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        fields.append(current)
        return fields
    }

    private static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let formats = [
            "yyyy-MM-dd",
            "yyyy/MM/dd",
            "MM/dd/yyyy",
            "dd/MM/yyyy",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "MMM d, yyyy",
            "d MMM yyyy"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            formatter.dateFormat = fmt
            if let date = formatter.date(from: trimmed) {
                return Calendar.current.startOfDay(for: date)
            }
        }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: trimmed) {
            return Calendar.current.startOfDay(for: date)
        }
        return nil
    }

    private static func parseInt(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d.rounded()) }
        if let s = raw as? String {
            let cleaned = s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int(cleaned) { return i }
            if let d = Double(cleaned) { return Int(d.rounded()) }
        }
        return nil
    }

    private static func parseDouble(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String {
            let cleaned = s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned)
        }
        return nil
    }
}
