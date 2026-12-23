import Foundation

public struct SeriesInfo: Codable, Hashable, Identifiable, Sendable {
    /// Stable internal identity. Never shown, never cleaned.
    public let id: String
    /// The keyword as queried or as named in the file.
    public let keyword: String
    public init(id: String, keyword: String) { self.id = id; self.keyword = keyword }
}

public struct Sample: Codable, Hashable, Sendable {
    public let time: Date
    /// The source's own date text, kept for tooltips and export.
    public let label: String
    /// Series ID to value. An absent key is a missing observation; zero is a measured zero.
    public let values: [String: Double]
    /// The provider marked this period as still being collected.
    public let isPartial: Bool
    public init(time: Date, label: String, values: [String: Double], isPartial: Bool = false) {
        self.time = time; self.label = label; self.values = values; self.isPartial = isPartial
    }
}

/// How the series' 0–100 indices relate to each other.
public struct ScaleInfo: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, Sendable {
        /// All series came from one request with one shared scale.
        case shared
        /// Several requests, rescaled through a keyword they have in common.
        case calibrated
        /// Columns of one imported file; assumed to be one comparison.
        case assumed
        /// Some series could not be put on a common scale.
        case separate
    }
    public var mode: Mode
    /// Series ID to scale group. Series in one group can be compared.
    public var groups: [String: Int]
    public var bridge: String?
    public init(mode: Mode, groups: [String: Int] = [:], bridge: String? = nil) {
        self.mode = mode; self.groups = groups; self.bridge = bridge
    }

    public func comparable(_ ids: [String]) -> Bool {
        mode != .separate || Set(ids.map { groups[$0] ?? -1 }).count <= 1
    }

    public var explanation: String {
        switch mode {
        case .shared: "All keywords share one 0–100 scale."
        case .calibrated: "Fetched in groups and rescaled through “\(bridge ?? "a shared keyword")”, so small values are less precise."
        case .assumed: "Columns from one file are treated as one 0–100 comparison."
        case .separate: "Some keywords couldn’t be put on a common scale. Compare their shapes, not their heights."
        }
    }
}

public struct TrendsDataset: Codable, Hashable, Identifiable, Sendable {
    public enum Source: Codable, Hashable, Sendable {
        case provider
        case csv(fileName: String)
    }
    public let id: UUID
    public var query: TrendsQuery
    public var series: [SeriesInfo]
    public var samples: [Sample]
    public var scale: ScaleInfo
    public var source: Source
    public var fetchedAt: Date
    /// How many "<1" cells were stored as 0.5.
    public var approximatedCount: Int

    public init(id: UUID = UUID(), query: TrendsQuery, series: [SeriesInfo], samples: [Sample], scale: ScaleInfo,
                source: Source, fetchedAt: Date = Date(), approximatedCount: Int = 0) {
        self.id = id; self.query = query; self.series = series
        self.samples = samples.sorted { $0.time < $1.time }
        self.scale = scale; self.source = source; self.fetchedAt = fetchedAt; self.approximatedCount = approximatedCount
    }

    public var labels: [String: String] { LabelCleaner.labels(for: series) }

    public var domain: ClosedRange<Date>? {
        guard let a = samples.first?.time, let b = samples.last?.time else { return nil }
        return a...b
    }

    public var spanDays: Double { domain.map { $0.upperBound.timeIntervalSince($0.lowerBound) / 86400 } ?? 0 }

    /// True when samples are closer together than a day.
    public var isIntraday: Bool {
        guard samples.count > 1 else { return false }
        return zip(samples, samples.dropFirst()).contains { $1.time.timeIntervalSince($0.time) < 82_000 && $1.time != $0.time }
    }

    /// Imported times carry no zone and are shown as written. Provider times are real instants.
    public var displayTimeZone: TimeZone {
        if case .provider = source, isIntraday { return .current }
        return TimeZone(identifier: "UTC")!
    }

    public func nearestSample(to date: Date) -> Sample? {
        samples.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
    }

    public func mean(_ id: String) -> Double? {
        let v = samples.compactMap { $0.isPartial ? nil : $0.values[id] }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// Runs of consecutive observations, so a line never bridges a missing one.
    public func segments(_ id: String) -> [[Sample]] {
        var out: [[Sample]] = [], run: [Sample] = []
        for s in samples {
            if s.values[id] != nil { run.append(s) } else if !run.isEmpty { out.append(run); run = [] }
        }
        if !run.isEmpty { out.append(run) }
        return out
    }
}

public struct Annotation: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let datasetID: UUID
    public let seriesID: String
    public let time: Date
    public let dateLabel: String
    public let value: Double
    public var text: String
    public let createdAt: Date
    public init(id: UUID = UUID(), datasetID: UUID, seriesID: String, time: Date, dateLabel: String, value: Double, text: String, createdAt: Date = Date()) {
        self.id = id; self.datasetID = datasetID; self.seriesID = seriesID; self.time = time
        self.dateLabel = dateLabel; self.value = value; self.text = text; self.createdAt = createdAt
    }
}

public struct AxisTick: Hashable, Sendable {
    public let date: Date
    public let label: String
}

public enum AxisPlanner {
    /// Ticks at real calendar boundaries: years, quarters, days or clock times depending on the span.
    public static func ticks(for domain: ClosedRange<Date>, timeZone: TimeZone, maxTicks: Int = 5) -> [AxisTick] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.locale = Locale(identifier: "en_US_POSIX")
        let days = domain.upperBound.timeIntervalSince(domain.lowerBound) / 86400
        guard days > 0 else { return [AxisTick(date: domain.lowerBound, label: format(domain.lowerBound, "MMM d, yyyy", cal))] }

        if days > 900 {
            let y0 = cal.component(.year, from: domain.lowerBound), y1 = cal.component(.year, from: domain.upperBound)
            let step = nice((y1 - y0) / maxTicks + 1, [1, 2, 5, 10, 20])
            let years = stride(from: (y0 / step) * step, through: y1, by: step)
            return years.compactMap { y in
                cal.date(from: DateComponents(year: y, month: 1, day: 1)).flatMap { domain.contains($0) ? AxisTick(date: $0, label: String(y)) : nil }
            }
        }
        if days > 270 {
            let y0 = cal.component(.year, from: domain.lowerBound), y1 = cal.component(.year, from: domain.upperBound)
            var quarters: [AxisTick] = []
            for y in y0...y1 { for q in 0..<4 {
                if let d = cal.date(from: DateComponents(year: y, month: q * 3 + 1, day: 1)), domain.contains(d) {
                    quarters.append(AxisTick(date: d, label: "Q\(q + 1) ’\(String(format: "%02d", y % 100))"))
                }
            } }
            return thin(quarters, maxTicks)
        }
        if days > 2 {
            let step = max(1, Int((days / Double(maxTicks)).rounded(.up)))
            var out: [AxisTick] = [], d = cal.startOfDay(for: domain.lowerBound)
            while d <= domain.upperBound {
                if domain.contains(d) { out.append(AxisTick(date: d, label: format(d, "MMM d", cal))) }
                guard let next = cal.date(byAdding: .day, value: step, to: d) else { break }
                d = next
            }
            return out
        }
        let minutes = nice(Int(days * 1440) / maxTicks + 1, [5, 10, 15, 30, 60, 120, 180, 240, 360, 720])
        var out: [AxisTick] = [], d = cal.startOfDay(for: domain.lowerBound)
        while d <= domain.upperBound {
            if domain.contains(d) { out.append(AxisTick(date: d, label: format(d, minutes % 60 == 0 ? "h a" : "h:mm", cal))) }
            d = d.addingTimeInterval(Double(minutes) * 60)
        }
        return out
    }

    static func nice(_ n: Int, _ steps: [Int]) -> Int { steps.first { $0 >= n } ?? steps.last! }

    static func thin(_ t: [AxisTick], _ maxTicks: Int) -> [AxisTick] {
        guard t.count > maxTicks else { return t }
        let step = Int((Double(t.count) / Double(maxTicks)).rounded(.up))
        return t.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }

    static func format(_ d: Date, _ pattern: String, _ cal: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern
        return f.string(from: d)
    }
}
