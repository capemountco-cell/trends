import Foundation

public enum CSVTable {
    /// RFC 4180 state machine: quotes, escaped quotes, embedded commas and line breaks, CRLF, LF and CR.
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, sawAny = false
        var it = Array(text.unicodeScalars)[...]
        if it.first == "\u{FEFF}" { it = it.dropFirst() }
        func endField() { row.append(field); field = "" }
        func endRow() { endField(); rows.append(row); row = []; sawAny = false }
        while let c = it.popFirst() {
            if quoted {
                if c == "\"" {
                    if it.first == "\"" { field.unicodeScalars.append("\""); it = it.dropFirst() } else { quoted = false }
                } else { field.unicodeScalars.append(c) }
                continue
            }
            switch c {
            case "\"" where field.isEmpty: quoted = true; sawAny = true
            case ",": endField(); sawAny = true
            case "\r": if it.first == "\n" { it = it.dropFirst() }; endRow()
            case "\n": endRow()
            default: field.unicodeScalars.append(c); sawAny = true
            }
        }
        if sawAny || !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    public static func escape(_ s: String) -> String {
        let needs = s.contains { ",\"\n\r\r\n".contains($0) } || s.first == " " || s.last == " "
        return needs ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }
}

public struct CSVImportResult: Sendable {
    public let dataset: TrendsDataset
    public let skippedRows: Int
    public let invalidCells: Int
    public let emptyColumns: [String]

    public var summary: String {
        var s = "Imported \(dataset.samples.count) rows and \(dataset.series.count) keyword\(dataset.series.count == 1 ? "" : "s")."
        if dataset.approximatedCount > 0 { s += " “<1” is shown as 0.5." }
        if skippedRows > 0 { s += " Skipped \(skippedRows) unreadable row\(skippedRows == 1 ? "" : "s")." }
        if invalidCells > 0 { s += " \(invalidCells) unreadable value\(invalidCells == 1 ? "" : "s") left blank." }
        if !emptyColumns.isEmpty { s += " No values for \(emptyColumns.joined(separator: ", "))." }
        return s
    }
}

public enum CSVImportError: LocalizedError, Equatable {
    case unreadable, tooLarge, relatedQueries, regions, noTimeColumn, noRows, noSeries
    public var errorDescription: String? {
        switch self {
        case .unreadable: "This file isn’t readable text."
        case .tooLarge: "This file is larger than 10 MB."
        case .relatedQueries: "This is a Top/Rising queries file. It has no dates, so it can’t be charted. Export “Interest over time” instead."
        case .regions: "This is an interest-by-region file. It has no dates, so it can’t be charted. Export “Interest over time” instead."
        case .noTimeColumn: "No date column found. The header needs a Date, Day, Week, Month, Year or Time column."
        case .noRows: "The file has a header but no rows with a readable date."
        case .noSeries: "The file has dates but no keyword columns with values."
        }
    }
}

public enum CSVImporter {
    static let timeHeaders: Set<String> = ["date", "day", "week", "month", "year", "time", "timestamp", "period", "hour", "minute"]

    public static func importData(_ data: Data, fileName: String, base: TrendsQuery = TrendsQuery()) throws -> CSVImportResult {
        guard data.count <= 10_000_000 else { throw CSVImportError.tooLarge }
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { text = String(data: data, encoding: .utf16) }
        else { text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) }
        guard let text, !text.contains("\0") else { throw CSVImportError.unreadable }
        return try importText(text, fileName: fileName, base: base)
    }

    public static func importText(_ text: String, fileName: String, base: TrendsQuery = TrendsQuery()) throws -> CSVImportResult {
        let rows = CSVTable.parse(text).map { $0.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
        guard let h = rows.firstIndex(where: { $0.count > 1 && timeHeaders.contains($0[0].lowercased()) }) else {
            let firsts = Set(rows.prefix(30).compactMap { $0.first?.lowercased() })
            if !firsts.isDisjoint(with: ["top", "rising", "top queries", "rising queries", "query", "queries", "related queries"]) { throw CSVImportError.relatedQueries }
            if !firsts.isDisjoint(with: ["region", "country", "city", "subregion", "metro"]) { throw CSVImportError.regions }
            throw CSVImportError.noTimeColumn
        }

        // Columns: strip ": (United States)", keep a unique identity per column.
        var columns: [(index: Int, info: SeriesInfo)] = [], ids = Set<String>(), places = Set<String>()
        for i in 1..<rows[h].count {
            var name = rows[h][i]
            if let r = name.range(of: #":\s*\([^()]*\)\s*$"#, options: .regularExpression) {
                places.insert(name[r].trimmingCharacters(in: CharacterSet(charactersIn: ": ()")))
                name = String(name[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            guard !name.isEmpty, name.lowercased() != "ispartial" else { continue }
            var id = name, n = 2
            while !ids.insert(id).inserted { id = "\(name)#\(n)"; n += 1 }
            columns.append((i, SeriesInfo(id: id, keyword: name)))
        }
        guard !columns.isEmpty else { throw CSVImportError.noSeries }

        var samples: [Sample] = [], times = Set<Date>()
        var skipped = 0, invalid = 0, approximated: [String: Int] = [:], filled = Set<String>()
        for row in rows[(h + 1)...] {
            if row.allSatisfy(\.isEmpty) { continue }
            guard let time = parseDate(row[0]), times.insert(time).inserted else { skipped += 1; continue }
            var values: [String: Double] = [:]
            for c in columns where c.index < row.count {
                switch parseCell(row[c.index]) {
                case .value(let v): values[c.info.id] = v; filled.insert(c.info.id)
                case .belowOne: values[c.info.id] = 0.5; filled.insert(c.info.id); approximated[c.info.id, default: 0] += 1
                case .missing: break
                case .invalid: invalid += 1
                }
            }
            samples.append(Sample(time: time, label: row[0], values: values))
        }
        guard !samples.isEmpty else { throw CSVImportError.noRows }
        let series = columns.map(\.info).filter { filled.contains($0.id) }
        guard !series.isEmpty else { throw CSVImportError.noSeries }

        var query = base
        query.keywords = KeywordParser.merge([], adding: series.map(\.keyword))
        query.anchorKeyword = nil
        if places.count == 1, let place = places.first, let match = Location.all.first(where: { $0.title == place }) { query.geo = match.code }
        let dataset = TrendsDataset(
            query: query, series: series, samples: samples,
            scale: ScaleInfo(mode: .assumed), source: .csv(fileName: fileName),
            approximatedCount: approximated.values.reduce(0, +))
        return CSVImportResult(dataset: dataset, skippedRows: skipped, invalidCells: invalid,
                               emptyColumns: columns.map(\.info).filter { !filled.contains($0.id) }.map(\.keyword))
    }

    enum Cell: Equatable { case value(Double), belowOne, missing, invalid }

    static func parseCell(_ s: String) -> Cell {
        if ["", "-", "–", "—", "n/a", "null"].contains(s.lowercased()) { return .missing }
        if s.replacingOccurrences(of: " ", with: "") == "<1" { return .belowOne }
        guard let v = Double(s), v.isFinite, v >= 0 else { return .invalid }
        return .value(v)
    }

    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// Yearly, monthly, daily, week-range, hourly and ISO timestamps. Times without a zone are read as written.
    static func parseDate(_ raw: String) -> Date? {
        let pattern = #"^(\d{4})(?:-(\d{1,2}))?(?:-(\d{1,2}))?(?:[T ](\d{1,2})(?::(\d{2}))?(?::(\d{2})(?:\.\d+)?)?)?\s*(Z|[+-]\d{2}:?\d{2})?$"#
        // Week exports may write "2025-01-05 - 2025-01-11": use the start.
        let s = raw.range(of: #"^\d{4}-\d{2}-\d{2}(?=\s+[-–]\s+\d{4})"#, options: .regularExpression).map { String(raw[$0]) } ?? raw
        if let m = groups(s, pattern), let year = m[0].flatMap(Int.init), (1900...2200).contains(year) {
            let n = m.map { $0.flatMap(Int.init) }
            let c = DateComponents(year: year, month: n[1] ?? 1, day: n[2] ?? 1, hour: n[3] ?? 0, minute: n[4] ?? 0, second: n[5] ?? 0)
            return date(c)?.addingTimeInterval(-offset(m[6]))
        }
        if let m = groups(s, #"^(\d{1,2})/(\d{1,2})/(\d{4})$"#) {
            let n = m.compactMap { $0.flatMap(Int.init) }
            return date(DateComponents(year: n[2], month: n[0], day: n[1]))
        }
        if let v = Double(s), (1e8...1e10).contains(v) { return Date(timeIntervalSince1970: v) }
        for format in ["MMM d, yyyy", "MMMM d, yyyy", "MMM yyyy", "MMMM yyyy"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = utc.timeZone; f.dateFormat = format; f.isLenient = false
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// Rejects impossible dates such as month 13, which Calendar would silently roll over.
    static func date(_ c: DateComponents) -> Date? {
        guard let d = utc.date(from: c) else { return nil }
        let back = utc.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return back.year == c.year && back.month == c.month && back.day == c.day && back.hour == (c.hour ?? 0) && back.minute == (c.minute ?? 0) ? d : nil
    }

    static func offset(_ zone: String?) -> TimeInterval {
        guard let zone, zone != "Z" else { return 0 }
        let digits = zone.filter(\.isNumber)
        let seconds = (Double(digits.prefix(2)) ?? 0) * 3600 + (Double(digits.suffix(2)) ?? 0) * 60
        return zone.hasPrefix("-") ? -seconds : seconds
    }

    static func groups(_ s: String, _ pattern: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }
}

public enum CSVExporter {
    /// Date plus every series of the dataset, hidden or not, read by internal ID.
    public static func export(_ d: TrendsDataset) -> String {
        let labels = d.labels
        let iso = DateFormatter()
        iso.locale = Locale(identifier: "en_US_POSIX"); iso.timeZone = TimeZone(identifier: "UTC")
        iso.dateFormat = d.isIntraday ? "yyyy-MM-dd'T'HH:mm:ss'Z'" : "yyyy-MM-dd"
        var lines = [(["Date"] + d.series.map { labels[$0.id] ?? $0.keyword }).map(CSVTable.escape).joined(separator: ",")]
        for s in d.samples {
            // Imported date text is known to be readable again; provider text ("Jan 5 – 11") isn't.
            var date = iso.string(from: s.time)
            if case .csv = d.source { date = s.label }
            lines.append(([date] + d.series.map { number(s.values[$0.id]) }).map(CSVTable.escape).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    static func number(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "" }
        return v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v)
    }
}
