import Foundation

public enum MarketPositionFilter: String, CaseIterable, Sendable {
    case all, open, closed
}

public struct MarketPosition: Identifiable, Sendable {
    public let wallet: String
    public let tokenId: String
    public let name: String?
    public let outcome: String
    public let status: String
    public let currentSize: Decimal
    public let totalSize: Decimal
    public let averagePrice: Decimal
    public let currentValue: Decimal
    public let totalPnl: Decimal

    public var id: String { "\(wallet):\(tokenId)" }

    public init(wallet: String, tokenId: String, name: String?, outcome: String, status: String,
                currentSize: Decimal, totalSize: Decimal, averagePrice: Decimal,
                currentValue: Decimal, totalPnl: Decimal) {
        self.wallet = wallet
        self.tokenId = tokenId
        self.name = name
        self.outcome = outcome
        self.status = status
        self.currentSize = currentSize
        self.totalSize = totalSize
        self.averagePrice = averagePrice
        self.currentValue = currentValue
        self.totalPnl = totalPnl
    }
}
