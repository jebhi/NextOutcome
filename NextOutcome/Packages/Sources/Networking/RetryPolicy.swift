//
//  RetryPolicy.swift
//  NextOutcome
//
//  Created by Sok Pich on 30/06/2026.
//

import Foundation

/// Describes how a network call should retry after a failure: how many attempts to
/// make in total, and how long to wait between them.
///
/// The wait time grows exponentially with each retry (see `delay(for:)`), which is a
/// standard "backoff" strategy so a struggling server or spotty connection isn't
/// hammered with immediate repeat requests.
public struct RetryPolicy: Sendable {
    /// The maximum number of attempts to make, including the first (non-retry) attempt.
    /// For example, `3` means: try once, and if it fails, retry up to 2 more times.
    public let maxAttempts: Int

    /// The starting delay, in seconds, used as the base for the exponential backoff
    /// calculation in `delay(for:)`.
    public let baseDelay: TimeInterval

    /// Upper bound on backoff delay in seconds.
    public static let maxDelay: TimeInterval = 15.0

    /// A sensible default: up to 3 attempts total, starting with a 0.5 second delay
    /// that doubles on each subsequent attempt. Use this for most API calls.
    public static let `default` = RetryPolicy(maxAttempts: 3, baseDelay: 0.5)

    /// No retries at all — one attempt only, with no delay. Use this for calls where
    /// retrying wouldn't make sense (e.g. one-shot actions) or in tests where you want
    /// deterministic, immediate failure.
    public static let none = RetryPolicy(maxAttempts: 1, baseDelay: 0)

    /// Calculates how long to wait before a given retry attempt, using capped exponential
    /// backoff (`min(maxDelay, baseDelay * 2^attempt)`).
    public func delay(for attemp: Int) -> TimeInterval {
        guard baseDelay > 0 else { return 0 }
        let exponent = Double(max(0, min(attemp, 10)))
        return min(Self.maxDelay, baseDelay * pow(2.0, exponent))
    }

    /// Full-jitter backoff delay to avoid thundering-herd retry storms on reconnect.
    public func jitteredDelay(for attempt: Int) -> TimeInterval {
        let cap = delay(for: attempt)
        guard cap > 0 else { return 0 }
        return Double.random(in: (cap * 0.5)...cap)
    }
}
