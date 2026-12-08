//
//  APIClient.swift
//  NextOutcome
//
//  Created by Sok Pich on 30/06/2026.
//

import Foundation

/// The single entry point every repository in the app uses to talk to Polymarket's
/// APIs. Turns an `Endpoint` into a real network call, decodes the JSON response
/// into a model type, and handles retries, rate-limit detection, and logging along
/// the way.
public actor APIClient {
    private let transport: HTTPTransport
    private let customDecoder: JSONDecoder?
    private let retry: RetryPolicy
    private let logger: NetworkLogger

    /// Deduplicates concurrent identical `GET` requests so multiple views requesting
    /// the same resource share a single wire round-trip.
    private var inFlightGETs: [URL: Task<(Data, URLResponse), Error>] = [:]

    public init(
        transport: HTTPTransport = URLSession.shared,
        decoder: JSONDecoder? = nil,
        retry: RetryPolicy = .default,
        logger: NetworkLogger = .default
    ) {
        self.transport = transport
        self.customDecoder = decoder
        self.retry = retry
        self.logger = logger
    }

    /// Performs a network request described by `endpoint` and decodes the response into `T`.
    public func fetch<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        guard let request = endpoint.urlRequest else {
            throw APIError.badURL
        }
        logger.log(request: request)
        let attempts = max(1, retry.maxAttempts)
        for attempt in 0..<attempts {
            try Task.checkCancellation()
            var retryAfterHeader: TimeInterval?
            do {
                let (data, response) = try await executeTransport(for: request, method: endpoint.method)
                logger.log(response: response, data: data, request: request)
                let httpResponse = response as? HTTPURLResponse
                let status = httpResponse?.statusCode ?? 0
                if status == 429 {
                    if let raw = httpResponse?.value(forHTTPHeaderField: "Retry-After"),
                       let seconds = TimeInterval(raw.trimmingCharacters(in: .whitespaces)), seconds > 0 {
                        retryAfterHeader = min(seconds, RetryPolicy.maxDelay)
                    }
                    throw APIError.rateLimited
                }
                guard (200..<300).contains(status) else {
                    throw APIError.http(statusCode: status, body: data)
                }
                do {
                    return try await decodeResponse(T.self, from: data)
                } catch {
                    let decodingError = APIError.decoding(error)
                    logger.log(error: decodingError, request: request)
                    throw decodingError
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as APIError {
                if case .decoding = error {
                    throw error
                }
                if case let .http(status, _) = error, (400..<500).contains(status) {
                    logger.log(error: error, request: request)
                    throw error
                }
                if attempt == attempts - 1 {
                    logger.log(error: error, request: request)
                    throw error
                }
                let wait = retryAfterHeader ?? retry.jitteredDelay(for: attempt)
                if wait > 0 {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                }
            } catch let urlError as URLError where Self.isRetryable(urlError) {
                if attempt == attempts - 1 {
                    logger.log(error: urlError, request: request)
                    throw APIError.unknown(urlError)
                }
                let wait = retry.jitteredDelay(for: attempt)
                if wait > 0 {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                logger.log(error: error, request: request)
                throw APIError.unknown(error)
            }
        }
        throw APIError.unknown(URLError(.unknown))
    }

    private func decodeResponse<T: Decodable>(_ type: T.Type, from data: Data) async throws -> T {
        if let customDecoder {
            return try customDecoder.decode(type, from: data)
        }
        return try await Self.decodeOffActor(type, from: data)
    }

    private nonisolated static func decodeOffActor<T: Decodable>(_ type: T.Type, from data: Data) async throws -> T {
        try JSONDecoder.makePolymarket().decode(type, from: data)
    }

    private static func isRetryable(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet,
             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed:
            return true
        default:
            return false
        }
    }

    private func executeTransport(for request: URLRequest, method: HTTPMethod) async throws -> (Data, URLResponse) {
        guard method == .get, let url = request.url else {
            return try await transport.data(for: request)
        }
        if let existing = inFlightGETs[url] {
            return try await existing.value
        }
        let task = Task<(Data, URLResponse), Error> { [transport] in
            try await transport.data(for: request)
        }
        inFlightGETs[url] = task
        defer { inFlightGETs[url] = nil }
        return try await task.value
    }
}
