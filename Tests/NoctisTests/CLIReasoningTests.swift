// Created by Sébastien DAGUIN

import Darwin
import Foundation
import Testing
import NoctisAgent
@testable import Noctis
@testable import NoctisCLI

@Suite("CLI reasoning selection", .timeLimit(.minutes(1)))
struct CLIReasoningTests {
    @Test func parsesReasoningBeforeOrAfterTheCommand() throws {
        let expected = NoctisCLI.Command.task("Bonjour", nil, reasoningEffort: .deep)
        for arguments in [
            ["--reasoning", "deep", "ask", "Bonjour"],
            ["ask", "--reasoning", "deep", "Bonjour"],
            ["ask", "Bonjour", "--reasoning", "deep"]
        ] {
            #expect(try NoctisCLI.command(arguments: arguments) == expected)
        }
        #expect(try NoctisCLI.command(arguments: ["--reasoning", "fast"]) == .chat(nil, reasoningEffort: .fast))
        #expect(try NoctisCLI.command(arguments: ["--workspace", "/tmp", "--reasoning", "balanced"])
                == .chat("/tmp", reasoningEffort: .balanced))
        for alias in ["auto", "automatic"] {
            #expect(try NoctisCLI.command(arguments: ["ask", "Bonjour", "--reasoning", alias])
                    == .task("Bonjour", nil, reasoningEffort: .automatic))
        }
    }

    @Test func reasoningPreservesEveryDirectCommandScope() throws {
        for arguments in [["ask", "Question"], ["search", "Swift", "MLX"], ["--search", "Swift MLX"],
                          ["review"], ["explain", "Package.swift"], ["summarize", "https://example.com"]] {
            let original = try NoctisCLI.command(arguments: arguments)
            guard case .task(let prompt, let workspace, _) = original else {
                Issue.record("Expected a direct command")
                continue
            }
            #expect(try NoctisCLI.command(arguments: arguments + ["--reasoning", "balanced"])
                    == .task(prompt, workspace, reasoningEffort: .balanced))
        }
    }

    @Test func preservesPromptTextAndExplicitLiteralArguments() throws {
        let prompt = "Explique le paramètre --reasoning fast sans changer le mode."
        #expect(try NoctisCLI.command(arguments: ["ask", prompt]) == .task(prompt, nil))
        #expect(try NoctisCLI.command(arguments: ["ask", "--reasoning est une option à expliquer"])
                == .task("--reasoning est une option à expliquer", nil))
        #expect(try NoctisCLI.command(arguments: ["ask", prompt, "--reasoning", "deep"])
                == .task(prompt, nil, reasoningEffort: .deep))
        #expect(try NoctisCLI.command(arguments: ["ask", "--", "--reasoning", "deep"])
                == .task("--reasoning deep", nil))
        #expect(try NoctisCLI.command(arguments: ["--reasoning", "fast", "ask", "--", "--reasoning", "deep"])
                == .task("--reasoning deep", nil, reasoningEffort: .fast))
    }

    @Test func rejectsInvalidOptionsBeforeAnyExecution() {
        for arguments in [
            ["--reasoning"], ["--reasoning", "turbo"], ["ask", "Bonjour", "--reasoning"],
            ["ask", "--reasoning", "deep"], ["ask", "Bonjour", "--reasoning", "fast", "--reasoning", "deep"],
            ["--reasoning", "fast", "doctor"], ["--help", "--reasoning", "fast"],
            ["ask", "Bonjour", "--reasoning=fast"], ["ask", "Bonjour", "--reasoning", "fast", "--typo"],
            ["--workspace", "--reasoning", "fast"]
        ] {
            #expect(throws: NoctisAgent.AgentError.invalidArguments) { try NoctisCLI.command(arguments: arguments) }
        }
    }

    @Test func oneShotForwardsExplicitEffortWithoutChangingResponseOutput() async throws {
        let result = try await #require(processExitsWith: .success,
                                       observing: [\.standardOutputContent, \.standardErrorContent]) {
            let service = ReasoningCLIService()
            let succeeded = await NoctisApplication(modelService: service, reasoningEffort: .deep)
                .runOnce(prompt: "Bonjour")
            #expect(succeeded)
            #expect(await service.efforts == [.deep])
            #expect(await service.loadCount == 1)
        }
        let output = try #require(String(bytes: result.standardOutputContent, encoding: .utf8))
        let errorOutput = try #require(String(bytes: result.standardErrorContent, encoding: .utf8))
        #expect(output.contains("Réponse test"))
        #expect(!output.contains("Raisonnement interne du test"))
        #expect(!output.contains(CLIReasoningOptions.status(selected: .deep)))
        #expect(errorOutput.contains(CLIReasoningOptions.status(selected: .deep)))
    }

    @Test func interactiveSelectionAppliesToNextTurnWithoutReloadingOrClearingHistory() async throws {
        try await #require(processExitsWith: .success) {
            let service = ReasoningCLIService()
            try await runReasoningCLI(input: """
                /reasoning
                /reasoning deep
                Bonjour
                /reasoning fast
                Deuxième question
                /clear
                /reasoning auto
                Bonjour
                /exit

                """, service: service)
            #expect(await service.efforts == [.deep, .fast, ReasoningEffort.automatic.resolved(for: "Bonjour")])
            #expect(await service.prompts == ["Bonjour", "Deuxième question", "Bonjour"])
            #expect(await service.loadCount == 1)
            #expect(await service.resetCount == 1)
        }
    }

    @Test func invalidInteractiveSelectionKeepsPreviousModeAndDoesNotReachTheModel() async throws {
        try await #require(processExitsWith: .success) {
            let service = ReasoningCLIService()
            try await runReasoningCLI(input:
                "/reasoning deep\n/reasoning turbo\n/reasoning balanced extra\nQuestion\n/exit\n", service: service)
            #expect(await service.efforts == [.deep])
            #expect(await service.prompts == ["Question"])
        }
    }

    @Test func inspectingAndChangingReasoningDoesNotLoadTheModel() async throws {
        try await #require(processExitsWith: .success) {
            let service = ReasoningCLIService()
            try await runReasoningCLI(input: "/reasoning\n/reasoning deep\n/reasoning turbo\n/exit\n", service: service)
            #expect(await service.loadCount == 0)
            #expect(await service.efforts.isEmpty)
        }
    }
}

private func runReasoningCLI(input: String, service: ReasoningCLIService) async throws {
    let isChild = ExitTest.current != nil
    try #require(isChild)
    let pipe = Pipe()
    try #require(dup2(pipe.fileHandleForReading.fileDescriptor, STDIN_FILENO) >= 0)
    try pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
    try pipe.fileHandleForWriting.close()
    await NoctisApplication(modelService: service).run()
}

private actor ReasoningCLIService: AIModelService {
    private(set) var efforts: [ReasoningEffort] = []
    private(set) var prompts: [String] = []
    private(set) var loadCount = 0
    private(set) var resetCount = 0

    func load() async throws { loadCount += 1 }
    func resetConversation(history: [AIChatMessage]) async throws { resetCount += 1 }
    func cancelGeneration() async {}

    func generate(prompt: String) async throws -> AsyncThrowingStream<String, Error> {
        throw NoctisAgent.AgentError.invalidArguments
    }

    func withResponse(prompt: String,
                      consume: @Sendable (AsyncThrowingStream<String, Error>) async throws -> Void) async throws {
        throw NoctisAgent.AgentError.invalidArguments
    }

    func withResponseEvents(
        prompt: String, reasoningEffort: ReasoningEffort,
        consume: @Sendable (AsyncThrowingStream<AIResponseEvent, Error>) async throws -> Void
    ) async throws {
        efforts.append(reasoningEffort)
        prompts.append(prompt)
        let stream = AsyncThrowingStream<AIResponseEvent, Error> { output in
            output.yield(.reasoningDelta("Raisonnement interne du test"))
            output.yield(.textDelta("Réponse test"))
            output.finish()
        }
        try await consume(stream)
    }
}
