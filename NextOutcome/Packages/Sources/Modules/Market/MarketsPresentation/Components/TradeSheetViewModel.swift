//
//  TradeSheetViewModel.swift
//  NextOutcome
//

import Foundation
import Observation
import DesignSystem
import MarketsDomain
import SharedDomain
import TradingDomain
import TradingPresentation

/// What the user tapped to open the trade sheet: a market + the side (Yes/No) they
/// picked. `Identifiable` so it can drive a `.sheet(item:)` presentation.
public struct TradeSheetContext: Identifiable {
    /// The market being traded.
    public let market: Market
    /// The side (Yes/No) the user tapped.
    public let side: Side
    /// A whole-dollar stake the sheet should open already holding, when the tap that
    /// opened it named an amount — the crypto live screen's $5/$25/$100 tiles. `nil`
    /// everywhere the user still has to type one.
    public let initialDollars: Int?

    /// Creates the context that presents the trade sheet.
    public init(market: Market, side: Side, initialDollars: Int? = nil) {
        self.market = market
        self.side = side
        self.initialDollars = initialDollars
    }

    /// A stable identity combining market, side and any preset stake, so `.sheet(item:)`
    /// re-presents when any of them changes — tapping $25 after $5 must reopen the sheet
    /// on the new amount rather than reuse the old one.
    public var id: String { "\(market.id)-\(side)-\(initialDollars.map(String.init) ?? "")" }
}

/// Drives local simulated trading with live public quotes, cash/position checks,
/// editable amounts and persisted fills through the shared paper account.
@MainActor
@Observable
public final class TradeSheetViewModel {
    /// The trade sheet's lifecycle: entering an amount, submitting, then success.
    public enum Phase: Equatable {
        /// The user is entering an amount.
        case entering
        /// The (simulated) submit is in flight.
        case submitting
        /// The submit finished.
        case success
    }

    /// The entered amount in cents.
    public private(set) var amountCents: Int = 0

    /// Raw input buffer tracking user keypad keystrokes (e.g. "15", "15.", "15.50").
    private var inputString: String = ""

    /// The current phase.
    public private(set) var phase: Phase = .entering
    /// The caption shown on the success screen, making the "mock" nature explicit.
    public let successCaption = "Simulated fill saved on this device."

    /// The market being traded.
    public let market: Market
    /// The currently-selected side (togglable from within the sheet).
    public private(set) var side: Side
    /// The account owns quote validation, execution and persistence.
    private var paperAccount: PaperAccountModel?
    @ObservationIgnored private var isPresentationActive = true
    @ObservationIgnored private var presentationGeneration = 0
    public private(set) var quote: PaperQuote?
    public private(set) var fill: PaperFill?
    public private(set) var errorMessage: String?
    public private(set) var action: PaperOrderAction = .buy
    public private(set) var sellsAll = false
    public func prepare(_ model: PaperAccountModel?) { paperAccount = model }
    /// Do not publish quote/payout changes while UIKit completes a dismissal.
    /// A cancelled dismissal starts a new generation when the sheet reappears.
    func setPresentationActive(_ active: Bool) {
        guard isPresentationActive != active else { return }
        isPresentationActive = active
        presentationGeneration += 1
    }
    public var instrument: PaperInstrument? {
        guard let outcome = selectedOutcome else { return nil }
        return PaperInstrument(marketID: market.id, assetID: outcome.id,
            title: market.groupItemTitle ?? market.question, outcome: displayTitle(outcome.title), eventSlug: market.eventSlug ?? market.slug)
    }
    public var heldQuantity: Decimal {
        guard let id = instrument?.id else { return 0 }
        return paperAccount?.account?.positions.first { $0.id == id }?.quantity ?? 0
    }
    public var cashUSD: Decimal? { paperAccount?.account?.cashUSD }
    public var firstOutcomeTitle: String { displayTitle(market.binaryOutcomes?.first.title) }
    public var secondOutcomeTitle: String { displayTitle(market.binaryOutcomes?.second.title) }
    private func displayTitle(_ value: String?) -> String {
        switch value { case "Yes": return "For"; case "No": return "Against"; default: return value ?? "Unavailable" }
    }
    public var quoteIsFresh: Bool {
        guard let quote else { return false }
        return quote.isFresh()
    }
    public var executionPrice: Decimal? {
        guard quoteIsFresh, let quote else { return nil }
        let levels = quote.levels.filter { $0.price.isFinite && $0.price > 0 && $0.price <= 1 && $0.quantity > 0 }
        return (action == .buy ? levels.min { $0.price < $1.price } : levels.max { $0.price < $1.price })?.price
            ?? quote.indicativePrice
    }
    /// Runs the same pure book-depth accounting as submission without saving its candidate snapshot.
    public var estimatedFill: PaperFill? {
        guard phase == .entering, let snapshot = paperAccount?.account, let instrument, let quote,
              quoteIsFresh else { return nil }
        if action == .buy {
            return try? PaperLedger.buy(snapshot, instrument: instrument, amountUSD: amountUSD, quote: quote, now: Date()).1
        }
        return try? PaperLedger.sell(snapshot, instrumentID: instrument.id,
                                     quantity: sellsAll ? nil : amountUSD, quote: quote, now: Date()).1
    }
    /// Canonical editing state. Buy is a USD stake; sell is shares. The renderer's
    /// locale/scaling/placeholder never changes the ledger's existing precision.
    public var entryInput: String {
        if sellsAll {
            return heldQuantity.formatted(.number.grouping(.never).precision(.fractionLength(0...6)).locale(Locale(identifier: "en_US_POSIX")))
        }
        return inputString
    }
    public var entryPrefix: String { action == .buy ? "$" : "" }
    public var entryMaxDecimals: Int { sellsAll ? 6 : 2 }
    public var entryDisplay: String {
        CurrencyInputFormatting(locale: .current).presentation(input: entryInput, prefix: entryPrefix,
            maxDecimals: entryMaxDecimals, isActive: phase == .entering).text
    }
    public var payoutValue: Decimal? {
        guard let estimated = estimatedFill else { return nil }
        return action == .buy ? estimated.quantity : estimated.amountUSD
    }
    public func setAction(_ action: PaperOrderAction) {
        guard phase == .entering else { return }
        self.action = action; quote = nil; sellsAll = false; errorMessage = nil
    }
    public func sellAll() { guard phase == .entering else { return }; action = .sell; sellsAll = true; quote = nil }
    public func refreshQuote() async {
        guard isPresentationActive, let paperAccount, let instrument, phase == .entering else { return }
        let generation = presentationGeneration
        let requestedAction = action
        do {
            let next = try await paperAccount.quote(instrument, action: requestedAction)
            guard !Task.isCancelled, isPresentationActive, generation == presentationGeneration,
                  self.instrument?.id == instrument.id, self.action == requestedAction else { return }
            quote = next; errorMessage = nil
        } catch {
            guard !Task.isCancelled, isPresentationActive, generation == presentationGeneration,
                  self.instrument?.id == instrument.id, self.action == requestedAction else { return }
            quote = nil; errorMessage = error.localizedDescription
        }
    }


    /// Creates the view model.
    /// - Parameters:
    ///   - market: The market to trade.
    ///   - side: The initial Yes/No side.
    ///   - submitter: Retained for source compatibility; fills use the paper account.
    ///   - initialDollars: A whole-dollar stake to open with, when the caller already
    ///     named one (the crypto live screen's amount tiles). It seeds the keypad rather
    ///     than locking it: backspace and further digits work on it as normal.
    public init(market: Market, side: Side, submitter: TradeSubmitting, initialDollars: Int? = nil) {
        self.market = market
        self.side = side
        if let initialDollars, initialDollars > 0 {
            let clampedDollars = min(Self.maxAmountCents / 100, max(0, initialDollars))
            amountCents = clampedDollars * 100
            inputString = "\(clampedDollars)"
        }
    }

    /// The selected side's outcome. Read through `binaryOutcomes` so a market whose sides
    /// are team names ("Eternal Fire Academy") or a line ("Over"/"Under") quotes its real
    /// outcome rather than falling through to a nonexistent Yes/No at 0¢.
    public var selectedOutcome: Outcome? {
        guard let sides = market.binaryOutcomes else { return nil }
        switch side {
        case .yes: return sides.first
        case .no: return sides.second
        }
    }

    /// The label for the selected outcome.
    public var outcomeTitle: String {
        if let selectedOutcome { return displayTitle(selectedOutcome.title) }
        switch side {
        case .yes: return "For"
        case .no: return "Against"
        }
    }

    /// Current executable price in cents, or zero while no fresh quote is available.
    public var priceCents: Decimal {
        (executionPrice ?? 0) * 100
    }

    /// The entered amount as dollars.
    public var amountUSD: Decimal {
        Decimal(amountCents) / 100
    }

    /// The entered amount formatted for display (e.g. "$0", "$1", "$15", "$15.", "$15.50").
    public var amountDisplay: String {
        CurrencyInputFormatting(locale: .current).presentation(input: inputString, prefix: "$", maxDecimals: 2).text
    }

    /// The shares and "to win" payout for the entered amount, via `PayoutCalculator`.
    public var potential: (shares: Decimal, payoutUSD: Decimal) {
        guard let estimatedFill else { return (0, 0) }
        return (estimatedFill.quantity, estimatedFill.action == .buy ? estimatedFill.quantity : estimatedFill.amountUSD)
    }

    /// Enable submission only with a current quote and sufficient simulated cash or units.
    public var isConfirmEnabled: Bool {
        guard phase == .entering, quoteIsFresh, paperAccount != nil else { return false }
        if action == .sell { return heldQuantity > 0 && (sellsAll || (amountUSD > 0 && amountUSD <= heldQuantity)) && estimatedFill != nil }
        return !market.isResolved && quote?.settlement != true && amountUSD > 0 && amountUSD <= (cashUSD ?? 0)
            && (executionPrice ?? 0) > 0 && estimatedFill != nil
    }

    /// Switch the traded side (Yes/No) from inside the sheet. `outcomeTitle`,
    /// `priceCents`, and `potential` all derive from `side`, so the payout updates.
    public func setSide(_ newSide: Side) {
        guard phase == .entering else { return }
        side = newSide
        quote = nil; errorMessage = nil; sellsAll = false
    }

    /// Quick-add a whole-dollar amount from the +$1/+$5/+$10/+$100 chips.
    public func addAmount(_ dollars: Int) {
        guard phase == .entering else { return }
        sellsAll = false
        let next = amountCents + dollars * 100
        guard next <= Self.maxAmountCents else { return }
        amountCents = next
        if amountCents % 100 == 0 {
            inputString = "\(amountCents / 100)"
        } else {
            inputString = String(format: "%d.%02d", amountCents / 100, amountCents % 100)
        }
    }

    /// Appends a typed keypad digit, capped at the mock ceiling.
    /// Inputting "1" produces $1.00 (whole dollars first).
    /// - Parameter digit: The digit (0–9) that was tapped.
    public func appendDigit(_ digit: Int) {
        guard phase == .entering, (0...9).contains(digit) else { return }
        sellsAll = false
        if inputString.contains(".") {
            let parts = inputString.split(separator: ".", omittingEmptySubsequences: false)
            if parts.count > 1 && parts[1].count >= 2 {
                // Already at maximum 2 decimal places (cents)
                return
            }
            let nextString = inputString + "\(digit)"
            guard let nextCents = parseCents(nextString), nextCents <= Self.maxAmountCents else { return }
            inputString = nextString
            amountCents = nextCents
        } else {
            let nextString = (inputString == "0") ? "\(digit)" : (inputString + "\(digit)")
            guard let nextCents = parseCents(nextString), nextCents <= Self.maxAmountCents else { return }
            inputString = nextString
            amountCents = nextCents
        }
    }

    /// Appends a decimal point from the keypad's "." key.
    public func appendDecimal() {
        guard phase == .entering else { return }
        sellsAll = false
        if inputString.isEmpty {
            inputString = "0."
            amountCents = 0
        } else if !inputString.contains(".") {
            inputString += "."
        }
    }

    /// Removes the last entered digit or decimal separator.
    public func backspace() {
        guard phase == .entering else { return }
        sellsAll = false
        guard !inputString.isEmpty else { return }
        inputString.removeLast()
        amountCents = parseCents(inputString) ?? 0
    }

    /// Resets the entered amount to zero — the keypad's long-press-on-backspace action.
    public func clear() {
        guard phase == .entering else { return }
        sellsAll = false
        inputString = ""
        amountCents = 0
    }

    /// Parses a raw input string like "15", "15.", or "15.50" into total cents.
    private func parseCents(_ s: String) -> Int? {
        if s.isEmpty { return 0 }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard let dollars = Int(parts[0]) else { return nil }
        var cents = 0
        if parts.count > 1 && !parts[1].isEmpty {
            let dec = String(parts[1])
            if dec.count == 1 {
                cents = (Int(dec) ?? 0) * 10
            } else if dec.count >= 2 {
                cents = Int(dec.prefix(2)) ?? 0
            }
        }
        return dollars * 100 + cents
    }

    /// A reasonable mock ceiling ($100,000) so keypad entry can't scroll the amount
    /// off-screen.
    private static let maxAmountCents = 100_000_00

    /// Fetches a new quote through the account and shows success only after the fill is saved.
    public func confirm() async {
        guard isConfirmEnabled, let paperAccount, let instrument else { return }
        phase = .submitting
        do {
            if action == .buy { fill = try await paperAccount.buy(instrument, dollars: amountUSD) }
            else { fill = try await paperAccount.sell(instrument.id, quantity: sellsAll ? nil : amountUSD) }
            phase = .success
        } catch {
            errorMessage = error.localizedDescription
            phase = .entering
        }
    }
}
