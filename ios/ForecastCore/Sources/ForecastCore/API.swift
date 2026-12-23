import Foundation

public struct RelatedQuery: Codable, Hashable, Sendable {
    public let query: String
    /// Provider text, e.g. "100", "+250%" or "Breakout".
    public let value: String
    public let extractedValue: Double?
    public let link: String?
    public init(query: String, value: String, extractedValue: Double?, link: String?) {
        self.query = query; self.value = value; self.extractedValue = extractedValue; self.link = link
    }

    /// Rising rows show their real growth. "Breakout" appears only where the provider says so.
    public var risingText: String {
        if value.contains(where: \.isLetter) { return value }
        if let v = extractedValue { return "+\(Int(v).formatted())%" }
        return value
    }
}

public struct RelatedQueries: Codable, Hashable, Sendable {
    public let top: [RelatedQuery]
    public let rising: [RelatedQuery]
    public init(top: [RelatedQuery], rising: [RelatedQuery]) { self.top = top; self.rising = rising }
}

public struct FailedKeyword: Codable, Hashable, Sendable {
    public let keyword: String
    public let reason: String
}

public struct APIFailure: Codable, Error, Hashable, LocalizedError, Sendable {
    public let code: String
    public let message: String
    public init(code: String, message: String) { self.code = code; self.message = message }
    public var errorDescription: String? { message }
    /// Only the app's own guard can be bypassed; the override also lets the provider answer for itself.
    public var allowsTryAnyway: Bool { ["quota_guard", "provider_quota"].contains(code) }
}

public struct FetchResponse: Codable, Sendable {
    public struct Point: Codable, Sendable {
        public let timestamp: Double
        public let date: String
        public let partial: Bool?
        public let values: [String: Double?]
    }
    public struct Scale: Codable, Sendable {
        public let mode: ScaleInfo.Mode
        public let groups: [String: Int]
        public let bridge: String?
    }
    public let ok: Bool
    public let data: [Point]?
    public let keywords: [String]?
    public let scale: Scale?
    public let relatedQueries: [String: RelatedQueries]?
    public let relatedFailed: [String]?
    public let failedKeywords: [FailedKeyword]?
    public let approximated: Int?
    public let error: APIFailure?

    public func dataset(for query: TrendsQuery, at now: Date = Date()) throws -> TrendsDataset {
        if let error { throw error }
        let words = keywords ?? []
        let samples = (data ?? []).map { p in
            Sample(time: Date(timeIntervalSince1970: p.timestamp), label: p.date,
                   values: p.values.compactMapValues { $0 }.filter { words.contains($0.key) }, isPartial: p.partial ?? false)
        }
        guard ok, !words.isEmpty, !samples.isEmpty else {
            throw APIFailure(code: "no_data", message: "Google Trends has no data for these keywords and settings.")
        }
        return TrendsDataset(query: query, series: words.map { SeriesInfo(id: $0, keyword: $0) }, samples: samples,
                             scale: ScaleInfo(mode: scale?.mode ?? .separate, groups: scale?.groups ?? [:], bridge: scale?.bridge),
                             source: .provider, fetchedAt: now, approximatedCount: approximated ?? 0)
    }
}
