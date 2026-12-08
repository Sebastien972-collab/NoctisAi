// Created by Sébastien DAGUIN
import Foundation
import NoctisAgent
import Testing
@testable import Noctis

/// Echo the actual request, without mutable shared handlers or external network access.
private class SearchTimeRangeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        do {
            let parameters = items.reduce(into: [String: String]()) { $0[$1.name] = $1.value }
            let encoded = try JSONEncoder().encode(parameters)
            guard let content = String(bytes: encoded, encoding: .utf8) else { return }
            let body = try JSONSerialization.data(withJSONObject: ["results": [[
                "title": "Request echo", "url": "https://www.swift.org", "content": content
            ]]])
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                headerFields: ["Content-Type": "application/json"]) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

struct WebSearchTimeRangeTests {
    @Test(arguments: WebSearchTimeRange.allCases)
    func forwardsRequestedRangeWithoutChangingQuery(_ range: WebSearchTimeRange) async throws {
        let search = SearXNGService(protocolClasses: [SearchTimeRangeProtocol.self])
        let query = "puces IA & énergie + café ?"
        let result = try #require(try await search.search(query: query, timeRange: range).first)
        let parameters = try decode(result)
        #expect(search.supportsTimeRange)
        #expect(parameters == ["q": query, "format": "json", "time_range": range.rawValue])
    }

    @Test func newsUsesSpecializedIndexAndTimeRangeInActualRequest() async throws {
        let service = SearXNGService(protocolClasses: [SearchTimeRangeProtocol.self])
        let results = try await service.search(query: "actualité du jour", timeRange: .day, category: .news)
        let first = try #require(results.first)
        let expected = ["q": "actualité du jour", "format": "json", "categories": "news", "time_range": "day"]
        #expect(try decode(first) == expected)
    }

    @Test func queryOnlySearchKeepsItsOriginalRequestContract() async throws {
        let search = SearXNGService(protocolClasses: [SearchTimeRangeProtocol.self])
        let result = try #require(try await search.search(query: "Swift").first)
        #expect(try decode(result) == ["q": "Swift", "format": "json"])
    }

    @Test func agentReceivesTheTimeRangeEnumAndKeepsItOptional() async throws {
        let fixture = FoundationModelsWebFixture()
        _ = try await fixture.run("Bonjour")
        let request = try #require(fixture.client.requests.first)
        let tool = try #require(request.selection.tools.first { $0.name == WebSearchTool.name })
        guard case let .object(properties, required, _) = tool.parametersSchema,
              case let .string(_, values)? = properties["time_range"] else {
            Issue.record("The AgentLoop schema lost the search period constraint")
            return
        }
        #expect(required == ["query"])
        #expect(values == ["day", "month", "year"])
        #expect(await fixture.search.queries.isEmpty)
        #expect(FoundationModelsBridge.matches(.object(["query": .string("Swift")]),
                                              schema: tool.parametersSchema))
        #expect(!FoundationModelsBridge.matches(.object([
            "query": .string("Swift"), "time_range": .string("week")
        ]), schema: tool.parametersSchema))
    }

    private func decode(_ result: SearchResult) throws -> [String: String] {
        let content = try #require(result.content)
        return try JSONDecoder().decode([String: String].self, from: Data(content.utf8))
    }
}
