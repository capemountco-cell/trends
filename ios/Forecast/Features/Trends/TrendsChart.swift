import SwiftUI
import UIKit
import Charts
import ForecastCore

/// The plot alone. The same view draws the screen and the exported image.
struct TrendsChart: View {
    let dataset: TrendsDataset
    let state: ChartState
    var notes: [Annotation] = []
    var selectedTime: Date?
    var selectedNote: UUID?
    var height: CGFloat = 280
    var maxTicks = 5
    var onSelect: ((Date) -> Void)?
    var onSelectNote: ((UUID) -> Void)?
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }
    private func color(_ id: String) -> Color { Theme.seriesColor(state.style(id).color, dark: dark) }
    private func isMuted(_ id: String) -> Bool { state.isTrendActive && !state.leaders.contains(id) }

    /// Tall bars go behind short ones, lines on top of bars, highlighted leaders on top of the rest.
    private var bars: [String] {
        state.visible.filter { state.style($0).kind == .bar }.sorted { (dataset.mean($0) ?? 0) > (dataset.mean($1) ?? 0) }
    }
    private var lines: [String] {
        let l = state.visible.filter { state.style($0).kind == .line }
        return l.filter(isMuted) + l.filter { !isMuted($0) }
    }

    private struct Run: Identifiable { let id: String; let series: String; let samples: [Sample] }
    private var runs: [Run] {
        lines.flatMap { s in dataset.segments(s).enumerated().map { Run(id: "\(s)#\($0.offset)", series: s, samples: $0.element) } }
    }

    static func interval(_ d: TrendsDataset) -> TimeInterval {
        let gaps = zip(d.samples, d.samples.dropFirst()).map { $1.time.timeIntervalSince($0.time) }.filter { $0 > 0 }.sorted()
        return gaps.isEmpty ? 86400 : gaps[gaps.count / 2]
    }
    /// Half a slot of room at each end, so the first and last bars are drawn whole.
    private var xDomain: ClosedRange<Date> {
        guard let d = dataset.domain else { return Date(timeIntervalSince1970: 0)...Date() }
        let pad = bars.isEmpty && d.lowerBound < d.upperBound ? 0 : Self.interval(dataset) / 2
        return d.lowerBound.addingTimeInterval(-pad)...d.upperBound.addingTimeInterval(pad)
    }
    static func top(_ dataset: TrendsDataset, _ visible: [String]) -> Double {
        let peak = dataset.samples.reduce(0.0) { m, s in visible.reduce(m) { max($0, s.values[$1] ?? 0) } }
        return [5, 10, 20, 30, 40, 50, 60, 80, 100].first { $0 >= peak } ?? (peak / 100).rounded(.up) * 100
    }
    private func barWidth(_ width: CGFloat) -> CGFloat {
        let span = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound)
        let slots = max(1, span / Self.interval(dataset))
        return min(48, max(1.5, (width - 44) / slots * state.barWidth))
    }

    var body: some View {
        GeometryReader { geo in chart(geo.size.width) }.frame(height: height)
    }

    private func chart(_ width: CGFloat) -> some View {
        let ticks = dataset.domain.map { AxisPlanner.ticks(for: $0, timeZone: dataset.displayTimeZone, maxTicks: maxTicks) } ?? []
        let names = Dictionary(ticks.map { ($0.date, $0.label) }, uniquingKeysWith: { a, _ in a })
        return Chart {
            ForEach(bars, id: \.self) { id in barMarks(id, barWidth(width)) }
            ForEach(runs) { run in lineMarks(run) }
            ForEach(notes) { note in noteMark(note) }
            if let t = selectedTime { selectionMarks(t) }
        }
        .chartXScale(domain: xDomain, range: .plotDimension(startPadding: 6, endPadding: 12))
        .chartYScale(domain: 0...Self.top(dataset, state.visible))
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: ticks.map(\.date)) { value in
                AxisGridLine().foregroundStyle(Theme.seriesColor("gray", dark: dark).opacity(0.18))
                AxisValueLabel(collisionResolution: .greedy(minimumSpacing: 6)) {
                    if let d = value.as(Date.self), let text = names[d] { Text(text).font(.caption).foregroundStyle(axisInk) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                AxisGridLine().foregroundStyle(Theme.seriesColor("gray", dark: dark).opacity(0.25))
                AxisValueLabel { if let v = value.as(Double.self) { Text(v.formatted()).font(.caption).foregroundStyle(axisInk) } }
            }
        }
        .chartOverlay { proxy in
            if onSelect != nil {
                GeometryReader { geo in
                    ChartTouch(tap: { tap($0, proxy, geo) }, scrub: { select($0, proxy, geo) }).accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel("Trends chart")
    }

    private var axisInk: Color { Theme.rgb(dark ? 0xA6A6A6 : 0x5C5C5C) }

    @ChartContentBuilder private func barMarks(_ id: String, _ width: CGFloat) -> some ChartContent {
        let fill = color(id).opacity(isMuted(id) ? 0.3 : 0.8)
        ForEach(dataset.samples.filter { $0.values[id] != nil }, id: \.time) { s in
            BarMark(x: .value("Date", s.time), y: .value("Interest", s.values[id] ?? 0), width: .fixed(width), stacking: .unstacked)
                .foregroundStyle(fill).cornerRadius(min(3, width / 3))
        }
    }

    @ChartContentBuilder private func lineMarks(_ run: Run) -> some ChartContent {
        let stroke = color(run.series).opacity(isMuted(run.series) ? 0.4 : 1)
        if run.samples.count == 1, let s = run.samples.first {
            PointMark(x: .value("Date", s.time), y: .value("Interest", s.values[run.series] ?? 0)).foregroundStyle(stroke).symbolSize(36)
        } else {
            ForEach(run.samples, id: \.time) { s in
                LineMark(x: .value("Date", s.time), y: .value("Interest", s.values[run.series] ?? 0), series: .value("Keyword", run.id))
                    .foregroundStyle(stroke)
                    .lineStyle(StrokeStyle(lineWidth: isMuted(run.series) ? 1.5 : 2, lineCap: .round, lineJoin: .round))
            }
        }
    }

    @ChartContentBuilder private func noteMark(_ n: Annotation) -> some ChartContent {
        PointMark(x: .value("Date", n.time), y: .value("Interest", n.value))
            .symbol {
                ZStack {
                    Circle().fill(color(n.seriesID)).frame(width: 14, height: 14)
                    Circle().strokeBorder(dark ? Color.black : .white, lineWidth: 2).frame(width: 16, height: 16)
                    if n.id == selectedNote { Circle().strokeBorder(axisInk, lineWidth: 2).frame(width: 22, height: 22) }
                }
            }
    }

    @ChartContentBuilder private func selectionMarks(_ t: Date) -> some ChartContent {
        RuleMark(x: .value("Date", t)).foregroundStyle(axisInk).lineStyle(StrokeStyle(lineWidth: 1))
        ForEach(state.visible.filter { value($0, t) != nil }, id: \.self) { id in
            PointMark(x: .value("Date", t), y: .value("Interest", value(id, t) ?? 0)).foregroundStyle(color(id)).symbolSize(64)
        }
    }
    private func value(_ id: String, _ t: Date) -> Double? { dataset.samples.first { $0.time == t }?.values[id] }

    private func select(_ p: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy) {
        guard let frame = proxy.plotFrame, let date: Date = proxy.value(atX: p.x - geo[frame].minX),
              let s = dataset.nearestSample(to: date), s.time != selectedTime else { return }
        onSelect?(s.time)
    }
    private func tap(_ p: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy) {
        guard let frame = proxy.plotFrame else { return }
        let origin = geo[frame].origin
        let hit = notes.compactMap { n -> (UUID, CGFloat)? in
            guard let q = proxy.position(for: (x: n.time, y: n.value)) else { return nil }
            return (n.id, hypot(q.x + origin.x - p.x, q.y + origin.y - p.y))
        }.min { $0.1 < $1.1 }
        if let hit, hit.1 < 24 { onSelectNote?(hit.0) } else { select(p, proxy, geo) }
    }
}

/// Taps and sideways drags over the plot. A vertical swipe is refused at once, so the page still scrolls
/// when the finger starts on the chart; a SwiftUI drag gesture would hold on to it.
private struct ChartTouch: UIViewRepresentable {
    let tap: (CGPoint) -> Void
    let scrub: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let v = UIView(); v.backgroundColor = .clear; v.isAccessibilityElement = false
        v.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned))
        pan.maximumNumberOfTouches = 1; pan.delegate = context.coordinator
        v.addGestureRecognizer(pan)
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.owner = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var owner: ChartTouch
        init(_ owner: ChartTouch) { self.owner = owner }
        @objc func tapped(_ g: UITapGestureRecognizer) { owner.tap(g.location(in: g.view)) }
        @objc func panned(_ g: UIPanGestureRecognizer) {
            if g.state == .began || g.state == .changed { owner.scrub(g.location(in: g.view)) }
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
