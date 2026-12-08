//
//  WebSearchTool.swift
//  Noctis
//
//  Created by Sébastien DAGUIN on 03/11/2026.
//


import MLXLMCommon

enum WebSearchTool {

    static let name = "web_search"

    static let schema: ToolSpec = [
        "type": "function",
        "function": [
            "name": name,
            "description": """
                Trouver des sources publiques pour une actualité, une vérification
                ou une recherche demandée. Retourne des titres, URL et extraits
                indexés, avec les dates disponibles, pas le texte intégral des pages.
                Sélectionner les sources à lire avant de synthétiser.
                """,
            "parameters": [
                "type": "object",
                "properties": [
                    "query": [
                        "type": "string",
                        "description": "Mots-clés ciblés : sujet, termes distinctifs et période demandée."
                    ] as [String: any Sendable],
                    "category": [
                        "type": "string",
                        "enum": ["general", "news"],
                        "description": "Utiliser news pour une revue de presse ou pour chercher des articles d’actualité."
                    ] as [String: any Sendable],
                    "time_range": [
                        "type": "string",
                        "enum": ["day", "month", "year"],
                        "description": """
                            Filtre temporel facultatif : day vise environ 24 heures,
                            month un mois, year un an. Dépend des moteurs ; vérifier
                            la date de publication reçue, sans la déduire du filtre.
                            """
                    ] as [String: any Sendable]
                ],
                "required": ["query"],
                "additionalProperties": false
            ] as [String: any Sendable]
        ] as [String: any Sendable]
    ]
}
