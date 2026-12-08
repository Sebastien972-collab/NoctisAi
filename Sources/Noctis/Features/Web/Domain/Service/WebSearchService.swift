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

/// Chooses the upstream search index. Existing providers may implement only general search.
public enum WebSearchCategory: String, Sendable {
    case general, news
}

public protocol WebSearchService: Sendable {
    var supportsTimeRange: Bool { get }
    func search(query: String, timeRange: WebSearchTimeRange?,
                category: WebSearchCategory) async throws -> [SearchResult]
    func search(query: String) async throws -> [SearchResult]
    func search(query: String, timeRange: WebSearchTimeRange?) async throws -> [SearchResult]
}

public extension WebSearchService {
    var supportsTimeRange: Bool { false }

    func search(query: String, timeRange: WebSearchTimeRange?,
                category: WebSearchCategory) async throws -> [SearchResult] {
        try await search(query: query, timeRange: timeRange)
    }

    /// Existing providers remain usable and report that no temporal filter was requested upstream.
    func search(query: String, timeRange: WebSearchTimeRange?) async throws -> [SearchResult] {
        try await search(query: query)
    }
}
