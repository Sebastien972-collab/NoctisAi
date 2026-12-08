//
// NoctisToolRegistry.swift
// Noctis
//
// Created by Sébastien DAGUIN.
//

import Foundation
import MLXLMCommon
import NoctisAgent

/// One immutable capability snapshot drives instructions,
/// MLX schemas and dispatch per turn.
struct NoctisToolRegistry: Sendable {

    struct Entry: Sendable {
        let name: String
        let description: String
        let usage: String
        let schema: ToolSpec
    }

    let entries: [Entry]
    let workspace: ToolRegistry?
    let hasWorkspace: Bool

    init(
        workspace: ToolRegistry? = nil,
        allowsWebOpen: Bool = true
    ) {
        self.workspace = workspace
        hasWorkspace = workspace != nil

        if let workspace {
            entries = Self.workspaceEntries(workspace.schemas)
        } else {
            var webEntries = [
                Self.entry(
                    schema: WebSearchTool.schema,
                    usage: """
                    Permission réseau de la session.
                    SearXNG configuré, disponibilité non garantie.
                    Requête limitée à 300 caractères / 1200 octets.
                    Maximum 5 résultats ; filtre temporel facultatif.
                    N'envoyer aucun contenu local confidentiel.
                    """
                )
            ]

            if allowsWebOpen && PinnedHTTPClient.isAvailable {
                webEntries.append(
                    Self.entry(
                        schema: WebOpenTool.schema,
                        usage: """
                        Permission réseau uniquement.
                        Aucun accès au dossier local.
                        URL fournie par l'utilisateur ou issue
                        d'une recherche du même tour.
                        Les liens contenus dans une page
                        n'autorisent aucune nouvelle consultation.
                        HTTPS public sur le port 443.
                        Certificat TLS valide.
                        Aucune redirection ni ressource secondaire.
                        Maximum deux consultations simultanées
                        et quatre ouvertures par tour.
                        Au plus 2 Mio téléchargés et 20 000 caractères extraits.
                        Extrait fourni au modèle : au plus
                        3 000 caractères et 8 192 octets de contenu.
                        """
                    )
                )
            }

            entries = webEntries
        }
    }

    /// The agent runtime supplies only its permitted tools.
    /// Web capabilities are not exposed in workspace mode.
    init(agentTools: [AgentToolSchema]) {
        workspace = nil
        hasWorkspace = true
        entries = Self.workspaceEntries(agentTools)
    }

    var schemas: [ToolSpec] {
        entries.map(\.schema)
    }

    func permits(_ name: String) -> Bool {
        entries.contains { $0.name == name }
    }

    private static func workspaceEntries(
        _ tools: [AgentToolSchema]
    ) -> [Entry] {
        MLXModelService.agentSchemas(tools).map {
            entry(
                schema: $0,
                usage: """
                Uniquement si la demande nécessite
                de consulter le dossier autorisé par l'hôte.

                Lecture seule et chemins relatifs.

                Fichiers sensibles, liens et sorties
                de périmètre refusés.

                Aucun parcours automatique pour une salutation
                ou une question générale.

                Appels, lectures, recherches et résultats
                bornés par le runtime.

                Les erreurs et troncatures doivent être signalées.

                Aucun accès réseau dans ce contexte.
                """
            )
        }
    }

    private static func entry(
        schema: ToolSpec,
        usage: String
    ) -> Entry {
        let function = schema["function"]
            as? [String: any Sendable] ?? [:]

        return Entry(
            name: function["name"] as? String ?? "",
            description: function["description"] as? String ?? "",
            usage: usage,
            schema: schema
        )
    }
}

// MARK: - Tool Dispatcher

actor NoctisToolDispatcher {

    private let registry: NoctisToolRegistry
    private let local: ConversationToolDispatcher?
    private let web: WebToolDispatcher

    private let userPrompt: String
    private var remainingBytes: Int
    private var searches: Set<SearchKey> = []
    private var openedPages: Set<URL> = []
    private var remainingCalls = 8
    private struct SearchKey: Hashable {
        let query: String
        let range: String?
        let category: String
    }

    private var pageURLs: Set<String>

    init(
        registry: NoctisToolRegistry,
        web: WebToolDispatcher,
        userPrompt: String = "",
        maximumResultBytes: Int = 262_144
    ) {
        self.registry = registry
        self.web = web
        self.userPrompt = userPrompt
        self.remainingBytes = maximumResultBytes

        local = registry.workspace.map {
            ConversationToolDispatcher(registry: $0)
        }

        pageURLs = Self.userURLs(userPrompt)
    }

    func execute(
        _ call: MLXLMCommon.ToolCall
    ) async throws -> String {
        try Task.checkCancellation()

        guard registry.permits(call.function.name) else {
            throw WebToolError.unsupportedTool("unsupported")
        }

        guard remainingCalls > 0 else {
            if local != nil { throw AgentError.iterationLimit }
            return WebToolOutcome.failure(.searchLimit)
        }

        // MARK: Local tools

        if let local {
            remainingCalls -= 1

            let output = try await local.execute(call)

            // Preserve AgentRunKit error propagation.
            if let data = output.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(
                   with: data
               ) as? [String: String],
               object.count == 1,
               let code = object["error"],
               let error = NoctisAgent.AgentError(rawValue: code) {
                throw error
            }

            return try bounded(output)
        }

        remainingCalls -= 1
        do {
            if let refusal = try reserveWebCall(call) { return WebToolOutcome.failure(refusal) }
            let output = try await web.execute(call, userPrompt: userPrompt)
            try Task.checkCancellation()
            guard output.utf8.count <= remainingBytes else { return WebToolOutcome.failure(.searchLimit) }
            remainingBytes -= output.utf8.count
            if call.function.name == WebSearchTool.name { authorizeSearchResults(output) }
            return output
        } catch {
            return try WebToolOutcome.recover(error)
        }
    }

    /// Reserve before the first suspension so simultaneous proposals share the same turn limits.
    private func reserveWebCall(_ call: MLXLMCommon.ToolCall) throws -> WebToolOutcome.Code? {
        if call.function.name == WebOpenTool.name {
            let url = try WebOpenTool.validate(call)
            guard pageURLs.contains(url.absoluteString) else { return .accessDenied }
            guard !openedPages.contains(url) else { return .repeatedCall }
            guard openedPages.count < 4 else { return .searchLimit }
            openedPages.insert(url)
        } else {
            let arguments = try web.searchArguments(call, userPrompt: userPrompt)
            let query = arguments.query.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                                locale: Locale(identifier: "en_US_POSIX"))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let key = SearchKey(query: query, range: arguments.timeRange?.rawValue,
                                category: arguments.category.rawValue)
            guard !searches.contains(key) else { return .repeatedCall }
            guard searches.count < 3 else { return .searchLimit }
            searches.insert(key)
        }
        return nil
    }

    private func authorizeSearchResults(_ output: String) {
        guard let data = output.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(SearchPageURLs.self, from: data) else { return }
        for result in envelope.results.prefix(5) {
            if let url = try? PublicWebURLPolicy.validate(result.url) { pageURLs.insert(url.absoluteString) }
        }
    }

    private func bounded(_ output: String) throws -> String {
        guard output.utf8.count <= remainingBytes else { throw MLXModelServiceError.contextLimit }
        remainingBytes -= output.utf8.count
        return output
    }

    // MARK: - Search Result Models

    private struct SearchPageURL: Decodable {
        let url: String
    }

    private struct SearchPageURLs: Decodable {
        let results: [SearchPageURL]
    }

    // MARK: - User Authorized URLs

    private static func userURLs(
        _ prompt: String
    ) -> Set<String> {
        guard prompt.utf8.count <= 65_536,
              let detector = try? NSDataDetector(
                  types: NSTextCheckingResult.CheckingType.link.rawValue
              ) else {
            return []
        }

        let range = NSRange(
            prompt.startIndex..<prompt.endIndex,
            in: prompt
        )

        let matches = detector.matches(
            in: prompt,
            range: range
        )

        return Set(
            matches.prefix(32).compactMap { match in
                guard let raw = match.url?.absoluteString,
                      let url = try? PublicWebURLPolicy.validate(
                          raw
                      ) else {
                    return nil
                }

                return url.absoluteString
            }
        )
    }
}
