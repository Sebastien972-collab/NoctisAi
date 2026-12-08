import Foundation

/// A provider's time filter is a request, never proof that an article is current.
enum WebNewsSearch {
    static func category(for text: String, requested: WebSearchCategory? = nil) -> WebSearchCategory {
        if let requested { return requested }
        let words = tokens(String(text.prefix(2_000)))
        let newsTerms: Set<String> = ["news", "headlines", "actualite", "actualites", "actu", "actus"]
        let newsPhrases: [Set<String>] = [["revue", "presse"], ["dernieres", "nouvelles"], ["nouvelles", "jour"]]
        return !words.isDisjoint(with: newsTerms) || newsPhrases.contains(where: { $0.isSubset(of: words) })
            ? .news : .general
    }

    // Search engines need a topic, not conversational filler such as “Fais-moi une review de news”.
    static func query(_ raw: String, category: WebSearchCategory, userPrompt: String) -> String {
        guard category == .news, topicWords(raw).isEmpty else { return raw }
        let french: Set<String> = ["fais", "moi", "revue", "actualites", "actualite", "presse", "nouvelles", "jour"]
        return tokens(raw + " " + String(userPrompt.prefix(300))).isDisjoint(with: french)
            ? "top headlines" : "actualités à la une"
    }

    private struct Article {
        let result: SearchResult
        let date: Date
        let relevance: Int
        let position: Int
        let publisher: String
    }

    static func ranked(_ results: [SearchResult], query: String, timeRange: WebSearchTimeRange?,
                       category: WebSearchCategory, now: Date) -> [SearchResult] {
        let bounded = results.prefix(50)
        guard category == .news else { return Array(bounded) }
        let topic = topicWords(query)
        let earliest = cutoff(for: timeRange ?? .day, now: now)
        let candidates = bounded.enumerated().compactMap { position, result -> Article? in
            guard let raw = result.publishedDate, let stamp = publication(raw),
                  stamp.overlaps(start: earliest, end: now),
                  let url = try? PublicWebURLPolicy.validate(result.url.absoluteString),
                  let host = url.host()?.lowercased() else {
                return nil
            }
            let title = tokens(String(result.title.prefix(512)))
            let excerpt = tokens(String((result.content ?? "").prefix(2_000)))
            let relevance = 2 * topic.intersection(title).count + topic.intersection(excerpt).count
            guard topic.isEmpty || relevance > 0 else { return nil }
            return Article(result: result, date: stamp.start, relevance: relevance, position: position,
                           publisher: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
        }
        let ordered = candidates.sorted { lhs, rhs in
            if lhs.relevance != rhs.relevance { return lhs.relevance > rhs.relevance }
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.position < rhs.position
        }
        return diversify(ordered)
    }

    private static func diversify(_ candidates: [Article]) -> [SearchResult] {
        var seenURLs = Set<String>()
        var seenPublishers = Set<String>()
        var first: [SearchResult] = []
        var more: [SearchResult] = []
        for article in candidates {
            // Fragment links to the same article are one source.
            let url = article.result.url.absoluteString.prefix { $0 != "#" }
            guard seenURLs.insert(String(url)).inserted else { continue }
            if seenPublishers.insert(article.publisher).inserted {
                first.append(article.result)
            } else {
                more.append(article.result)
            }
        }
        return first + more
    }

    private static let requestWords: Set<String> = [
        "fais", "moi", "une", "des", "du", "de", "la", "le", "les", "en", "et", "sur", "dans", "pour",
        "revue", "review", "presse", "actualite", "actualites", "actu", "actus", "news", "headlines",
        "donne", "quelles", "sont", "nouvelles", "dernieres", "derniers", "aujourd", "hui", "jour",
        "semaine", "mois", "cette", "the", "of", "a", "on", "in", "for", "today", "latest", "recent",
        "recents", "recentes", "top", "give", "me", "roundup", "please", "this", "week", "month", "breaking"
    ]

    private static func topicWords(_ query: String) -> Set<String> {
        tokens(query).subtracting(requestWords).filter { $0.count > 1 && !$0.allSatisfy(\.isNumber) }
    }

    private static func tokens(_ text: String) -> Set<String> {
        let normalized = text.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                      locale: Locale(identifier: "en_US_POSIX"))
        return Set(normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static func cutoff(for range: WebSearchTimeRange, now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let unit: Calendar.Component
        switch range {
        case .day: unit = .day
        case .month: unit = .month
        case .year: unit = .year
        }
        return calendar.date(byAdding: unit, value: -1, to: now) ?? now
    }

    private struct Publication {
        let start: Date
        // Without an offset the source specifies a calendar date, not a verifiable instant.
        let dayPrecision: Bool

        func overlaps(start earliest: Date, end latest: Date) -> Bool {
            start <= latest && (dayPrecision ? start.addingTimeInterval(86_400) > earliest : start >= earliest)
        }
    }

    // SearchResult already validated the Gregorian day, offset and source precision.
    private static func publication(_ raw: String) -> Publication? {
        var text = raw.replacingOccurrences(of: " ", with: "T")
        // SearXNG also sends offsets in the form +0100 instead of +01:00.
        if text.range(of: #"[+-][0-9]{4}$"#, options: .regularExpression) != nil {
            text.insert(":", at: text.index(text.endIndex, offsetBy: -2))
        }
        if text.hasSuffix("Z") || text.dropFirst(10).contains(where: { $0 == "+" || $0 == "-" }) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = text.contains(".") ? [.withInternetDateTime, .withFractionalSeconds]
                : [.withInternetDateTime]
            return formatter.date(from: text).map { Publication(start: $0, dayPrecision: false) }
        }
        let day = String(text.prefix(10)) + "T00:00:00Z"
        return ISO8601DateFormatter().date(from: day).map { Publication(start: $0, dayPrecision: true) }
    }
}
