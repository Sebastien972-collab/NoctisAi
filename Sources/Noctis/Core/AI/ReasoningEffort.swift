// Created by Sébastien DAGUIN

import Foundation

/// A request preference. Providers map it to their supported reasoning controls.
public enum ReasoningEffort: String, CaseIterable, Codable, Hashable, Sendable {
    case automatic
    case fast
    case balanced
    case deep

    /// A deterministic FR/EN heuristic, not a model-based complexity assessment.
    /// Only the user's current prompt is considered; tool output cannot change the mode.
    public func resolved(for prompt: String) -> ReasoningEffort {
        guard self == .automatic else { return self }
        let text = prompt.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let transformations = ["traduis", "traduire", "translate", "reformule", "reformuler", "rewrite",
                               "corrige l'orthographe", "corrige l’orthographe", "corrige orthographe",
                               "correct the spelling"]
        if Self.matches(transformations, in: text, atStart: true) { return .fast }
        let deepSignals = ["architecture", "fuite memoire", "memory leak", "deadlock", "race condition",
                           "debug", "demontre", "demonstration", "prove", "proof", "strategie", "strategy",
                           "analyse approfondie", "in-depth", "audit"]
        if Self.matches(deepSignals, in: text) { return .deep }
        let balancedSignals = ["compare", "comparaison", "comparison", "analyse", "analyze",
                               "avantages", "trade-off", "tradeoff", "actualite", "news", "recherche",
                               "research", "synthese", "synthesis"]
        if text.count >= 2_000 || Self.matches(balancedSignals, in: text) { return .balanced }
        return .fast
    }

    private static func matches(_ phrases: [String], in text: String, atStart: Bool = false) -> Bool {
        phrases.contains { phrase in
            let pattern = (atStart ? "^" : "\\b") + NSRegularExpression.escapedPattern(for: phrase) + "\\b"
            return text.range(of: pattern, options: .regularExpression) != nil
        }
    }
}
