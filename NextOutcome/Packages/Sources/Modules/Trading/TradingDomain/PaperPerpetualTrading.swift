import Foundation

public enum PaperPerpetualSide: String, Codable, Sendable { case long, short
    public var direction: Decimal { self == .long ? 1 : -1 }
}
public enum PaperPerpetualRiskTrigger: String, Codable, Sendable { case takeProfit, stopLoss, liquidation }

/// Explicit simulation defaults: isolated margin, 0.05% taker fee each way, 0.5% maintenance,
/// no funding, no real orders. Liquidation returns any residual equity after closing fees.
public enum PaperPerpetualPolicy {
    public static let maxLeverage = 100
    public static let takerFeeRate = Decimal(string: "0.0005")!
    public static let maintenanceMarginRate = Decimal(string: "0.005")!
}
public struct PaperPerpetualMark: Sendable {
    public let assetID: String
    public let price: Decimal
    public let timestamp: Date
    public init(assetID: String, price: Decimal, timestamp: Date) { self.assetID = assetID; self.price = price; self.timestamp = timestamp }
    public func isFresh(at now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(timestamp)
        return price > 0 && age >= -5 && age <= PaperLedger.quoteMaxAge
    }
}
public struct PaperPerpetualOrder: Sendable {
    public let instrument: PaperInstrument
    public let side: PaperPerpetualSide
    public let marginUSD: Decimal
    public let leverage: Int
    public let takeProfitPrice: Decimal?
    public let stopLossPrice: Decimal?
    public init(instrument: PaperInstrument, side: PaperPerpetualSide, marginUSD: Decimal, leverage: Int, takeProfitPrice: Decimal? = nil, stopLossPrice: Decimal? = nil) {
        self.instrument = instrument; self.side = side; self.marginUSD = marginUSD; self.leverage = leverage
        self.takeProfitPrice = takeProfitPrice; self.stopLossPrice = stopLossPrice
    }
    public func estimatedOpeningFee(markPrice: Decimal) -> Decimal {
        guard markPrice > 0, marginUSD > 0, leverage > 0 else { return 0 }
        return floorUnits(marginUSD * Decimal(leverage) / markPrice) * markPrice * PaperPerpetualPolicy.takerFeeRate
    }
    public func estimatedLiquidationPrice(markPrice: Decimal) -> Decimal? {
        guard markPrice > 0, marginUSD > 0, (1...PaperPerpetualPolicy.maxLeverage).contains(leverage) else { return nil }
        return terms(at: markPrice, timestamp: .distantPast).liquidationPrice
    }
    public func validate(markPrice: Decimal) throws {
        guard (1...PaperPerpetualPolicy.maxLeverage).contains(leverage) else { throw PaperTradingError.invalidLeverage }
        guard instrument.kind == .perpetual, !instrument.assetID.isEmpty, marginUSD > 0, marginUSD <= 100_000, markPrice > 0,
              floorUnits(marginUSD * Decimal(leverage) / markPrice) > 0 else { throw PaperTradingError.invalidPerpetualOrder }
        try terms(at: markPrice, timestamp: .distantPast).validateRisk(takeProfit: takeProfitPrice, stopLoss: stopLossPrice, at: markPrice)
    }
    fileprivate func terms(at price: Decimal, timestamp: Date) -> PaperPerpetualPosition {
        .init(side: side, leverage: leverage, marginUSD: marginUSD, quantity: floorUnits(marginUSD * Decimal(leverage) / price),
              entryPrice: price, takeProfitPrice: takeProfitPrice, stopLossPrice: stopLossPrice, entryMarkTimestamp: timestamp)
    }
}
public struct PaperPerpetualPosition: Codable, Equatable, Sendable {
    public let side: PaperPerpetualSide
    public let leverage: Int
    public var marginUSD: Decimal
    public var quantity: Decimal
    public let entryPrice: Decimal
    public var takeProfitPrice: Decimal?
    public var stopLossPrice: Decimal?
    public let entryMarkTimestamp: Date
    public let takerFeeRate: Decimal
    public let maintenanceMarginRate: Decimal
    public init(side: PaperPerpetualSide, leverage: Int, marginUSD: Decimal, quantity: Decimal, entryPrice: Decimal,
                takeProfitPrice: Decimal? = nil, stopLossPrice: Decimal? = nil, entryMarkTimestamp: Date = .distantPast,
                takerFeeRate: Decimal = PaperPerpetualPolicy.takerFeeRate, maintenanceMarginRate: Decimal = PaperPerpetualPolicy.maintenanceMarginRate) {
        self.side = side; self.leverage = leverage; self.marginUSD = marginUSD; self.quantity = quantity; self.entryPrice = entryPrice
        self.takeProfitPrice = takeProfitPrice; self.stopLossPrice = stopLossPrice; self.entryMarkTimestamp = entryMarkTimestamp
        self.takerFeeRate = takerFeeRate; self.maintenanceMarginRate = maintenanceMarginRate
    }
    public var notionalUSD: Decimal { quantity * entryPrice }
    public var liquidationPrice: Decimal? {
        guard quantity > 0 else { return nil }
        let buffer = maintenanceMarginRate + takerFeeRate
        let numerator = side == .long ? quantity * entryPrice - marginUSD : quantity * entryPrice + marginUSD
        let denominator = quantity * (side == .long ? 1 - buffer : 1 + buffer)
        guard numerator > 0, denominator > 0 else { return nil }
        return numerator / denominator
    }
    public func grossPnL(at markPrice: Decimal) -> Decimal { side.direction * quantity * (markPrice - entryPrice) }
    public func estimatedClosingFee(at markPrice: Decimal) -> Decimal { quantity * markPrice * takerFeeRate }
    public func equity(at markPrice: Decimal) -> Decimal { max(0, marginUSD + grossPnL(at: markPrice) - estimatedClosingFee(at: markPrice)) }
    public func unrealizedPnL(at markPrice: Decimal) -> Decimal { equity(at: markPrice) - marginUSD }
    public func validateRisk(takeProfit: Decimal?, stopLoss: Decimal?, at markPrice: Decimal) throws {
        guard markPrice > 0 else { throw PaperTradingError.invalidQuote }
        if let tp = takeProfit {
            guard tp > 0, side == .long ? tp > markPrice : tp < markPrice else { throw PaperTradingError.invalidRiskLimits }
        }
        if let sl = stopLoss {
            guard sl > 0, side == .long ? sl < markPrice : sl > markPrice else { throw PaperTradingError.invalidRiskLimits }
            if let liquidationPrice {
                guard side == .long ? sl > liquidationPrice : sl < liquidationPrice else { throw PaperTradingError.invalidRiskLimits }
            }
        }
    }
    public func trigger(at markPrice: Decimal) -> (kind: PaperPerpetualRiskTrigger, price: Decimal)? {
        let required = quantity * markPrice * (maintenanceMarginRate + takerFeeRate)
        if marginUSD + grossPnL(at: markPrice) <= required {
            return (.liquidation, liquidationPrice ?? 0)
        }
        if let sl = stopLossPrice, side == .long ? markPrice <= sl : markPrice >= sl { return (.stopLoss, sl) }
        if let tp = takeProfitPrice, side == .long ? markPrice >= tp : markPrice <= tp { return (.takeProfit, tp) }
        return nil
    }
}
public struct PaperPerpetualFill: Codable, Equatable, Sendable {
    public let side: PaperPerpetualSide
    public let leverage: Int
    public let marginUSD: Decimal
    public let grossPnLUSD: Decimal
    public let feeUSD: Decimal
    public let riskTrigger: PaperPerpetualRiskTrigger?
    public let triggerPrice: Decimal?
    public let markTimestamp: Date
}

public enum PaperPerpetualLedger {
    public static func open(_ account: PaperAccountSnapshot, order: PaperPerpetualOrder, quote: PaperQuote, now: Date) throws -> (PaperAccountSnapshot, PaperFill) {
        let price = try validatedPrice(quote, instrument: order.instrument, action: .buy, now: now)
        try order.validate(markPrice: price)
        let terms = order.terms(at: price, timestamp: quote.timestamp)
        let fee = terms.notionalUSD * terms.takerFeeRate
        guard account.cashUSD >= order.marginUSD + fee else { throw PaperTradingError.insufficientFunds }
        let instrument = PaperInstrument(marketID: order.instrument.marketID, assetID: order.instrument.assetID, title: order.instrument.title,
            outcome: order.side == .long ? "Long" : "Short", kind: .perpetual, positionID: UUID().uuidString)
        var next = account
        next.cashUSD -= order.marginUSD + fee; next.realizedPnL -= fee
        next.positions.append(.init(instrument: instrument, quantity: terms.quantity, costUSD: terms.marginUSD, perpetual: terms))
        let detail = PaperPerpetualFill(side: terms.side, leverage: terms.leverage, marginUSD: terms.marginUSD, grossPnLUSD: 0,
            feeUSD: fee, riskTrigger: nil, triggerPrice: nil, markTimestamp: quote.timestamp)
        let fill = PaperFill(id: UUID(), instrument: instrument, action: .buy, quantity: terms.quantity, amountUSD: order.marginUSD + fee,
            averagePrice: price, realizedPnL: -fee, date: now, settlement: false, perpetual: detail)
        next.fills.insert(fill, at: 0)
        return (next, fill)
    }
    public static func close(_ account: PaperAccountSnapshot, instrumentID: String, quantity requested: Decimal? = nil, quote: PaperQuote, now: Date,
                             riskTrigger: PaperPerpetualRiskTrigger? = nil, triggerPrice: Decimal? = nil) throws -> (PaperAccountSnapshot, PaperFill) {
        guard let i = account.positions.firstIndex(where: { $0.id == instrumentID }), let terms = account.positions[i].perpetual else { throw PaperTradingError.insufficientPosition }
        let position = account.positions[i]
        let price = try validatedPrice(quote, instrument: position.instrument, action: .sell, now: now)
        let quantity = requested ?? position.quantity
        guard quantity > 0, quantity <= position.quantity else { throw PaperTradingError.insufficientPosition }
        let margin = quantity == position.quantity ? terms.marginUSD : terms.marginUSD * quantity / position.quantity
        let grossPnL = terms.side.direction * quantity * (price - terms.entryPrice)
        let available = max(0, margin + grossPnL)
        let fee = min(available, quantity * price * terms.takerFeeRate)
        let proceeds = available - fee
        let pnl = proceeds - margin
        var next = account
        next.cashUSD += proceeds; next.realizedPnL += pnl
        if quantity == position.quantity { next.positions.remove(at: i) }
        else {
            next.positions[i].quantity -= quantity; next.positions[i].costUSD -= margin
            next.positions[i].perpetual?.quantity -= quantity; next.positions[i].perpetual?.marginUSD -= margin
        }
        let detail = PaperPerpetualFill(side: terms.side, leverage: terms.leverage, marginUSD: margin, grossPnLUSD: grossPnL,
            feeUSD: fee, riskTrigger: riskTrigger, triggerPrice: triggerPrice, markTimestamp: quote.timestamp)
        let fill = PaperFill(id: UUID(), instrument: position.instrument, action: .sell, quantity: quantity, amountUSD: proceeds,
            averagePrice: price, realizedPnL: pnl, date: now, settlement: false, perpetual: detail)
        next.fills.insert(fill, at: 0)
        return (next, fill)
    }
    public static func updateRisk(_ account: PaperAccountSnapshot, instrumentID: String, takeProfitPrice: Decimal?, stopLossPrice: Decimal?, quote: PaperQuote, now: Date) throws -> PaperAccountSnapshot {
        guard let i = account.positions.firstIndex(where: { $0.id == instrumentID }), let terms = account.positions[i].perpetual else { throw PaperTradingError.insufficientPosition }
        let price = try validatedPrice(quote, instrument: account.positions[i].instrument, action: .sell, now: now)
        try terms.validateRisk(takeProfit: takeProfitPrice, stopLoss: stopLossPrice, at: price)
        var next = account
        next.positions[i].perpetual?.takeProfitPrice = takeProfitPrice; next.positions[i].perpetual?.stopLossPrice = stopLossPrice
        return next
    }
    public static func processRisk(_ account: PaperAccountSnapshot, marks: [PaperPerpetualMark], now: Date) throws -> (PaperAccountSnapshot, [PaperFill]) {
        for mark in marks {
            guard mark.isFresh(at: now) else { throw PaperTradingError.staleQuote }
        }
        var next = account; var fills: [PaperFill] = []
        // Evaluate every observed tick in order. A crossing cannot be hidden by a later rebound.
        for mark in marks.sorted(by: { $0.timestamp < $1.timestamp }) {
            for position in next.positions where position.instrument.assetID == mark.assetID {
                guard let terms = position.perpetual, mark.timestamp >= terms.entryMarkTimestamp,
                      let trigger = terms.trigger(at: mark.price) else { continue }
                let quote = PaperQuote(instrumentID: position.id, action: .sell, levels: [], indicativePrice: mark.price, timestamp: mark.timestamp)
                let (closed, fill) = try close(next, instrumentID: position.id, quote: quote, now: now, riskTrigger: trigger.kind, triggerPrice: trigger.price)
                next = closed; fills.append(fill)
            }
        }
        return (next, fills)
    }
    /// Schema-v1 cash-backed perpetual positions become 1x isolated longs without retroactive fees.
    public static func migrateLegacy(_ account: PaperAccountSnapshot) -> PaperAccountSnapshot {
        var next = account
        for i in next.positions.indices {
            let position = next.positions[i]
            if position.instrument.kind == .perpetual, position.perpetual == nil, position.quantity > 0 {
                next.positions[i].perpetual = .init(side: .long, leverage: 1, marginUSD: position.costUSD, quantity: position.quantity, entryPrice: position.averagePrice)
            }
        }
        return next
    }
    private static func validatedPrice(_ quote: PaperQuote, instrument: PaperInstrument, action: PaperOrderAction, now: Date) throws -> Decimal {
        guard instrument.kind == .perpetual, quote.instrumentID == instrument.id, quote.action == action, !quote.settlement,
              let price = quote.indicativePrice, price > 0 else { throw PaperTradingError.invalidQuote }
        guard quote.isFresh(at: now) else { throw PaperTradingError.staleQuote }
        return price
    }
}
private func floorUnits(_ value: Decimal) -> Decimal {
    var value = value, result = Decimal()
    NSDecimalRound(&result, &value, 8, .down)
    return result
}
