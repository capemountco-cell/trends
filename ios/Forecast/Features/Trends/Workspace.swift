import Foundation
import Observation
import ForecastCore

/// The query being edited and the chart on screen. They are separate: editing keywords never alters a loaded chart.
@MainActor @Observable final class Workspace {
    var query = TrendsQuery() { didSet { persist() } }
    var includeRelated = true { didSet { persist() } }
    private(set) var dataset: TrendsDataset?
    var chart = ChartState(series: []) { didSet { persist() } }
    private(set) var annotations: [Annotation] = []
    private(set) var related: [String: RelatedQueries] = [:]
    private(set) var relatedProblem: String?
    var selectedTime: Date?
    var selectedNote: UUID?

    private(set) var isLoading = false
    /// The chart on screen is from before a request that failed.
    private(set) var isPrevious = false
    var failure: APIFailure?
    var warning: String?
    var message: String?
    var paymentRequired = false

    /// The saved dashboard this chart came from or was saved to.
    private(set) var dashboardID: UUID?
    private(set) var hasUnsavedNotes = false

    @ObservationIgnored private let session: Session
    @ObservationIgnored private let store: DashboardStore
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var restored = false

    init(session: Session, store: DashboardStore) { self.session = session; self.store = store }

    // MARK: Keywords

    /// Adds what was typed or pasted. Returns text to leave in the field, or nil when it was all used.
    func add(_ text: String) -> String? {
        switch KeywordParser.parse(text) {
        case .keywords(let words):
            guard !words.isEmpty else { return nil }
            if let long = words.first(where: { $0.count > TrendsQuery.maxKeywordLength }) {
                message = "“\(long.prefix(24))…” is too long. Keywords can have up to 100 characters."; return text
            }
            let merged = KeywordParser.merge(query.keywords, adding: words)
            guard merged.count <= TrendsQuery.maxKeywords else {
                message = "Compare up to \(TrendsQuery.maxKeywords) keywords at once."; return text
            }
            if merged.count == query.keywords.count { message = "Already added." }
            query.keywords = merged
        case .trends(let q):
            var q = q; q.anchorKeyword = query.anchorKeyword
            query = q; message = "Loaded settings from the Google Trends link."
        case .unsupportedURL:
            message = "That isn’t a Google Trends explore link."; return text
        }
        return nil
    }
    func remove(_ keyword: String) { query.keywords.removeAll { $0 == keyword } }

    // MARK: Fetch

    func fetch(override: Bool = false) {
        guard !isLoading, !query.keywords.isEmpty else { return }
        let q = query, wantRelated = includeRelated
        isLoading = true; failure = nil; warning = nil; message = nil
        request = Task { [weak self] in
            guard let self else { return }
            defer { self.isLoading = false; self.request = nil }
            do {
                let r: FetchResponse = try await self.session.api.call("fetch_trends", ["query": try jsonObject(q), "related": wantRelated, "override": override], timeout: 120)
                try Task.checkCancellation()
                self.show(try r.dataset(for: q), related: r.relatedQueries ?? [:])
                self.warning = Self.summary(r.failedKeywords ?? [])
                if let lost = r.relatedFailed, !lost.isEmpty { self.relatedProblem = "Top & Rising couldn’t be loaded for \(lost.formatted()). The chart isn’t affected." }
            } catch is CancellationError {
                self.isPrevious = self.dataset != nil && self.isPrevious
            } catch {
                let f = error as? APIFailure ?? APIFailure(code: "unknown", message: error.localizedDescription)
                if f.code == "payment_required" { self.paymentRequired = true } else { self.failure = f; self.isPrevious = self.dataset != nil }
            }
            await self.session.refresh()
        }
    }
    func cancel() { request?.cancel() }

    static func summary(_ failed: [FailedKeyword]) -> String? {
        guard !failed.isEmpty else { return nil }
        let empty = failed.filter { $0.reason == "no_results" }.map(\.keyword), other = failed.filter { $0.reason != "no_results" }.map(\.keyword)
        var parts: [String] = []
        if !empty.isEmpty { parts.append("No data for \(empty.formatted()).") }
        if !other.isEmpty { parts.append("Couldn’t load \(other.formatted()).") }
        return parts.joined(separator: " ") + " The other keywords are shown."
    }

    /// Every way in (fetch, import, dashboard, shared link) ends here, so each starts with one visible series.
    private func show(_ d: TrendsDataset, related: [String: RelatedQueries] = [:], styles: [String: SeriesStyle] = [:], notes: [Annotation] = [], dashboard: UUID? = nil) {
        dataset = d
        chart = ChartState(series: d.series, styles: styles)
        annotations = notes; self.related = related; relatedProblem = nil
        selectedTime = nil; selectedNote = nil
        isPrevious = false; failure = nil; warning = nil
        dashboardID = dashboard; hasUnsavedNotes = false
        persist()
    }

    // MARK: Import, dashboards and links

    func importCSV(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { try importCSV(Data(contentsOf: url), name: url.lastPathComponent) } catch {
            failure = APIFailure(code: "import", message: error.localizedDescription)
        }
    }
    func importCSV(_ data: Data, name: String) throws {
        let r = try CSVImporter.importData(data, fileName: name, base: query)
        cancel()
        show(r.dataset)
        query = r.dataset.query
        message = r.summary
    }

    func open(_ d: SavedDashboard) {
        cancel()
        show(d.dataset, styles: d.styles, notes: d.annotations, dashboard: d.id)
        query = d.dataset.query
    }
    func makeDashboard(id: UUID, name: String, createdAt: Date?, accountID: String?) -> SavedDashboard? {
        dataset.map { SavedDashboard(id: id, name: name, createdAt: createdAt ?? Date(), dataset: $0, styles: chart.styles, annotations: annotations, accountID: accountID) }
    }
    func didSave(_ id: UUID) { dashboardID = id; hasUnsavedNotes = false; persist() }
    func didDelete(_ id: UUID) { if dashboardID == id { dashboardID = nil; persist() } }

    private struct Shared: Decodable { let query: TrendsQuery; let snapshot: FetchResponse? }
    func open(_ reference: ShareReference) async {
        switch reference {
        case .invalid: failure = APIFailure(code: "share", message: "This link isn’t valid.")
        case .legacy(let q): query = q; message = "Opened a shared chart setup. Tap Fetch Trends to load it."
        case .short(let id):
            do {
                let s: Shared = try await session.api.call("share_get", ["id": id])
                cancel()
                query = s.query
                if let d = try? s.snapshot?.dataset(for: s.query) { show(d) } else { message = "Opened a shared chart setup. Tap Fetch Trends to load it." }
            } catch { failure = error as? APIFailure ?? APIFailure(code: "share", message: "This link couldn’t be opened.") }
        }
    }

    // MARK: Notes

    var visibleNotes: [Annotation] { annotations.filter { chart.isVisible($0.seriesID) } }

    func saveNote(id: UUID?, seriesID: String, time: Date, text: String) {
        guard let dataset else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let id, let i = annotations.firstIndex(where: { $0.id == id }) {
            annotations[i].text = text; selectedNote = id
        } else {
            guard let s = dataset.samples.first(where: { $0.time == time }), let v = s.values[seriesID] else { return }
            let n = Annotation(datasetID: dataset.id, seriesID: seriesID, time: s.time, dateLabel: s.label, value: v, text: text)
            annotations.append(n); selectedNote = n.id
        }
        hasUnsavedNotes = true; persist()
    }
    func deleteNote(_ id: UUID) {
        annotations.removeAll { $0.id == id }
        if selectedNote == id { selectedNote = nil }
        hasUnsavedNotes = true; persist()
    }

    /// Moves the crosshair to the next sample in either direction.
    func step(_ by: Int) {
        guard let s = dataset?.samples, !s.isEmpty else { return }
        let i = selectedTime.flatMap { t in s.firstIndex { $0.time == t } } ?? (by > 0 ? -1 : s.count)
        selectedTime = s[min(max(i + by, 0), s.count - 1)].time
    }

    func toggleTrend() {
        guard let dataset else { return }
        switch chart.toggleTrend(dataset) {
        case .on(let n): message = n == 1 ? "Showing the leading keyword." : "Showing the top \(n) by average interest."
        case .off: message = nil
        case .notComparable: message = "These keywords use different scales, so a top five wouldn’t be fair."
        case .noData: message = "There’s no measured interest to rank."
        }
    }

    // MARK: Relaunch

    func restore() async {
        if !restored, let s = await store.loadWorkspace() {
            query = s.query; includeRelated = s.includeRelated
            if let d = s.dataset {
                show(d, related: s.related, styles: s.styles, notes: s.annotations, dashboard: s.dashboardID)
                chart.barWidth = s.barWidth
                hasUnsavedNotes = s.hasUnsavedNotes
            }
        }
        restored = true
    }
    private func persist() {
        guard restored else { return }
        writing?.cancel()
        writing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.writeNow()
        }
    }
    func writeNow() async {
        guard restored else { return }
        let s = WorkspaceSnapshot(query: query, includeRelated: includeRelated, dataset: dataset, styles: chart.styles, barWidth: chart.barWidth,
                                  annotations: annotations, related: related, dashboardID: dashboardID, hasUnsavedNotes: hasUnsavedNotes)
        do { try await store.saveWorkspace(s) } catch { message = "This chart couldn’t be kept for next time: \(error.localizedDescription)" }
    }
}
