// Created by Sébastien DAGUIN

import Foundation
import Testing
import MLXLMCommon
import Synchronization
@testable import Noctis

@Suite("Adaptive reasoning without model weights", .timeLimit(.minutes(1)))
struct ReasoningEffortTests {
    @Test(arguments: ["Bonjour", "Traduis ce texte en anglais", "Write a short email", "Combien font 2 + 2 ?",
                      "Improve this email", "Une improvisation courte"])
    func automaticPrefersFastForOrdinaryRequests(_ prompt: String) {
        #expect(ReasoningEffort.automatic.resolved(for: prompt) == .fast)
    }

    @Test(arguments: ["Compare ces modèles", "Une synthèse de l’actualité", "Research these options"])
    func automaticUsesBalancedForResearch(_ prompt: String) {
        #expect(ReasoningEffort.automatic.resolved(for: prompt) == .balanced)
    }

    @Test(arguments: ["Analyse cette architecture Swift", "Identifie cette fuite mémoire", "Debug this deadlock"])
    func automaticUsesDeepForComplexSignals(_ prompt: String) {
        #expect(ReasoningEffort.automatic.resolved(for: prompt) == .deep)
    }

    @Test(arguments: ["Traduis ce texte : architecture", "Translate this strategy", "Rewrite this proof",
                      "Corrige l’orthographe de cette analyse"])
    func transformationsDoNotInheritTheComplexityOfTheirContent(_ prompt: String) {
        #expect(ReasoningEffort.automatic.resolved(for: prompt) == .fast)
        let longPrompt = prompt + String(repeating: " architecture", count: 300)
        #expect(ReasoningEffort.automatic.resolved(for: longPrompt) == .fast)
    }

    @Test(arguments: [ReasoningEffort.fast, .balanced, .deep])
    func explicitSelectionIsNeverOverridden(_ effort: ReasoningEffort) {
        #expect(effort.resolved(for: "Bonjour") == effort)
        #expect(effort.resolved(for: "Analyse cette architecture") == effort)
        #expect(effort.resolved(for: String(repeating: "long ", count: 500)) == effort)
    }

    @Test func gptMapsOnlyToSupportedNativeLevels() {
        let profile = MLXModelProfile.gptOSS
        #expect(profile.additionalContext(for: .fast)?["reasoning_effort"] as? String == "low")
        #expect(profile.additionalContext(for: .balanced)?["reasoning_effort"] as? String == "medium")
        #expect(profile.additionalContext(for: .deep)?["reasoning_effort"] as? String == "high")
        #expect(profile.generationParameters(for: .fast).maxTokens == 4_096)
        #expect(profile.generationParameters(for: .balanced).maxTokens == 6_144)
        #expect(profile.generationParameters(for: .deep).maxTokens == 8_192)
        #expect(profile.generationParameters(for: .deep).maxKVSize == 16_384)
    }

    @Test(arguments: [ReasoningEffort.fast, .balanced, .deep])
    func gptCacheCanRetainTheFullInputAndOutput(_ effort: ReasoningEffort) throws {
        let parameters = MLXModelProfile.gptOSS.generationParameters(for: effort)
        let cacheSize = try #require(parameters.maxKVSize)
        let outputSize = try #require(parameters.maxTokens)
        #expect(cacheSize >= 6_144 + outputSize)
    }

    @Test func bonsaiThinkingUsesItsSamplerAndDistinctBoundedBudgets() {
        let profile = MLXModelProfile.bonsai
        #expect(profile.additionalContext(for: .fast)?["enable_thinking"] as? Bool == false)
        let fast = profile.generationParameters(for: .fast)
        #expect(fast.maxTokens == 2_048)
        #expect(fast.temperature == 0.7)
        for effort in [ReasoningEffort.balanced, .deep] {
            let parameters = profile.generationParameters(for: effort)
            #expect(profile.additionalContext(for: effort)?["enable_thinking"] as? Bool == true)
            #expect(parameters.temperature == 1)
            #expect(parameters.topP == 0.95)
            #expect(parameters.presencePenalty == 1)
            #expect(parameters.maxKVSize == 20_480)
        }
        #expect(profile.generationParameters(for: .balanced).maxTokens == 8_192)
        #expect(profile.generationParameters(for: .deep).maxTokens == 12_288)
    }

    @Test(arguments: [MLXModelProfile.gptOSS, .bonsai, .standard])
    func everyBudgetFitsTheReservedOutputWindow(_ profile: MLXModelProfile) {
        for effort in ReasoningEffort.allCases {
            #expect(profile.maximumOutputTokens(for: effort) <= profile.maximumReservedOutputTokens)
        }
    }

    @Test func legacyProvidersRemainUsableWithASelection() async throws {
        let service: any AIModelService = MockAIModelService(responses: [.chunks(["Bonjour"])])
        let events = Mutex<[AIResponseEvent]>([])
        try await service.withResponseEvents(prompt: "Bonjour", reasoningEffort: .deep) { stream in
            for try await event in stream { events.withLock { $0.append(event) } }
        }
        #expect(events.withLock { $0 } == [.textDelta("Bonjour")])
    }

    @Test func changingEffortReusesTheLoadedWorkerWithoutResettingConversation() async throws {
        let probe = ReasoningSessionProbe()
        let service = MLXModelService(sessionFactory: { _ in
            probe.state.withLock { $0.loads += 1 }
            return ReasoningResponseSession(probe: probe)
        })
        try await service.load()
        for effort in [ReasoningEffort.fast, .deep, .balanced] {
            try await service.load()
            try await service.withResponseEvents(prompt: "Question", reasoningEffort: effort) { stream in
                for try await _ in stream {}
            }
        }
        #expect(probe.state.withLock { $0.loads } == 1)
        #expect(probe.state.withLock { $0.resets } == 0)
        #expect(probe.state.withLock { $0.efforts } == [.fast, .deep, .balanced])
    }

    @Test func toolContinuationKeepsTheChoiceOfTheUserTurn() async throws {
        let fixture = try await ReliabilityFixture([
            [.call("readFile", "read00001", ["path": .string("example.swift")])],
            [.text("Lecture terminée")], [.text("Réponse suivante")]
        ])
        defer { fixture.cleanup() }
        for try await _ in fixture.agent.stream(prompt: "Analyse cette architecture", reasoningEffort: .automatic) {}
        let history = try #require(fixture.agent.recoveryHistory)
        for try await _ in fixture.agent.stream(prompt: "Merci", history: history, reasoningEffort: .fast) {}
        #expect(fixture.probe.state.withLock { $0.reasoningEfforts } == [.deep, .deep, .fast])
        #expect(fixture.probe.state.withLock { $0.maxActive } == 1)
    }

    @Test func contextRecoveryKeepsTheOriginalSelection() async throws {
        let fixture = try await ReliabilityFixture([[.contextLimit], [.text("Réponse")]], workspaceEnabled: false)
        defer { fixture.cleanup() }
        let history: [ChatMessage] = [.user("Ancien tour"), .assistant(AssistantMessage(content: "Avant")),
                                      .user("Compare ces options")]
        _ = try await fixture.client.generate(messages: history, tools: [], responseFormat: nil,
                                               requestContext: RequestContext(reasoningEffort: .deep))
        #expect(fixture.probe.state.withLock { $0.reasoningEfforts } == [.deep, .deep])
    }
}

private struct ReasoningSessionState {
    var loads = 0
    var resets = 0
    var efforts: [ReasoningEffort] = []
}

private final class ReasoningSessionProbe: Sendable {
    let state = Mutex(ReasoningSessionState())
}

private final class ReasoningResponseSession: ModelSession {
    let probe: ReasoningSessionProbe
    init(probe: ReasoningSessionProbe) { self.probe = probe }

    func streamResponse(to prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.yield("Réponse"); $0.finish() }
    }

    func streamResponseEvents(to prompt: String, reasoningEffort: ReasoningEffort)
    -> AsyncThrowingStream<AIResponseEvent, Error> {
        probe.state.withLock { $0.efforts.append(reasoningEffort) }
        return AsyncThrowingStream { $0.yield(.textDelta("Réponse")); $0.finish() }
    }

    func reset(history: [AIChatMessage]) async throws { probe.state.withLock { $0.resets += 1 } }
    func synchronize() async {}
}
