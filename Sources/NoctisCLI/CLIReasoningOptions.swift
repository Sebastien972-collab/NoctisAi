// Created by Sébastien DAGUIN

import Foundation
import Noctis
import NoctisAgent

struct CLIReasoningOptions {
    let arguments: [String]
    let effort: ReasoningEffort
    let wasSpecified: Bool

    init(arguments: [String]) throws {
        var remaining: [String] = []
        var selected: ReasoningEffort?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" {
                // The separator protects literal prompt tokens, including --reasoning.
                guard let command = remaining.first,
                      ["ask", "search", "--search", "summarize", "explain"].contains(command) else {
                    throw NoctisAgent.AgentError.invalidArguments
                }
                remaining.append(contentsOf: arguments.dropFirst(index + 1))
                break
            }
            if argument == "--reasoning" {
                guard selected == nil, index + 1 < arguments.count,
                      let value = Self.parse(arguments[index + 1]) else {
                    throw NoctisAgent.AgentError.invalidArguments
                }
                selected = value
                index += 2
                continue
            }
            if argument.hasPrefix("--"), !argument.contains(where: \.isWhitespace),
               !Self.existingOptions.contains(argument) {
                throw NoctisAgent.AgentError.invalidArguments
            }
            remaining.append(argument)
            index += 1
        }
        self.arguments = remaining
        self.effort = selected ?? .automatic
        self.wasSpecified = selected != nil
    }

    private static let existingOptions: Set<String> = [
        "--workspace", "--help", "--version", "--search", "--check", "--dev", "--rollback"
    ]

    static func parse(_ value: String) -> ReasoningEffort? {
        value == "auto" ? .automatic : ReasoningEffort(rawValue: value)
    }

    static func title(_ effort: ReasoningEffort) -> String {
        switch effort {
        case .automatic:
            String(localized: "console.reasoning.automatic", defaultValue: "Automatique", bundle: .module)
        case .fast:
            String(localized: "console.reasoning.fast", defaultValue: "Rapide", bundle: .module)
        case .balanced:
            String(localized: "console.reasoning.balanced", defaultValue: "Équilibré", bundle: .module)
        case .deep:
            String(localized: "console.reasoning.deep", defaultValue: "Approfondi", bundle: .module)
        }
    }

    static func status(selected: ReasoningEffort, resolved: ReasoningEffort? = nil) -> String {
        let name = title(selected)
        if selected == .automatic, let resolved {
            let resolvedName = title(resolved)
            return String(localized: "console.reasoning.resolved",
                          defaultValue: "Raisonnement : \(name) → \(resolvedName)",
                          bundle: .module)
        }
        return String(localized: "console.reasoning.selected", defaultValue: "Raisonnement : \(name)", bundle: .module)
    }

    static func display(_ message: String) {
        FileHandle.standardError.write(Data((TerminalMarkdown.sanitized(message) + "\n").utf8))
    }
}
