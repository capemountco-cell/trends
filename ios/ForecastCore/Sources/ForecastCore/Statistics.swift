import Foundation

public struct LinearFit: Codable, Hashable, Sendable {
    public let slope, intercept, rSquared: Double

    public static func fit(_ x: [Double], _ y: [Double]) -> LinearFit? {
        let n = Double(x.count)
        guard x.count == y.count, x.count >= 2 else { return nil }
        let mx = x.reduce(0, +) / n, my = y.reduce(0, +) / n
        let sxx = x.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        let syy = y.reduce(0) { $0 + ($1 - my) * ($1 - my) }
        let sxy = zip(x, y).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        guard sxx > 0 else { return nil }
        let slope = sxy / sxx
        // A constant series has no variance to explain.
        return LinearFit(slope: slope, intercept: my - slope * mx, rSquared: syy > 1e-12 ? sxy * sxy / (sxx * syy) : 0)
    }
}

public struct SeriesStatistics: Codable, Hashable, Sendable {
    public let keyword: String
    public let sampleCount: Int
    public let missingCount: Int
    public let zeroCount: Int
    /// Observed share of all complete periods, 0...1.
    public let coverage: Double
    public let mean, minimum, maximum, standardDeviation: Double
    /// Standard deviation over mean. Absent when the mean is zero.
    public let coefficientOfVariation: Double?
    public let first, last: Double
    public let firstDate, lastDate: String
    /// Absent when the first value is zero.
    public let percentChange: Double?
    public let slopePerWeek: Double?
    public let linearRSquared: Double?
    /// Practical heuristic, not strict monotonicity. See `Analysis.monotonicTolerance`.
    public let isNearMonotonicDecline: Bool
    public let isStrictlyDecreasing: Bool
    public let exponentialDecay: Decay?

    public struct Decay: Codable, Hashable, Sendable {
        public let halfLifeDays: Double
        public let ratePerWeekPercent: Double
        public let rSquared: Double
        public let observationsUsed: Int
    }
}

public struct Comparison: Codable, Hashable, Sendable {
    public let keyword: String
    public let ratioToGroupMean: Double
    public let flag: String?
}

public struct Correlation: Codable, Hashable, Sendable {
    public let a, b: String
    public let r: Double
    public let overlap: Int
}

public struct Analysis: Codable, Hashable, Sendable {
    /// A rise no larger than this share of the series' own range counts as noise.
    public static let monotonicTolerance = 0.05
    public static let highRatio = 1.5, lowRatio = 0.5
    public static let decayMinimumRSquared = 0.8

    public let source, period, timeRange, location, searchType: String
    public let scale: String
    public let comparable: Bool
    public let anchorKeyword: String?
    public let series: [SeriesStatistics]
    /// Empty when the series don't share a scale.
    public let comparisons: [Comparison]
    public let correlations: [Correlation]
    public let notes: [String]

    public init(_ d: TrendsDataset) {
        let labels = d.labels
        let stats = d.series.compactMap { Self.statistics(d, $0.id, labels[$0.id] ?? $0.keyword) }
        series = stats
        comparable = stats.count > 1 && d.scale.comparable(d.series.map(\.id))
        let group = stats.isEmpty ? 0 : stats.map(\.mean).reduce(0, +) / Double(stats.count)
        comparisons = comparable && group > 0 ? stats.map {
            let r = $0.mean / group
            return Comparison(keyword: $0.keyword, ratioToGroupMean: r, flag: r > Self.highRatio ? "above" : r < Self.lowRatio ? "below" : nil)
        } : []
        // Correlation ignores scale but needs overlap. Bounded to keep the summary readable.
        var pairs: [Correlation] = []
        let ids = Array(d.series.prefix(8))
        for i in ids.indices { for j in ids.indices where j > i {
            if let (r, n) = Self.correlation(d, ids[i].id, ids[j].id) {
                pairs.append(Correlation(a: labels[ids[i].id]!, b: labels[ids[j].id]!, r: r, overlap: n))
            }
        } }
        correlations = Array(pairs.sorted { abs($0.r) > abs($1.r) }.prefix(6))
        switch d.source {
        case .provider: source = "Google Trends"
        case .csv: source = "Imported CSV"
        }
        period = "\(d.samples.first?.label ?? "?") to \(d.samples.last?.label ?? "?")"
        timeRange = d.query.timeRange
        location = Location.title(for: d.query.geo)
        searchType = d.query.searchType.title
        scale = d.scale.explanation
        anchorKeyword = d.query.anchorKeyword
        var n = [
            "Values are a 0–100 search-interest index, not traffic, demand, market share or revenue.",
            "Near-monotonic decline allows rises up to 5% of the series’ own range.",
            "Exponential decay is a log-linear fit on positive values over real elapsed time; zeros and missing values are left out of that fit.",
            "Above/below flags mean more than 1.5× or less than 0.5× the group mean. They are a rule of thumb, not a significance test.",
        ]
        if d.approximatedCount > 0 { n.append("\(d.approximatedCount) values reported as “<1” are stored as 0.5.") }
        if d.samples.contains(where: \.isPartial) { n.append("The latest, incomplete period is left out of the statistics.") }
        notes = n
    }

    static func statistics(_ d: TrendsDataset, _ id: String, _ name: String) -> SeriesStatistics? {
        let complete = d.samples.filter { !$0.isPartial }
        let points = complete.compactMap { s in s.values[id].map { (s, $0) } }
        guard let head = points.first, let tail = points.last else { return nil }
        let y = points.map(\.1), n = Double(y.count)
        let x = points.map { $0.0.time.timeIntervalSince(head.0.time) / 86400 }
        let mean = y.reduce(0, +) / n
        let sd = (y.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n).squareRoot()
        let lo = y.min()!, hi = y.max()!
        let fit = y.count >= 3 ? LinearFit.fit(x, y) : nil
        let steps = zip(y, y.dropFirst()).map { $1 - $0 }
        let falls = steps.filter { $0 < 0 }.count, rises = steps.filter { $0 > 0 }.count
        let tolerance = (hi - lo) * monotonicTolerance
        let near = y.count >= 4 && tail.1 < head.1 && falls > rises
            && steps.allSatisfy { $0 <= tolerance } && (head.1 - tail.1) >= 0.5 * (hi - lo)
        return SeriesStatistics(
            keyword: name, sampleCount: y.count, missingCount: complete.count - y.count, zeroCount: y.filter { $0 == 0 }.count,
            coverage: complete.isEmpty ? 0 : n / Double(complete.count),
            mean: mean, minimum: lo, maximum: hi, standardDeviation: sd,
            coefficientOfVariation: mean > 0 ? sd / mean : nil,
            first: head.1, last: tail.1, firstDate: head.0.label, lastDate: tail.0.label,
            percentChange: head.1 > 0 ? (tail.1 - head.1) / head.1 * 100 : nil,
            slopePerWeek: fit.map { $0.slope * 7 }, linearRSquared: fit?.rSquared,
            isNearMonotonicDecline: near,
            isStrictlyDecreasing: steps.count >= 2 && steps.allSatisfy { $0 < 0 },
            exponentialDecay: decay(x, y))
    }

    /// A decay candidate needs a good log-linear fit that also beats a straight line on the original scale.
    static func decay(_ x: [Double], _ y: [Double]) -> SeriesStatistics.Decay? {
        let pos = zip(x, y).filter { $0.1 > 0 }
        guard pos.count >= 8, Double(pos.count) >= 0.8 * Double(y.count) else { return nil }
        let px = pos.map(\.0), py = pos.map(\.1)
        guard let log = LinearFit.fit(px, py.map { Foundation.log($0) }), let line = LinearFit.fit(px, py),
              log.slope < 0, log.rSquared >= decayMinimumRSquared else { return nil }
        let expError = zip(px, py).reduce(0) { $0 + pow($1.1 - exp(log.intercept + log.slope * $1.0), 2) }
        let lineError = zip(px, py).reduce(0) { $0 + pow($1.1 - (line.intercept + line.slope * $1.0), 2) }
        guard expError < lineError else { return nil }
        return .init(halfLifeDays: Foundation.log(2) / -log.slope, ratePerWeekPercent: (1 - exp(log.slope * 7)) * 100,
                     rSquared: log.rSquared, observationsUsed: pos.count)
    }

    static func correlation(_ d: TrendsDataset, _ a: String, _ b: String) -> (Double, Int)? {
        let pairs = d.samples.compactMap { s -> (Double, Double)? in
            guard !s.isPartial, let x = s.values[a], let y = s.values[b] else { return nil }
            return (x, y)
        }
        guard pairs.count >= 10, let f = LinearFit.fit(pairs.map(\.0), pairs.map(\.1)), f.rSquared > 0 else { return nil }
        return (f.slope < 0 ? -f.rSquared.squareRoot() : f.rSquared.squareRoot(), pairs.count)
    }
}
