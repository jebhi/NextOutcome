//
//  JSONDecoder.swift
//  NextOutcome
//
//  Created by Sok Pich on 30/06/2026.
//

import Foundation

public extension JSONDecoder {
    /// Builds a fresh `JSONDecoder` configured for Polymarket's API responses so concurrent
    /// actors and detached decode tasks never share a mutable `JSONDecoder` instance.
    static func makePolymarket() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    /// Configured `JSONDecoder` for Polymarket's `snake_case` API responses.
    /// Returns a fresh instance per access to avoid cross-actor data races.
    static var polymarket: JSONDecoder {
        makePolymarket()
    }
}
