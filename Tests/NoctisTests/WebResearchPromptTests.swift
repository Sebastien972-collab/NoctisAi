// Created by Sébastien DAGUIN

import Foundation
import MLXLMCommon
import Testing
@testable import Noctis

@Suite("Web research evidence and temporal search contracts")
struct WebResearchPromptTests {
    @Test(arguments: [
        #"{"query":"Swift"}"#,
        #"{"query":"Swift","time_range":"day"}"#,
        #"{"query":"Swift","time_range":"month"}"#,
        #"{"query":"Swift","time_range":"year"}"#
    ])
    func searchSchemaAcceptsLegacyQueriesAndDeclaredRanges(_ arguments: String) {
        let parser = parseSearch(arguments)
        #expect(parser.toolCalls.map { $0.function.name } == [WebSearchTool.name])
        #expect(parser.rejectedToolCalls.isEmpty)
    }

    @Test(arguments: [
        #"{"time_range":"day"}"#,
        #"{"query":"Swift","time_range":"week"}"#,
        #"{"query":"Swift","time_range":7}"#,
        #"{"query":"Swift","time_range":null}"#,
        #"{"query":"Swift","extra":"day"}"#
    ])
    func searchSchemaRejectsUnsupportedOrMalformedFilters(_ arguments: String) {
        let parser = parseSearch(arguments)
        #expect(parser.toolCalls.isEmpty)
        #expect(parser.rejectedToolCalls.first?.reason == .invalidArguments)
    }

    @Test func webGuidancePreservesEvidenceAttributionAndDateUncertainty() {
        let instructions = NoctisToolInstructions.text(registry: NoctisToolRegistry())
        #expect(instructions.contains("Une date de publication absente reste inconnue."))
        #expect(instructions.contains("Distingue publication, événement et récupération"))
        #expect(instructions.contains("une opinion, une recommandation ou une hypothèse"))
        #expect(instructions.contains("n'est pas une annonce de l'entreprise citée."))
        #expect(instructions.contains("Une page inaccessible ne prouve pas que la source n'existe pas."))
        #expect(instructions.contains("Cite seulement les sources réellement utilisées"))
        // A text-size regression guard; the rendered-token limit remains enforced by the processor.
        #expect(instructions.utf8.count <= 5_000)
    }

    @Test func discoveryGuidanceDoesNotPromiseUnavailableReading() {
        let registry = NoctisToolRegistry(allowsWebOpen: false)
        let instructions = NoctisToolInstructions.text(registry: registry)
        #expect(instructions.contains("si la consultation est disponible"))
        #expect(instructions.contains("Si seuls des extraits sont disponibles, présente-les comme tels."))
        #expect(instructions.contains("n'est pas une annonce de l'entreprise citée."))
        #expect(instructions.contains("date de disponibilité absent du contenu reçu."))
        #expect(!instructions.contains(WebOpenTool.name))
        #expect(registry.schemas.count == 1)
        let empty = NoctisToolInstructions.text(registry: NoctisToolRegistry(agentTools: []))
        #expect(!empty.contains(WebSearchTool.name))
        #expect(!empty.contains("filtre day"))
    }

    private func parseSearch(_ arguments: String) -> ToolCallProcessor {
        let parser = ToolCallProcessor(format: .mistral, tools: [WebSearchTool.schema],
                                       toolCallPolicy: .init(validation: .strict))
        _ = parser.processChunk("[TOOL_CALLS]web_search[ARGS]\(arguments)")
        parser.processEOS()
        return parser
    }
}
