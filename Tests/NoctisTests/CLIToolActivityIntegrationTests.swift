// Created by Sébastien DAGUIN

import Darwin
import Foundation
import Testing
@testable import Noctis
@testable import NoctisCLI

@Suite("CLI tool activity integration", .timeLimit(.minutes(1)))
struct CLIToolActivityIntegrationTests {
    @Test func nativeWebActivityShowsObservedResultsWithoutLeakingToolData() async throws {
        let result = try await #require(processExitsWith: .failure,
                                       observing: [\.standardOutputContent, \.standardErrorContent]) {
            do { try await runWebActivityScenario(); exit(73) } catch {
                FileHandle.standardError.write(Data("Activity scenario failed: \(String(reflecting: error))\n".utf8))
                exit(74)
            }
        }
        let output = try #require(String(bytes: result.standardOutputContent, encoding: .utf8))
        let errors = try #require(String(bytes: result.standardErrorContent, encoding: .utf8))
        #expect(result.exitStatus == .exitCode(73), "CLI subprocess diagnostics:\n\(errors)")
        #expect(output.components(separatedBy: "ACTUAL_SEARCH_QUERY").count == 2)
        #expect(output.contains(String(format: localizedCLI("console.tool.search.results"), Int64(2))))
        let receipt = String(format: localizedCLI("console.tool.page.received"), "www.swift.org", Int64(19))
        #expect(output.components(separatedBy: receipt).count == 2)
        #expect(output.contains(String(format: localizedCLI("console.tool.page.failed"), "developer.apple.com")))
        #expect(output.contains(localizedCLI("console.tool.truncated")))
        #expect(output.contains("FINAL_ANSWER"))
        #expect(!(output + errors).contains("SECRET"))
        #expect(!(output + errors).contains("PRIVATE_ANALYSIS"))
        #expect(!(output + errors).contains("\u{1B}"))
        #expect(errors.components(separatedBy: localizedCLI("console.progress.waiting")).count == 5)
    }

    @Test func cancelledPageReadDoesNotPrintAReceiptOrLeaveProgressRunning() async throws {
        let result = try await #require(processExitsWith: .failure,
                                       observing: [\.standardOutputContent, \.standardErrorContent]) {
            do { try await runCancelledActivityScenario(); exit(73) } catch {
                let message = "Cancellation scenario failed: \(String(reflecting: error))\n"
                FileHandle.standardError.write(Data(message.utf8))
                exit(74)
            }
        }
        let output = try #require(String(bytes: result.standardOutputContent, encoding: .utf8))
        let errors = try #require(String(bytes: result.standardErrorContent, encoding: .utf8))
        #expect(result.exitStatus == .exitCode(73), "CLI subprocess diagnostics:\n\(errors)")
        #expect(output.contains("www.swift.org"))
        #expect(!output.contains(localizedCLI("console.tool.completed")))
        let receipt = String(format: localizedCLI("console.tool.page.received"), "www.swift.org", Int64(19))
        #expect(!output.contains(receipt))
        #expect(!output.contains("SECRET_PAGE_CONTENT"))
        #expect(!output.contains("FINAL_ANSWER"))
        #expect(!(output + errors).contains("\u{1B}"))
    }
}

private func runWebActivityScenario() async throws {
    setenv("NO_COLOR", "1", 1)
    let fixture = try await ReliabilityFixture([
        [.call("web_search", "search001", ["query": .string("ACTUAL_SEARCH_QUERY")])],
        [.call("web_open", "page00001", ["url": .string(CLIActivitySearch.first)])],
        [.call("web_open", "page00002", ["url": .string(CLIActivitySearch.second)])],
        [.generation(.reasoning("PRIVATE_ANALYSIS")), .text("FINAL_ANSWER")]
    ], workspaceEnabled: false, profile: .gptOSS, searchService: CLIActivitySearch(), pageService: CLIActivityPages())
    defer { fixture.cleanup() }
    let progress = CLIResponseProgress()
    _ = try await progress.track {
        try await NoctisApplication.renderAgent(fixture.agent, prompt: "Recherche", history: [],
                                                console: ConsoleInterface(), progress: progress)
    }
}

private func runCancelledActivityScenario() async throws {
    setenv("NO_COLOR", "1", 1)
    let (started, signal) = AsyncStream<Bool>.makeStream()
    let fixture = try await ReliabilityFixture([
        [.call("web_open", "page00001", ["url": .string(CLIActivitySearch.first)])]
    ], workspaceEnabled: false, pageService: CLIActivitySuspendingPage(signal: signal))
    defer { fixture.cleanup() }
    let capture = ResponseProgressCapture()
    let progress = CLIResponseProgress(animated: false, output: { capture.append($0) })
    let rendering = Task {
        defer { signal.finish() }
        return try await progress.track {
            try await NoctisApplication.renderAgent(fixture.agent, prompt: CLIActivitySearch.first, history: [],
                                                    console: ConsoleInterface(), progress: progress)
        }
    }
    defer { rendering.cancel() }
    for await _ in started { break }
    rendering.cancel()
    await #expect(throws: CancellationError.self) { _ = try await rendering.value }
    _ = await fixture.agent.settledHistory()
    let stopped = capture.read()
    progress.tick()
    progress.update(.waiting)
    #expect(capture.read() == stopped)
}

private struct CLIActivitySearch: WebSearchService {
    static let first = "https://www.swift.org/article?tracking=SECRET_QUERY"
    static let second = "https://developer.apple.com/article"
    func search(query: String) async throws -> [SearchResult] {
        try [Self.first, Self.second].map { value in
            SearchResult(title: "SECRET_TITLE", url: try #require(URL(string: value)), content: "SECRET_SNIPPET")
        }
    }
}

private struct CLIActivityPages: WebPageService {
    func open(url: URL) async throws -> WebPage {
        if url.host == "developer.apple.com" {
            throw URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: "SECRET_ERROR"])
        }
        return WebPage(url: url.absoluteString, title: "SECRET_TITLE", content: "SECRET_PAGE_CONTENT",
                       isTruncated: true)
    }
}

private struct CLIActivitySuspendingPage: WebPageService {
    let signal: AsyncStream<Bool>.Continuation
    func open(url: URL) async throws -> WebPage {
        signal.yield(true)
        signal.finish()
        try await Task.sleep(for: .seconds(30))
        return WebPage(url: url.absoluteString, title: "SECRET_TITLE", content: "SECRET_PAGE_CONTENT",
                       isTruncated: false)
    }
}
