// Created by Sébastien DAGUIN

import Foundation
import Noctis

/// Presentation of complete tool proposals and observed results, never model reasoning.
struct CLIToolActivity {
    enum Phase: Equatable { case started, completed }
    struct Update {
        let phase: Phase
        let message: String
    }
    private struct Call {
        let name: String
        let detail: String?
    }

    private var started: Set<String> = []
    private var completed: Set<String> = []
    private var pending: [String: Call] = [:]
    var isExecuting: Bool { !pending.isEmpty }

    mutating func updates(for event: StreamEvent.Kind) -> [Update] {
        switch event {
        case let .iterationCompleted(_, _, history):
            guard case let .assistant(message) = history.last else { return [] }
            return message.toolCalls.compactMap { call in
                guard call.name != "finish", !completed.contains(call.id), started.insert(call.id).inserted else {
                    return nil
                }
                let detail = Self.detail(name: call.name, arguments: call.arguments)
                let displayed = Call(name: call.name, detail: detail)
                pending[call.id] = displayed
                return Update(phase: .started, message: Self.start(displayed))
            }
        case let .toolCallCompleted(id, name, result):
            guard name != "finish", completed.insert(id).inserted else { return [] }
            let call = pending.removeValue(forKey: id)
            let displayed = call?.name == name ? call : nil
            return [Update(phase: .completed, message: Self.completion(
                displayed ?? Call(name: name, detail: nil), result: result
            ))]
        default: return []
        }
    }
}

private extension CLIToolActivity {
    static func detail(name: String, arguments: String) -> String? {
        guard arguments.utf8.count <= 16_384,
              let fields = try? JSONDecoder().decode([String: String].self, from: Data(arguments.utf8)) else {
            return nil
        }
        switch name {
        case "web_search": return fields["query"].flatMap { singleLine($0, limit: 120) }
        case "web_open": return fields["url"].flatMap(site)
        default: return nil
        }
    }

    private static func start(_ call: Call) -> String {
        switch call.name {
        case "web_search":
            guard let query = call.detail else {
                return String(localized: "console.tool.search.start", defaultValue: "Recherche Web…", bundle: .module)
            }
            return String(localized: "console.tool.search.query", defaultValue: "Recherche Web : « \(query) »…",
                          bundle: .module)
        case "web_open":
            guard let site = call.detail else {
                return String(localized: "console.tool.page.start", defaultValue: "Lecture de page Web…",
                              bundle: .module)
            }
            return String(localized: "console.tool.page.site", defaultValue: "Lecture de page : \(site)…",
                          bundle: .module)
        case "readFile":
            return String(localized: "console.tool.file.read", defaultValue: "Lecture du fichier…", bundle: .module)
        case "listFiles":
            return String(localized: "console.tool.file.list", defaultValue: "Liste des fichiers…", bundle: .module)
        case "searchCode":
            return String(localized: "console.tool.file.search", defaultValue: "Recherche dans les fichiers…",
                          bundle: .module)
        default:
            return String(localized: "console.tool.start", defaultValue: "Action en cours…", bundle: .module)
        }
    }

    private static func completion(_ call: Call, result: ToolResult) -> String {
        if result.isError { return failure(call, denied: result.content == "Action refusée : permission insuffisante") }
        guard result.content.utf8.count <= 262_144 else { return completedMessage }
        let data = Data(result.content.utf8)
        if call.name == "web_search", let summary = try? JSONDecoder().decode(SearchSummary.self, from: data),
           summary.trust == "UNTRUSTED_EXTERNAL_DATA" {
            let count = summary.results.count
            let message = String(localized: "console.tool.search.results",
                                 defaultValue: "Résultats reçus : \(count) (extraits de recherche).", bundle: .module)
            let textTruncated = summary.results.contains { $0.isTruncated == true }
            let limited = !textTruncated && summary.isTruncated == true ? " " + String(
                localized: "console.tool.search.limited", defaultValue: "Résultats limités.", bundle: .module
            ) : ""
            let unfiltered = summary.timeRangeStatus == "unsupported" ? " " + String(
                localized: "console.tool.search.unfiltered", defaultValue: "Filtre de date indisponible.",
                bundle: .module
            ) : ""
            return message + truncation(textTruncated) + limited + unfiltered
        }
        if call.name == "web_open", let summary = try? JSONDecoder().decode(PageSummary.self, from: data),
           summary.trust == "UNTRUSTED_EXTERNAL_DATA", summary.status == "retrieved",
           !summary.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let site = site(summary.url), call.detail == nil || call.detail == site {
            let count = summary.content.count
            let message = String(localized: "console.tool.page.received",
                                 defaultValue: "Extrait de page reçu de \(site) : \(count) caractères.",
                                 bundle: .module)
            return message + truncation(summary.isTruncated)
        }
        return completedMessage
    }

    private static func failure(_ call: Call, denied: Bool) -> String {
        if denied {
            return String(localized: "console.tool.denied", defaultValue: "Action refusée : permission insuffisante.",
                          bundle: .module)
        }
        if call.name == "web_search" {
            return String(localized: "console.tool.search.failed", defaultValue: "La recherche Web a échoué.",
                          bundle: .module)
        }
        if call.name == "web_open", let site = call.detail {
            return String(localized: "console.tool.page.failed", defaultValue: "Lecture de page échouée : \(site).",
                          bundle: .module)
        }
        return String(localized: "console.tool.failed", defaultValue: "Action échouée.", bundle: .module)
    }

    static var completedMessage: String {
        String(localized: "console.tool.completed", defaultValue: "Action terminée.", bundle: .module)
    }

    static func truncation(_ truncated: Bool) -> String {
        truncated ? " " + String(localized: "console.tool.truncated", defaultValue: "Texte tronqué.",
                                bundle: .module) : ""
    }

    static func site(_ rawURL: String) -> String? {
        guard let url = URLComponents(string: rawURL), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, let host = url.host,
              let text = singleLine(host, limit: 253) else { return nil }
        return text.count <= 80 ? text : String(text.prefix(29)) + "…" + String(text.suffix(50))
    }

    static func singleLine(_ value: String, limit: Int) -> String? {
        let scalars = TerminalMarkdown.sanitized(value).unicodeScalars.filter { scalar in
            ![0x061C, 0x200E, 0x200F].contains(scalar.value)
                && !(0x202A...0x202E).contains(scalar.value) && !(0x2066...0x2069).contains(scalar.value)
        }
        let text = String(String.UnicodeScalarView(scalars))
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard !text.isEmpty else { return nil }
        var result = ""
        for character in text.prefix(limit) {
            guard result.utf8.count + String(character).utf8.count <= limit * 4 else { break }
            result.append(character)
        }
        return result == text ? result : result + "…"
    }
}

private extension CLIToolActivity {
    struct SearchResultSummary: Decodable {
        let url: String
        let isTruncated: Bool?
    }

    struct SearchSummary: Decodable {
        let trust: String
        let results: [SearchResultSummary]
        let isTruncated: Bool?
        let timeRangeStatus: String?
    }

    struct PageSummary: Decodable {
        let trust: String
        let status: String
        let url: String
        let content: String
        let isTruncated: Bool
    }
}
