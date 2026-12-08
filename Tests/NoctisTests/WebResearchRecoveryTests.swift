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

    @Test func aRejectedProposalAfterAFailedLookupCannotAbortTheStream() async throws {
        let fixture = try await ReliabilityFixture([
            [.call("web_search", "find00001", ["query": .string("Swift")])],
            [.rejected]
        ], workspaceEnabled: false)
        defer { fixture.cleanup() }
        let events = try await fixture.run("Recherche Swift")
        #expect(events.filter { if case .toolCallCompleted = $0.kind { true } else { false } }.count == 1)
        #expect(FoundationModelsWebFixture.text(in: events) == WebResearchProgress().answer(""))
        #expect(fixture.agent.traceRecorder.events().last?.kind == .runCompleted)
    }

    private struct UnavailablePage: WebPageService {
        func open(url: URL) async throws -> WebPage { throw WebPageError.timedOut }
    }

    @Test func aPageTimeoutPreservesSearchEvidenceForSynthesis() async throws {
        let search = RecentSearch()
        let fixture = try await ReliabilityFixture([
            [.call("web_open", "page00001", ["url": .string("https://www.swift.org/news")])],
            [.text("D’après l’extrait, Swift a publié une annonce. La page n’a pas pu être ouverte.")]
        ], workspaceEnabled: false, searchService: search, pageService: UnavailablePage())
        defer { fixture.cleanup() }
        let events = try await fixture.run("Fais-moi une review de news")
        #expect(events.contains { event in
            guard case let .toolCallCompleted(_, name, result) = event.kind else { return false }
            return name == "web_open" && result.isError && WebToolOutcome.code(in: result.content) == .timeout
        })
        #expect(FoundationModelsWebFixture.text(in: events).contains("La page n’a pas pu être ouverte."))
        let history = try #require(fixture.agent.recoveryHistory)
        try history.validateForAgentHistory()
    }

    @Test func timeoutWithoutEvidenceFinishesWithASpecificLimitation() async throws {
        let fixture = try await ReliabilityFixture([
            [.call("web_open", "page00001", ["url": .string("https://www.swift.org/news")])],
            [.text("BROUILLON")]
        ], workspaceEnabled: false, pageService: UnavailablePage())
        defer { fixture.cleanup() }
        let events = try await fixture.run("Lis https://www.swift.org/news")
        let answer = FoundationModelsWebFixture.text(in: events)
        #expect(!answer.isEmpty && answer != WebResearchProgress().answer("") && !answer.contains("BROUILLON"))
        #expect(events.contains { if case .finished(_, _, .completed, _) = $0.kind { true } else { false } })
    }
}
