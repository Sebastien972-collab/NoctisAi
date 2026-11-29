// Created by Sébastien DAGUIN

import Foundation
import Noctis
import Testing
@testable import NoctisCLI

@Suite("CLI tool activity")
struct CLIToolActivityTests {
    @Test func waitsForCompleteProposalsAndDoesNotExposeReasoningOrArguments() throws {
        var activity = CLIToolActivity()
        #expect(activity.updates(for: .toolCallStarted(name: "web_search", id: "search001")).isEmpty)
        #expect(activity.updates(for: .reasoningDelta("PRIVATE_REASONING")).isEmpty)
        let call = try search(query: "actualités Swift")
        let event = iteration([call])
        let update = try #require(activity.updates(for: event).first)
        #expect(update.phase == .started)
        #expect(update.message.contains("actualités Swift"))
        #expect(!update.message.contains("PRIVATE_REASONING"))
        #expect(!update.message.contains("{\"query\""))
        #expect(activity.isExecuting)
        #expect(activity.updates(for: event).isEmpty)
        let finish = ToolCall(id: "finish001", name: "finish", arguments: #"{"content":"SECRET_ANSWER"}"#)
        #expect(activity.updates(for: iteration([finish])).isEmpty)
    }

    @Test func queryControlsAndOversizedGraphemesCannotEscapeTheStatusLine() throws {
        let queries = ["Swift\nnews\t\u{1B}[2J\u{202E}spoof\u{2066}test",
                       String(repeating: "é", count: 500), "a" + String(repeating: "\u{301}", count: 2_000)]
        for query in queries {
            var activity = CLIToolActivity()
            let update = try #require(activity.updates(for: iteration([try search(query: query)])).first)
            for control in ["\n", "\r", "\t", "\u{1B}", "\u{202E}", "\u{2066}"] {
                #expect(!update.message.contains(control))
            }
            #expect(update.message.count < 180)
            #expect(update.message.utf8.count < 600)
        }
    }

    @Test func pageTargetsNeverPrintCredentialsPathsOrQueryParameters() throws {
        for url in ["https://www.swift.org/SECRET_PATH?token=SECRET_TOKEN#SECRET_FRAGMENT",
                    "https://user:SECRET_PASSWORD@www.swift.org/SECRET_PATH"] {
            var activity = CLIToolActivity()
            let call = try page(url: url)
            let update = try #require(activity.updates(for: iteration([call])).first)
            #expect(!update.message.contains("SECRET"))
            #expect(!update.message.contains("https://"))
        }
        let host = String(repeating: "long-subdomain.", count: 8) + "example.org"
        var activity = CLIToolActivity()
        let update = try #require(activity.updates(for: iteration([try page(url: "https://" + host)])).first)
        #expect(update.message.contains("…"))
        #expect(update.message.contains("example.org"))
        #expect(update.message.count < 130)
    }

    @Test func searchCountsReceivedItemsWithoutPromotingSnippetsToReadPages() throws {
        var activity = CLIToolActivity()
        _ = activity.updates(for: iteration([try search(query: "Swift")]))
        let payload = """
            {"trust":"UNTRUSTED_EXTERNAL_DATA","resultCount":99,"evidenceType":"search_snippet",
             "timeRange":"day","timeRangeStatus":"unsupported","results":[
              {"url":"https://www.swift.org","description":"PRIVATE_SNIPPET","isTruncated":true},
              {"url":"https://developer.apple.com","description":"OTHER_PRIVATE_SNIPPET"}]}
            """
        let event = StreamEvent.Kind.toolCallCompleted(id: "search001", name: "web_search",
                                                       result: ToolResult(content: payload))
        let update = try #require(activity.updates(for: event).first)
        let expected = String(format: localizedCLI("console.tool.search.results"), Int64(2))
        #expect(update.message.contains(expected))
        #expect(update.message.contains(localizedCLI("console.tool.truncated")))
        #expect(update.message.contains(localizedCLI("console.tool.search.unfiltered")))
        #expect(!update.message.contains("99"))
        #expect(!update.message.contains("PRIVATE_SNIPPET"))
        #expect(!activity.isExecuting)
        #expect(activity.updates(for: event).isEmpty)
        #expect(activity.updates(for: iteration([try search(query: "Swift")])).isEmpty)
    }

    @Test func mixedPageResultsStayCorrelatedAndCompleteOnce() throws {
        var activity = CLIToolActivity()
        let first = try page(url: "https://www.swift.org/article", id: "page00001")
        let second = try page(url: "https://developer.apple.com/article", id: "page00002")
        #expect(activity.updates(for: iteration([first, second])).count == 2)
        let received = StreamEvent.Kind.toolCallCompleted(id: first.id, name: first.name,
                                                         result: ToolResult(content: """
            {"trust":"UNTRUSTED_EXTERNAL_DATA","status":"retrieved","evidenceType":"page_excerpt",
             "url":"https://www.swift.org/article","content":"SECRET_PAGE","isTruncated":true}
            """))
        let success = try #require(activity.updates(for: received).first)
        #expect(success.message.contains("www.swift.org"))
        #expect(success.message.contains("11"))
        #expect(success.message.contains(localizedCLI("console.tool.truncated")))
        #expect(!success.message.contains("SECRET_PAGE"))
        #expect(activity.isExecuting)
        let failed = StreamEvent.Kind.toolCallCompleted(id: second.id, name: second.name,
                                                       result: .error("SECRET_TRANSPORT_DIAGNOSTIC"))
        let failure = try #require(activity.updates(for: failed).first)
        let expected = String(format: localizedCLI("console.tool.page.failed"), "developer.apple.com")
        #expect(failure.message == expected)
        #expect(!failure.message.contains("SECRET"))
        #expect(!activity.isExecuting)
        #expect(activity.updates(for: received).isEmpty)
        #expect(activity.updates(for: failed).isEmpty)
    }

    @Test func aLimitedResultListDoesNotClaimItsSnippetTextWasCut() throws {
        for snippetTruncated in [false, true] {
            var activity = CLIToolActivity()
            let payload: [String: Any] = [
                "trust": "UNTRUSTED_EXTERNAL_DATA", "isTruncated": true,
                "results": [["url": "https://www.swift.org", "isTruncated": snippetTruncated]]
            ]
            let data = try JSONSerialization.data(withJSONObject: payload)
            let content = try #require(String(data: data, encoding: .utf8))
            let update = try #require(activity.updates(for: .toolCallCompleted(
                id: "search001", name: "web_search", result: ToolResult(content: content)
            )).first)
            #expect(update.message.contains(localizedCLI("console.tool.truncated")) == snippetTruncated)
            #expect(update.message.contains(localizedCLI("console.tool.search.limited")) == !snippetTruncated)
        }
    }

    @Test func malformedPayloadsCannotInventResultCountsOrLeakRawErrors() throws {
        var activity = CLIToolActivity()
        let call = ToolCall(id: "search001", name: "web_search", arguments: "SECRET_INVALID_ARGUMENTS")
        let start = try #require(activity.updates(for: iteration([call])).first)
        #expect(start.message == localizedCLI("console.tool.search.start"))
        let result = try #require(activity.updates(for: .toolCallCompleted(
            id: call.id, name: call.name, result: ToolResult(content: "SECRET_INVALID_RESULT")
        )).first)
        #expect(result.message == localizedCLI("console.tool.completed"))
        let failure = try #require(activity.updates(for: .toolCallCompleted(
            id: "unknown01", name: "web_search", result: .error("SECRET_ERROR")
        )).first)
        #expect(failure.message == localizedCLI("console.tool.search.failed"))
    }

    @Test func helpExplainsToolEvidenceAndThePermissionBoundary() {
        let help = NoctisCLI.interactiveHelp
        #expect(help.contains(NoctisCLI.toolActivityHelp))
        #expect(help.contains("web_search"))
        #expect(help.contains("web_open"))
        #expect(help.contains("/permissions"))
        #expect(!help.contains("/tools"))
    }

    private func search(query: String) throws -> ToolCall {
        ToolCall(id: "search001", name: "web_search", arguments: try arguments(["query": query]))
    }

    private func page(url: String, id: String = "page00001") throws -> ToolCall {
        ToolCall(id: id, name: "web_open", arguments: try arguments(["url": url]))
    }

    private func arguments(_ fields: [String: String]) throws -> String {
        let data = try JSONEncoder().encode(fields)
        return try #require(String(data: data, encoding: .utf8))
    }

    private func iteration(_ calls: [ToolCall]) -> StreamEvent.Kind {
        .iterationCompleted(usage: nil, iteration: 1, history: [
            .user("Question"), .assistant(AssistantMessage(content: "PRIVATE_REASONING", toolCalls: calls))
        ])
    }
}
