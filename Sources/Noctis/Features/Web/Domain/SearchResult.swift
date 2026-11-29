//
//  SearchResult.swift
//  Noctis
//
//  Created by Sébastien DAGUIN on 03/11/2026.
//
import Foundation

public struct SearchResult: Decodable, Sendable {
    public let title: String
    public let url: URL
    public let content: String?
    /// Publication date reported by the search provider, never the retrieval time.
    public let publishedDate: String?

    public init(title: String, url: URL, content: String? = nil, publishedDate: String? = nil) {
        self.title = title
        self.url = url
        self.content = content
        self.publishedDate = WebEvidenceMetadata.publicationDate(publishedDate)
    }

    private enum CodingKeys: String, CodingKey {
        case title, url, content, publishedDate, pubdate
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        url = try container.decode(URL.self, forKey: .url)
        content = try container.decodeIfPresent(String.self, forKey: .content)
        // SearXNG's optional metadata must not invalidate an otherwise usable result.
        let reported = try? container.decodeIfPresent(String.self, forKey: .publishedDate)
        let legacy = try? container.decodeIfPresent(String.self, forKey: .pubdate)
        publishedDate = WebEvidenceMetadata.publicationDate(reported)
            ?? WebEvidenceMetadata.publicationDate(legacy)
    }
}
