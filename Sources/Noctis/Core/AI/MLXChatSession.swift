// Created by Sébastien DAGUIN

import Foundation
import MLXLMCommon

final class MLXChatSession: StructuredModelSession {
    private let model: ModelContainer
    private var session: ChatSession
    let profile: MLXModelProfile
    private let sessionContinuation = GPTOSSSessionContinuation()

    init(model: ModelContainer, session: ChatSession, profile: MLXModelProfile) {
        self.model = model
        self.session = session
        self.profile = profile
    }

    func synchronize() async { await session.synchronize() }

    func streamDetails(
        messages: [MLXLMCommon.Chat.Message],
        tools: [ToolSpec],
        instructions: String
    ) -> AsyncThrowingStream<Generation, Error> {
        streamDetails(messages: messages, tools: tools, instructions: instructions, reasoningEffort: .fast)
    }

    func streamDetails(
        messages: [MLXLMCommon.Chat.Message], tools: [ToolSpec], instructions: String,
        reasoningEffort: ReasoningEffort
    ) -> AsyncThrowingStream<Generation, Error> {
        streamDetails(messages: messages, tools: tools, instructions: instructions,
                      reasoningEffort: reasoningEffort, phase: .ordinary)
    }

    func streamDetails(
        messages: [MLXLMCommon.Chat.Message], tools: [ToolSpec], instructions: String,
        reasoningEffort: ReasoningEffort, phase: MLXWebGenerationPhase
    ) -> AsyncThrowingStream<Generation, Error> {
        let effort: ReasoningEffort = phase == .synthesis ? .fast : reasoningEffort
        session.generateParameters = phase.parameters(profile: profile, effort: effort)
        session.additionalContext = profile.additionalContext(for: effort)
        guard let pending = messages.last else {
            sessionContinuation.invalidate()
            return session.streamDetails(to: [])
        }
        let continuation = profile == .gptOSS
            ? sessionContinuation.begin(messages: messages, tools: tools, instructions: instructions,
                                     reasoningEffort: effort) : nil
        if continuation?.canReuseSession != true {
            // Rebuild on edits, scope changes and unverified completions. For an exact
            // continuation MLX reconciles the new prompt with its live token cache.
            session = ChatSession(
                model,
                instructions: instructions,
                history: Array(messages.dropLast()),
                speculativeDecoding: session.speculativeDecoding,
                generateParameters: session.generateParameters,
                components: session.components,
                processing: session.processing,
                additionalContext: session.additionalContext,
                tools: tools,
                toolDispatch: nil
            )
        }
        // AgentLoop owns every tool execution. MLX must only surface calls.
        session.generateParameters.toolCallPolicy = .init(recovery: .disabled, validation: .strict)
        let upstream = session.streamDetails(to: [pending])
        guard let continuation else { return upstream }
        return sessionContinuation.observe(upstream, request: continuation.request)
    }

    func reset(history: [AIChatMessage]) async throws {
        sessionContinuation.invalidate()
        // The next structured request carries the host's complete transcript. Drop cached
        // messages immediately on scope changes while retaining the loaded model weights.
        session = ChatSession(model, generateParameters: profile.generationParameters,
                              additionalContext: profile.additionalContext)
    }
}
