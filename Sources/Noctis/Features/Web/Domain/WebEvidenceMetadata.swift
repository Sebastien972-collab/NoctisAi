// Created by Sébastien DAGUIN

import Foundation

enum WebEvidenceMetadata {
    /// Preserve the source's date precision and offset. Missing timezones stay missing.
    /// Validation does not establish that the source's publication claim is correct.
    static func publicationDate(_ value: String?) -> String? {
        guard let value else { return nil }
        let date = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}(?:[T ](?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]"#
            + #"(?:\.[0-9]{1,9})?(?:Z|[+-](?:[01][0-9]|2[0-3]):?[0-5][0-9])?)?$"#
        guard date.utf8.count <= 96, date.range(of: pattern, options: .regularExpression) != nil,
              let zone = TimeZone(secondsFromGMT: 0) else { return nil }
        let parts = date.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[0] > 0 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let parsed = calendar.date(from: components) else { return nil }
        let actual = calendar.dateComponents([.year, .month, .day], from: parsed)
        guard actual.year == parts[0], actual.month == parts[1], actual.day == parts[2] else { return nil }
        return date
    }

    static func retrievedAt(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func optionalText(_ value: String?, characters: Int, bytes: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = boundedText(trimmed, characters: characters, bytes: bytes)
        return text.isEmpty ? nil : text
    }

    static func isTruncated(_ original: String?, to bounded: String?) -> Bool {
        guard let original else { return false }
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != bounded
    }

    // A single grapheme can contain thousands of combining scalars.
    static func boundedText(_ value: String, characters: Int, bytes: Int) -> String {
        var result = ""
        var remaining = bytes
        for character in value.prefix(characters) {
            let size = String(character).utf8.count
            guard size <= remaining else { break }
            result.append(character)
            remaining -= size
        }
        return result
    }
}
