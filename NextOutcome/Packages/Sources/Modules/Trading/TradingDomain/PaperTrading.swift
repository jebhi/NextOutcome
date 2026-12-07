import Foundation

public enum PaperInstrumentKind: String, Codable, Sendable { case prediction, perpetual }
public enum PaperOrderAction: String, Codable, Sendable { case buy, sell }

public struct PaperInstrument: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let marketID: String
    public let assetID: String
    public let title: String
    public let outcome: String
    public let kind: PaperInstrumentKind
    public let eventSlug: String?
    public init(marketID: String, assetID: String, title: String, outcome: String, kind: PaperInstrumentKind = .prediction, eventSlug: String? = nil, positionID: String? = nil) {
        self.id = "\(kind.rawValue):\(assetID)" + (positionID.map { ":\($0)" } ?? "")
        self.marketID = marketID; self.assetID = assetID; self.title = title
        self.outcome = outcome; self.kind = kind; self.eventSlug = eventSlug
    }
}
public struct PaperPriceLevel: Sendable {
    public let price: Decimal
    public let quantity: Decimal
    public init(price: Decimal, quantity: Decimal) { self.price = price; self.quantity = quantity }
}
public struct PaperQuote: Sendable {
    public let instrumentID: String
    public let action: PaperOrderAction
    public let levels: [PaperPriceLevel]
    public let indicativePrice: Decimal?
    public let timestamp: Date
    public let settlement: Bool
    public init(instrumentID: String, action: PaperOrderAction, levels: [PaperPriceLevel], indicativePrice: Decimal?, timestamp: Date, settlement: Bool = false) {
        self.instrumentID = instrumentID; self.action = action; self.levels = levels
        self.indicativePrice = indicativePrice; self.timestamp = timestamp; self.settlement = settlement
    }
    public func isFresh(at now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(timestamp)
        return age >= -5 && age <= PaperLedger.quoteMaxAge
    }
}
public struct PaperPosition: Codable, Equatable, Sendable, Identifiable {
    public let instrument: PaperInstrument
    public var quantity: Decimal
    public var costUSD: Decimal
    public var perpetual: PaperPerpetualPosition?
    public var id: String { instrument.id }
    public var averagePrice: Decimal { perpetual?.entryPrice ?? (quantity > 0 ? costUSD / quantity : 0) }
    public init(instrument: PaperInstrument, quantity: Decimal, costUSD: Decimal, perpetual: PaperPerpetualPosition? = nil) {
        self.instrument = instrument; self.quantity = quantity; self.costUSD = costUSD
        self.perpetual = perpetual
    }
    public func equity(at markPrice: Decimal) -> Decimal { perpetual?.equity(at: markPrice) ?? quantity * markPrice }
    public func unrealizedPnL(at markPrice: Decimal) -> Decimal { equity(at: markPrice) - costUSD }
}
public struct PaperFill: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let instrument: PaperInstrument
    public let action: PaperOrderAction
    public let quantity: Decimal
    public let amountUSD: Decimal
    public let averagePrice: Decimal
    public let realizedPnL: Decimal
    public let date: Date
    public let settlement: Bool
    public let perpetual: PaperPerpetualFill?
    public init(id: UUID, instrument: PaperInstrument, action: PaperOrderAction, quantity: Decimal, amountUSD: Decimal, averagePrice: Decimal, realizedPnL: Decimal, date: Date, settlement: Bool, perpetual: PaperPerpetualFill? = nil) {
        self.id = id; self.instrument = instrument; self.action = action; self.quantity = quantity
        self.amountUSD = amountUSD; self.averagePrice = averagePrice; self.realizedPnL = realizedPnL
        self.date = date; self.settlement = settlement; self.perpetual = perpetual
    }
}
public struct PaperAccountSnapshot: Codable, Equatable, Sendable {
    public var schemaVersion = 1
    public var cashUSD: Decimal
    public var depositedUSD: Decimal
    public var realizedPnL: Decimal
    public var positions: [PaperPosition]
    public var fills: [PaperFill]
    public init(cashUSD: Decimal = 10_000, depositedUSD: Decimal = 10_000, realizedPnL: Decimal = 0, positions: [PaperPosition] = [], fills: [PaperFill] = []) {
        self.cashUSD = cashUSD; self.depositedUSD = depositedUSD; self.realizedPnL = realizedPnL
        self.positions = positions; self.fills = fills
    }
}
public enum PaperTradingError: Error, LocalizedError, Equatable {
    case invalidAmount, insufficientFunds, insufficientPosition, noLiquidity, staleQuote, quoteUnavailable, invalidQuote, storageUnavailable, invalidLeverage, invalidRiskLimits, invalidPerpetualOrder
    public var errorDescription: String? {
        switch self {
        case .invalidAmount: "Enter an amount greater than zero."
        case .insufficientFunds: "Not enough simulated cash."
        case .insufficientPosition: "Not enough simulated shares to sell."
        case .noLiquidity: "There is not enough current public liquidity for this simulated fill."
        case .staleQuote: "The quote is out of date. Refresh prices and try again."
        case .quoteUnavailable: "A current public quote could not be loaded. No simulated order was filled."
        case .invalidQuote: "The public quote is unavailable or invalid."
        case .storageUnavailable: "The simulated account could not be saved. No changes were applied."
        case .invalidLeverage: "Choose leverage from 1x to 100x."
        case .invalidRiskLimits: "Check the take-profit and stop-loss direction. The stop loss must be before liquidation."
        case .invalidPerpetualOrder: "Enter a valid perpetual margin amount and current mark price."
        }
    }
}
public protocol PaperTrading: Sendable {
    func snapshots() -> AsyncStream<PaperAccountSnapshot>
    func snapshot() async throws -> PaperAccountSnapshot
    func quote(instrument: PaperInstrument, action: PaperOrderAction) async throws -> PaperQuote
    func buy(instrument: PaperInstrument, amountUSD: Decimal) async throws -> PaperFill
    func sell(instrumentID: String, quantity: Decimal?) async throws -> PaperFill
    func addCash(_ amountUSD: Decimal) async throws
    func reset() async throws
    func openPerpetual(_ order: PaperPerpetualOrder) async throws -> PaperFill
    func updatePerpetualRisk(instrumentID: String, takeProfitPrice: Decimal?, stopLossPrice: Decimal?) async throws
    func processPerpetualRisk(marks: [PaperPerpetualMark]) async throws -> [PaperFill]
    func refreshPerpetualRisk() async throws -> [PaperPerpetualMark]
}

/// Pure accounting; callers persist the candidate before publishing it.
public enum PaperLedger {
    public static let quoteMaxAge: TimeInterval = 15
    public static func buy(_ account: PaperAccountSnapshot, instrument: PaperInstrument, amountUSD: Decimal, quote: PaperQuote, now: Date) throws -> (PaperAccountSnapshot, PaperFill) {
        if instrument.kind == .perpetual {
            return try PaperPerpetualLedger.open(account, order: .init(instrument: instrument, side: .long, marginUSD: amountUSD, leverage: 1), quote: quote, now: now)
        }
        guard amountUSD > 0, amountUSD <= 100_000 else { throw PaperTradingError.invalidAmount }
        guard account.cashUSD >= amountUSD else { throw PaperTradingError.insufficientFunds }
        try validate(quote, instrument: instrument, action: .buy, now: now)
        guard !quote.settlement else { throw PaperTradingError.invalidQuote }
        var remaining = amountUSD, quantity: Decimal = 0, spent: Decimal = 0
        for level in quote.levels.sorted(by: { $0.price < $1.price }) {
            guard valid(level, kind: instrument.kind) else { continue }
            let affordable = floorUnits(remaining / level.price)
            let units = min(affordable, level.quantity)
            guard units > 0 else { continue }
            let cost = units * level.price
            quantity += units; spent += cost; remaining -= cost
            if remaining <= Decimal(string: "0.001")! { break }
        }
        guard quantity > 0, remaining <= Decimal(string: "0.001")! else { throw PaperTradingError.noLiquidity }
        var next = account
        next.cashUSD -= spent
        if let i = next.positions.firstIndex(where: { $0.id == instrument.id }) {
            next.positions[i].quantity += quantity; next.positions[i].costUSD += spent
        } else { next.positions.append(.init(instrument: instrument, quantity: quantity, costUSD: spent)) }
        let fill = PaperFill(id: UUID(), instrument: instrument, action: .buy, quantity: quantity, amountUSD: spent,
            averagePrice: spent / quantity, realizedPnL: 0, date: now, settlement: false)
        next.fills.insert(fill, at: 0)
        return (next, fill)
    }
    public static func sell(_ account: PaperAccountSnapshot, instrumentID: String, quantity requested: Decimal?, quote: PaperQuote, now: Date) throws -> (PaperAccountSnapshot, PaperFill) {
        guard let i = account.positions.firstIndex(where: { $0.id == instrumentID }) else { throw PaperTradingError.insufficientPosition }
        let position = account.positions[i]
        if position.instrument.kind == .perpetual {
            return try PaperPerpetualLedger.close(account, instrumentID: instrumentID, quantity: requested, quote: quote, now: now)
        }
        let quantity = requested ?? position.quantity
        guard quantity > 0, quantity <= position.quantity else { throw PaperTradingError.insufficientPosition }
        try validate(quote, instrument: position.instrument, action: .sell, now: now)
        var remaining = quantity, proceeds: Decimal = 0
        if quote.settlement {
            guard let price = quote.indicativePrice, price == 0 || price == 1, position.instrument.kind == .prediction else { throw PaperTradingError.invalidQuote }
            proceeds = quantity * price; remaining = 0
        } else {
            for level in quote.levels.sorted(by: { $0.price > $1.price }) {
                guard valid(level, kind: position.instrument.kind) else { continue }
                let units = min(remaining, level.quantity)
                proceeds += units * level.price; remaining -= units
                if remaining <= 0 { break }
            }
        }
        guard remaining <= 0 else { throw PaperTradingError.noLiquidity }
        let releasedCost = quantity == position.quantity ? position.costUSD : position.costUSD * quantity / position.quantity
        let pnl = proceeds - releasedCost
        var next = account
        next.cashUSD += proceeds; next.realizedPnL += pnl
        if quantity == position.quantity { next.positions.remove(at: i) }
        else { next.positions[i].quantity -= quantity; next.positions[i].costUSD -= releasedCost }
        let fill = PaperFill(id: UUID(), instrument: position.instrument, action: .sell, quantity: quantity,
            amountUSD: proceeds, averagePrice: proceeds / quantity, realizedPnL: pnl, date: now, settlement: quote.settlement)
        next.fills.insert(fill, at: 0)
        return (next, fill)
    }
    private static func validate(_ quote: PaperQuote, instrument: PaperInstrument, action: PaperOrderAction, now: Date) throws {
        guard quote.instrumentID == instrument.id, quote.action == action else { throw PaperTradingError.invalidQuote }
        guard quote.isFresh(at: now) else { throw PaperTradingError.staleQuote }
    }
    private static func valid(_ level: PaperPriceLevel, kind: PaperInstrumentKind) -> Bool {
        level.price > 0 && level.quantity > 0 && (kind == .perpetual || level.price <= 1)
    }
    private static func floorUnits(_ value: Decimal) -> Decimal {
        var value = value, result = Decimal()
        NSDecimalRound(&result, &value, 8, .down)
        return result
    }
}
