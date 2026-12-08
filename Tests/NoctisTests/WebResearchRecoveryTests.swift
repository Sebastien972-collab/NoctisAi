import Foundation
import Testing
@testable import Noctis

@Suite("Web research recovery")
struct WebResearchRecoveryTests {
    private actor RecentSearch: WebSearchService {
        private(set) var queries: [String] = []

        func search(query: String) async throws -> [SearchResult] {
            queries.append(query)
            let url = try #require(URL(string: "https://www.swift.org/news"))
            return [SearchResult(title: "Actualités Swift", url: url, content: "Annonce Swift vérifiée.",
                                 publishedDate: ISO8601DateFormatter().string(from: Date()))]
        }
    }

    @Test func deepNewsResearchReservesAFastToolFreeAnswerAfterReasoningExhaustion() async throws {
        let search = RecentSearch()
        let fixture = try await ReliabilityFixture([
            [.text("BROUILLON_INACHEVÉ"), .responseLimit],
            [.text("Annonce Swift vérifiée. https://www.swift.org/news")]
        ], workspaceEnabled: false, searchService: search)
        defer { fixture.cleanup() }
        var events: [StreamEvent] = []
        for try await event in fixture.agent.stream(prompt: "Fais-moi une review de news", reasoningEffort: .deep) {
            events.append(event)
        }
        let text = FoundationModelsWebFixture.text(in: events)
        #expect(text == "Annonce Swift vérifiée. https://www.swift.org/news")
        #expect(await search.queries.count == 1)
        #expect(fixture.probe.state.withLock { $0.reasoningEfforts } == [.deep, .fast])
        #expect(fixture.probe.state.withLock { $0.toolCounts.last } == 0)
        let history = try #require(fixture.agent.recoveryHistory)
        try history.validateForAgentHistory()
    }

    @Test func repeatedSearchIsNotDispatchedAndStartsFinalSynthesis() async throws {
        let search = RecentSearch()
        let fixture = try await ReliabilityFixture([
            [.call("web_search", "find00001", ["query": .string("Swift")])],
            [.call("web_search", "find00002", ["query": .string("  SWIFT  ")])],
            [.text("Source disponible")]
        ], workspaceEnabled: false, searchService: search)
        defer { fixture.cleanup() }
        let events = try await fixture.run("Recherche Swift")
        #expect(await search.queries.count == 1)
        #expect(fixture.probe.state.withLock { $0.toolCounts.last } == 0)
        #expect(FoundationModelsWebFixture.text(in: events) == "Source disponible")
    }

    @Test func anUnverifiedAnswerAfterFailedResearchNeverReachesTheStreamOrHistory() async throws {
        let fixture = try await ReliabilityFixture([
            [.call("web_search", "find00001", ["query": .string("Swift")])],
            [.text("NOUVELLE_INVENTÉE")]
        ], workspaceEnabled: false)
        defer { fixture.cleanup() }
        let events = try await fixture.run("Recherche Swift")
        let answer = WebResearchProgress().answer("")
        #expect(FoundationModelsWebFixture.text(in: events) == answer)
        let history = try #require(fixture.agent.recoveryHistory)
        #expect(history.last == .assistant(AssistantMessage(content: answer)))
        #expect(!String(describing: history).contains("NOUVELLE_INVENTÉE"))
    }
}
