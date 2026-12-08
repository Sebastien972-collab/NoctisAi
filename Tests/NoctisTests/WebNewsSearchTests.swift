import Foundation
import MLXLMCommon
import Testing
@testable import Noctis

@Suite("News search routing, publication dates and source selection")
struct WebNewsSearchTests {
    private let prompt = "Fais-moi une review de news"

    @Test func genericNewsRequestUsesANewsIndexAndCalendarWindow() async throws {
        let clock = try #require(ISO8601DateFormatter().date(from: "2026-12-08T12:00:00Z"))
        let article = try make("www.swift.org", "Latest release", "2026-12-08 12:30:00+0100")
        let search = NewsSearchFixture(results: [article])
        let web = WebToolDispatcher(searchService: search, pasgeService: NewsPageTrap(), now: { clock })
        let call = MLXLMCommon.ToolCall(function: .init(name: "web_search", arguments: ["query": .string(prompt)]))
        let output = try await web.execute(call, userPrompt: prompt)
        #expect(await search.query == "actualités à la une")
        #expect(await search.category == .news)
        #expect(await search.timeRange == .day)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        #expect(object["resultCount"] as? Int == 1)
        #expect(object["timeRangeStatus"] as? String == "requested")
        #expect(object["category"] as? String == "news")
    }

    @Test func recentRelevantArticlesFromDifferentPublishersPrecedeSecondArticleFromSameSite() throws {
        let clock = try #require(ISO8601DateFormatter().date(from: "2026-12-08T12:00:00Z"))
        let known = "2026-12-08"
        let primary = try make("www.swift.org", "Swift 6", known)
        let another = try make("www.swift.org", "Swift 7", known)
        let other = try make("www.lemonde.fr", "Le langage Swift", known)
        let unrelated = try make("www.bbc.com", "Cinema", known)
        let ranked = WebNewsSearch.ranked([unrelated, primary, another, primary, other],
                                          query: "news Swift", timeRange: .day, category: .news, now: clock)
        #expect(ranked.map(\.title) == [primary.title, other.title, another.title])
        #expect(WebNewsSearch.ranked([unrelated], query: "news Swift", timeRange: .day,
                                     category: .news, now: clock).isEmpty)
    }

    @Test func oldUnknownAndFutureOnlyResultsDoNotBecomeNewsEvidence() throws {
        let clock = try #require(ISO8601DateFormatter().date(from: "2026-12-08T12:00:00Z"))
        let old = try make("www.youtube.com", "News round-up", "2025-12-08")
        let tooEarly = try make("www.swift.org", "Morning news", "2026-12-07T10:00:00Z")
        let unknown = try make("www.lemonde.fr", "Aujourd’hui", nil)
        let future = try make("www.bbc.com", "Headlines", "2026-12-09")
        let results = [old, tooEarly, unknown, future]
        #expect(WebNewsSearch.ranked(results, query: prompt, timeRange: .day, category: .news, now: clock).isEmpty)
        let month = WebNewsSearch.ranked(results, query: prompt, timeRange: .month, category: .news, now: clock)
        #expect(month.map(\.title) == [tooEarly.title])
        #expect(WebNewsSearch.ranked(results, query: "archives", timeRange: nil, category: .general, now: clock)
            .map(\.title) == results.map(\.title))
    }

    private func make(_ host: String, _ title: String, _ date: String?) throws -> SearchResult {
        let origin = try #require(URL(string: "https://\(host)"))
        let url = origin.appendingPathComponent(title.replacingOccurrences(of: " ", with: "-"))
        return SearchResult(title: title, url: url, publishedDate: date)
    }
}

private actor NewsSearchFixture: WebSearchService {
    nonisolated var supportsTimeRange: Bool { true }
    let results: [SearchResult]
    private(set) var query: String?
    private(set) var category: WebSearchCategory?
    private(set) var timeRange: WebSearchTimeRange?

    init(results: [SearchResult]) { self.results = results }

    func search(query: String) async throws -> [SearchResult] {
        Issue.record("A news request lost its category")
        return []
    }

    func search(query: String, timeRange: WebSearchTimeRange?,
                category: WebSearchCategory) async throws -> [SearchResult] {
        self.query = query
        self.timeRange = timeRange
        self.category = category
        return results
    }
}

private struct NewsPageTrap: WebPageService {
    func open(url: URL) async throws -> WebPage { throw WebPageError.publicAccessDisabled }
}
