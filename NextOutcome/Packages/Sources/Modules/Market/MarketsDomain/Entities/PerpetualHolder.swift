import Foundation

public enum PublicPerpetualSide: String, Sendable { case long, short }
public struct PerpetualHolder: Identifiable, Hashable, Sendable {
    public let rank: Int
    public let account: String
    public let side: PublicPerpetualSide
    public let size: Decimal
    public let entryPrice: Decimal
    public let notional: Decimal
    public let unrealizedPnL: Decimal
    public let leverage: Decimal
    public let name: String?
    public let profileImageURL: URL?
    public var id: String { "\(account.lowercased()):\(side.rawValue)" }
    public init(rank: Int, account: String, side: PublicPerpetualSide, size: Decimal, entryPrice: Decimal, notional: Decimal, unrealizedPnL: Decimal, leverage: Decimal,
                name: String? = nil, profileImageURL: URL? = nil) {
        self.rank = rank; self.account = account; self.side = side; self.size = size
        self.entryPrice = entryPrice; self.notional = notional; self.unrealizedPnL = unrealizedPnL; self.leverage = leverage
        self.name = name; self.profileImageURL = profileImageURL
    }
    public func withProfile(name: String?, imageURL: URL?) -> Self {
        .init(rank: rank, account: account, side: side, size: size, entryPrice: entryPrice,
              notional: notional, unrealizedPnL: unrealizedPnL, leverage: leverage,
              name: name, profileImageURL: imageURL)
    }
}
public struct PerpetualHolderSnapshot: Sendable {
    public let instrumentID: Int
    public let symbol: String
    public let timestamp: Date
    public let total: Int
    public let holders: [PerpetualHolder]
    public init(instrumentID: Int, symbol: String, timestamp: Date, total: Int, holders: [PerpetualHolder]) {
        self.instrumentID = instrumentID; self.symbol = symbol; self.timestamp = timestamp; self.total = total; self.holders = holders
    }
}
