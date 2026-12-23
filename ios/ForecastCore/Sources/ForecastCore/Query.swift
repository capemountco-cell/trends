import Foundation

public enum SearchType: String, Codable, CaseIterable, Sendable, Identifiable {
    case web, images, news, youtube, shopping
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .web: "Web Search"
        case .images: "Images"
        case .news: "News"
        case .youtube: "YouTube"
        case .shopping: "Shopping"
        }
    }
    /// The provider's `gprop` value. `nil` for web search, where it must be omitted.
    public var gprop: String? {
        switch self {
        case .web: nil
        case .shopping: "froogle"
        default: rawValue
        }
    }
    public init(gprop: String?) {
        switch gprop {
        case "images": self = .images
        case "news": self = .news
        case "youtube": self = .youtube
        case "froogle", "shopping": self = .shopping
        default: self = .web
        }
    }
}

public struct TimeRangeOption: Hashable, Sendable, Identifiable {
    public let value: String
    public let title: String
    public let short: String
    public var id: String { value }

    public static let all: [TimeRangeOption] = [
        .init(value: "now 1-H", title: "Past hour", short: "1H"),
        .init(value: "now 4-H", title: "Past 4 hours", short: "4H"),
        .init(value: "now 1-d", title: "Past day", short: "1D"),
        .init(value: "now 7-d", title: "Past 7 days", short: "7D"),
        .init(value: "today 1-m", title: "Past 30 days", short: "30D"),
        .init(value: "today 3-m", title: "Past 90 days", short: "90D"),
        .init(value: "today 12-m", title: "Past 12 months", short: "12M"),
        .init(value: "today 5-y", title: "Past 5 years", short: "5Y"),
        .init(value: "all", title: "All time", short: "All"),
    ]

    /// Accepts preset values and custom `yyyy-MM-dd yyyy-MM-dd` ranges (with optional hours).
    public static func normalize(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw == "2004-present" { return "all" }
        if all.contains(where: { $0.value == raw }) { return raw }
        let custom = #"^\d{4}-\d{2}-\d{2}(T\d{2})? \d{4}-\d{2}-\d{2}(T\d{2})?$"#
        return raw.range(of: custom, options: .regularExpression) != nil ? raw : nil
    }

    public static func title(for value: String) -> String {
        all.first { $0.value == value }?.title ?? value.replacingOccurrences(of: " ", with: " to ")
    }
}

public struct Location: Hashable, Sendable, Identifiable {
    /// Provider `geo`. Empty means worldwide, for which the parameter is omitted.
    public let code: String
    public let title: String
    public var id: String { code }
    public static let all: [Location] = [
        .init(code: "", title: "Worldwide"),
        .init(code: "US", title: "United States"),
        .init(code: "GB", title: "United Kingdom"),
        .init(code: "CA", title: "Canada"),
        .init(code: "AU", title: "Australia"),
        .init(code: "DE", title: "Germany"),
        .init(code: "FR", title: "France"),
        .init(code: "JP", title: "Japan"),
        .init(code: "IN", title: "India"),
        .init(code: "BR", title: "Brazil"),
    ]
    public static func title(for code: String) -> String {
        all.first { $0.code == code }?.title ?? code
    }
}

public struct TrendsQuery: Codable, Hashable, Sendable {
    public static let maxKeywords = 25
    public static let maxKeywordLength = 100

    public var keywords: [String]
    public var anchorKeyword: String?
    public var timeRange: String
    public var geo: String
    public var category: Int
    public var searchType: SearchType

    public init(keywords: [String] = [], anchorKeyword: String? = nil, timeRange: String = "today 12-m",
                geo: String = "US", category: Int = 0, searchType: SearchType = .web) {
        self.keywords = keywords
        self.anchorKeyword = anchorKeyword
        self.timeRange = timeRange
        self.geo = geo
        self.category = category
        self.searchType = searchType
    }

    enum CodingKeys: String, CodingKey { case keywords, anchorKeyword, timeRange, geo, category, searchType }

    /// Tolerant decoding: also reads the website's older share and dashboard payloads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let words = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
        keywords = KeywordParser.merge([], adding: words)
        let anchor = (try? c.decodeIfPresent(String.self, forKey: .anchorKeyword))??.trimmingCharacters(in: .whitespacesAndNewlines)
        anchorKeyword = (anchor?.isEmpty ?? true) ? nil : anchor
        timeRange = TimeRangeOption.normalize(try? c.decodeIfPresent(String.self, forKey: .timeRange)) ?? "today 12-m"
        let g = (try? c.decodeIfPresent(String.self, forKey: .geo)) ?? nil
        geo = (g == nil || g == "Worldwide") ? "" : g!
        category = (try? c.decodeIfPresent(Int.self, forKey: .category)) ?? 0
        searchType = SearchType(gprop: (try? c.decodeIfPresent(String.self, forKey: .searchType)) ?? nil)
    }

    /// Anchor first, then keywords, without duplicates.
    public var allKeywords: [String] {
        guard let a = anchorKeyword?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty else { return keywords }
        return KeywordParser.merge([a], adding: keywords)
    }

    public var googleTrendsURL: URL {
        var c = URLComponents(string: "https://trends.google.com/trends/explore")!
        var items: [URLQueryItem] = [.init(name: "date", value: timeRange)]
        if !geo.isEmpty { items.append(.init(name: "geo", value: geo)) }
        if category != 0 { items.append(.init(name: "cat", value: String(category))) }
        if let g = searchType.gprop { items.append(.init(name: "gprop", value: g)) }
        // Google's own page compares at most five terms.
        items.append(.init(name: "q", value: allKeywords.prefix(5).joined(separator: ",")))
        c.queryItems = items
        // URLComponents leaves "+" as is, which web pages read as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }
}

public enum KeywordInput: Equatable, Sendable {
    case keywords([String])
    case trends(TrendsQuery)
    case unsupportedURL
}

public enum KeywordParser {
    public static func parse(_ raw: String) -> KeywordInput {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("trends.google.") {
            if let q = trendsQuery(from: lower.hasPrefix("http") ? text : "https://" + text) { return .trends(q) }
            return .unsupportedURL
        }
        return .keywords(split(text))
    }

    public static func split(_ text: String) -> [String] {
        merge([], adding: text.components(separatedBy: CharacterSet(charactersIn: ",\n\r\t")))
    }

    /// Adds trimmed, nonempty, not-yet-present keywords. Case and apostrophe style don't make a new keyword.
    public static func merge(_ existing: [String], adding new: [String]) -> [String] {
        var out = existing
        var seen = Set(existing.map(key))
        for word in new {
            let w = word.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !w.isEmpty, seen.insert(key(w)).inserted else { continue }
            out.append(w)
        }
        return out
    }

    static func key(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
    }

    static func isTrendsHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host.range(of: #"^trends\.google\.(com|[a-z]{2}|com\.[a-z]{2}|co\.[a-z]{2})$"#, options: .regularExpression) != nil
    }

    public static func trendsQuery(from string: String) -> TrendsQuery? {
        guard var c = URLComponents(string: string) ?? string.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URLComponents.init(string:)),
              isTrendsHost(c.host) else { return nil }
        // Form encoding uses "+" for a space; a literal plus arrives as %2B.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        func value(_ name: String) -> String? { c.queryItems?.first { $0.name == name }?.value }
        let words = split(value("q") ?? "")
        guard !words.isEmpty else { return nil }
        let geo = value("geo")?.split(separator: ",").first.map(String.init) ?? ""
        return TrendsQuery(
            keywords: words,
            timeRange: TimeRangeOption.normalize(value("date")) ?? "today 12-m",
            geo: geo.caseInsensitiveCompare("Worldwide") == .orderedSame ? "" : geo.uppercased(),
            category: value("cat").flatMap(Int.init) ?? 0,
            searchType: SearchType(gprop: value("gprop"))
        )
    }
}

public enum LabelCleaner {
    /// Removes trailing standalone "app"/"ai" words. Never returns an empty label.
    public static func clean(_ keyword: String) -> String {
        var out = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        while let r = out.range(of: #"[\s_-]+(app|ai)$"#, options: [.regularExpression, .caseInsensitive]) {
            let next = String(out[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if next.isEmpty { break }
            out = next
        }
        return out.isEmpty ? keyword : out
    }

    /// One unique display label per series ID. Labels that would collide keep their full keyword.
    public static func labels(for series: [SeriesInfo]) -> [String: String] {
        let cleaned = series.map { clean($0.keyword) }
        let counts = Dictionary(cleaned.map { ($0.lowercased(), 1) }, uniquingKeysWith: +)
        var used = Set<String>(), out: [String: String] = [:]
        for (s, c) in zip(series, cleaned) {
            let base = counts[c.lowercased()]! > 1 ? s.keyword : c
            var label = base, n = 2
            while !used.insert(label.lowercased()).inserted { label = "\(base) (\(n))"; n += 1 }
            out[s.id] = label
        }
        return out
    }
}

public enum ShareReference: Equatable, Sendable {
    case short(id: String)
    case legacy(TrendsQuery)
    case invalid
}

public enum ShareLinkParser {
    /// Reads `?s=<id>`, `/s/<id>`, `forecast://s/<id>` and the website's legacy `?share=<base64 JSON>` links.
    public static func parse(_ url: URL) -> ShareReference? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if let s = c.queryItems?.first(where: { $0.name == "s" })?.value { return short(s) }
        if let raw = c.percentEncodedQuery?.split(separator: "&").first(where: { $0.hasPrefix("share=") }) {
            // Keep "+", which is a base64 digit here.
            let value = String(raw.dropFirst(6)).removingPercentEncoding ?? ""
            return legacy(value)
        }
        if c.scheme == "forecast", c.host == "s" { return short(String(c.path.dropFirst())) }
        let parts = c.path.split(separator: "/")
        if parts.count >= 2, parts[parts.count - 2] == "s" { return short(String(parts[parts.count - 1])) }
        return nil
    }

    static func short(_ id: String) -> ShareReference {
        id.range(of: #"^[A-Za-z0-9_-]{6,64}$"#, options: .regularExpression) != nil ? .short(id: id) : .invalid
    }

    static func legacy(_ value: String) -> ShareReference {
        var b64 = value.replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return .invalid }
        let json = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        guard let q = try? JSONDecoder().decode(TrendsQuery.self, from: Data(json.utf8)), !q.keywords.isEmpty else { return .invalid }
        return .legacy(q)
    }
}
