import Foundation
import MarketsDomain

struct CryptoMarketConfigurationDTO: Decodable {
    let asset: String?
    let duration: String?
    let twapEnabled: Bool?
    let twapLookbackSeconds: Int?
    enum CodingKeys: String, CodingKey { case asset, duration, twapEnabled, twapLookbackSeconds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asset = try? c.decode(String.self, forKey: .asset)
        duration = DTODecoding.string(c, .duration)
        twapEnabled = try? c.decode(Bool.self, forKey: .twapEnabled)
        twapLookbackSeconds = (try? c.decode(Int.self, forKey: .twapLookbackSeconds))
            ?? DTODecoding.string(c, .twapLookbackSeconds).flatMap { Int($0) }
    }

    var domain: CryptoMarketConfiguration {
        .init(asset: asset, duration: CryptoMarketConfiguration.seconds(for: duration),
              twapEnabled: twapEnabled, twapLookbackSeconds: twapLookbackSeconds)
    }
}
