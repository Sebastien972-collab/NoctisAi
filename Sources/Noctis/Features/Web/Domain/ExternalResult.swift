//
//  ExternalResult.swift
//  Noctis
//
//  Created by Sébastien DAGUIN on 04/11/2026.
//

import Foundation

struct ExternalResult: Encodable {
    let title: String
    let url: String
    let description: String
    var publishedDate: String?
    var isTruncated = false
}
