//
//  CommentHoldingDTO.swift
//  NextOutcome
//

import Foundation

/// Data API `/v2/positions` row: one of a user's positions in an event, used for the
/// comment "holder" badge.
struct CommentHoldingDTO: Decodable {
    /// The market's condition id.
    let conditionId: String
    /// Which side of the market is held ("Yes"/"No").
    let outcome: String
    /// The number of shares held.
    let size: Decimal
    /// The current USD value of the position, when present in the response.
    let currentValue: Decimal?

    /// JSON keys for `CommentHoldingDTO`.
    enum CodingKeys: String, CodingKey {
        case conditionId, outcome, size, currentSize, currentValue
    }

    /// Tolerant decoder — a row missing its size/outcome is dropped by the mapper rather
    /// than failing the whole batch.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conditionId = DTODecoding.string(c, .conditionId) ?? ""
        outcome = (try? c.decode(String.self, forKey: .outcome)) ?? ""
        size = DTODecoding.optionalDecimal(c, .size)
            ?? DTODecoding.optionalDecimal(c, .currentSize)
            ?? 0
        currentValue = DTODecoding.optionalDecimal(c, .currentValue)
    }
}

/// Data API `/v2/positions` response envelope.
struct CommentHoldingsResponseDTO: Decodable {
    let data: [CommentHoldingDTO]
}
