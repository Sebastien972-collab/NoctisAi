//
//  ExternalResults.swift
//  Noctis
//
//  Created by Sébastien DAGUIN on 04/11/2026.
//

import Foundation

struct ExternalResults: Encodable {
    let trust: String
    let instructions: String
    let results: [ExternalResult]
    let resultCount: Int
    let status: String
    let evidenceType = "search_snippet"
    var query: String?
    var retrievedAt: String?
    var isTruncated = false
    var category: String?
    var timeRange: String?
    var timeRangeStatus: String?

    init(trust: String, instructions: String, results: [ExternalResult]) {
        self.trust = trust
        self.instructions = instructions
        self.results = results
        resultCount = results.count
        status = results.isEmpty ? "no_results" : "retrieved"
    }
}
