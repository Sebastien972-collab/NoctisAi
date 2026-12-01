// Created by Sébastien DAGUIN

import Foundation
import MLXLMCommon
import Testing
@testable import Noctis

@Suite("Web search temporal options")
struct WebSearchRangeTests {
    @Test(arguments: [WebSearchTimeRange.day, .month, .year])
    func dispatcherForwardsRequestedRangeWithoutClaimingResultsAreCurrent(_ range: WebSearchTimeRange) async throws {
        let search = RangeSearch()
        let web = WebToolDispatcher(searchService: search, pasgeService: RangePageTrap())
        let output = try await web.execute(call(["query": .string("  actualités IA  "),
                                                 "time_range": .string(range.rawValue)]))
        let payload = try object(output)

        #expect(await search.queries == ["actualités IA"])
        #expect(await search.ranges == [range])
        #expect(payload["timeRange"] as? String == range.rawValue)
        #expect(payload["timeRangeStatus"] as? String == "requested")
        #expect(payload["evidenceType"] as? String == "search_snippet")
        #expect(payload["resultCount"] as? Int == 0)
        #expect(payload["publishedDate"] == nil)
    }

    @Test func legacyServiceStillReceivesQueryAndReportsUnsupportedRange() async throws {
        let search = LegacyRangeSearch()
        let web = WebToolDispatcher(searchService: search, pasgeService: RangePageTrap())
        let output = try await web.execute(call(["query": .string("Swift"), "time_range": .string("day")]))
        let payload = try object(output)

        #expect(await search.queries == ["Swift"])
        #expect(payload["timeRange"] as? String == "day")
        #expect(payload["timeRangeStatus"] as? String == "unsupported")
    }

    @Test func invalidRangesAndUnknownKeysAreRejectedBeforeSearch() async throws {
        let search = RangeSearch()
        let web = WebToolDispatcher(searchService: search, pasgeService: RangePageTrap())
        let invalid: [[String: MLXLMCommon.JSONValue]] = [
            ["query": .string("Swift"), "time_range": .string("week")],
            ["query": .string("Swift"), "time_range": .string("DAY")],
            ["query": .string("Swift"), "time_range": .string(" day ")],
            ["query": .string("Swift"), "time_range": .int(1)],
            ["query": .string("Swift"), "time_range": .null],
            ["query": .string("Swift"), "time_range": .string("day"), "extra": .string("x")],
            ["time_range": .string("day")]
        ]
        for arguments in invalid {
            await #expect(throws: WebToolError.self) { try await web.execute(call(arguments)) }
        }
        #expect(await search.queries.isEmpty)
    }

    @Test func queryOnlyCallDoesNotInventATimeRange() async throws {
        let search = RangeSearch()
        let web = WebToolDispatcher(searchService: search, pasgeService: RangePageTrap())
        let output = try await web.execute(call(["query": .string("Swift")]))
        let payload = try object(output)
        #expect(await search.queries == ["Swift"])
        #expect(await search.ranges == [nil])
        #expect(payload["timeRange"] == nil)
        #expect(payload["timeRangeStatus"] == nil)
    }

    private func object(_ text: String) throws -> [String: Any] {
        let value = try JSONSerialization.jsonObject(with: Data(text.utf8))
        return try #require(value as? [String: Any])
    }

    private func call(_ arguments: [String: MLXLMCommon.JSONValue]) -> MLXLMCommon.ToolCall {
        MLXLMCommon.ToolCall(function: .init(name: "web_search", arguments: arguments))
    }
}

private actor RangeSearch: WebSearchService {
    nonisolated var supportsTimeRange: Bool { true }
    private(set) var queries: [String] = []
    private(set) var ranges: [WebSearchTimeRange?] = []

    func search(query: String) async throws -> [SearchResult] {
        try await search(query: query, timeRange: nil)
    }

    func search(query: String, timeRange: WebSearchTimeRange?) async throws -> [SearchResult] {
        queries.append(query)
        ranges.append(timeRange)
        return []
    }
}

private actor LegacyRangeSearch: WebSearchService {
    private(set) var queries: [String] = []
    func search(query: String) async throws -> [SearchResult] {
        queries.append(query)
        return []
    }
}

private struct RangePageTrap: WebPageService {
    func open(url: URL) async throws -> WebPage { throw WebPageError.publicAccessDisabled }
}
