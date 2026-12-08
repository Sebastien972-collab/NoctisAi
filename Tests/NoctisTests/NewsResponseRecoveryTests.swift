// Created by Sébastien DAGUIN
import Foundation
import os
import Testing
@testable import Noctis

@Suite("News recovery through Fullmoon's MLX service entry point", .timeLimit(.minutes(1)))
struct NewsResponseRecoveryTests {
    @Test func timeoutCannotPublishAnUnverifiedHeadlineOrPoisonTheNextConversation() async throws {
        let invented = "Une nouvelle lune a été découverte ce matin."
        let probe = ScriptProbe(Array(repeating: [.text(invented)], count: 6))
        let search = TimedOutNewsSearch()
        let service = MLXModelService(webSearchService: search, sessionFactory: { _ in ScriptSession(probe) })
        try await service.load()

        let events = try await collect(service, prompt: "Fais-moi une review de news", effort: .deep)
        let completions = events.compactMap { event -> Bool? in
            if case let .toolCompleted(_, "web_search", _, isError) = event { return isError }
            return nil
        }
        let attempts = await search.attempts
        #expect(attempts > 0 && attempts <= 3)
        #expect(completions.contains(true))
        let answer = events.compactMap(AIResponseStream.text).joined()
        #expect(!answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!answer.contains(invented))

        try await service.resetConversation(history: [])
        probe.state.withLock { $0.scripts = [[.text("OK")]] }
        let next = try await collect(service, prompt: "Réponds juste OK", effort: .fast)
        #expect(next.compactMap(AIResponseStream.text).joined() == "OK")
        #expect(await search.attempts == attempts)
    }

    private func collect(_ service: MLXModelService, prompt: String, effort: ReasoningEffort) async throws
    -> [AIResponseEvent] {
        let captured = OSAllocatedUnfairLock(initialState: [AIResponseEvent]())
        try await service.withResponseEvents(prompt: prompt, reasoningEffort: effort) { stream in
            for try await event in stream { captured.withLock { $0.append(event) } }
        }
        return captured.withLock { $0 }
    }
}

private actor TimedOutNewsSearch: WebSearchService {
    private(set) var attempts = 0

    func search(query: String) async throws -> [SearchResult] {
        attempts += 1
        throw URLError(.timedOut)
    }
}
