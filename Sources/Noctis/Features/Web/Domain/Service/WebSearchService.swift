//
//  WebSearchService.swift
//  Noctis
//
//  Created by Sébastien DAGUIN on 03/11/2026.
//
import Foundation

/// A requested search window; individual search engines may not support it.
public enum WebSearchTimeRange: String, Sendable, CaseIterable {
    case day, month, year
}

public protocol WebSearchService: Sendable {
    var supportsTimeRange: Bool { get }
    func search(query: String) async throws -> [SearchResult]
    func search(query: String, timeRange: WebSearchTimeRange?) async throws -> [SearchResult]
}

public extension WebSearchService {
    var supportsTimeRange: Bool { false }

    /// Existing providers remain usable and report that no temporal filter was requested upstream.
    func search(query: String, timeRange: WebSearchTimeRange?) async throws -> [SearchResult] {
        try await search(query: query)
    }
}
