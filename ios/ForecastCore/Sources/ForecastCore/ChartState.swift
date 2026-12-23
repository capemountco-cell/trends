import Foundation

public enum ChartKind: String, Codable, CaseIterable, Sendable { case line, bar }

/// A palette slot name ("green") or a custom "#RRGGBB".
public struct SeriesStyle: Codable, Hashable, Sendable {
    public var color: String
    public var kind: ChartKind
    public init(color: String, kind: ChartKind = .line) { self.color = color; self.kind = kind }

    public static let leaderColors = ["green", "purple", "orange", "blue", "pink"]
    /// Checked in this order for colorblind separation. Later series stay neutral until someone picks a color.
    public static let palette = leaderColors + ["amber", "ink"]
    public static let neutral = "gray"
}

/// Which series are visible and how they look. Pure value type so every rule is testable.
public struct ChartState: Codable, Hashable, Sendable {
    public private(set) var order: [String]
    public private(set) var hidden: Set<String>
    public var styles: [String: SeriesStyle]
    /// Bar width relative to one sample's slot.
    public var barWidth: Double = 0.8
    private var trend: Trend?

    struct Trend: Codable, Hashable, Sendable {
        var leaders: [String]
        var previousHidden: Set<String>
    }

    /// Every new dataset starts with only its first series visible.
    public init(series: [SeriesInfo], styles saved: [String: SeriesStyle] = [:]) {
        order = series.map(\.id)
        hidden = Set(order.dropFirst())
        styles = [:]
        for (i, id) in order.enumerated() {
            styles[id] = saved[id] ?? SeriesStyle(color: i < SeriesStyle.palette.count ? SeriesStyle.palette[i] : SeriesStyle.neutral)
        }
    }

    public mutating func resetStyles() {
        for (i, id) in order.enumerated() {
            styles[id] = SeriesStyle(color: i < SeriesStyle.palette.count ? SeriesStyle.palette[i] : SeriesStyle.neutral)
        }
        barWidth = 0.8
    }

    public var visible: [String] { order.filter { !hidden.contains($0) } }
    public func isVisible(_ id: String) -> Bool { !hidden.contains(id) }
    public var anyVisible: Bool { hidden.count < order.count }
    public var isTrendActive: Bool { trend != nil }
    public var leaders: [String] { trend?.leaders ?? [] }

    public mutating func toggle(_ id: String) {
        guard order.contains(id) else { return }
        if hidden.remove(id) == nil { hidden.insert(id) }
    }

    /// Hides everything if anything is visible. Shows everything only when all are hidden.
    public mutating func toggleAll() { hidden = anyVisible ? Set(order) : [] }

    public enum TrendResult: Equatable, Sendable { case on(count: Int), off, notComparable, noData }

    /// Highlights the five strongest series by mean interest, or puts everything back.
    public mutating func toggleTrend(_ data: TrendsDataset, count: Int = 5) -> TrendResult {
        if let t = trend { hidden = t.previousHidden; trend = nil; return .off }
        var ranked: [(id: String, mean: Double)] = []
        for id in order {
            if let m = data.mean(id), m > 0 { ranked.append((id, m)) }
        }
        guard !ranked.isEmpty else { return .noData }
        guard data.scale.comparable(ranked.map { $0.id }) else { return .notComparable }
        // Swift's sort is stable, so ties keep the dataset's own order.
        ranked.sort { $0.mean > $1.mean }
        let leaders = ranked.prefix(count).map { $0.id }
        trend = Trend(leaders: leaders, previousHidden: hidden)
        hidden.subtract(leaders)
        return .on(count: leaders.count)
    }

    /// The style to draw with. While Trend is on, saved styles stay untouched underneath.
    public func style(_ id: String) -> SeriesStyle {
        let own = styles[id] ?? SeriesStyle(color: SeriesStyle.neutral)
        guard let t = trend else { return own }
        if let i = t.leaders.firstIndex(of: id) {
            return SeriesStyle(color: SeriesStyle.leaderColors[i % SeriesStyle.leaderColors.count], kind: own.kind)
        }
        return SeriesStyle(color: SeriesStyle.neutral, kind: own.kind)
    }
}
