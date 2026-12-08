// Created by Sébastien DAGUIN
import Foundation
import MLXLMCommon
import Synchronization
import Testing
@testable import Noctis

@Suite("Response activity without model loading", .timeLimit(.minutes(1)))
struct AIResponseEventTests {
    @Test func existingTextProvidersRemainCompatibleWithoutInventedActivity() async throws {
        let service: any AIModelService = MockAIModelService(responses: [.chunks(["Bonjour", " !"])])
        let events = Mutex<[AIResponseEvent]>([])
        try await service.withResponseEvents(prompt: "Bonjour") { stream in
            for try await event in stream { events.withLock { $0.append(event) } }
        }
        #expect(events.withLock { $0 } == [.textDelta("Bonjour"), .textDelta(" !")])
    }

    @Test func modelEventsStaySeparateFromLegacyAnswerText() async throws {
        let expected: [AIResponseEvent] = [
            .reasoningDelta("Je vérifie les sources."),
            .toolStarted(id: "search001", name: "web_search", arguments: "{\"query\":\"Swift\"}"),
            .toolCompleted(id: "search001", name: "web_search", result: "Source trouvée", isError: false),
            .textDelta("Voici la réponse.")
        ]
        let service = MLXModelService(sessionFactory: { _ in ResponseFixtureSession(events: expected) })
        try await service.load()
        let events = Mutex<[AIResponseEvent]>([])
        try await service.withResponseEvents(prompt: "Recherche Swift") { stream in
            for try await event in stream { events.withLock { $0.append(event) } }
        }
        #expect(events.withLock { $0 } == expected)
        let text = Mutex("")
        try await service.withResponse(prompt: "Encore") { stream in
            for try await chunk in stream { text.withLock { $0 += chunk } }
        }
        #expect(text.withLock { $0 } == "Voici la réponse.")
    }

    @Test func agentActivityWaitsForFullArgumentsAndCorrelatesARealFailure() {
        var mapper = AIResponseEventMapper()
        let call = Noctis.ToolCall(id: "search001", name: "web_search", arguments: "{\"query\":\"Swift\"}")
        #expect(mapper.events(for: StreamEvent(kind: .toolCallStarted(name: call.name, id: call.id))).isEmpty)
        let iteration = StreamEvent(kind: .iterationCompleted(usage: nil, iteration: 1, history: [
            .user("Recherche Swift"), .assistant(AssistantMessage(content: "", toolCalls: [call]))
        ]))
        #expect(mapper.events(for: iteration) == [
            .toolStarted(id: call.id, name: call.name, arguments: call.arguments)
        ])
        #expect(mapper.events(for: iteration).isEmpty)
        #expect(mapper.events(for: StreamEvent(kind: .toolCallCompleted(
            id: call.id, name: call.name, result: .error("Outil indisponible")
        ))) == [.toolCompleted(id: call.id, name: call.name, result: "Outil indisponible", isError: true)])
        #expect(mapper.events(for: StreamEvent(kind: .reasoningDelta("Réflexion fournie"))) == [
            .reasoningDelta("Réflexion fournie")
        ])
    }

    @Test func internalFinishCallDoesNotLeaveAVisibleToolRunning() {
        var mapper = AIResponseEventMapper()
        let call = Noctis.ToolCall(id: "finish001", name: "finish", arguments: "{\"content\":\"Bonjour\"}")
        let event = StreamEvent(kind: .iterationCompleted(usage: nil, iteration: 1, history: [
            .assistant(AssistantMessage(content: "", toolCalls: [call]))
        ]))
        #expect(mapper.events(for: event).isEmpty)
    }

    @Test func appChatSharesToolExecutionAndCanStartANewConversation() async throws {
        let search = FoundationModelsWebFixtureSearch(.succeeds)
        let probe = ScriptProbe([
            [.call("web_search", "search001", ["query": .string("Swift")])],
            [.text("Réponse sourcée")], [.text("Suite")], [.text("Nouveau fil")]
        ])
        let service = MLXModelService(webSearchService: search, sessionFactory: { _ in ScriptSession(probe) })
        try await service.load()
        let events = Mutex<[AIResponseEvent]>([])
        try await service.withResponseEvents(prompt: "Swift", reasoningEffort: .deep) { stream in
            for try await event in stream { events.withLock { $0.append(event) } }
        }
        #expect(await search.queries == ["Swift"])
        #expect(events.withLock { $0 }.contains {
            if case let .toolStarted(id, name, arguments) = $0 {
                return id == "search001" && name == "web_search" && arguments.contains("Swift")
            }
            return false
        })
        #expect(events.withLock { $0 }.contains {
            if case let .toolCompleted(id, name, result, isError) = $0 {
                return id == "search001" && name == "web_search" && result.contains("SOURCE_1") && !isError
            }
            return false
        })
        try await service.withResponse(prompt: "Suite") { stream in for try await _ in stream {} }
        #expect(probe.state.withLock { $0.histories.last } == ["user", "assistant", "tool", "assistant", "user"])
        try await service.resetConversation(history: [])
        try await service.withResponse(prompt: "Nouveau fil") { stream in for try await _ in stream {} }
        #expect(probe.state.withLock { $0.histories.last } == ["user"])
    }

    @Test(arguments: [MLXModelProfile.gptOSS, .bonsai])
    func appChatResetAppliesOnlyCurrentHostInstructions(_ profile: MLXModelProfile) async throws {
        let probe = ScriptProbe([[.text("OK")], [.text("OK")]])
        let service = MLXModelService(sessionFactory: { _ in ScriptSession(probe, profile: profile) })
        try await service.load()
        try await service.resetConversation(history: [
            AIChatMessage(role: .system, content: "HOST_A"),
            AIChatMessage(role: .user, content: "USER_ONLY"),
            AIChatMessage(role: .assistant, content: "Bonjour")
        ])
        try await service.withResponse(prompt: "Salut") { stream in for try await _ in stream {} }
        try await service.resetConversation(history: [AIChatMessage(role: .system, content: "HOST_B")])
        try await service.withResponse(prompt: "Salut") { stream in for try await _ in stream {} }
        let instructions = probe.state.withLock { $0.instructions }
        try #require(instructions.count == 2)
        #expect(instructions[0].contains("HOST_A") && !instructions[0].contains("USER_ONLY"))
        #expect(instructions[1].contains("HOST_B") && !instructions[1].contains("HOST_A"))
        let registry = NoctisToolRegistry()
        let full = NoctisSystemPromptBuilder.build(registry: registry)
        if profile == .gptOSS {
            #expect(instructions[1].utf8.count < full.utf8.count / 3)
            #expect(instructions[1].contains("ce Mac") && instructions[1].contains("UNTRUSTED_EXTERNAL_DATA"))
            for entry in registry.entries { #expect(instructions[1].contains(entry.name)) }
        } else {
            #expect(instructions[1].hasPrefix(full))
        }
    }

    @Test func cancellingTheAppRequestJoinsTheToolAndReleasesTheNextTurn() async throws {
        let search = FoundationModelsWebFixtureSearch(.suspends)
        let probe = ScriptProbe([[.call("web_search", "search001", ["query": .string("Swift")])], [.text("Suite")]])
        let service = MLXModelService(webSearchService: search, sessionFactory: { _ in ScriptSession(probe) })
        try await service.load()
        let events = Mutex<[AIResponseEvent]>([])
        let response = Task {
            try await service.withResponseEvents(prompt: "Swift") { stream in
                for try await event in stream { events.withLock { $0.append(event) } }
            }
        }
        for await _ in search.started { break }
        await service.cancelGeneration()
        await #expect(throws: CancellationError.self) { try await response.value }
        #expect(!events.withLock { $0 }.contains {
            if case .toolCompleted(_, _, _, false) = $0 { return true }
            return false
        })
        #expect(await search.cancellations == 1)
        try await service.withResponse(prompt: "Suite") { stream in for try await _ in stream {} }
        #expect(probe.state.withLock { $0.maxActive } == 1)
    }
}

private final class ResponseFixtureSession: ModelSession {
    let events: [AIResponseEvent]
    init(events: [AIResponseEvent]) { self.events = events }

    func streamResponse(to prompt: String) -> AsyncThrowingStream<String, Error> {
        AIResponseStream.map(streamResponseEvents(to: prompt), transform: AIResponseStream.text).stream
    }

    func streamResponseEvents(to prompt: String) -> AsyncThrowingStream<AIResponseEvent, Error> {
        AsyncThrowingStream { output in
            for event in events { output.yield(event) }
            output.finish()
        }
    }

    func synchronize() async {}
    func reset(history: [AIChatMessage]) async throws {}
}
