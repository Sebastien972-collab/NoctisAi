import Foundation

/// A host's search backend can report an expected operational failure without
/// leaking its raw network, Python or filesystem diagnostics into the conversation.
public enum WebSearchServiceFailure: Error, Sendable {
    case unavailable, invalidResponse, timedOut
}

enum WebToolOutcome {
    enum Status: String, Decodable {
        case retrieved, failed, noResults = "no_results"
    }

    /// The only values that can enter model-facing error envelopes.
    enum Code: String, Decodable {
        case timeout, unavailable
        case invalidResponse = "invalid_response"
        case invalidArguments = "invalid_arguments"
        case accessDenied = "access_denied"
        case unreadablePage = "unreadable_page"
        case repeatedCall = "repeated_call"
        case searchLimit = "search_limit"
    }

    private struct Header: Decodable {
        let trust: String
        let status: Status
        let code: Code?
    }

    private static func header(_ content: String) -> Header? {
        guard let value = try? JSONDecoder().decode(Header.self, from: Data(content.utf8)),
              value.trust == "UNTRUSTED_EXTERNAL_DATA" else { return nil }
        return value
    }

    static func status(in content: String) -> Status? { header(content)?.status }
    static func code(in content: String) -> Code? { header(content)?.code }

    static func isFailure(_ content: String) -> Bool {
        guard let status = status(in: content) else { return false }
        return status != .retrieved
    }

    static func failure(_ code: Code) -> String {
        // Only a closed enum can be interpolated. No exception, query, URL or page text is included.
        #"{"trust":"UNTRUSTED_EXTERNAL_DATA","status":"failed","code":"\#(code.rawValue)","resultCount":0}"#
    }

    /// Called only at the registered Web tool boundary. An unknown exception (e.g. a
    /// model or session failure) must reach the stream owner.
    static func recover(_ error: any Error) throws -> String {
        try Task.checkCancellation()
        if error is CancellationError { throw CancellationError() }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { throw CancellationError() }
            return failure(urlError.code == .timedOut ? .timeout : .unavailable)
        }
        if let error = error as? WebSearchServiceFailure { return failure(code(for: error)) }
        if let error = error as? WebPageError { return failure(code(for: error)) }
        if let error = error as? WebToolError { return failure(try code(for: error)) }
        #if os(macOS)
        if let error = error as? EmbeddedSearXNGError {
            return failure(error == .startupTimedOut ? .timeout : .unavailable)
        }
        #endif
        throw error
    }

    private static func code(for error: WebSearchServiceFailure) -> Code {
        switch error {
        case .unavailable: .unavailable
        case .invalidResponse: .invalidResponse
        case .timedOut: .timeout
        }
    }

    private static func code(for error: WebToolError) throws -> Code {
        switch error {
        case .pageNotAuthorized: .accessDenied
        case .invalidArguments: .invalidArguments
        case .unsupportedTool: throw error
        }
    }

    private static func code(for error: WebPageError) -> Code {
        switch error {
        case .timedOut: .timeout
        case .invalidURL, .redirectDenied, .tlsFailure: .accessDenied
        case .invalidResponse: .invalidResponse
        case .unsupportedContentType, .invalidEncoding, .unsupportedCompression, .noContent, .responseTooLarge:
            .unreadablePage
        case .requestLimit: .searchLimit
        case .transportFailure, .publicAccessDisabled, .invalidConfiguration: .unavailable
        }
    }
}
