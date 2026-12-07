import Foundation

/// Gamma `/events/{id}/comments/count` and `/series/{id}/comments/count` response.
struct CommentCountDTO: Decodable {
    let count: Int

    private enum CodingKeys: String, CodingKey {
        case count
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedCount = try container.decode(Int.self, forKey: .count)
        guard decodedCount >= 0 else {
            throw DecodingError.dataCorruptedError(
                forKey: .count,
                in: container,
                debugDescription: "A comment count cannot be negative."
            )
        }
        count = decodedCount
    }
}
