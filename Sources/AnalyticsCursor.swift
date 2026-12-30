import Foundation

// Cursor token analytics come from dashboard usage CSVs selected by the user.

enum AnalyticsCursorImportError: LocalizedError {
    case unsupportedFile
    case missingTokenRows

    var errorDescription: String? {
        switch self {
        case .unsupportedFile:
            return "Choose a local UTF-8 CSV exported from the Cursor dashboard → Usage."
        case .missingTokenRows:
            return "The CSV has no readable token usage. Export events with Date, Model, Input (w/o Cache Write), Cache Read, and Output Tokens columns."
        }
    }
}

struct AnalyticsCursorRecord: Equatable {
    let timestampMilliseconds: Int64
    let model: String
    let input: Int
    let cacheWrite: Int
    let cacheRead: Int
    let output: Int

    var eventKey: String {
        "\(timestampMilliseconds)|\(input)|\(cacheWrite)|\(cacheRead)|\(output)|\(model)"
    }

    var counts: AnalyticsCounts {
        var counts = AnalyticsCounts()
        counts.input = input
        counts.cached = cacheRead
        counts.cacheCreation = cacheWrite
        counts.output = output
        counts.total = input.saturatingAdd(cacheWrite).saturatingAdd(cacheRead).saturatingAdd(output)
        return counts
    }
}

enum AnalyticsCursorCSV {
    static func read(at url: URL) throws -> [AnalyticsCursorRecord] {
        guard url.isFileURL, url.pathExtension.lowercased() == "csv",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw AnalyticsCursorImportError.unsupportedFile
        }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw AnalyticsCursorImportError.unsupportedFile
        }
        let records = parse(text)
        guard !records.isEmpty else { throw AnalyticsCursorImportError.missingTokenRows }
        return records
    }

    /// RFC 4180 style rows: quoted fields may hold commas, doubled quotes and newlines; CRLF and a BOM are tolerated.
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var previousWasQuote = false
        func endField() { row.append(field.trimmingCharacters(in: .whitespaces)); field = "" }
        func endRow() {
            endField()
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }
        var scalars = Substring(text)
        if scalars.first == "\u{FEFF}" { scalars = scalars.dropFirst() }
        for character in scalars {
            if inQuotes {
                if character == "\"" {
                    if previousWasQuote { field.append("\""); previousWasQuote = false } else { previousWasQuote = true }
                } else {
                    if previousWasQuote { inQuotes = false; previousWasQuote = false; handleUnquoted(character) } else { field.append(character) }
                }
            } else {
                handleUnquoted(character)
            }
        }
        func handleUnquoted(_ character: Character) {
            switch character {
            case "\"": inQuotes = true
            case ",": endField()
            case "\n", "\r\n": endRow()
            case "\r": break
            default: field.append(character)
            }
        }
        if inQuotes && previousWasQuote { inQuotes = false }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    /// Clamps a token count so a hostile or corrupt cell can never trap `Int(_:)`.
    static func number(_ text: String) -> Int {
        guard let value = Double(text), value.isFinite else { return 0 }
        return Int(min(max(value, 0), 1e15))
    }

    /// Columns are resolved by header name because Cursor has inserted new ones before.
    static func parse(_ text: String) -> [AnalyticsCursorRecord] {
        let table = rows(text)
        guard table.count > 1 else { return [] }
        let header = table[0]
        func column(_ name: String) -> Int? { header.firstIndex { $0.caseInsensitiveCompare(name) == .orderedSame } }
        guard let date = column("Date"), let model = column("Model"), let input = column("Input (w/o Cache Write)"),
              let cacheRead = column("Cache Read"), let output = column("Output Tokens") ?? column("Output") else { return [] }
        let cacheWrite = column("Input (w/ Cache Write)")
        let needed = ([date, model, input, cacheRead, output] + (cacheWrite.map { [$0] } ?? [])).max()! + 1
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()

        var records: [AnalyticsCursorRecord] = []
        for row in table.dropFirst() {
            guard row.count >= needed, let when = formatter.date(from: row[date]) ?? plain.date(from: row[date]),
                  let timestamp = Int64(exactly: (when.timeIntervalSince1970 * 1000).rounded()) else { continue }
            let record = AnalyticsCursorRecord(timestampMilliseconds: timestamp, model: row[model].isEmpty ? "unknown" : row[model],
                                               input: number(row[input]), cacheWrite: cacheWrite.map { number(row[$0]) } ?? 0,
                                               cacheRead: number(row[cacheRead]), output: number(row[output]))
            if record.counts.total > 0 { records.append(record) }
        }
        return records
    }
}

extension AnalyticsStore {
    /// Track the occurrences of each row so overlapping exports remain idempotent even for identical rows.
    /// Older state files only have totals. Keep those as a floor until imported events exceed them.
    @discardableResult
    mutating func mergeCursorUsage(_ records: [AnalyticsCursorRecord]) -> Bool {
        var occurrences: [String: Int] = [:]
        var changed = false
        for record in records {
            let identity = record.eventKey
            let occurrence = occurrences[identity, default: 0] + 1
            occurrences[identity] = occurrence
            guard cursorEvents.insert("\(occurrence)|\(identity)") else { continue }
            let key = AnalyticsBucketKey(source: .cursor, model: record.model,
                                         halfHour: AnalyticsTime.halfHour(Double(record.timestampMilliseconds) / 1000))
            cursorImportBuckets[key, default: AnalyticsBucket()].add(record.counts, conversations: 1, tier: nil)
            if let imported = cursorImportBuckets[key], imported.counts.total > (buckets[key]?.counts.total ?? 0) {
                buckets[key] = imported
            }
            changed = true
        }
        return changed
    }
}
