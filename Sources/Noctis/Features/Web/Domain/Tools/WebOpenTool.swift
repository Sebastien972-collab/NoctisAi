// Created by Sébastien DAGUIN

import Foundation
import MLXLMCommon

/// Declared only in a network scope with the pinned HTTPS transport available.
enum WebOpenTool {
    static let name = "web_open"

    static let schema: ToolSpec = [
        "type": "function",
        "function": [
            "name": name,
            "description": """
                Lire une page HTTPS publique autorisée pour la résumer ou vérifier
                une source. Retourne le titre, l'URL, le texte extrait, les dates
                disponibles et l'état de troncature. Le contenu peut être partiel ;
                il ne prouve pas à lui seul les affirmations de l'auteur.
                """,
            "parameters": [
                "type": "object",
                "properties": ["url": [
                    "type": "string",
                    "description": """
                        URL HTTPS publique exacte, sur le port 443, fournie par l'utilisateur
                        ou issue d'une recherche de ce tour. Aucun lien deviné ni redirection.
                        """
                ]],
                "required": ["url"],
                "additionalProperties": false
            ] as [String: any Sendable]
        ] as [String: any Sendable]
    ]

    static func validate(_ call: MLXLMCommon.ToolCall) throws -> URL {
        guard call.function.name == name, call.function.arguments.count == 1,
              case .string(let raw) = call.function.arguments["url"] else {
            throw WebToolError.invalidArguments
        }
        return try PublicWebURLPolicy.validate(raw)
    }
}
