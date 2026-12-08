// Created by Sébastien DAGUIN

import Foundation
import MLXLMCommon
import os

/// Tracks the one public transcript that can continue the live Harmony session.
final class GPTOSSSessionContinuation: Sendable {
    struct Request: Sendable {
        let id = UUID()
        let messages: [Data]
        let tools: Data
        let instructions: String
        let reasoningEffort: ReasoningEffort
    }

    private enum NextMessage: Sendable {
        case user
        case tool(id: String, name: String)
    }

    private struct Pending: Sendable {
        let messages: [Data]
        let tools: Data
        let instructions: String
        let reasoningEffort: ReasoningEffort
        let next: NextMessage

        func matches(_ request: Request, result: Message) -> Bool {
            guard request.messages.dropLast().elementsEqual(messages), request.tools == tools,
                  request.instructions == instructions, request.reasoningEffort == reasoningEffort else { return false }
            switch next {
            case .user:
                return result["role"] as? String == "user"
            case .tool(let id, let name):
                return result["role"] as? String == "tool" && result["tool_call_id"] as? String == id
                    && result["name"] as? String == name
            }
        }
    }

    private struct State {
        var requestID: UUID?
        var pending: Pending?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func begin(messages: [MLXLMCommon.Chat.Message], tools: [ToolSpec], instructions: String,
               reasoningEffort: ReasoningEffort = .fast)
    -> (request: Request, canReuseSession: Bool)? {
        guard !messages.isEmpty,
              messages.allSatisfy({ $0.images.isEmpty && $0.videos.isEmpty && $0.audios.isEmpty }) else {
            invalidate()
            return nil
        }
        let rendered = DefaultMessageGenerator().generate(messages: messages)
        guard let signatures = try? rendered.map(Self.signature), let toolSignature = try? Self.signature(tools),
              let result = rendered.last else {
            invalidate()
            return nil
        }
        let request = Request(messages: signatures, tools: toolSignature, instructions: instructions,
                              reasoningEffort: reasoningEffort)
        return state.withLock {
            let canReuse = $0.pending?.matches(request, result: result) == true
            $0 = State(requestID: request.id)
            return (request, canReuse)
        }
    }

    func invalidate() {
        state.withLock { $0 = State() }
    }

    func observe(_ upstream: AsyncThrowingStream<Generation, Error>, request: Request)
    -> AsyncThrowingStream<Generation, Error> {
        AsyncThrowingStream { output in
            let task = Task {
                var content = ""
                var calls: [MLXLMCommon.ToolCall] = []
                var stoppedNormally = false
                var rejected = false
                do {
                    for try await event in upstream {
                        try Task.checkCancellation()
                        switch event {
                        case .chunk(let text): content += text
                        case .toolCall(let call): calls.append(call)
                        case .info(let info): stoppedNormally = info.stopReason == .stop
                        case .rejectedToolCall: rejected = true
                        case .reasoning, .steering: break
                        }
                        if case .terminated = output.yield(event) { throw CancellationError() }
                    }
                    try Task.checkCancellation()
                    if stoppedNormally && !rejected {
                        record(request: request, content: content, calls: calls)
                    }
                    output.finish()
                } catch {
                    invalidate(requestID: request.id)
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { termination in
                if case .cancelled = termination {
                    self.invalidate(requestID: request.id)
                    task.cancel()
                }
            }
        }
    }

    private func record(request: Request, content: String, calls: [MLXLMCommon.ToolCall]) {
        let next: NextMessage
        if calls.isEmpty, !content.isEmpty {
            next = .user
        } else if calls.count == 1, let call = calls.first, let id = call.id {
            next = .tool(id: id, name: call.function.name)
        } else {
            return
        }
        let assistant = MLXLMCommon.Chat.Message.assistant(content, toolCalls: calls.isEmpty ? nil : calls)
        let message = DefaultMessageGenerator().generate(message: assistant)
        guard let signature = try? Self.signature(message) else { return }
        let pending = Pending(messages: request.messages + [signature], tools: request.tools,
                              instructions: request.instructions, reasoningEffort: request.reasoningEffort,
                              next: next)
        state.withLock {
            guard $0.requestID == request.id else { return }
            $0.pending = pending
        }
    }

    private func invalidate(requestID: UUID) {
        state.withLock { if $0.requestID == requestID { $0 = State() } }
    }

    private static func signature(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
}
