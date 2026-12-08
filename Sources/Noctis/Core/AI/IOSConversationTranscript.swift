// Created by Sébastien DAGUIN
import Foundation
import NoctisAgent

/// Archives full host history even when AgentLoop shortens its model context.
struct IOSConversationTranscript: Sendable {
    private var messages: [ChatMessage]
    private var transcript: RunTranscript

    init(history: [ChatMessage], prompt: String) {
        messages = history + [.user(prompt)]
        transcript = RunTranscript(initial: messages)
    }

    var completed: Bool { transcript.completed }

    mutating func observe(_ event: StreamEvent) {
        switch event.kind {
        case let .iterationCompleted(usage, iteration, history):
            guard case .assistant = history.last else { return }
            if let assistant = history.last { messages.append(assistant) }
            transcript.observe(StreamEvent(kind: .iterationCompleted(
                usage: usage, iteration: iteration, history: messages
            )))
        case let .toolCallCompleted(id, name, result):
            messages.append(.tool(id: id, name: name, content: result.content))
            transcript.observe(event)
        case let .finished(usage, content, reason, finalHistory):
            // A buffered Web answer is published atomically at finish, without an
            // intermediate iterationCompleted. Keep that assistant turn in the app's transcript.
            if reason == .completed, case .tool = messages.last,
               let final = finalHistory.last, case .assistant(let answer) = final, answer.toolCalls.isEmpty {
                messages.append(final)
            }
            let history = (try? messages.sanitizedTerminalHistory(finalContent: content)) ?? messages
            transcript.observe(StreamEvent(kind: .finished(
                tokenUsage: usage, content: content, reason: reason, history: history
            )))
        default:
            transcript.observe(event)
        }
    }

    func settled(error: (any Error)?) -> [ChatMessage] {
        transcript.final ?? transcript.interrupted(error: error)
    }
}

extension IOSConversationTranscript {
    static func collect(
        _ events: AsyncThrowingStream<StreamEvent, Error>, prompt: String, history: [ChatMessage],
        output: AsyncThrowingStream<AIResponseEvent, Error>.Continuation
    ) async -> (IOSConversationTranscript, (any Error)?) {
        var transcript = IOSConversationTranscript(history: history, prompt: prompt)
        var presentation = AIResponseEventMapper()
        var terminalError: (any Error)? = IOSModelServiceError.incompleteResponse
        do {
            for try await event in events {
                transcript.observe(event)
                for value in presentation.events(for: event) { output.yield(value) }
                if case .finished(_, _, let reason, _) = event.kind { terminalError = completionError(reason) }
            }
            return (transcript, terminalError)
        } catch { return (transcript, error) }
    }

    static func preservesPriorHistory(_ error: (any Error)?) -> Bool {
        switch error as? MLXModelServiceError {
        case .contextLimit, .modelNotLoaded, .generationInProgress, .sessionInvalidated: true
        default: error as? AgentError == .contextLimit
        }
    }

    private static func completionError(_ reason: FinishReason?) -> (any Error)? {
        switch reason {
        case .completed: nil
        case .maxIterationsReached: MLXModelServiceError.toolLimit
        case .tokenBudgetExceeded: MLXModelServiceError.responseLimit
        default: IOSModelServiceError.incompleteResponse
        }
    }
}
